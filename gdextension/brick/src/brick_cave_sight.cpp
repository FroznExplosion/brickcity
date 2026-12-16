#include "brick_cave_sight.h"

#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <memory>
#include <mutex>
#include <thread>
#include <unordered_map>
#include <vector>

namespace brick {

namespace {

constexpr int CELL_S = 8;                          ///< studs a cell side
constexpr int CELL_B = 8;                          ///< bricks a cell tall
constexpr int CELL_P = CELL_B * PLATES_PER_CELL;   ///< plates a cell tall
constexpr int PER = TILE / CELL_S;                 ///< cells a section side (4)
static_assert(TILE % CELL_S == 0, "cells tile a section");
static_assert(DEEP_SECTION_PLATES % CELL_P == 0, "cells stack in a section");
static_assert(DEEP_SECTION_PLATES / CELL_P == PER, "a section is PER cells tall");
constexpr int CELLS = PER * PER * PER;

// A cell's word: bits 0-14 the face pairs one pocket of air joins, bits 16-21
// the faces its air touches. Faces 0 -X, 1 +X, 2 -Y, 3 +Y, 4 -Z, 5 +Z.
constexpr uint32_t TOUCH_SHIFT = 16;
constexpr uint32_t ALL_OPEN = 0x7FFFu | (0x3Fu << TOUCH_SHIFT);

struct PairTable {
    uint8_t bit[6][6];
    PairTable() {
        int n = 0;
        for (int a = 0; a < 6; ++a) {
            bit[a][a] = 255;
            for (int b = a + 1; b < 6; ++b) {
                bit[a][b] = bit[b][a] = (uint8_t)n++;
            }
        }
    }
};
const PairTable PAIRS;

inline bool joined(uint32_t w, int a, int b) { return (w >> PAIRS.bit[a][b]) & 1u; }
inline bool touches(uint32_t w, int f) { return (w >> (TOUCH_SHIFT + f)) & 1u; }

inline int fdiv(int a, int b) { return a >= 0 ? a / b : -((-a + b - 1) / b); }

constexpr int SEC_B = DEEP_SECTION_PLATES / PLATES_PER_CELL;   ///< bricks a section tall (32)
static_assert(SEC_B == TILE, "a section is a cube of bricks");

struct Kept {
    uint32_t field;
    std::array<uint32_t, CELLS> w;
    /// Its bricks, see-through or not: bit lx + 32 * (b + 32 * lz) (cave_rays).
    std::shared_ptr<const std::vector<uint64_t>> air;
};

std::mutex g_mx;
std::unordered_map<uint64_t, Kept> g_kept;
/// The field serial at the last world change (cave_sight_world_changed):
/// sections noted before it are another world's and count as not kept. Any
/// other field bump (a setting that bakes every tile again: chamfer, ground
/// detail, skin depth) keeps them: their bricks are what is still drawn until
/// each section is baked again, and then noted again.
uint32_t g_min_field = 0;

inline uint64_t key_of(int tx, int sy, int tz) {
    return ((uint64_t)(uint32_t)(tx & 0x1FFFFF) << 42) | ((uint64_t)(uint32_t)(sy & 0x1FFFFF) << 21)
            | (uint64_t)(uint32_t)(tz & 0x1FFFFF);
}

inline int cell_of(int i, int j, int k) { return i + PER * (j + PER * k); }

const int STEP[6][3] = {{-1, 0, 0}, {1, 0, 0}, {0, -1, 0}, {0, 1, 0}, {0, 0, -1}, {0, 0, 1}};

// A direction set as three trits (per axis: 0 none, 1 minus, 2 plus): 27
// values. `sub[d]`: every set that is a subset of d (a search state with a
// subset of the directions, at the same cell and face, may go everywhere this
// one may, so this one adds nothing).
struct DirSets {
    uint32_t sub[27];
    uint8_t add[27][6];
    bool bars[27][6];   ///< stepping by face f turns back on a direction taken
    DirSets() {
        for (int d = 0; d < 27; ++d) {
            const int t[3] = {d % 3, (d / 3) % 3, d / 9};
            uint32_t m = 0;
            for (int e = 0; e < 27; ++e) {
                const int u[3] = {e % 3, (e / 3) % 3, e / 9};
                bool ok = true;
                for (int a = 0; a < 3; ++a) {
                    ok = ok && (u[a] == 0 || u[a] == t[a]);
                }
                if (ok) {
                    m |= 1u << e;
                }
            }
            sub[d] = m;
            for (int f = 0; f < 6; ++f) {
                const int axis = f / 2, trit = (f & 1) ? 2 : 1;
                bars[d][f] = t[axis] != 0 && t[axis] != trit;
                int nt[3] = {t[0], t[1], t[2]};
                nt[axis] = trit;
                add[d][f] = (uint8_t)(nt[0] + 3 * nt[1] + 9 * nt[2]);
            }
        }
    }
};
const DirSets DIRS;

}  // namespace

void cave_sight_note(int tx, int sy, int tz, uint32_t field, const TileSample &s) {
    // The section's bricks: see-through or not. Plates it does not own are air.
    constexpr int SB = DEEP_SECTION_PLATES / PLATES_PER_CELL;   // bricks a section tall
    static thread_local std::vector<uint8_t> air;
    air.assign((size_t)TILE * SB * TILE, 0);
    const int p0 = sy * DEEP_SECTION_PLATES;
    for (int lz = 0; lz < TILE; ++lz) {
        for (int b = 0; b < SB; ++b) {
            for (int lx = 0; lx < TILE; ++lx) {
                bool open = false;
                for (int q = 0; q < PLATES_PER_CELL && !open; ++q) {
                    const int yp = p0 + b * PLATES_PER_CELL + q;
                    if (yp < s.own_lo || yp >= s.own_hi) {
                        open = true;
                    } else {
                        const int v = s.vox[s.vidx(lx, yp, lz)];
                        open = v == MAT_AIR || material_is_glass(v);
                    }
                }
                air[(size_t)lx + TILE * (b + SB * lz)] = open ? 1 : 0;
            }
        }
    }
    Kept kept;
    kept.field = field;
    {
        auto bits = std::make_shared<std::vector<uint64_t>>((size_t)TILE * SB * TILE / 64, 0);
        for (size_t i = 0; i < air.size(); ++i) {
            if (air[i]) {
                (*bits)[i >> 6] |= 1ull << (i & 63);
            }
        }
        kept.air = std::move(bits);
    }
    static thread_local std::vector<int> stack;
    for (int k = 0; k < PER; ++k) {
        for (int j = 0; j < PER; ++j) {
            for (int i = 0; i < PER; ++i) {
                uint8_t seen[CELL_S * CELL_B * CELL_S] = {};
                auto at = [&](int x, int y, int z) -> bool {
                    return air[(size_t)(i * CELL_S + x) + TILE * ((j * CELL_B + y) + SB * (k * CELL_S + z))] != 0;
                };
                auto li = [](int x, int y, int z) { return x + CELL_S * (y + CELL_B * z); };
                uint32_t w = 0;
                for (int z = 0; z < CELL_S; ++z) {
                    for (int y = 0; y < CELL_B; ++y) {
                        for (int x = 0; x < CELL_S; ++x) {
                            if (seen[li(x, y, z)] || !at(x, y, z)) {
                                continue;
                            }
                            uint32_t faces = 0;
                            stack.clear();
                            seen[li(x, y, z)] = 1;
                            stack.push_back(li(x, y, z));
                            while (!stack.empty()) {
                                const int c = stack.back();
                                stack.pop_back();
                                const int cx = c % CELL_S, cy = (c / CELL_S) % CELL_B, cz = c / (CELL_S * CELL_B);
                                faces |= (cx == 0 ? 1u : 0u) | (cx == CELL_S - 1 ? 2u : 0u)
                                        | (cy == 0 ? 4u : 0u) | (cy == CELL_B - 1 ? 8u : 0u)
                                        | (cz == 0 ? 16u : 0u) | (cz == CELL_S - 1 ? 32u : 0u);
                                for (int f = 0; f < 6; ++f) {
                                    const int nx = cx + STEP[f][0], ny = cy + STEP[f][1], nz = cz + STEP[f][2];
                                    if (nx < 0 || ny < 0 || nz < 0 || nx >= CELL_S || ny >= CELL_B || nz >= CELL_S) {
                                        continue;
                                    }
                                    const int n = li(nx, ny, nz);
                                    if (!seen[n] && at(nx, ny, nz)) {
                                        seen[n] = 1;
                                        stack.push_back(n);
                                    }
                                }
                            }
                            w |= faces << TOUCH_SHIFT;
                            for (int a = 0; a < 6; ++a) {
                                for (int b = a + 1; b < 6; ++b) {
                                    if ((faces >> a & 1u) && (faces >> b & 1u)) {
                                        w |= 1u << PAIRS.bit[a][b];
                                    }
                                }
                            }
                        }
                    }
                }
                kept.w[cell_of(i, j, k)] = w;
            }
        }
    }
    std::lock_guard<std::mutex> lk(g_mx);
    if (field < g_min_field) {
        return;   // baked from the world before the change
    }
    g_kept[key_of(tx, sy, tz)] = kept;
}

int cave_sight_count() {
    std::lock_guard<std::mutex> lk(g_mx);
    return (int)g_kept.size();
}

void cave_sight_clear() {
    std::lock_guard<std::mutex> lk(g_mx);
    g_kept.clear();
}

void cave_sight_world_changed() {
    const uint32_t f = field_serial();
    std::lock_guard<std::mutex> lk(g_mx);
    g_min_field = f;
    g_kept.clear();
}

}  // namespace brick

using namespace brick;

Dictionary BrickTerrain::cave_sight(Vector3 eye, Vector3 dir, double half_deg, int radius, int up, int down,
        int block, bool count_cone) {
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    Dictionary out;
    radius = std::max(0, radius);
    up = std::max(0, up);
    down = std::max(0, down);
    block = std::max(0, block);
    const int ex = (int)std::floor(eye.x / STUD_M), ez = (int)std::floor(eye.z / STUD_M);
    const int ep = (int)std::floor(eye.y / PLATE_M);
    const int ctx = fdiv(ex, TILE), ctz = fdiv(ez, TILE), csy = fdiv(ep, DEEP_SECTION_PLATES);
    const int nt = 2 * radius + 1, ns = up + down + 1;
    const int tx0 = ctx - radius, tz0 = ctz - radius, sy0 = csy - down;
    const int NX = nt * PER, NY = ns * PER, NZ = nt * PER;
    const size_t N = (size_t)NX * NY * NZ;
    auto ci = [&](int x, int y, int z) -> size_t { return (size_t)x + (size_t)NX * ((size_t)y + (size_t)NY * z); };
    auto si = [&](int i, int k, int j) -> size_t { return (size_t)i + (size_t)nt * ((size_t)k + (size_t)ns * j); };

    // The cells' words, from the kept sections (all air where none is kept).
    std::vector<uint32_t> w(N, ALL_OPEN);
    std::vector<uint8_t> known((size_t)nt * nt * ns, 0);
    {
        std::lock_guard<std::mutex> lk(g_mx);
        for (int j = 0; j < nt; ++j) {
            for (int i = 0; i < nt; ++i) {
                for (int k = 0; k < ns; ++k) {
                    auto it = g_kept.find(key_of(tx0 + i, sy0 + k, tz0 + j));
                    if (it == g_kept.end() || it->second.field < g_min_field) {
                        continue;
                    }
                    known[si(i, k, j)] = 1;
                    for (int c = 0; c < CELLS; ++c) {
                        const int a = c % PER, b = (c / PER) % PER, d = c / (PER * PER);
                        w[ci(i * PER + a, k * PER + b, j * PER + d)] = it->second.w[c];
                    }
                }
            }
        }
    }

    // The view cone, widened by a cell's reach and the start block's.
    Vector3 fwd = dir.length_squared() > 1e-12 ? dir.normalized() : Vector3(0, 0, -1);
    const bool all_ways = half_deg >= 180.0;
    const double half = half_deg * Math_PI / 180.0;
    const double cell_r = 0.5 * std::sqrt(2.0 * (CELL_S * STUD_M) * (CELL_S * STUD_M) + (CELL_P * PLATE_M) * (CELL_P * PLATE_M));
    const double block_r = 2.0 * cell_r * (double)block;
    const double reach = cell_r + block_r;
    // Worked out once a cell: 0 not yet, 1 in, 2 out.
    std::vector<uint8_t> cone_of(all_ways ? 0 : N, 0);
    auto cone_test = [&](int x, int y, int z) -> bool {
        const double gx = ((double)((tx0 * PER + x) * CELL_S) + CELL_S * 0.5) * STUD_M;
        const double gy = ((double)((sy0 * PER + y) * CELL_P) + CELL_P * 0.5) * PLATE_M;
        const double gz = ((double)((tz0 * PER + z) * CELL_S) + CELL_S * 0.5) * STUD_M;
        const double vx = gx - eye.x, vy = gy - eye.y, vz = gz - eye.z;
        const double d = std::sqrt(vx * vx + vy * vy + vz * vz);
        if (d <= reach) {
            return true;
        }
        const double c = std::max(-1.0, std::min(1.0, (vx * fwd.x + vy * fwd.y + vz * fwd.z) / d));
        return std::acos(c) - std::asin(std::min(1.0, reach / d)) <= half;
    };
    auto in_cone = [&](int x, int y, int z) -> bool {
        if (all_ways) {
            return true;
        }
        uint8_t &c = cone_of[ci(x, y, z)];
        if (c == 0) {
            c = cone_test(x, y, z) ? 1 : 2;
        }
        return c == 1;
    };

    // The search: a state is (cell, face it came in by, directions taken).
    std::vector<uint32_t> seen(N * 6, 0);
    std::vector<uint8_t> reached(N, 0);
    std::vector<uint8_t> drawn((size_t)nt * nt * ns, 0);
    struct St {
        int32_t x, y, z;
        uint8_t face, dirs;
    };
    std::vector<St> q;
    q.reserve(1 << 14);
    auto mark = [&](int x, int y, int z) { drawn[si(x / PER, y / PER, z / PER)] = 1; };
    const int cx = (ex - tx0 * TILE) / CELL_S, cy = (ep - sy0 * DEEP_SECTION_PLATES) / CELL_P,
              cz = (ez - tz0 * TILE) / CELL_S;
    int64_t states = 0;
    // The start block: every cell within `block` of the eye's, any way out.
    for (int dz = -block; dz <= block; ++dz) {
        for (int dy = -block; dy <= block; ++dy) {
            for (int dx = -block; dx <= block; ++dx) {
                const int x = cx + dx, y = cy + dy, z = cz + dz;
                if (x < 0 || y < 0 || z < 0 || x >= NX || y >= NY || z >= NZ) {
                    continue;
                }
                reached[ci(x, y, z)] = 1;
                mark(x, y, z);
                q.push_back({x, y, z, 6, 0});
            }
        }
    }
    size_t head = 0;
    while (head < q.size()) {
        const St s = q[head++];
        ++states;
        const uint32_t sw = w[ci(s.x, s.y, s.z)];
        for (int f = 0; f < 6; ++f) {
            if (DIRS.bars[s.dirs][f]) {
                continue;
            }
            if (s.face == 6 ? !touches(sw, f) : (f == s.face || !joined(sw, s.face, f))) {
                continue;
            }
            const int x = s.x + STEP[f][0], y = s.y + STEP[f][1], z = s.z + STEP[f][2];
            if (x < 0 || y < 0 || z < 0 || x >= NX || y >= NY || z >= NZ || !in_cone(x, y, z)) {
                continue;
            }
            // The cell beyond is seen, rock or air: its section is drawn.
            mark(x, y, z);
            const int in = f ^ 1;
            const size_t n = ci(x, y, z);
            if (!touches(w[n], in)) {
                continue;
            }
            const uint8_t nd = DIRS.add[s.dirs][f];
            uint32_t &sn = seen[n * 6 + in];
            if (sn & DIRS.sub[nd]) {
                continue;
            }
            sn |= 1u << nd;
            reached[n] = 1;
            q.push_back({x, y, z, (uint8_t)in, nd});
        }
    }

    PackedInt32Array secs;
    int n_known = 0, n_cone = 0, n_drawn = 0, n_drawn_known = 0;
    for (int j = 0; j < nt; ++j) {
        for (int i = 0; i < nt; ++i) {
            for (int k = 0; k < ns; ++k) {
                const size_t s = si(i, k, j);
                bool cone = !count_cone;
                for (int c = 0; c < CELLS && !cone; ++c) {
                    cone = in_cone(i * PER + c % PER, k * PER + (c / PER) % PER, j * PER + c / (PER * PER));
                }
                n_known += known[s];
                n_cone += (known[s] && cone) ? 1 : 0;
                if (drawn[s]) {
                    ++n_drawn;
                    n_drawn_known += known[s];
                    secs.push_back(tx0 + i);
                    secs.push_back(sy0 + k);
                    secs.push_back(tz0 + j);
                }
            }
        }
    }
    // Per tile column, the cells reached as bits up from the box's floor.
    PackedInt64Array cols;
    cols.resize((int64_t)nt * nt);
    int64_t n_reached = 0;
    for (int j = 0; j < nt; ++j) {
        for (int i = 0; i < nt; ++i) {
            uint64_t bits = 0;
            for (int z = j * PER; z < (j + 1) * PER; ++z) {
                for (int y = 0; y < NY; ++y) {
                    for (int x = i * PER; x < (i + 1) * PER; ++x) {
                        if (reached[ci(x, y, z)]) {
                            bits |= 1ull << y;
                            ++n_reached;
                        }
                    }
                }
            }
            cols.set((int64_t)j * nt + i, (int64_t)bits);
        }
    }
    out["sections"] = secs;
    out["cols"] = cols;
    out["tx0"] = tx0;
    out["tz0"] = tz0;
    out["sy0"] = sy0;
    out["nt"] = nt;
    out["ns"] = ns;
    out["cell_plates"] = CELL_P;
    out["box"] = nt * nt * ns;
    out["known"] = n_known;
    out["in_cone"] = n_cone;
    out["drawn"] = n_drawn;
    out["drawn_known"] = n_drawn_known;
    out["cells_reached"] = n_reached;
    out["states"] = states;
    out["ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

Dictionary BrickTerrain::cave_rays(Vector3 eye, Vector3 dir, double half_x_deg, double half_y_deg, double step_deg,
        int radius, int up, int down, int band, int bands) {
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    Dictionary out;
    radius = std::max(0, radius);
    up = std::max(0, up);
    down = std::max(0, down);
    const int ex = (int)std::floor(eye.x / STUD_M), ez = (int)std::floor(eye.z / STUD_M);
    const int ep = (int)std::floor(eye.y / PLATE_M);
    const int ctx = fdiv(ex, TILE), ctz = fdiv(ez, TILE), csy = fdiv(ep, DEEP_SECTION_PLATES);
    const int nt = 2 * radius + 1, ns = up + down + 1;
    const int tx0 = ctx - radius, tz0 = ctz - radius, sy0 = csy - down;
    auto si = [&](int i, int k, int j) -> size_t { return (size_t)i + (size_t)nt * ((size_t)k + (size_t)ns * j); };
    // Each section's bricks (none kept: all air).
    std::vector<std::shared_ptr<const std::vector<uint64_t>>> air((size_t)nt * nt * ns);
    {
        std::lock_guard<std::mutex> lk(g_mx);
        for (int j = 0; j < nt; ++j) {
            for (int i = 0; i < nt; ++i) {
                for (int k = 0; k < ns; ++k) {
                    auto it = g_kept.find(key_of(tx0 + i, sy0 + k, tz0 + j));
                    if (it != g_kept.end() && it->second.field >= g_min_field) {
                        air[si(i, k, j)] = it->second.air;
                    }
                }
            }
        }
    }
    // In bricks: x, z studs, y bricks; the box's bounds.
    const int bx0 = tx0 * TILE, bz0 = tz0 * TILE, by0 = sy0 * SEC_B;
    const int BX = nt * TILE, BY = ns * SEC_B, BZ = nt * TILE;
    const double BRICK_M = (double)PLATE_M * PLATES_PER_CELL;
    auto open_at = [&](int x, int y, int z) -> bool {   // box-local bricks
        const auto &a = air[si(x / TILE, y / SEC_B, z / TILE)];
        if (!a) {
            return true;
        }
        const size_t b = (size_t)(x % TILE) + TILE * ((size_t)(y % SEC_B) + SEC_B * (size_t)(z % TILE));
        return ((*a)[b >> 6] >> (b & 63)) & 1ull;
    };
    std::vector<uint8_t> drawn((size_t)nt * nt * ns, 0);
    std::vector<uint64_t> cols((size_t)nt * nt, 0);
    auto mark_box = [&](int x0, int y0, int z0, int x1, int y1, int z1) {
        x0 = std::max(0, x0); y0 = std::max(0, y0); z0 = std::max(0, z0);
        x1 = std::min(BX - 1, x1); y1 = std::min(BY - 1, y1); z1 = std::min(BZ - 1, z1);
        for (int j = z0 / TILE; j <= z1 / TILE; ++j) {
            for (int i = x0 / TILE; i <= x1 / TILE; ++i) {
                for (int k = y0 / SEC_B; k <= y1 / SEC_B; ++k) {
                    drawn[si(i, k, j)] = 1;
                }
            }
        }
    };
    // Near the eye, every section (the ground round the player).
    const double ox = eye.x / STUD_M - bx0, oy = eye.y / BRICK_M - by0, oz = eye.z / STUD_M - bz0;
    constexpr int NEAR_B = 12;   // ~4.2 m
    mark_box((int)ox - NEAR_B, (int)oy - NEAR_B, (int)oz - NEAR_B, (int)ox + NEAR_B, (int)oy + NEAR_B, (int)oz + NEAR_B);
    // The rays: an even grid of angles over the view, each to its first
    // solid brick; that brick's section and its neighbours within DILATE
    // bricks are drawn, and every brick of air it crossed marks its column's
    // cell (the fluid tiles).
    constexpr int DILATE = 3;
    Vector3 f = dir.length_squared() > 1e-12 ? dir.normalized() : Vector3(0, 0, -1);
    Vector3 r = f.cross(Vector3(0, 1, 0));
    r = r.length_squared() < 1e-6 ? Vector3(1, 0, 0) : r.normalized();
    const Vector3 u = r.cross(f);
    const double st = std::max(0.05, step_deg) * Math_PI / 180.0;
    // Every way (half_x_deg >= 180): rows of latitude `step` apart, each ring
    // as many rays as keep them `step` apart round it. Else the view's grid.
    const bool sphere = half_x_deg >= 180.0;
    const double hx = std::min(89.0, half_x_deg) * Math_PI / 180.0, hy = std::min(89.0, half_y_deg) * Math_PI / 180.0;
    const int nx = (int)std::ceil(2.0 * hx / st) + 1;
    const int ny = sphere ? std::max(1, (int)std::ceil(Math_PI / st)) : (int)std::ceil(2.0 * hy / st) + 1;
    int64_t steps = 0, n_rays = 0;
    auto cast = [&](const Vector3 &dm) {
        // Brick space: unit cells.
        double dx = dm.x / STUD_M, dy = dm.y / BRICK_M, dz = dm.z / STUD_M;
        int x = (int)std::floor(ox), y = (int)std::floor(oy), z = (int)std::floor(oz);
        if (x < 0 || y < 0 || z < 0 || x >= BX || y >= BY || z >= BZ) {
            return;
        }
        ++n_rays;
        const int sx = dx > 0 ? 1 : -1, sy = dy > 0 ? 1 : -1, sz = dz > 0 ? 1 : -1;
        auto first = [](double o, int c, double d) -> double {
            if (std::abs(d) < 1e-12) {
                return 1e30;
            }
            return ((d > 0 ? c + 1 : c) - o) / d;
        };
        double tx = first(ox, x, dx), ty = first(oy, y, dy), tz = first(oz, z, dz);
        const double ddx = std::abs(dx) < 1e-12 ? 1e30 : std::abs(1.0 / dx);
        const double ddy = std::abs(dy) < 1e-12 ? 1e30 : std::abs(1.0 / dy);
        const double ddz = std::abs(dz) < 1e-12 ? 1e30 : std::abs(1.0 / dz);
        int px = x, py = y, pz = z;
        for (;;) {
            ++steps;
            if (!open_at(x, y, z)) {
                mark_box(x - DILATE, y - DILATE, z - DILATE, x + DILATE, y + DILATE, z + DILATE);
                mark_box(px, py, pz, px, py, pz);
                break;
            }
            cols[(size_t)(z / TILE) * nt + x / TILE] |= 1ull << (y / CELL_B);
            px = x; py = y; pz = z;
            if (tx < ty && tx < tz) {
                x += sx;
                tx += ddx;
            } else if (ty < tz) {
                y += sy;
                ty += ddy;
            } else {
                z += sz;
                tz += ddz;
            }
            if (x < 0 || y < 0 || z < 0 || x >= BX || y >= BY || z >= BZ) {
                break;
            }
        }
    };
    // This call's band: every `bands`-th row from `band` (interleaved, so the
    // bands share the long rows near the horizon evenly).
    bands = std::max(1, bands);
    band = std::clamp(band, 0, bands - 1);
    for (int b = band; b < ny; b += bands) {
        if (sphere) {
            const double el = -Math_PI * 0.5 + (b + 0.5) * Math_PI / ny;
            const double ce = std::cos(el), se = std::sin(el);
            const int na = std::max(1, (int)std::ceil(2.0 * Math_PI * ce / st));
            for (int a = 0; a < na; ++a) {
                const double az = (a + 0.5) * 2.0 * Math_PI / na;
                cast(Vector3((real_t)(ce * std::cos(az)), (real_t)se, (real_t)(ce * std::sin(az))));
            }
            continue;
        }
        const double ay = -hy + 2.0 * hy * b / std::max(1, ny - 1);
        for (int a = 0; a < nx; ++a) {
            const double ax = -hx + 2.0 * hx * a / std::max(1, nx - 1);
            cast((f + r * (real_t)std::tan(ax) + u * (real_t)std::tan(ay)).normalized());
        }
    }
    PackedInt32Array secs;
    for (int j = 0; j < nt; ++j) {
        for (int i = 0; i < nt; ++i) {
            for (int k = 0; k < ns; ++k) {
                if (drawn[si(i, k, j)]) {
                    secs.push_back(tx0 + i);
                    secs.push_back(sy0 + k);
                    secs.push_back(tz0 + j);
                }
            }
        }
    }
    PackedInt64Array pc;
    pc.resize((int64_t)cols.size());
    for (size_t i = 0; i < cols.size(); ++i) {
        pc.set((int64_t)i, (int64_t)cols[i]);
    }
    out["sections"] = secs;
    out["cols"] = pc;
    out["tx0"] = tx0;
    out["tz0"] = tz0;
    out["sy0"] = sy0;
    out["nt"] = nt;
    out["ns"] = ns;
    out["drawn"] = secs.size() / 3;
    out["rays"] = n_rays;
    out["rows"] = ny;
    out["steps"] = steps;
    out["ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

int BrickTerrain::cave_sight_kept() { return cave_sight_count(); }

void BrickTerrain::cave_sight_forget() { cave_sight_clear(); }

int BrickTerrain::cave_sight_sample_box(Vector3 eye, int radius, int up, int down) {
    const int ex = (int)std::floor(eye.x / STUD_M), ez = (int)std::floor(eye.z / STUD_M);
    const int ep = (int)std::floor(eye.y / PLATE_M);
    const int ctx = fdiv(ex, TILE), ctz = fdiv(ez, TILE), csy = fdiv(ep, DEEP_SECTION_PLATES);
    std::vector<std::array<int, 3>> keys;
    for (int dz = -radius; dz <= radius; ++dz) {
        for (int dx = -radius; dx <= radius; ++dx) {
            for (int dy = -down; dy <= up; ++dy) {
                keys.push_back({ctx + dx, csy + dy, ctz + dz});
            }
        }
    }
    std::atomic<size_t> next{0};
    std::atomic<int> owned{0};
    auto run = [&]() {
        for (size_t i = next++; i < keys.size(); i = next++) {
            owned += section_sample_only(keys[i][0], keys[i][1], keys[i][2]) ? 1 : 0;
        }
    };
    const unsigned n = std::max(1u, std::min(6u, std::thread::hardware_concurrency()));
    std::vector<std::thread> th;
    for (unsigned i = 1; i < n; ++i) {
        th.emplace_back(run);
    }
    run();
    for (auto &t : th) {
        t.join();
    }
    return owned.load();
}
