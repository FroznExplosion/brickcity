#include "terrain_fit.h"
#include "terrain_biomes.h"

#include "brick_terrain.h"
#include "terrain_bond.h"

#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/vector2i.hpp>

#include <algorithm>
#include <array>
#include <atomic>
#include <climits>
#include <cmath>
#include <mutex>
#include <thread>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

// The region fit's probe side (Docs/TerrainRegions.md 3 and 11). See the
// header. Everything here is in absolute studs and courses unless named
// local (l...).

namespace {

using brick::TILE;

constexpr int AREA_TILES = 5;              ///< an area is 5 x 5 tiles
constexpr int AREA = AREA_TILES * 32;      ///< studs a side
constexpr int MID_LO = 32, MID_HI = 128;   ///< the metrics' middle 3 x 3 tiles
constexpr int SQ = 16;                     ///< a region's square, studs
constexpr int SECTION_COURSES = 32;        ///< deep sections are 96 plates

enum Kind : uint8_t { K_AIR = 0, K_PARTIAL = 1, K_LOOSE = 2, K_MEDIUM = 3, K_STRONG = 4 };

int fdiv(int a, int b) { return brick::bond_fdiv(a, b); }
int fmod_pos(int a, int b) { return a - fdiv(a, b) * b; }

double hash01(int a, int b, int c, int d) {
    return (double)(brick::bond_hash(a, b, c ^ (d * 0x2545F491)) & 0xFFFFFF) / (double)0x1000000;
}

struct Area {
    int ox = 0, oz = 0;   ///< absolute stud of local (0, 0)
    int c0 = 0, nc = 0;   ///< first course, courses
    int tiles = AREA_TILES;            ///< tiles a side (the probe's areas)
    int w = AREA, d = AREA;            ///< studs along x, along z
    std::vector<uint8_t> mat, kind;
    /// Each column's top course (its generated top plate's), absolute: the
    /// top course is the surface's pieces, never fitted; depth and cave air
    /// are measured from it.
    std::vector<int32_t> top;
    uint32_t field = 0;                ///< the field's serial when sampled
    int idx(int lx, int lz, int lc) const { return lx + w * (lz + d * lc); }
    bool in(int lx, int lz, int lc) const {
        return lx >= 0 && lz >= 0 && lc >= 0 && lx < w && lz < d && lc < nc;
    }
};

// --- the fit's cells -------------------------------------------------------
//
// A byte a cell, in blocks of a tile by CELL_BLOCK courses: 0 air, 1 partly
// solid / the top course's / under the bedrock (never fitted), else 2 +
// kind * 64 + material (kind 0 loose, 1 medium, 2 strong; generated
// materials are < 64). Made when asked (the calibration's and the probe's
// samples), never kept: the game's bricks read no generated cells.

constexpr int CELL_BLOCK = 12;

struct CellBlock {
    std::vector<uint8_t> cells;   ///< TILE x TILE x CELL_BLOCK, x fastest
    std::vector<int32_t> top;     ///< the columns' top courses, TILE x TILE
};

/// Blocks [cb0, cb1] of tile (tx, tz), the missing ones made in one call
/// (a column's biome is worked out once for all of them). Empty: no
/// generator.
std::vector<std::shared_ptr<const CellBlock>> cell_blocks(int tx, int tz, int cb0, int cb1, uint32_t &field) {
    field = brick::field_serial();
    std::vector<std::shared_ptr<const CellBlock>> out((size_t)(cb1 - cb0 + 1));
    const int miss_lo = cb0, miss_hi = cb1;
    std::vector<uint8_t> vox;
    std::vector<int16_t> gtop;
    uint32_t gf = 0;
    if (!brick::generated_cells(tx, tz, miss_lo * CELL_BLOCK * 3, (miss_hi + 1) * CELL_BLOCK * 3, vox, gtop, &gf)) {
        return {};
    }
    const size_t layer = (size_t)TILE * TILE;
    std::vector<int32_t> top(layer);
    for (size_t i = 0; i < layer; ++i) top[i] = fdiv(gtop[i], 3);
    for (int cb = miss_lo; cb <= miss_hi; ++cb) {
        if (out[(size_t)(cb - cb0)]) continue;
        auto b = std::make_shared<CellBlock>();
        b->cells.assign(layer * CELL_BLOCK, 0);
        b->top = top;
        const int c0 = cb * CELL_BLOCK;
        for (int lc = 0; lc < CELL_BLOCK; ++lc) {
            const size_t base = layer * (size_t)((c0 + lc - miss_lo * CELL_BLOCK) * 3);
            for (size_t i = 0; i < layer; ++i) {
                const uint8_t *v = &vox[base + i];
                const int m0 = v[0], m1 = v[layer], m2 = v[2 * layer];
                uint8_t o = 0;
                if (m0 == 255 || m1 == 255 || m2 == 255) {
                    o = 1;
                } else {
                    const int solid = (m0 != 0) + (m1 != 0) + (m2 != 0);
                    if (solid > 0) {
                        if (solid < 3 || c0 + lc >= top[i]) {
                            o = 1;
                        } else {
                            const int g = std::min(brick::bond_group(m0), std::min(brick::bond_group(m1), brick::bond_group(m2)));
                            const int kind = g == brick::BOND_LOOSE ? 0 : (g == brick::BOND_MEDIUM ? 1 : 2);
                            o = (uint8_t)(2 + kind * 64 + std::min(m1, 63));
                        }
                    }
                }
                b->cells[i + layer * (size_t)lc] = o;
            }
        }
        out[(size_t)(cb - cb0)] = b;
    }
    return out;
}

/// The box [x0, x0 + w) x [z0, z0 + d), courses [c0, c0 + nc): the
/// GENERATED cells (edits are the game's to apply), from the kept blocks.
/// False without the biome generator.
bool sample_box(int x0, int z0, int w, int d, int c0, int nc, Area &a) {
    a.ox = x0;
    a.oz = z0;
    a.w = w;
    a.d = d;
    a.c0 = c0;
    a.nc = nc;
    const size_t n = (size_t)w * d * nc;
    a.mat.assign(n, 0);
    a.kind.assign(n, K_AIR);
    a.top.assign((size_t)w * d, INT32_MIN / 2);
    struct Lut {
        uint8_t kind[256], mat[256];
        Lut() {
            static const uint8_t KIND_OF[3] = { K_LOOSE, K_MEDIUM, K_STRONG };
            for (int v = 0; v < 256; ++v) {
                kind[v] = v == 0 ? K_AIR : (v == 1 ? K_PARTIAL : (v - 2 < 192 ? KIND_OF[(v - 2) / 64] : K_PARTIAL));
                mat[v] = v < 2 ? 0 : (uint8_t)((v - 2) % 64);
            }
        }
    };
    static const Lut LUT;
    for (int tz = fdiv(z0, TILE); tz <= fdiv(z0 + d - 1, TILE); ++tz) {
        for (int tx = fdiv(x0, TILE); tx <= fdiv(x0 + w - 1, TILE); ++tx) {
            const int lx0 = std::max(0, tx * TILE - x0), lx1 = std::min(w, tx * TILE + TILE - x0);
            const int lz0 = std::max(0, tz * TILE - z0), lz1 = std::min(d, tz * TILE + TILE - z0);
            bool tops = false;
            const int cb0 = fdiv(c0, CELL_BLOCK), cb1 = fdiv(c0 + nc - 1, CELL_BLOCK);
            uint32_t field = 0;
            const std::vector<std::shared_ptr<const CellBlock>> bs = cell_blocks(tx, tz, cb0, cb1, field);
            if (bs.empty()) return false;
            a.field = field;
            for (int cb = cb0; cb <= cb1; ++cb) {
                const std::shared_ptr<const CellBlock> &b = bs[(size_t)(cb - cb0)];
                if (!tops) {
                    tops = true;
                    for (int lz = lz0; lz < lz1; ++lz)
                        for (int lx = lx0; lx < lx1; ++lx)
                            a.top[(size_t)lx + (size_t)w * lz] = b->top[(size_t)(lx + x0 - tx * TILE) + TILE * (size_t)(lz + z0 - tz * TILE)];
                }
                const int k0 = std::max(c0, cb * CELL_BLOCK), k1 = std::min(c0 + nc, cb * CELL_BLOCK + CELL_BLOCK);
                for (int c = k0; c < k1; ++c) {
                    const uint8_t *src = &b->cells[(size_t)TILE * TILE * (size_t)(c - cb * CELL_BLOCK)];
                    for (int lz = lz0; lz < lz1; ++lz) {
                        const uint8_t *row = src + (size_t)(lx0 + x0 - tx * TILE) + TILE * (size_t)(lz + z0 - tz * TILE);
                        const size_t i0 = (size_t)a.idx(lx0, lz, c - c0);
                        uint8_t *kd = a.kind.data() + i0;
                        uint8_t *mt = a.mat.data() + i0;
                        for (int q = 0; q < lx1 - lx0; ++q) {
                            const uint8_t v = row[q];
                            kd[q] = LUT.kind[v];
                            mt[q] = LUT.mat[v];
                        }
                    }
                }
            }
        }
    }
    return true;
}

/// A probe's area: ntiles x ntiles tiles from (tx0, tz0), the surface band
/// (from `below` courses under the lowest column top to over the highest),
/// or with `depth` > 0 a band that many courses under the lowest top.
bool sample_area(int tx0, int tz0, Area &a, int ntiles = AREA_TILES, int depth = 0, int band = 36) {
    a.tiles = ntiles;
    std::vector<uint8_t> vox;
    std::vector<int16_t> gtop;
    int lo = 1 << 30, hi = -(1 << 30);
    for (int k = 0; k < ntiles * ntiles; ++k) {
        if (!brick::generated_cells(tx0 + k % ntiles, tz0 + k / ntiles, 0, 1, vox, gtop)) {
            return false;
        }
        for (int16_t t : gtop) {
            lo = std::min(lo, fdiv(t, 3));
            hi = std::max(hi, fdiv(t, 3));
        }
    }
    const int c0 = depth > 0 ? lo - depth - band : lo - 18;
    const int c1 = depth > 0 ? lo - depth : hi + 1;
    return sample_box(tx0 * TILE, tz0 * TILE, ntiles * TILE, ntiles * TILE, c0, c1 - c0, a);
}

struct Shape {
    int a = 1, b = 1;       ///< footprint, a <= b
    double share = 0.0;
};

/// The mix at one depth: shares a shape (by FitParams::shapes' index) and
/// heights. Band 0 is the surface's; a band applies from `below_m` metres
/// under the column's surface down (Docs/TerrainRegions.md 11: caves use
/// other bricks the deeper they are).
struct Band {
    double below_m = 0.0;
    std::vector<double> share;
    std::vector<double> target;   ///< what was asked, by count, summing to 1 (share is aimed and calibrated)
    double heights[3] = { 1.0, 0.0, 0.0 };
};

struct FitParams {
    std::string name;
    std::vector<Band> bands;    ///< by depth; [0] the surface's
    /// Bricks may span materials (stone with coal in it); a brick takes the
    /// material of most of its cells, each cell keeps its own for drawing.
    bool mixed = true;
    double cave_stagger = -2.0; ///< the stagger near cave air (-2: as `stagger`)
    int cave_reach = 2;         ///< cells from cave air that count as near it
    bool bond = false;          ///< the old pattern (brick::bond_rect), the reference
    std::vector<Shape> shapes;  ///< 1x1 always among them
    /// The stagger as a filter: among the shapes that fit at a cell, only
    /// those whose outline lies on seams of the course below / above no more
    /// than the best one's share + this are drawn from (0: always the best
    /// stagger; 1: no stagger). Below 0: off.
    double stagger = -1.0;
    double cross = 1.0;         ///< chance a tile edge / section boundary may be crossed
    int float_cells = 500;      ///< a group let go this big floats (0: never)
    bool fit_top = false;       ///< the top course from the fit too (deferred: 12.3)
    bool jagged = false;        ///< brick-jagged caves (14.9; off until the user decides)
    bool jagged_surface = false; ///< the brick-jagged surface (15; off until the user decides)
    int medium_max = 8;         ///< the biggest footprint (cells) in medium ground
    int offset = 7;             ///< odd courses' squares shifted by this (6 tried: TerrainGen2.md 24)
    bool merge = true;          ///< 1x1s merged into a 1-wide neighbour after a region
    bool pair_merge = true;     ///< like bricks side by side joined where their pair shape is short
    /// The stagger scored across layers too (an odd layer against the even
    /// ones round it: each region then needs its neighbours' fitted, ~1.5
    /// tiles round). Off: within a layer only (2 of 3 course joints), each
    /// region from its own cells.
    bool stagger_layers = true;
    bool wide_first = true;     ///< the wide bricks placed to their share before the fill
    double wide_seams = 0.25;   ///< most of a wide brick's outline on seams it may have (+ stagger)
    int tries = 1;              ///< seeds tried a region, the best kept
    double try_seams = 1.0;     ///< a try's score: share error + this x its seams-over-seams share
    int seed = 1;
    /// The game's picking (Docs/HandoffBrickPatterns.md): every cell's brick
    /// from a library of solid-square fits, chosen by hash, cut bricks split
    /// from their own cells. Off: this fitter on the ground itself (the probe's).
    bool patterns = false;
    int pattern_count = 64;     ///< patterns a band and layer parity (a square of 8 x 8 regions)
    int library_tries = 4;      ///< seeds a library region tries, the closest to the shares kept
    int force_band = -1;        ///< the library's fits: this band's mix whatever the depth
    /// THE RUNNING BOND (Docs/TerrainRegions.md 15; the world's
    /// "bond": "running"): the library laid as a regular bond of even-sized
    /// bricks instead of fitted to the shares. Nothing to calibrate.
    bool running = false;
    /// The bond's shares by count of 2x2, 2x4, 2x6 ("bond_shapes").
    double run_share[3] = { 0.15, 0.70, 0.15 };
    /// The share of the bond's long bricks turned across the layer's way
    /// ("bond_turn"; TerrainGen2 29): 0 rows all one way (each layer's rows
    /// along x or z), 0.5 bricks both ways alike in every course.
    double run_turn = 0.0;
};

struct Brick {
    int x, z, c, sx, sz, h, mat;
    int layer;
    int64_t region;
    bool loose;
    bool dead = false;   ///< merged into a neighbour
};

struct Fit {
    std::vector<int32_t> id;
    std::vector<Brick> bricks;
    int regions = 0;
    double ms = 0.0;
};

int64_t region_key(int rx, int rz, int layer) {
    return ((int64_t)(rx & 0xFFFFF) << 40) | ((int64_t)(rz & 0xFFFFF) << 20) | (int64_t)(layer & 0xFFFFF);
}

/// Odd courses' squares are shifted this many studs (the probe sets it). An
/// ODD shift also moves the rows of 2-deep bricks, so their long sides are
/// not over the course below's.
int course_off(int c, int off) { return (c & 1) ? off : 0; }

class Fitter {
public:
    Fitter(const Area &a, const FitParams &p, Fit &f) : a_(a), p_(p), f_(f) {}

    /// A region already fitted (the lookup's cache), its bricks laid in so
    /// the regions fitted next read them as the batch fit would.
    void lay(int64_t reg, int layer, int x, int z, int c, int sx, int sz, int h, int mat) {
        if (f_.id.empty()) {
            f_.id.assign(a_.kind.size(), -1);
        }
        const int id = (int)f_.bricks.size();
        f_.bricks.push_back(Brick{ x, z, c, sx, sz, h, mat, layer, reg, false });
        for (int cc = c; cc < c + h; ++cc)
            for (int zz = z; zz < z + sz; ++zz)
                for (int xx = x; xx < x + sx; ++xx) {
                    const int i = at(xx, zz, cc);
                    if (i >= 0) f_.id[(size_t)i] = id;
                }
    }

    /// A laid region's sand and gravel: its own 1x1s in the batch fit (and
    /// seams there), not kept in the cache.
    void lay_loose(int64_t reg, int rx, int rz, int L) {
        if (f_.id.empty()) {
            f_.id.assign(a_.kind.size(), -1);
        }
        for (int k = 0; k < 3; ++k) {
            const int c = L * 3 + k;
            const int o = course_off(c, p_.offset);
            for (int v = 0; v < SQ; ++v)
                for (int u = 0; u < SQ; ++u) {
                    const int x = rx * SQ + o + u, z = rz * SQ + o + v;
                    const int i = at(x, z, c);
                    if (i < 0 || f_.id[(size_t)i] >= 0 || a_.kind[(size_t)i] != K_LOOSE) continue;
                    f_.id[(size_t)i] = (int)f_.bricks.size();
                    f_.bricks.push_back(Brick{ x, z, c, 1, 1, 1, a_.mat[(size_t)i], L, reg, true });
                }
        }
    }

    /// The lookup's job: these regions only, even layers' before odd ones'
    /// (each region's whole reach must be inside the area; `lay` first).
    void fit_regions(const std::vector<std::array<int, 3>> &regs) {
        if (f_.id.empty()) {
            f_.id.assign(a_.kind.size(), -1);
        }
        prepare();
        share_ = p_.bands[0].share.data();
        heights_ = p_.bands[0].heights;
        const uint64_t t0 = godot::Time::get_singleton()->get_ticks_usec();
        for (int parity = 0; parity < 2; ++parity) {
            for (const auto &r : regs) {
                if ((r[2] & 1) != parity) continue;
                region(r[0], r[1], r[2]);
                ++f_.regions;
            }
        }
        f_.ms = (double)(godot::Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    }

    void run() {
        f_.id.assign(a_.kind.size(), -1);
        prepare();
        share_ = p_.bands[0].share.data();
        heights_ = p_.bands[0].heights;
        const uint64_t t0 = godot::Time::get_singleton()->get_ticks_usec();
        if (p_.bond) {
            bond_all();
        } else {
            const int l0 = fdiv(a_.c0, 3), l1 = fdiv(a_.c0 + a_.nc - 1, 3);
            for (int parity = 0; parity < 2; ++parity) {
                for (int L = l0; L <= l1; ++L) {
                    if ((L & 1) != parity) {
                        continue;
                    }
                    const int rx0 = fdiv(a_.ox - SQ, SQ), rx1 = fdiv(a_.ox + a_.w, SQ);
                    const int rz0 = fdiv(a_.oz - SQ, SQ), rz1 = fdiv(a_.oz + a_.d, SQ);
                    for (int rz = rz0; rz <= rz1; ++rz) {
                        for (int rx = rx0; rx <= rx1; ++rx) {
                            region(rx, rz, L);
                            ++f_.regions;
                        }
                    }
                }
            }
        }
        f_.ms = (double)(godot::Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    }

private:
    const Area &a_;
    const FitParams &p_;
    Fit &f_;
    // per region
    std::vector<int> cnt_;
    int hcnt_[3] = { 0, 0, 0 };
    int n_ = 0;
    int seed_ = 1;
    int64_t st_seams_ = 0, st_units_ = 0;
    const double *share_ = nullptr;   ///< the current band's shares
    const double *heights_ = nullptr;
    std::vector<uint8_t> near_cave_;  ///< per cell: within cave_reach of cave air

    /// Cave air (air under its column's top) grown by cave_reach in a box:
    /// where the stagger is the caves' (weaker). Separable: x, then z, then
    /// courses.
    void prepare() {
        const int W = a_.w, D = a_.d, N = a_.nc;
        near_cave_.assign(a_.kind.size(), 0);
        if (p_.cave_stagger < -1.5) return;
        const int R = p_.cave_reach;
        std::vector<uint8_t> &m = near_cave_;
        for (int lc = 0; lc < N; ++lc)
            for (int lz = 0; lz < D; ++lz)
                for (int lx = 0; lx < W; ++lx) {
                    const size_t i = (size_t)a_.idx(lx, lz, lc);
                    m[i] = a_.kind[i] == K_AIR && a_.c0 + lc < a_.top[(size_t)lx + (size_t)W * lz];
                }
        std::vector<uint8_t> t(m.size(), 0);
        auto grow = [&](int stride, int len, int count_outer, auto index_of) {
            (void)stride;
            for (int o = 0; o < count_outer; ++o) {
                int last = -(1 << 20);
                // forward: distance since the last marked; then backward
                for (int k = 0; k < len; ++k) {
                    const size_t i = index_of(o, k);
                    if (m[i]) last = k;
                    t[i] = k - last <= R;
                }
                last = 1 << 20;
                for (int k = len - 1; k >= 0; --k) {
                    const size_t i = index_of(o, k);
                    if (m[i]) last = k;
                    if (last - k <= R) t[i] = 1;
                }
            }
            m.swap(t);
        };
        grow(1, W, D * N, [&](int o, int k) { return (size_t)a_.idx(k, o % D, o / D); });
        grow(W, D, W * N, [&](int o, int k) { return (size_t)a_.idx(o % W, k, o / W); });
        grow(W * D, N, W * D, [&](int o, int k) { return (size_t)a_.idx(o % W, o / W, k); });
    }

    /// The band of a square's course: its bond cells' mean depth under
    /// their columns' tops.
    void pick_band(int c, int bx, int bz) {
        if (p_.force_band >= 0 && p_.force_band < (int)p_.bands.size()) {
            share_ = p_.bands[(size_t)p_.force_band].share.data();
            heights_ = p_.bands[(size_t)p_.force_band].heights;
            return;
        }
        double depth = 0.0;
        int n = 0;
        const int lc = c - a_.c0;
        for (int dz = 0; dz < SQ; ++dz)
            for (int dx = 0; dx < SQ; ++dx) {
                const int lx = bx + dx - a_.ox, lz = bz + dz - a_.oz;
                if (!a_.in(lx, lz, lc) || a_.kind[(size_t)a_.idx(lx, lz, lc)] < K_MEDIUM) continue;
                depth += (double)(a_.top[(size_t)lx + (size_t)a_.w * lz] - c);
                ++n;
            }
        const double m = n > 0 ? depth / n * (double)BrickTerrain::get_brick_metres() : 0.0;
        size_t b = 0;
        for (size_t k = 0; k < p_.bands.size(); ++k)
            if (p_.bands[k].below_m <= m) b = k;
        share_ = p_.bands[b].share.data();
        heights_ = p_.bands[b].heights;
    }

    int at(int x, int z, int c) const {
        const int lx = x - a_.ox, lz = z - a_.oz, lc = c - a_.c0;
        return a_.in(lx, lz, lc) ? a_.idx(lx, lz, lc) : -1;
    }

    /// The region being fitted's free cells, a 16-bit row a square row a
    /// course (bit u: square cell u of that row is in the area, not taken,
    /// medium or strong): fits() reads a row, not each cell. Mixed fills
    /// only (one material a brick checks materials too).
    uint16_t free_[3][SQ];
    int fr_rx_ = 0, fr_rz_ = 0, fr_L_ = INT_MIN;
    bool fr_on_ = false;

    void build_free(int rx, int rz, int L) {
        fr_rx_ = rx; fr_rz_ = rz; fr_L_ = L;
        fr_on_ = p_.mixed;
        if (!fr_on_) return;
        for (int k = 0; k < 3; ++k) {
            const int c = L * 3 + k, o = course_off(c, p_.offset);
            for (int v = 0; v < SQ; ++v) {
                uint16_t row = 0;
                for (int u = 0; u < SQ; ++u) {
                    const int i = at(rx * SQ + o + u, rz * SQ + o + v, c);
                    if (i >= 0 && f_.id[(size_t)i] < 0 && a_.kind[(size_t)i] >= K_MEDIUM) row |= (uint16_t)(1u << u);
                }
                free_[k][v] = row;
            }
        }
    }

    /// A cell taken: its bit off, if it is in the region's squares.
    void take_free(int x, int z, int c) {
        if (!fr_on_ || fdiv(c, 3) != fr_L_) return;
        const int k = c - fr_L_ * 3, o = course_off(c, p_.offset);
        const int u = x - fr_rx_ * SQ - o, v = z - fr_rz_ * SQ - o;
        if (u < 0 || v < 0 || u >= SQ || v >= SQ) return;
        free_[k][v] = (uint16_t)(free_[k][v] & ~(1u << u));
    }

    int place(int x, int z, int c, int sx, int sz, int h, int mat, int layer, int64_t reg, bool loose) {
        if (!loose && (sx * sz * h) > 1) {
            // The material of most of its cells (its strength, its item).
            int count[64] = { 0 };
            for (int cc = c; cc < c + h; ++cc)
                for (int zz = z; zz < z + sz; ++zz)
                    for (int xx = x; xx < x + sx; ++xx) ++count[a_.mat[(size_t)at(xx, zz, cc)] & 63];
            int best = mat & 63;
            for (int m = 0; m < 64; ++m)
                if (count[m] > count[best]) best = m;
            mat = best;
        }
        const int id = (int)f_.bricks.size();
        f_.bricks.push_back(Brick{ x, z, c, sx, sz, h, mat, layer, reg, loose });
        for (int cc = c; cc < c + h; ++cc) {
            for (int zz = z; zz < z + sz; ++zz) {
                for (int xx = x; xx < x + sx; ++xx) {
                    f_.id[(size_t)at(xx, zz, cc)] = id;
                    take_free(xx, zz, cc);
                }
            }
        }
        return id;
    }

    void bond_all() {
        std::unordered_map<int64_t, int> keyed;
        for (int lc = 0; lc < a_.nc; ++lc) {
            const int c = a_.c0 + lc;
            auto group = [&](int x, int z) -> int {
                const int i = at(x, z, c);
                if (i < 0) return brick::BOND_NONE;
                switch (a_.kind[(size_t)i]) {
                    case K_LOOSE: return brick::BOND_LOOSE;
                    case K_MEDIUM: return brick::BOND_MEDIUM;
                    case K_STRONG: return brick::BOND_STRONG;
                    default: return brick::BOND_NONE;
                }
            };
            for (int lz = 0; lz < a_.w; ++lz) {
                for (int lx = 0; lx < a_.w; ++lx) {
                    const int i = a_.idx(lx, lz, lc);
                    const int k = a_.kind[(size_t)i];
                    if (k < K_LOOSE || f_.id[(size_t)i] >= 0) continue;
                    const int x = a_.ox + lx, z = a_.oz + lz;
                    if (k == K_LOOSE) {
                        place(x, z, c, 1, 1, 1, a_.mat[(size_t)i], fdiv(c, 3), 0, true);
                        continue;
                    }
                    const brick::BondRect r = brick::bond_rect(x, c, z, group);
                    const int64_t key = brick::bond_key(r.x, c, r.z);
                    auto it = keyed.find(key);
                    if (it != keyed.end()) {
                        f_.id[(size_t)i] = it->second;
                        continue;
                    }
                    // Only the cells of the rectangle inside the area are laid.
                    const int id = (int)f_.bricks.size();
                    f_.bricks.push_back(Brick{ r.x, r.z, c, r.sx, r.sz, 1, a_.mat[(size_t)i], fdiv(c, 3), 0, false });
                    keyed[key] = id;
                    f_.id[(size_t)i] = id;
                }
            }
        }
    }

    /// True when brick `id`'s cells may be read by a region of layer L
    /// (the game sees only these): its own region, or for an odd layer the
    /// even layers round it.
    bool known(int id, int L, int64_t reg) const {
        const Brick &b = f_.bricks[(size_t)id];
        if (b.layer == L) return b.region == reg;
        return p_.stagger_layers && (L & 1) == 1;
    }

    /// Seams of course `cb` along the outline of footprint (x0..x1, z0..z1):
    /// unit edges where the two cells either side are different known
    /// bricks. `units` counts the edges it could see.
    int seams_along(int x0, int x1, int z0, int z1, int cb, int L, int64_t reg, int &units) const {
        int n = 0;
        const int lc = cb - a_.c0;
        if (lc < 0 || lc >= a_.nc) return 0;
        const int32_t *ids = f_.id.data() + (size_t)a_.w * a_.d * lc;
        const int W = a_.w, D = a_.d, ox = a_.ox, oz = a_.oz;
        const bool odd = (L & 1) != 0;
        const bool across = odd && p_.stagger_layers;
        auto kn = [&](int id) {
            const Brick &b = f_.bricks[(size_t)id];
            return b.layer == L ? b.region == reg : across;
        };
        auto edge = [&](int ax, int az, int bx, int bz) {
            ax -= ox; bx -= ox; az -= oz; bz -= oz;
            if (ax < 0 || az < 0 || bx < 0 || bz < 0 || ax >= W || bx >= W || az >= D || bz >= D) return;
            const int A = ids[ax + W * az], B = ids[bx + W * bz];
            if (A < 0 || B < 0) return;
            if (!kn(A) || !kn(B)) return;
            ++units;
            if (A != B) ++n;
        };
        for (int x = x0; x <= x1; ++x) {
            edge(x, z0 - 1, x, z0);
            edge(x, z1, x, z1 + 1);
        }
        for (int z = z0; z <= z1; ++z) {
            edge(x0 - 1, z, x0, z);
            edge(x1, z, x1 + 1, z);
        }
        return n;
    }

    bool square_has(int c, int rx, int rz, int x0, int x1, int z0, int z1) const {
        const int o = course_off(c, p_.offset);
        const int sx0 = rx * SQ + o, sz0 = rz * SQ + o;
        return x0 >= sx0 && x1 < sx0 + SQ && z0 >= sz0 && z1 < sz0 + SQ;
    }

    bool gate(int line, int axis, int c, int64_t reg) const {
        if (p_.cross >= 1.0) return true;
        if (p_.cross <= 0.0) return false;
        return hash01(line, axis, (int)(reg & 0x7FFFFFFF), c ^ p_.seed) < p_.cross;
    }

    /// A region tried `tries` times (seeds from the region's coordinates, so
    /// still a pure function), the try closest to the shares with the fewest
    /// seams over seams kept: one greedy pass is either short of the big
    /// shares or stacks seams; picking among a few is cheap (us a region).
    void region(int rx, int rz, int L) {
        const size_t first = f_.bricks.size();
        int best_t = 0;
        double best = 1e18;
        const int tries = std::max(1, p_.tries);
        if (tries > 1) {
            for (int t = 0; t < tries; ++t) {
                seed_ = p_.seed + t * 7919;
                st_seams_ = 0; st_units_ = 0;
                region_once(rx, rz, L);
                double dev = 0.0;
                const Band &bd = p_.bands[(size_t)(p_.force_band >= 0 ? p_.force_band : 0)];
                for (size_t si = 0; si < p_.shapes.size(); ++si) {
                    const double t = bd.target.empty() ? bd.share[si] : bd.target[si];
                    dev += std::fabs((n_ > 0 ? (double)cnt_[si] / n_ : 0.0) - t);
                }
                const double sc = dev + p_.try_seams * (st_units_ > 0 ? (double)st_seams_ / st_units_ : 0.0);
                if (sc < best) { best = sc; best_t = t; }
                undo(first);
            }
        }
        seed_ = p_.seed + best_t * 7919;
        region_once(rx, rz, L);
    }

    void undo(size_t first) {
        for (size_t bi = first; bi < f_.bricks.size(); ++bi) {
            const Brick &b = f_.bricks[bi];
            if (b.dead) continue;
            for (int cc = b.c; cc < b.c + b.h; ++cc)
                for (int zz = b.z; zz < b.z + b.sz; ++zz)
                    for (int xx = b.x; xx < b.x + b.sx; ++xx) f_.id[(size_t)at(xx, zz, cc)] = -1;
        }
        f_.bricks.resize(first);
    }

    void region_once(int rx, int rz, int L) {
        const int64_t reg = region_key(rx, rz, L);
        const size_t first = f_.bricks.size();
        build_free(rx, rz, L);
        cnt_.assign(p_.shapes.size(), 0);
        hcnt_[0] = hcnt_[1] = hcnt_[2] = 0;
        n_ = 0;
        const uint32_t hr = brick::bond_hash(rx, rz, L * 7 + seed_);
        const bool flip_x = (hr & 1U) != 0, flip_z = (hr & 2U) != 0, z_major = (hr & 4U) != 0;
        struct Cand { int x, z, sx, sz, h, shape; double w, frac; };
        std::vector<Cand> cand;
        for (int k = 0; k < 3; ++k) {
            const int c = L * 3 + k;
            if (c < a_.c0 || c >= a_.c0 + a_.nc) continue;
            const int o = course_off(c, p_.offset);
            const int bx = rx * SQ + o, bz = rz * SQ + o;
            pick_band(c, bx, bz);
            if (p_.wide_first) wide_pass(c, k, rx, rz, L, reg, bx, bz);
            // The course under does not change while this course fills.
            SeamMap below_map;
            bool below_made = false;
            for (int u = 0; u < SQ; ++u) {
                for (int v = 0; v < SQ; ++v) {
                    int dx = z_major ? v : u, dz = z_major ? u : v;
                    const int x = bx + (flip_x ? SQ - 1 - dx : dx);
                    const int z = bz + (flip_z ? SQ - 1 - dz : dz);
                    const int i = at(x, z, c);
                    if (i < 0 || f_.id[(size_t)i] >= 0) continue;
                    const int kind = a_.kind[(size_t)i];
                    if (kind < K_LOOSE) continue;
                    const int mat = a_.mat[(size_t)i];
                    if (kind == K_LOOSE) {
                        place(x, z, c, 1, 1, 1, mat, L, reg, true);
                        continue;
                    }
                    cand.clear();
                    double total = 0.0;
                    for (size_t si = 0; si < p_.shapes.size(); ++si) {
                        const Shape &sh = p_.shapes[si];
                        if (kind == K_MEDIUM && sh.a * sh.b > p_.medium_max) continue;
                        const double qw = std::max(0.02, share_[si] * (n_ + 1) - cnt_[si]);
                        for (int orient = 0; orient < (sh.a == sh.b ? 1 : 2); ++orient) {
                            const int sx = orient ? sh.b : sh.a, sz = orient ? sh.a : sh.b;
                            const int x0 = flip_x ? x - sx + 1 : x, z0 = flip_z ? z - sz + 1 : z;
                            const int x1 = x0 + sx - 1, z1 = z0 + sz - 1;
                            // The course under is the same for every height: counted once.
                            int below_sm = -1, below_units = 0;
                            for (int h = 1; h <= 3 - k; ++h) {
                                // fits() checks only the new course: a height left out ends the taller ones.
                                if (h > 1 && heights_[h - 1] <= 0.0) break;
                                if (!fits(x0, x1, z0, z1, c, h, rx, rz, kind, mat, reg)) break;
                                const double hw = std::max(0.02, heights_[h - 1] * (n_ + 1) - hcnt_[h - 1]);
                                const double w = qw * hw;
                                double frac = 0.0;
                                if (p_.stagger >= 0.0) {
                                    if (below_sm < 0) {
                                        if (!below_made) {
                                            seam_map(below_map, bx, bz, c - 1, L, reg);
                                            below_made = true;
                                        }
                                        below_sm = seams_from(below_map, x0, x1, z0, z1, below_units);
                                    }
                                    int units = below_units;
                                    const int sm = below_sm + seams_along(x0, x1, z0, z1, c + h, L, reg, units);
                                    if (units > 0) frac = (double)sm / (double)units;
                                }
                                cand.push_back(Cand{ x0, z0, sx, sz, h, (int)si, w, frac });
                            }
                        }
                    }
                    if (cand.empty()) {
                        // A 1x1 always fits; reached only if the shapes have none.
                        place(x, z, c, 1, 1, 1, mat, L, reg, false);
                        ++n_;
                        ++hcnt_[0];
                        continue;
                    }
                    if (p_.stagger >= 0.0) {
                        double best = 1e9;
                        for (const Cand &cd : cand) best = std::min(best, cd.frac);
                        const double tol = (near_cave_[(size_t)i] && p_.cave_stagger > -1.5) ? p_.cave_stagger : p_.stagger;
                        for (Cand &cd : cand) {
                            if (tol >= 0.0 && cd.frac > best + tol + 1e-9) cd.w = 0.0;
                        }
                    }
                    for (const Cand &cd : cand) total += cd.w;
                    double r = hash01(x, z, c, seed_) * total;
                    size_t pick = 0;
                    for (size_t q = 0; q < cand.size(); ++q) {
                        if (cand[q].w > 0.0) pick = q;   // the last drawable, if rounding runs past
                    }
                    for (size_t q = 0; q < cand.size(); ++q) {
                        r -= cand[q].w;
                        if (cand[q].w > 0.0 && r <= 0.0) { pick = q; break; }
                    }
                    const Cand &cd = cand[pick];
                    {
                        int units = 0;
                        st_seams_ += seams_along(cd.x, cd.x + cd.sx - 1, cd.z, cd.z + cd.sz - 1, c - 1, L, reg, units);
                        st_seams_ += seams_along(cd.x, cd.x + cd.sx - 1, cd.z, cd.z + cd.sz - 1, c + cd.h, L, reg, units);
                        st_units_ += units;
                    }
                    place(cd.x, cd.z, c, cd.sx, cd.sz, cd.h, mat, L, reg, false);
                    ++cnt_[(size_t)cd.shape];
                    ++hcnt_[cd.h - 1];
                    ++n_;
                }
            }
        }
        if (p_.merge) merge_ones(first, reg);
    }

    /// The wide bricks (2 and 3 wide) first, up to their share of what the
    /// square's course will hold, at hashed spots: a raster fill alone
    /// fragments the course and leaves them short of their share.
    /// Seam codes along a course's unit edges round a square (one cell out):
    /// 0 not seen, 1 seen, 2 a seam (seams_along's edge, kept). The courses
    /// under and over a course do not change while its wide pass runs, and
    /// it asked seams_along the same edges for every spot it tried.
    struct SeamMap {
        static constexpr int N = SQ + 2;
        int x0 = 0, z0 = 0;
        uint8_t ex[N * N], ez[N * N];   ///< edge (x,z)-(x+1,z), (x,z)-(x,z+1)
    };

    void seam_map(SeamMap &m, int bx, int bz, int cb, int L, int64_t reg) const {
        m.x0 = bx - 1;
        m.z0 = bz - 1;
        for (int j = 0; j < SeamMap::N; ++j) {
            for (int i = 0; i < SeamMap::N; ++i) {
                const int x = m.x0 + i, z = m.z0 + j;
                int u = 0;
                const int sx = seams_along_edge(x, z, x + 1, z, cb, L, reg, u);
                m.ex[i + SeamMap::N * j] = (uint8_t)(u ? 1 + sx : 0);
                u = 0;
                const int sz = seams_along_edge(x, z, x, z + 1, cb, L, reg, u);
                m.ez[i + SeamMap::N * j] = (uint8_t)(u ? 1 + sz : 0);
            }
        }
    }

    /// seams_along's one edge.
    int seams_along_edge(int ax, int az, int bx, int bz, int cb, int L, int64_t reg, int &units) const {
        const int i = at(ax, az, cb), j = at(bx, bz, cb);
        if (i < 0 || j < 0) return 0;
        const int A = f_.id[(size_t)i], B = f_.id[(size_t)j];
        if (A < 0 || B < 0) return 0;
        if (!known(A, L, reg) || !known(B, L, reg)) return 0;
        ++units;
        return A != B ? 1 : 0;
    }

    /// seams_along from a map: the same edges, the same counts.
    static int seams_from(const SeamMap &m, int x0, int x1, int z0, int z1, int &units) {
        int n = 0;
        auto add = [&](uint8_t v) { if (v) { ++units; n += v - 1; } };
        const int N = SeamMap::N;
        for (int x = x0; x <= x1; ++x) {
            add(m.ez[(x - m.x0) + N * (z0 - 1 - m.z0)]);
            add(m.ez[(x - m.x0) + N * (z1 - m.z0)]);
        }
        for (int z = z0; z <= z1; ++z) {
            add(m.ex[(x0 - 1 - m.x0) + N * (z - m.z0)]);
            add(m.ex[(x1 - m.x0) + N * (z - m.z0)]);
        }
        return n;
    }

    void wide_pass(int c, int k, int rx, int rz, int L, int64_t reg, int bx, int bz) {
        SeamMap below, above;
        bool maps = false;
        int cells = 0;
        for (int dz = 0; dz < SQ; ++dz) {
            for (int dx = 0; dx < SQ; ++dx) {
                const int i = at(bx + dx, bz + dz, c);
                if (i >= 0 && f_.id[(size_t)i] < 0 && a_.kind[(size_t)i] >= K_MEDIUM) ++cells;
            }
        }
        if (cells == 0) return;
        double mean = 0.0, tot = 0.0;
        for (size_t si = 0; si < p_.shapes.size(); ++si) {
            mean += share_[si] * p_.shapes[si].a * p_.shapes[si].b;
            tot += share_[si];
        }
        if (tot <= 0.0) return;
        const double n_est = (double)cells / (mean / tot);
        std::vector<int> want(p_.shapes.size(), 0);
        for (size_t si = 0; si < p_.shapes.size(); ++si) {
            if (p_.shapes[si].a >= 2) want[si] = (int)std::lround(share_[si] / tot * n_est);
        }
        std::vector<int> order(SQ * SQ);
        for (int q = 0; q < SQ * SQ; ++q) order[(size_t)q] = q;
        // Keys once (the comparator hashed both sides on every compare):
        // the same comparisons, the same order.
        uint32_t okey[SQ * SQ];
        for (int q = 0; q < SQ * SQ; ++q) okey[q] = brick::bond_hash(q, rx * 31 + rz, c ^ seed_);
        std::sort(order.begin(), order.end(), [&](int x, int y) { return okey[x] < okey[y]; });
        // The most wanted wide shape first (a rare big one placed first took
        // the common ones' room), each to its share.
        std::vector<size_t> by_share;
        for (size_t si = 0; si < p_.shapes.size(); ++si) by_share.push_back(si);
        // Shapes of 8 cells and more first, biggest first (each only to its
        // own small share), then the rest by share.
        std::stable_sort(by_share.begin(), by_share.end(), [&](size_t x, size_t y) {
            const int ax = p_.shapes[x].a * p_.shapes[x].b, ay = p_.shapes[y].a * p_.shapes[y].b;
            const bool bx = ax >= 8, byy = ay >= 8;
            if (bx != byy) return bx;
            if (bx) return ax > ay;
            return share_[x] > share_[y];
        });
        for (size_t si : by_share) {
          for (int q : order) {
            if (want[si] <= 0) break;
            const int x = bx + q % SQ, z = bz + q / SQ;
            const int i = at(x, z, c);
            if (i < 0 || f_.id[(size_t)i] >= 0 || a_.kind[(size_t)i] < K_MEDIUM) continue;
            const int kind = a_.kind[(size_t)i], mat = a_.mat[(size_t)i];
            const uint32_t hq = brick::bond_hash(x, z, c + 977);
            {
                const Shape &sh = p_.shapes[si];
                if (kind == K_MEDIUM && sh.a * sh.b > p_.medium_max) continue;
                bool placed = false;
                for (int t = 0; t < 2 && !placed; ++t) {
                    const int orient = ((hq >> 8) + t) & 1;
                    const int sx = orient ? sh.b : sh.a, sz = orient ? sh.a : sh.b;
                    if (!fits(x, x + sx - 1, z, z + sz - 1, c, 1, rx, rz, kind, mat, reg)) continue;
                    if (!maps) {
                        seam_map(below, bx, bz, c - 1, L, reg);
                        seam_map(above, bx, bz, c + 1, L, reg);
                        maps = true;
                    }
                    int units = 0;
                    const int sm = seams_from(below, x, x + sx - 1, z, z + sz - 1, units)
                            + seams_from(above, x, x + sx - 1, z, z + sz - 1, units);
                    if (p_.stagger >= 0.0 && units > 0 && (double)sm / (double)units > p_.wide_seams + p_.stagger) continue;
                    st_seams_ += sm;
                    st_units_ += units;
                    place(x, z, c, sx, sz, 1, mat, L, reg, false);
                    --want[si];
                    ++cnt_[si];
                    ++hcnt_[0];
                    ++n_;
                    placed = true;
                }
            }
          }
        }
        (void)k;
    }

    bool has_shape(int a, int b) const {
        const int lo = std::min(a, b), hi = std::max(a, b);
        for (const Shape &sh : p_.shapes) {
            if (sh.a == lo && sh.b == hi) return true;
        }
        return false;
    }

    /// Each 1x1 the fit had to leave (a gap no bigger shape fitted) joins a
    /// 1-wide, one-course neighbour of the same material in the same region
    /// in line with it, when the result is a listed shape.
    int shape_index(int a, int b) const {
        const int lo = std::min(a, b), hi = std::max(a, b);
        for (size_t si = 0; si < p_.shapes.size(); ++si) {
            if (p_.shapes[si].a == lo && p_.shapes[si].b == hi) return (int)si;
        }
        return -1;
    }

    void merge_ones(size_t first, int64_t reg) {
        for (int round = 0; round < 2; ++round)
        for (size_t bi = first; bi < f_.bricks.size(); ++bi) {
            Brick &b = f_.bricks[bi];
            if (b.dead || b.loose || b.sx != 1 || b.sz != 1 || b.h != 1) continue;
            static const int D[4][2] = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } };
            const int start = (int)(brick::bond_hash(b.x, b.z, b.c) & 3U);
            for (int t = 0; t < 4; ++t) {
                const int dx = D[(start + t) & 3][0], dz = D[(start + t) & 3][1];
                const int i = at(b.x + dx, b.z + dz, b.c);
                if (i < 0) continue;
                const int nid = f_.id[(size_t)i];
                if (nid < 0 || nid == (int)bi) continue;
                Brick &n = f_.bricks[(size_t)nid];
                if (n.dead || n.loose || n.h != 1 || n.c != b.c || (!p_.mixed && n.mat != b.mat) || n.region != reg) continue;
                // Round 0 pairs 1x1s; round 1 grows longer bricks, but only a shape under its share.
                if (round == 0 && (n.sx != 1 || n.sz != 1)) continue;
                int nx = n.x, nz = n.z, nsx = n.sx, nsz = n.sz;
                if (dx != 0 && n.sz == 1 && n.z == b.z) {
                    nx = std::min(n.x, b.x);
                    nsx = n.sx + 1;
                } else if (dz != 0 && n.sx == 1 && n.x == b.x) {
                    nz = std::min(n.z, b.z);
                    nsz = n.sz + 1;
                } else {
                    continue;
                }
                const int to = shape_index(nsx, nsz);
                if (to < 0) continue;
                if (round == 1 && cnt_[(size_t)to] + 1 > share_[(size_t)to] * (n_ + 1) + 1) continue;
                const int from = shape_index(n.sx, n.sz);
                if (from >= 0) --cnt_[(size_t)from];
                ++cnt_[(size_t)to];
                n.x = nx; n.z = nz; n.sx = nsx; n.sz = nsz;
                f_.id[(size_t)at(b.x, b.z, b.c)] = nid;
                b.dead = true;
                break;
            }
        }
        if (p_.pair_merge) merge_pairs(first, reg);
    }

    /// Two like bricks side by side (same size, lined up, one course, same
    /// region) joined into the listed shape they make -- 1x2 + 1x2 a 2x2,
    /// 2x2 + 2x2 a 2x4, 1x3 + 1x3 a 2x3 -- where that shape is further under
    /// its share than the pair's is: the fill leaves the narrow shapes over
    /// their share and the square ones under (rough ground has room for a 1x2
    /// where a 2x2 does not fit), and this moves the count back.
    void merge_pairs(size_t first, int64_t reg) {
        auto deficit = [&](int s) { return share_[(size_t)s] * (double)n_ - (double)cnt_[(size_t)s]; };
        for (size_t bi = first; bi < f_.bricks.size(); ++bi) {
            Brick &b = f_.bricks[bi];
            if (b.dead || b.loose || b.h != 1 || b.region != reg) continue;
            const int from = shape_index(b.sx, b.sz);
            if (from < 0) continue;
            static const int D[4][2] = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } };
            const int start = (int)(brick::bond_hash(b.x, b.z, b.c + 31) & 3U);
            for (int t = 0; t < 4; ++t) {
                const int dx = D[(start + t) & 3][0], dz = D[(start + t) & 3][1];
                // The neighbour's corner, if it is a like brick lined up with b.
                const int qx = dx > 0 ? b.x + b.sx : (dx < 0 ? b.x - 1 : b.x);
                const int qz = dz > 0 ? b.z + b.sz : (dz < 0 ? b.z - 1 : b.z);
                const int i = at(qx, qz, b.c);
                if (i < 0) continue;
                const int nid = f_.id[(size_t)i];
                if (nid < 0 || nid == (int)bi) continue;
                Brick &n = f_.bricks[(size_t)nid];
                if (n.dead || n.loose || n.h != 1 || n.c != b.c || n.region != reg || n.sx != b.sx || n.sz != b.sz
                        || (!p_.mixed && n.mat != b.mat)) continue;
                if (dx != 0 && n.z != b.z) continue;
                if (dz != 0 && n.x != b.x) continue;
                const int nsx = dx != 0 ? b.sx * 2 : b.sx, nsz = dz != 0 ? b.sz * 2 : b.sz;
                const int to = shape_index(nsx, nsz);
                if (to < 0) continue;
                if (deficit(to) <= 0.0 || deficit(to) <= deficit(from)) continue;
                cnt_[(size_t)from] -= 2;
                ++cnt_[(size_t)to];
                const int mx = std::min(b.x, n.x), mz = std::min(b.z, n.z);
                b.x = mx; b.z = mz; b.sx = nsx; b.sz = nsz;
                for (int zz = n.z; zz < n.z + n.sz; ++zz)
                    for (int xx = n.x; xx < n.x + n.sx; ++xx) f_.id[(size_t)at(xx, zz, n.c)] = (int)bi;
                n.dead = true;
                break;
            }
        }
    }

    bool fits(int x0, int x1, int z0, int z1, int c, int h, int rx, int rz, int kind, int mat, int64_t reg) const {
        const int cc = c + h - 1;
        if (!square_has(cc, rx, rz, x0, x1, z0, z1)) return false;
        if (fdiv(x0, TILE) != fdiv(x1, TILE) && !gate(fdiv(x1, TILE), 0, cc, reg)) return false;
        if (fdiv(z0, TILE) != fdiv(z1, TILE) && !gate(fdiv(z1, TILE), 1, cc, reg)) return false;
        if (h > 1 && fdiv(c, SECTION_COURSES) != fdiv(cc, SECTION_COURSES) && !gate(fdiv(cc, SECTION_COURSES), 2, 0, reg)) return false;
        if (fr_on_ && rx == fr_rx_ && rz == fr_rz_ && fdiv(cc, 3) == fr_L_) {
            // Inside the square (checked above): a row's bits.
            const int o = course_off(cc, p_.offset);
            const int u0 = x0 - rx * SQ - o, v0 = z0 - rz * SQ - o;
            const uint16_t want = (uint16_t)(((1u << (x1 - x0 + 1)) - 1u) << u0);
            const uint16_t *rows = free_[cc - fr_L_ * 3];
            for (int v = v0; v <= v0 + (z1 - z0); ++v) {
                if ((rows[v] & want) != want) return false;
            }
            return true;
        }
        for (int zz = z0; zz <= z1; ++zz) {
            for (int xx = x0; xx <= x1; ++xx) {
                const int i = at(xx, zz, cc);
                if (i < 0 || f_.id[(size_t)i] >= 0) return false;
                if (p_.mixed ? a_.kind[(size_t)i] < K_MEDIUM : (a_.kind[(size_t)i] != kind || a_.mat[(size_t)i] != mat)) return false;
            }
        }
        return true;
    }
};

// --- metrics ----------------------------------------------------------------

std::string fkey(int a, int b) { return std::to_string(std::min(a, b)) + "x" + std::to_string(std::max(a, b)); }

struct Sums {
    std::unordered_map<std::string, int64_t> share, share_vis;
    int64_t bricks = 0, cells = 0, vis = 0, loose = 0, ones = 0, ore_ones = 0, seams = 0;
    int64_t heights[3] = { 0, 0, 0 };
    int64_t oriented = 0, along_x = 0;
    int64_t joints = 0, stacked = 0, long_stacked = 0;
    int64_t cross_tile = 0, in4 = 0, cross_sec = 0, chunks = 0;
    double ms = 0.0;
    int64_t regions = 0, tiles = 0;
};

void measure(const Area &a, const Fit &f, Sums &s) {
    auto id_at = [&](int lx, int lz, int lc) -> int {
        if (!a.in(lx, lz, lc)) return -1;
        const int i = f.id[(size_t)a.idx(lx, lz, lc)];
        return (i >= 0 && !f.bricks[(size_t)i].loose) ? i : -1;
    };
    for (size_t bi = 0; bi < f.bricks.size(); ++bi) {
        const Brick &b = f.bricks[bi];
        const int lx = b.x - a.ox, lz = b.z - a.oz;
        if (lx < MID_LO || lx >= MID_HI || lz < MID_LO || lz >= MID_HI) continue;
        if (b.dead) continue;
        if (b.loose) { ++s.loose; continue; }
        ++s.bricks;
        const int cells = b.sx * b.sz * b.h;
        s.cells += cells;
        if (b.sx == 1 && b.sz == 1 && b.h == 1) {
            ++s.ones;
            if (b.mat >= brick::MAT_COAL && b.mat <= brick::MAT_DIAMOND) ++s.ore_ones;
        }
        ++s.heights[b.h - 1];
        if (b.sx != b.sz) { ++s.oriented; if (b.sx > b.sz) ++s.along_x; }
        const std::string k = fkey(b.sx, b.sz);
        ++s.share[k];
        bool vis = false;
        for (int c = b.c; c < b.c + b.h && !vis; ++c) {
            for (int z = b.z - 1; z <= b.z + b.sz && !vis; ++z) {
                for (int x = b.x - 1; x <= b.x + b.sx && !vis; ++x) {
                    for (int dc = -1; dc <= 1 && !vis; ++dc) {
                        const int qx = x - a.ox, qz = z - a.oz, qc = c + dc - a.c0;
                        if (a.in(qx, qz, qc) && a.kind[(size_t)a.idx(qx, qz, qc)] == K_AIR) vis = true;
                    }
                }
            }
        }
        if (vis) { ++s.vis; ++s.share_vis[k]; }
        const int tx = fdiv(b.x + b.sx - 1, TILE) - fdiv(b.x, TILE) + 1;
        const int tz = fdiv(b.z + b.sz - 1, TILE) - fdiv(b.z, TILE) + 1;
        const int sc = fdiv(b.c + b.h - 1, SECTION_COURSES) - fdiv(b.c, SECTION_COURSES) + 1;
        if (tx * tz > 1) ++s.cross_tile;
        if (tx * tz >= 4) ++s.in4;
        if (sc > 1) ++s.cross_sec;
        s.chunks += tx * tz * sc;
    }
    for (int lc = 0; lc < a.nc; ++lc) {
        for (int lz = MID_LO; lz < MID_HI; ++lz) {
            for (int lx = MID_LO; lx < MID_HI; ++lx) {
                const int A = id_at(lx, lz, lc);
                if (A < 0) continue;
                const int U = id_at(lx, lz, lc + 1);
                if (U >= 0 && U != A) ++s.joints;
                for (int axis = 0; axis < 2; ++axis) {
                    const int nx = lx + (axis == 0), nz = lz + (axis == 1);
                    auto seam = [&](int c) {
                        const int p = id_at(lx, lz, c), q = id_at(nx, nz, c);
                        return p >= 0 && q >= 0 && p != q;
                    };
                    if (seam(lc) && id_at(lx, lz, lc + 1) >= 0 && id_at(nx, nz, lc + 1) >= 0) ++s.seams;
                    if (!seam(lc) || !seam(lc + 1)) continue;
                    ++s.stacked;
                    if (seam(lc + 2)) ++s.long_stacked;
                }
            }
        }
    }
    s.ms += f.ms;
    s.regions += f.regions;
    s.tiles += a.tiles * a.tiles;
}

// --- pictures -----------------------------------------------------------------

void mat_rgb(int m, int &r, int &g, int &b) {
    static const int T[][3] = {
        { 0, 0, 0 }, { 80, 150, 60 }, { 125, 88, 58 }, { 220, 200, 140 }, { 135, 135, 140 }, { 82, 82, 92 },
        { 60, 60, 60 }, { 238, 240, 245 }, { 150, 142, 136 }, { 212, 190, 130 }, { 200, 112, 62 },
        { 205, 120, 60 }, { 220, 200, 170 }, { 170, 70, 50 }, { 160, 160, 175 }, { 40, 40, 40 },
        { 55, 55, 58 }, { 190, 160, 140 }, { 200, 120, 80 }, { 232, 200, 64 }, { 180, 40, 40 },
        { 40, 70, 170 }, { 90, 210, 210 }, { 100, 70, 40 }, { 150, 150, 70 }, { 60, 170, 60 },
        { 90, 140, 110 }, { 50, 110, 50 }, { 160, 112, 96 }, { 205, 205, 205 }, { 170, 210, 240 },
        { 30, 20, 40 }, { 150, 100, 60 }, { 60, 130, 50 },
    };
    const int n = (int)(sizeof(T) / sizeof(T[0]));
    const int k = (m >= 0 && m < n) ? m : 4;
    r = T[k][0]; g = T[k][1]; b = T[k][2];
}

/// A face-on view of a wall: the vertical slice at local z, x across the
/// middle tiles, courses up. 8 x 10 px a cell (a brick is 9.6 mm tall to an
/// 8 mm stud). Air black, surface pieces grey; each brick its material
/// shaded by a hash, outlined where the next cell is another brick.
PackedByteArray slice_picture(const Area &a, const Fit &f, int lz, int &w, int &h) {
    const int CW = 8, CH = 10;
    const int nx = MID_HI - MID_LO;
    w = nx * CW;
    h = a.nc * CH;
    PackedByteArray px;
    px.resize((int64_t)w * h * 3);
    uint8_t *d = px.ptrw();
    auto cell_id = [&](int lx, int lc) -> int {
        if (lx < 0 || lx >= a.w || lc < 0 || lc >= a.nc) return -2;
        return f.id[(size_t)a.idx(lx, lz, lc)];
    };
    for (int lc = 0; lc < a.nc; ++lc) {
        for (int i = 0; i < nx; ++i) {
            const int lx = MID_LO + i;
            const int idx = a.idx(lx, lz, lc);
            const int k = a.kind[(size_t)idx];
            const int id = f.id[(size_t)idx];
            int r = 14, g = 14, b = 20;
            if (k == K_PARTIAL) { r = g = b = 95; }
            if (id >= 0) {
                mat_rgb(a.mat[(size_t)idx], r, g, b);
                const double t = 0.82 + 0.3 * hash01(id, 7, 11, 3);
                r = std::min(255, (int)(r * t)); g = std::min(255, (int)(g * t)); b = std::min(255, (int)(b * t));
            }
            const bool left = id >= 0 && cell_id(lx - 1, lc) != id;
            const bool right = id >= 0 && cell_id(lx + 1, lc) != id;
            const bool below = id >= 0 && cell_id(lx, lc - 1) != id;
            const bool above = id >= 0 && cell_id(lx, lc + 1) != id;
            for (int py = 0; py < CH; ++py) {
                for (int pxx = 0; pxx < CW; ++pxx) {
                    const bool edge = (left && pxx == 0) || (right && pxx == CW - 1) || (above && py == 0)
                            || (below && py == CH - 1);
                    const int X = i * CW + pxx, Y = (a.nc - 1 - lc) * CH + py;
                    uint8_t *o = d + ((size_t)Y * w + X) * 3;
                    o[0] = (uint8_t)(edge ? r / 4 : r);
                    o[1] = (uint8_t)(edge ? g / 4 : g);
                    o[2] = (uint8_t)(edge ? b / 4 : b);
                }
            }
        }
    }
    return px;
}

/// The local z (in the middle tiles) whose slice shows the most wall: bond
/// cells next to air.
int best_slice(const Area &a) {
    int best = (MID_LO + MID_HI) / 2, most = -1;
    for (int lz = MID_LO; lz < MID_HI; ++lz) {
        int n = 0;
        for (int lc = 1; lc + 1 < a.nc; ++lc) {
            for (int lx = MID_LO; lx < MID_HI; ++lx) {
                if (a.kind[(size_t)a.idx(lx, lz, lc)] < K_MEDIUM) continue;
                if (a.kind[(size_t)a.idx(lx, lz + 1, lc)] == K_AIR || a.kind[(size_t)a.idx(lx, lz - 1, lc)] == K_AIR) ++n;
            }
        }
        if (n > most) { most = n; best = lz; }
    }
    return best;
}

void parse_mix(const Dictionary &shapes, std::vector<std::pair<std::pair<int, int>, double>> &out) {
    const Array keys = shapes.keys();
    for (int i = 0; i < keys.size(); ++i) {
        const String k = keys[i];
        const PackedStringArray ab = k.split("x");
        if (ab.size() != 2) continue;
        const int a = std::min(ab[0].to_int(), ab[1].to_int()), b = std::max(ab[0].to_int(), ab[1].to_int());
        out.push_back({ { a, b }, (double)shapes[k] });
    }
}

FitParams parse(const Dictionary &d) {
    FitParams p;
    p.name = String(d.get("name", "")).utf8().get_data();
    p.bond = String(d.get("mode", "quota")) == "bond";
    p.stagger = (double)d.get("stagger", -1.0);
    p.cave_stagger = (double)d.get("cave_stagger", -2.0);
    p.cave_reach = (int)d.get("cave_reach", 2);
    p.mixed = (bool)d.get("mixed", true);
    p.cross = (double)d.get("cross", 1.0);
    p.float_cells = (int)d.get("float_cells", 500);
    p.fit_top = (bool)d.get("fit_top", false);
    p.jagged = (bool)d.get("jagged_caves", false);
    p.jagged_surface = (bool)d.get("jagged_surface", false);
    p.medium_max = (int)d.get("medium_max", 8);
    p.seed = (int)d.get("seed", 1);
    p.offset = (int)d.get("offset", 7);
    p.merge = (bool)d.get("merge", true);
    p.pair_merge = (bool)d.get("pair_merge", true);
    p.stagger_layers = (bool)d.get("stagger_layers", true);
    p.wide_first = (bool)d.get("wide_first", true);
    p.tries = (int)d.get("tries", 1);
    p.try_seams = (double)d.get("try_seams", 1.0);
    p.patterns = String(d.get("mode", "quota")) == "patterns";
    p.pattern_count = std::max(1, (int)d.get("pattern_count", 64));
    p.library_tries = std::max(1, (int)d.get("library_tries", 4));
    p.running = String(d.get("bond", "quota")) == "running";
    if (d.has("bond_shapes")) {
        const Dictionary bs = d["bond_shapes"];
        p.run_share[0] = (double)bs.get("2x2", 0.0);
        p.run_share[1] = (double)bs.get("2x4", 0.0);
        p.run_share[2] = (double)bs.get("2x6", 0.0);
        if (p.run_share[0] + p.run_share[1] + p.run_share[2] <= 0.0) p.run_share[1] = 1.0;
    }
    p.run_turn = std::clamp((double)d.get("bond_turn", 0.0), 0.0, 1.0);
    const double aim = (double)d.get("aim", 0.0);
    // Every band's mix; the shapes are the union, 1x1 always among them.
    struct Raw {
        double below;
        std::vector<std::pair<std::pair<int, int>, double>> mix;
        double h[3];
    };
    std::vector<Raw> raw;
    // "heights": [one, two, three courses], or the settings' "tall2"/"tall3".
    auto read_heights = [](const Dictionary &dd, double *h) {
        const Array hs = dd.get("heights", Array());
        if (!hs.is_empty()) {
            for (int i = 0; i < 3; ++i) h[i] = i < hs.size() ? (double)hs[i] : 0.0;
            return;
        }
        if (dd.has("tall2") || dd.has("tall3")) {
            h[1] = (double)dd.get("tall2", 0.0);
            h[2] = (double)dd.get("tall3", 0.0);
            h[0] = std::max(0.0, 1.0 - h[1] - h[2]);
        }
    };
    Raw top{ 0.0, {}, { 1.0, 0.0, 0.0 } };
    parse_mix(d.get("shapes", Dictionary()), top.mix);
    read_heights(d, top.h);
    raw.push_back(top);
    const Array bands = d.get("bands", Array());
    for (int i = 0; i < bands.size(); ++i) {
        const Dictionary bd = bands[i];
        Raw r{ (double)bd.get("below_m", 0.0), {}, { top.h[0], top.h[1], top.h[2] } };
        parse_mix(bd.get("shapes", Dictionary()), r.mix);
        if (r.mix.empty()) r.mix = top.mix;
        read_heights(bd, r.h);
        raw.push_back(r);
    }
    std::sort(raw.begin() + 1, raw.end(), [](const Raw &x, const Raw &y) { return x.below < y.below; });
    for (const Raw &r : raw)
        for (const auto &e : r.mix) {
            bool have = false;
            for (const Shape &sh : p.shapes) have = have || (sh.a == e.first.first && sh.b == e.first.second);
            if (!have) p.shapes.push_back(Shape{ e.first.first, e.first.second, 0.0 });
        }
    bool one = false;
    for (const Shape &sh : p.shapes) one = one || (sh.a == 1 && sh.b == 1);
    if (!one) p.shapes.push_back(Shape{ 1, 1, 0.0 });
    // Biggest first: the wide pass goes in this order, ties to the earlier.
    std::sort(p.shapes.begin(), p.shapes.end(), [](const Shape &x, const Shape &y) { return x.a * x.b > y.a * y.b; });
    for (const Raw &r : raw) {
        Band b;
        b.below_m = r.below;
        for (int i = 0; i < 3; ++i) b.heights[i] = r.h[i];
        b.share.assign(p.shapes.size(), 0.0);
        b.target.assign(p.shapes.size(), 0.0);
        double tot = 0.0;
        for (const auto &e : r.mix) tot += e.second;
        for (const auto &e : r.mix)
            for (size_t si = 0; si < p.shapes.size(); ++si)
                if (p.shapes[si].a == e.first.first && p.shapes[si].b == e.first.second && tot > 0.0)
                    b.target[si] = e.second / tot;
        for (const auto &e : r.mix)
            for (size_t si = 0; si < p.shapes.size(); ++si)
                if (p.shapes[si].a == e.first.first && p.shapes[si].b == e.first.second)
                    // Aim high on the wide shapes, in proportion: the
                    // ground's gaps leave them short of what is asked.
                    b.share[si] = e.second * (p.shapes[si].a >= 2 ? 1.0 + aim : 1.0);
        p.bands.push_back(b);
    }
    for (size_t si = 0; si < p.shapes.size(); ++si) p.shapes[si].share = p.bands[0].share[si];
    return p;
}

} // namespace

// --- the pattern library (Docs/HandoffBrickPatterns.md) -----------------------
//
// The region fit fitted the real ground region by region (and its neighbours'
// noise a second time): ~57 ms a new tile against the old pattern's 26. The
// library keeps what it looked like -- the same fitter, the same shares and
// stagger, tall bricks, bricks over tile edges -- but fits SOLID regions once,
// at world set-up, and every cell then takes its brick from one of them.

struct brick::PatternLib {
    struct Pattern {
        std::vector<uint32_t> bricks;   ///< from the region's corner, as lib_pack
        uint16_t cell[3][SQ][SQ];       ///< the brick over each cell of each course's square
    };
    int n = 64;                         ///< patterns a band and parity
    int offset = 7;                     ///< odd courses' squares shifted
    int medium_max = 8;
    int seed = 1;
    std::vector<double> below_m;        ///< the bands' depths, metres
    std::vector<std::pair<int, int>> shapes;   ///< listed footprints, a <= b, biggest first
    std::vector<Pattern> pats;          ///< [(band * 2 + parity) * n + i]
    double ms = 0.0;                    ///< to build
    std::unordered_map<std::string, int64_t> count;   ///< band 0's bricks by footprint ("1x2"), whole
    int64_t bricks0 = 0;
    int mixed = 0;                      ///< courses tiled both ways (bond_turn)
    int64_t turned = 0;                 ///< their long bricks turned across the layer's way

    const Pattern &pick(int band, int parity, uint32_t h) const {
        return pats[((size_t)band * 2 + (size_t)parity) * (size_t)n + h % (uint32_t)n];
    }
    int band_of(int depth_courses) const {
        const double m = (double)std::max(0, depth_courses) * (double)BrickTerrain::get_brick_metres();
        int b = 0;
        for (size_t k = 0; k < below_m.size(); ++k)
            if (below_m[k] <= m) b = (int)k;
        return b;
    }
};

namespace {

/// A pattern's brick, 4 bytes, from its region's corner (rx * SQ, rz * SQ,
/// L * 3): dx 5 bits, dz 5, dc 2, sx-1 3, sz-1 3, h-1 2.
uint32_t lib_pack(const Brick &b, int rx, int rz, int L) {
    return (uint32_t)(b.x - rx * SQ) | ((uint32_t)(b.z - rz * SQ) << 5) | ((uint32_t)(b.c - L * 3) << 10)
            | ((uint32_t)(b.sx - 1) << 12) | ((uint32_t)(b.sz - 1) << 15) | ((uint32_t)(b.h - 1) << 18);
}

brick::FitBrick lib_unpack(uint32_t v, int rx, int rz, int L) {
    brick::FitBrick b;
    b.x = rx * SQ + (int)(v & 31U);
    b.z = rz * SQ + (int)((v >> 5) & 31U);
    b.c = L * 3 + (int)((v >> 10) & 3U);
    b.sx = 1 + (int)((v >> 12) & 7U);
    b.sz = 1 + (int)((v >> 15) & 7U);
    b.h = 1 + (int)((v >> 18) & 3U);
    b.mat = brick::MAT_STONE;
    return b;
}

/// One row of a running-bond course (build_running): lengths 2, 4 or 6
/// summing to SQ, drawn by `share` (2x2, 2x4, 2x6), no seam where the row
/// beside it has one (`prev`: a bit a stud). Depth first over the draws; the
/// first row that fits wins. False when none does (`prev` seams every 2).
struct RunRow {
    const double *share;
    uint32_t prev;
    uint32_t rng;
    int len[SQ / 2];
    int n = 0;
    uint32_t next() {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    }
    bool fill(int pos) {
        if (pos == SQ) return true;
        // The three lengths in a weighted random order.
        int order[3] = { 0, 1, 2 };
        double w[3] = { share[0], share[1], share[2] };
        for (int k = 0; k < 3; ++k) {
            double tot = 0.0;
            for (int j = k; j < 3; ++j) tot += w[j];
            double r = (double)(next() & 0xFFFFFF) / (double)0x1000000 * tot;
            int pick = k;
            for (int j = k; j < 3; ++j) {
                r -= w[j];
                if (r < 0.0) { pick = j; break; }
            }
            std::swap(order[k], order[pick]);
            std::swap(w[k], w[pick]);
        }
        for (int k = 0; k < 3; ++k) {
            const int L = 2 + 2 * order[k];
            const int end = pos + L;
            if (end > SQ || (end < SQ && (prev >> end & 1U))) continue;
            len[n++] = L;
            if (fill(end)) return true;
            --n;
        }
        return false;
    }
};

/// One course of a mixed bond (build_running with `bond_turn`; TerrainGen2
/// 29): the course's square tiled on its 2-stud grid (MG x MG cells) by
/// 2x2, 2x4 and 2x6 bricks, each 2x4 / 2x6 along the layer's way or turned
/// across it (`turn`), drawn by `share`. No four bricks meet at one corner
/// (no cross joint: the running rule of rows, for bricks both ways), so
/// every seam in the course stops at a brick's side. Filled first empty cell
/// first, depth first over the draws, at most `budget` placements; false if
/// that runs out (the caller lays rows instead).
struct MixCourse {
    static constexpr int MG = SQ / 2;
    const double *share = nullptr;
    double turn = 0.5;
    bool along_x = true;
    uint32_t rng = 1;
    int budget = 20000;
    int g[MG][MG];
    struct Piece { int r, c, len; bool across; };
    std::vector<Piece> pieces;
    uint32_t next() {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    }
    /// No cross joint at the grid points round cells r0..r1, c0..c1.
    bool no_cross(int r0, int c0, int r1, int c1) const {
        for (int i = std::max(1, r0); i <= std::min(MG - 1, r1 + 1); ++i)
            for (int j = std::max(1, c0); j <= std::min(MG - 1, c1 + 1); ++j) {
                const int a = g[i - 1][j - 1], b = g[i - 1][j], c = g[i][j - 1], d = g[i][j];
                if (a < 0 || b < 0 || c < 0 || d < 0) continue;
                if (a != b && c != d && a != c && b != d) return false;
            }
        return true;
    }
    bool fill(int from) {
        if (--budget < 0) return false;
        int at = from;
        while (at < MG * MG && g[at / MG][at % MG] >= 0) ++at;
        if (at == MG * MG) return true;
        const int r = at / MG, c = at % MG;
        // The five pieces (2x2; 2x4 and 2x6 each way) in a weighted random order.
        struct Opt { int len; bool across; double w; };
        Opt o[5] = { { 1, false, share[0] },
                     { 2, false, share[1] * (1.0 - turn) }, { 2, true, share[1] * turn },
                     { 3, false, share[2] * (1.0 - turn) }, { 3, true, share[2] * turn } };
        for (int k = 0; k < 5; ++k) {
            double tot = 0.0;
            for (int j = k; j < 5; ++j) tot += o[j].w;
            double x = (double)(next() & 0xFFFFFF) / (double)0x1000000 * tot;
            int pick = k;
            for (int j = k; j < 5; ++j) {
                x -= o[j].w;
                if (x < 0.0) { pick = j; break; }
            }
            std::swap(o[k], o[pick]);
        }
        for (int k = 0; k < 5; ++k) {
            if (o[k].w <= 0.0) continue;
            // Grid rows r are z (v), columns c are x (u).
            const bool along_u = along_x != o[k].across;
            const int L = o[k].len;
            const int r1 = along_u ? r : r + L - 1, c1 = along_u ? c + L - 1 : c;
            if (r1 >= MG || c1 >= MG) continue;
            bool free = true;
            for (int i = r; i <= r1 && free; ++i)
                for (int j = c; j <= c1; ++j)
                    if (g[i][j] >= 0) { free = false; break; }
            if (!free) continue;
            const int id = (int)pieces.size();
            for (int i = r; i <= r1; ++i)
                for (int j = c; j <= c1; ++j) g[i][j] = id;
            pieces.push_back(Piece{ r, c, L, L > 1 && o[k].across });
            if (no_cross(r, c, r1, c1) && fill(at + 1)) return true;
            pieces.pop_back();
            for (int i = r; i <= r1; ++i)
                for (int j = c; j <= c1; ++j) g[i][j] = -1;
            if (budget < 0) return false;
        }
        return false;
    }
    bool run() {
        for (auto &row : g)
            for (int &v : row) v = -1;
        pieces.clear();
        return fill(0);
    }
};

/// THE RUNNING BOND (Docs/TerrainRegions.md 15, the user's plan of
/// 2026-12-03): the library laid, not fitted. Each course of a pattern is
/// rows of 2-stud-deep bricks -- 2x4 mostly, the odd 2x2 and 2x6 by
/// `run_share` -- on even studs of its course's square; an even layer's rows
/// run along x, an odd layer's along z. Rows side by side in a course never
/// share a seam. Odd courses' squares are shifted an ODD number of studs
/// (`offset`, 7), so each course's seams lie on the other parity of studs
/// to the courses over and under it: no seam ever stands on a seam, and
/// every brick holds bricks of two rows under it. No tall bricks, one band,
/// nothing to calibrate; 1x2 and 1x1 come only from cuts (split's shapes).
std::shared_ptr<const brick::PatternLib> build_running(const FitParams &p) {
    const uint64_t t0 = godot::Time::get_singleton()->get_ticks_usec();
    auto lib = std::make_shared<brick::PatternLib>();
    const int R = std::max(1, (int)std::ceil(std::sqrt((double)p.pattern_count)));
    lib->n = R * R;
    lib->offset = p.offset;
    lib->medium_max = p.medium_max;
    lib->seed = p.seed;
    lib->below_m.push_back(0.0);
    lib->shapes = { { 2, 6 }, { 2, 4 }, { 2, 2 }, { 1, 2 }, { 1, 1 } };
    lib->pats.resize(2 * (size_t)lib->n);
    for (int par = 0; par < 2; ++par) {
        const bool along_x = par == 0;
        for (int i = 0; i < lib->n; ++i) {
            brick::PatternLib::Pattern &P = lib->pats[(size_t)par * (size_t)lib->n + (size_t)i];
            for (int k = 0; k < 3; ++k) {
                const int c = par * 3 + k, o = course_off(c, p.offset);
                // Bricks both ways (bond_turn): the course tiled whole; rows
                // below only if the tiling found none in its budget.
                if (p.run_turn > 0.0) {
                    MixCourse mc;
                    mc.share = p.run_share;
                    mc.turn = p.run_turn;
                    mc.along_x = along_x;
                    mc.rng = brick::bond_hash(p.seed * 31 + par, i, k * 64 + 0x4D) | 1U;
                    if (mc.run()) {
                        for (const MixCourse::Piece &pc : mc.pieces) {
                            const bool along_u = along_x != pc.across;
                            const int u0 = pc.c * 2, v0 = pc.r * 2;
                            const int sx = along_u ? pc.len * 2 : 2, sz = along_u ? 2 : pc.len * 2;
                            Brick b{ o + u0, o + v0, c, sx, sz, 1, 0, par, 0, false };
                            const uint16_t li = (uint16_t)P.bricks.size();
                            P.bricks.push_back(lib_pack(b, 0, 0, par));
                            ++lib->count[fkey(sx, sz)];
                            ++lib->bricks0;
                            if (pc.across) ++lib->turned;
                            for (int v = v0; v < v0 + sz; ++v)
                                for (int u = u0; u < u0 + sx; ++u) P.cell[k][v][u] = li;
                        }
                        ++lib->mixed;
                        continue;
                    }
                }
                uint32_t prev = 0;
                for (int row = 0; row < SQ / 2; ++row) {
                    RunRow rr;
                    rr.share = p.run_share;
                    rr.prev = prev;
                    rr.rng = brick::bond_hash(p.seed * 31 + par, i, k * 64 + row) | 1U;
                    if (!rr.fill(0)) {
                        rr.prev = 0;   // never with lengths 2-6 and one row beside; kept safe
                        rr.n = 0;
                        rr.fill(0);
                    }
                    uint32_t seams = 0;
                    int pos = 0;
                    for (int j = 0; j < rr.n; ++j) {
                        const int L = rr.len[j];
                        const int u0 = along_x ? pos : row * 2, v0 = along_x ? row * 2 : pos;
                        const int sx = along_x ? L : 2, sz = along_x ? 2 : L;
                        Brick b{ o + u0, o + v0, c, sx, sz, 1, 0, par, 0, false };
                        const uint16_t li = (uint16_t)P.bricks.size();
                        P.bricks.push_back(lib_pack(b, 0, 0, par));
                        ++lib->count[fkey(sx, sz)];
                        ++lib->bricks0;
                        for (int v = v0; v < v0 + sz; ++v)
                            for (int u = u0; u < u0 + sx; ++u) P.cell[k][v][u] = li;
                        pos += L;
                        if (pos < SQ) seams |= 1U << pos;
                    }
                    prev = seams;
                }
            }
        }
    }
    lib->ms = (double)(godot::Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return lib;
}

/// The library for these settings: each band's mix fitted into a solid
/// square of R x R regions, one layer of each parity (an odd layer's middle
/// course is shifted the other way to an even layer's), each region one
/// pattern. The stagger within the layer as the fit scores it; no tile edges
/// (`cross` has nothing to cut), no cave stagger (no caves in solid ground).
std::shared_ptr<const brick::PatternLib> build_library(const FitParams &p) {
    if (p.running) return build_running(p);
    const uint64_t t0 = godot::Time::get_singleton()->get_ticks_usec();
    auto lib = std::make_shared<brick::PatternLib>();
    const int R = std::max(1, (int)std::ceil(std::sqrt((double)p.pattern_count)));
    lib->n = R * R;
    lib->offset = p.offset;
    lib->medium_max = p.medium_max;
    lib->seed = p.seed;
    for (const Band &b : p.bands) lib->below_m.push_back(b.below_m);
    for (const Shape &sh : p.shapes) lib->shapes.push_back({ sh.a, sh.b });
    const int nb = (int)p.bands.size();
    lib->pats.resize((size_t)nb * 2 * (size_t)lib->n);
    FitParams q = p;
    q.patterns = false;
    q.bond = false;
    q.stagger_layers = false;
    q.cross = 1.0;
    q.cave_stagger = -2.0;
    q.tries = p.library_tries;   // made once: each region the best of a few seeds
    for (int band = 0; band < nb; ++band) {
        q.force_band = band;
        // THE CAVES' STAGGER (Docs/TerrainRegions.md 11, 13.1): the patterns
        // have no caves to be near, so the bands under the surface's take
        // `cave_stagger` (weaker: more seams over seams, weaker roofs) -- the
        // user's "per depth" form of the knob.
        q.stagger = (band > 0 && p.cave_stagger > -1.5) ? p.cave_stagger : p.stagger;
        for (int par = 0; par < 2; ++par) {
            Area a;
            a.ox = 0;
            a.oz = 0;
            a.w = a.d = R * SQ + SQ;
            a.c0 = par * 3;
            a.nc = 3;
            a.tiles = 0;
            const size_t cells = (size_t)a.w * (size_t)a.d * 3;
            a.kind.assign(cells, K_STRONG);
            a.mat.assign(cells, (uint8_t)brick::MAT_STONE);
            a.top.assign((size_t)a.w * (size_t)a.d, a.c0 + a.nc + 1000);
            Fit f;
            std::vector<std::array<int, 3>> regs;
            for (int rz = 0; rz < R; ++rz)
                for (int rx = 0; rx < R; ++rx) regs.push_back({ rx, rz, par });
            Fitter(a, q, f).fit_regions(regs);
            for (int rz = 0; rz < R; ++rz) {
                for (int rx = 0; rx < R; ++rx) {
                    brick::PatternLib::Pattern &P = lib->pats[((size_t)band * 2 + (size_t)par) * (size_t)lib->n + (size_t)(rz * R + rx)];
                    std::unordered_map<int, uint16_t> local;
                    for (int k = 0; k < 3; ++k) {
                        const int c = par * 3 + k, o = course_off(c, p.offset);
                        for (int v = 0; v < SQ; ++v) {
                            for (int u = 0; u < SQ; ++u) {
                                const int id = f.id[(size_t)a.idx(rx * SQ + o + u, rz * SQ + o + v, k)];
                                uint16_t li = 0;
                                if (id >= 0) {
                                    auto it = local.find(id);
                                    if (it == local.end()) {
                                        li = (uint16_t)P.bricks.size();
                                        local.emplace(id, li);
                                        const Brick &fb = f.bricks[(size_t)id];
                                        P.bricks.push_back(lib_pack(fb, rx, rz, par));
                                        if (band == 0) {
                                            ++lib->count[fkey(fb.sx, fb.sz)];
                                            ++lib->bricks0;
                                        }
                                    } else {
                                        li = it->second;
                                    }
                                } else {
                                    // Never in solid ground; a 1x1 if it were.
                                    li = (uint16_t)P.bricks.size();
                                    Brick one{ rx * SQ + o + u, rz * SQ + o + v, c, 1, 1, 1, 0, par, 0, false };
                                    P.bricks.push_back(lib_pack(one, rx, rz, par));
                                }
                                P.cell[k][v][u] = li;
                            }
                        }
                    }
                }
            }
        }
    }
    lib->ms = (double)(godot::Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return lib;
}

int kind_group(int k) {
    switch (k) {
        case K_LOOSE: return brick::BOND_LOOSE;
        case K_MEDIUM: return brick::BOND_MEDIUM;
        case K_STRONG: return brick::BOND_STRONG;
        default: return brick::BOND_NONE;
    }
}

/// The library's bricks over a sampled area (the calibration's and the
/// probe's): what the game lays on these cells.
void patterns_fit(const Area &a, const std::shared_ptr<const brick::PatternLib> &lib, Fit &f) {
    const uint64_t t0 = godot::Time::get_singleton()->get_ticks_usec();
    f.id.assign(a.kind.size(), -1);
    brick::PatternView view(lib);
    view.set_top([&](int x, int z) {
        const int lx = x - a.ox, lz = z - a.oz;
        if (lx >= 0 && lz >= 0 && lx < a.w && lz < a.d) return (int)a.top[(size_t)lx + (size_t)a.w * lz];
        return fdiv(BrickTerrain::generated_plate(x, z), 3);
    });
    auto group = [&](int x, int c, int z) -> int {
        const int lx = x - a.ox, lz = z - a.oz, lc = c - a.c0;
        return a.in(lx, lz, lc) ? kind_group(a.kind[(size_t)a.idx(lx, lz, lc)]) : (int)brick::BOND_NONE;
    };
    std::unordered_map<int64_t, int> keyed;
    for (int lc = 0; lc < a.nc; ++lc) {
        for (int lz = 0; lz < a.d; ++lz) {
            for (int lx = 0; lx < a.w; ++lx) {
                const size_t i = (size_t)a.idx(lx, lz, lc);
                const int k = a.kind[i];
                if (k < K_LOOSE) continue;
                const int x = a.ox + lx, z = a.oz + lz, c = a.c0 + lc;
                if (k == K_LOOSE) {
                    f.id[i] = (int)f.bricks.size();
                    f.bricks.push_back(Brick{ x, z, c, 1, 1, 1, a.mat[i], fdiv(c, 3), 0, true });
                    continue;
                }
                brick::BondRect r;
                view.rect(x, c, z, group, r);
                const int64_t key = brick::bond_key(r.x, r.c, r.z);
                auto it = keyed.find(key);
                if (it != keyed.end()) {
                    f.id[i] = it->second;
                    continue;
                }
                const int id = (int)f.bricks.size();
                f.bricks.push_back(Brick{ r.x, r.z, r.c, r.sx, r.sz, r.h, a.mat[i], fdiv(r.c, 3), 0, false });
                keyed.emplace(key, id);
                f.id[i] = id;
            }
        }
    }
    f.ms = (double)(godot::Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
}

/// An area's bricks by `p`: the library's (made once into `lib` when empty)
/// or the fitter's own.
void fit_area(const Area &a, const FitParams &p, Fit &f, std::shared_ptr<const brick::PatternLib> &lib) {
    if (p.patterns) {
        if (!lib) lib = build_library(p);
        patterns_fit(a, lib, f);
        return;
    }
    Fitter(a, p, f).run();
}

std::shared_ptr<const brick::PatternLib> world_library();

} // namespace

brick::PatternView::PatternView() : lib_(fit_enabled() ? world_library() : nullptr) {}
brick::PatternView::PatternView(std::shared_ptr<const PatternLib> lib) : lib_(std::move(lib)) {}
brick::PatternView::~PatternView() = default;

bool brick::PatternView::brick(int x, int course, int z, FitBrick &out) {
    if (!lib_) return false;
    const PatternLib &L = *lib_;
    // ISLANDS (TerrainGen2.md 26): an even course offset, so every course's
    // seams sit on the even grid the island's shape is on -- a step cuts
    // whole 2-stud pieces, not one-stud slivers. The ground keeps the odd
    // one its shores, slopes and edges are built round.
    const int off = (course & 1) == 0 ? 0
            : (island_cell(x, course * 3, z) ? ISLAND_OFFSET : L.offset);
    const int Ly = fdiv(course, 3), k = course - Ly * 3, o = off;
    const int rx = fdiv(x - o, SQ), rz = fdiv(z - o, SQ);
    int band = 0;
    if (L.below_m.size() > 1) {
        // The region's depth: its middle column's generated top over the
        // layer's middle course (a pure function of the world).
        const int64_t key = ((int64_t)(rx & 0x7FFFFFFF) << 32) | (int64_t)(uint32_t)rz;
        const int par = course & 1;
        if (key != band_key_[par]) {
            auto it = band_.find(key);
            if (it == band_.end()) {
                const int cx = rx * SQ + SQ / 2, cz = rz * SQ + SQ / 2;
                // The noise's top, not the jagged surface's (15): the
                // surface asks these bricks for its own top.
                band_top_[par] = top_ ? top_(cx, cz)
                        : brick::biomes_on() ? brick::smooth_top((uint32_t)BrickTerrain::get_seed(), cx, cz)
                                             : fdiv(BrickTerrain::generated_plate(cx, cz), 3);
                band_.emplace(key, band_top_[par]);
            } else {
                band_top_[par] = it->second;
            }
            band_key_[par] = key;
        }
        band = L.band_of(band_top_[par] - (Ly * 3 + 1));
    }
    const PatternLib::Pattern &P = L.pick(band, Ly & 1, bond_hash(rx, rz, Ly * 0x3C6EF + L.seed * 7919));
    out = lib_unpack(P.bricks[P.cell[k][z - o - rz * SQ][x - o - rx * SQ]], rx, rz, Ly);
    if ((course & 1) != 0 && o != L.offset) {
        // The library's bricks carry its own offset: an island's moved to its.
        out.x += o - L.offset;
        out.z += o - L.offset;
    }
    return true;
}

brick::PatternView::Slot &brick::PatternView::slot(int64_t key) {
    if (slots_.empty() || (used_ + 1) * 2 > slots_.size()) {
        std::vector<Slot> old;
        old.swap(slots_);
        slots_.assign(old.empty() ? 4096 : old.size() * 2, Slot());
        used_ = 0;
        last_ = nullptr;
        for (const Slot &o : old) {
            if (o.key == INT64_MIN) continue;
            Slot &n = slot(o.key);
            n = o;
        }
    }
    const size_t mask = slots_.size() - 1;
    uint64_t h = (uint64_t)key * 0x9E3779B97F4A7C15ULL;
    size_t i = (size_t)(h >> 20) & mask;
    while (slots_[i].key != INT64_MIN && slots_[i].key != key) i = (i + 1) & mask;
    if (slots_[i].key == INT64_MIN) ++used_;   // claimed (the caller fills it)
    return slots_[i];
}

namespace {
/// One course of a cut brick tiled (PatternView::split): a depth-first
/// search from the first free cell in raster order (the corner of whatever
/// piece covers it), the largest listed shapes first, so the first tiling
/// found is the greedy one; it then looks on, within a fixed budget, for
/// one with fewer 1x1s, then fewer pieces. A pure function of the cells.
struct SplitSearch {
    int sx, sz, medium_max;
    const uint8_t *g;
    const std::vector<std::pair<int, int>> *shapes;
    bool long_x;
    bool taken[64];
    struct P { int8_t x, z, w, d; };
    P cur[64], best[64];
    int ncur = 0, nbest = -1;
    int best_cost = INT_MAX;
    int nodes = 0;
    static constexpr int BUDGET = 400;

    static bool bond(uint8_t v) { return v == brick::BOND_MEDIUM || v == brick::BOND_STRONG; }

    void run(int cost) {
        if (cost >= best_cost) return;
        if (++nodes > BUDGET && nbest >= 0) return;
        int at = -1;
        for (int i = 0; i < sx * sz; ++i) {
            if (!taken[i] && bond(g[i])) { at = i; break; }
        }
        if (at < 0) {
            best_cost = cost;
            nbest = ncur;
            for (int i = 0; i < ncur; ++i) best[i] = cur[i];
            return;
        }
        const int xx = at % sx, zz = at / sx;
        for (const auto &sh : *shapes) {
            for (int orient = 0; orient < (sh.first == sh.second ? 1 : 2); ++orient) {
                const bool along_x = (orient == 0) == long_x;
                const int w = along_x ? sh.second : sh.first, d = along_x ? sh.first : sh.second;
                if (xx + w > sx || zz + d > sz) continue;
                bool ok = true, med = false;
                for (int dz = 0; dz < d && ok; ++dz)
                    for (int dx = 0; dx < w && ok; ++dx) {
                        const int i = xx + dx + sx * (zz + dz);
                        ok = !taken[i] && bond(g[i]);
                        med = med || g[i] == brick::BOND_MEDIUM;
                    }
                if (!ok || (med && w * d > medium_max)) continue;
                for (int dz = 0; dz < d; ++dz)
                    for (int dx = 0; dx < w; ++dx) taken[xx + dx + sx * (zz + dz)] = true;
                cur[ncur++] = P{ (int8_t)xx, (int8_t)zz, (int8_t)w, (int8_t)d };
                run(cost + (w * d == 1 ? 16 : 1));
                --ncur;
                for (int dz = 0; dz < d; ++dz)
                    for (int dx = 0; dx < w; ++dx) taken[xx + dx + sx * (zz + dz)] = false;
                if (nodes > BUDGET && nbest >= 0) return;
            }
        }
    }
};
} // namespace

bool brick::PatternView::split(const FitBrick &b, const uint8_t *g, std::vector<BondRect> &out) const {
    const PatternLib &L = *lib_;
    const int n = b.sx * b.sz;
    bool all = true, medium = false;
    for (int i = 0; i < n * b.h; ++i) {
        all = all && SplitSearch::bond(g[i]);
        medium = medium || g[i] == BOND_MEDIUM;
    }
    if (all && (!medium || n <= L.medium_max)) return true;
    // Course by course: a tall brick stands whole only with all of it.
    for (int cc = 0; cc < b.h; ++cc) {
        SplitSearch s;
        s.sx = b.sx;
        s.sz = b.sz;
        s.medium_max = L.medium_max;
        s.g = g + (size_t)cc * n;
        s.shapes = &L.shapes;
        s.long_x = b.sx >= b.sz;
        for (bool &t : s.taken) t = false;
        s.run(0);
        for (int i = 0; i < s.nbest; ++i) {
            const auto &p = s.best[i];
            out.push_back(BondRect{ b.x + p.x, b.z + p.z, p.w, p.d, b.c + cc, 1 });
        }
    }
    return false;
}

namespace {

/// SHARES CALIBRATED (the user, 2026-11-26: closer to what is set; "if that
/// is too expensive during generation, pivot"). By count, rough ground has
/// room for a 1x2 where a 2x2 does not fit, so the fill lands narrow shapes
/// over their share and square ones under whatever the fill does locally.
/// So the shares are scaled once, when a world is set up: a fixed sample of
/// its ground (5 x 5 tiles near the origin, the first with enough bricks)
/// fitted, each shape's share times (target / got)^0.8, three times. A pure
/// function of the world and the settings: the same bricks every session.
/// Returns the ms it took (0: not asked, or no generator).
/// Bump when the fill, the library or the calibration changes what a
/// calibration gives: a kept one of another version is made again.
constexpr int CALIBRATION_VERSION = 1;

double calibrate(FitParams &p, const Dictionary &d, Dictionary *report = nullptr) {
    if (!(bool)d.get("calibrate", false) || p.running) return 0.0;   // the bond: nothing to aim
    const uint64_t t0 = godot::Time::get_singleton()->get_ticks_usec();
    std::vector<std::pair<std::pair<int, int>, double>> mix;
    parse_mix(d.get("shapes", Dictionary()), mix);
    std::vector<double> target(p.shapes.size(), 0.0);
    double total = 0.0;
    for (const auto &e : mix) total += e.second;
    for (const auto &e : mix)
        for (size_t si = 0; si < p.shapes.size(); ++si)
            if (p.shapes[si].a == e.first.first && p.shapes[si].b == e.first.second)
                target[si] = total > 0.0 ? e.second / total : 0.0;
    // Two samples of the world's ground (the first two 5 x 5 tile areas
    // along a fixed line with enough full cells): one overfits its own.
    std::vector<Area> samples;
    for (int k = 0; k < 10 && samples.size() < 2; ++k) {
        Area a;
        if (!sample_area(-2 + 8 * k, -2 + 5 * k, a)) return 0.0;
        int64_t full = 0;
        for (int lc = 0; lc < a.nc; ++lc)
            for (int lz = MID_LO; lz < MID_HI; ++lz)
                for (int lx = MID_LO; lx < MID_HI; ++lx)
                    full += a.kind[(size_t)a.idx(lx, lz, lc)] >= K_MEDIUM;
        if (full > 20000) samples.push_back(std::move(a));
    }
    if (samples.empty()) return 0.0;
    // Damped steps, and each shape's whole scaling kept within 0.5-3 x.
    std::vector<double> mult(p.shapes.size(), 1.0);
    Array steps;
    const int steps_n = std::max(1, (int)d.get("calibrate_steps", 3));
    for (int it = 0; it < steps_n; ++it) {
        Sums sm;
        std::shared_ptr<const brick::PatternLib> lib;   // this step's shares
        for (const Area &a : samples) {
            Fit f;
            fit_area(a, p, f, lib);
            measure(a, f, sm);
        }
        if (sm.bricks <= 0) break;
        double err = 0.0;
        for (size_t si = 0; si < p.shapes.size(); ++si) {
            if (target[si] <= 0.0) continue;
            auto g = sm.share.find(fkey(p.shapes[si].a, p.shapes[si].b));
            const double got = g == sm.share.end() ? 0.0 : (double)g->second / (double)sm.bricks;
            err += std::fabs(got - target[si]);
            double step = std::min(1.5, std::max(0.7, std::pow(target[si] / std::max(got, 0.005), 0.6)));
            const double m = std::min(3.0, std::max(0.5, mult[si] * step));
            step = m / mult[si];
            mult[si] = m;
            for (Band &b : p.bands) b.share[si] *= step;
            p.shapes[si].share *= step;
        }
        steps.append(err);
    }
    const double ms = (double)(godot::Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    if (report) {
        (*report)["calibration_ms"] = ms;
        (*report)["calibration_error"] = steps;   // sum of |got - target| before each step
        // What it did, to be kept with the world and applied next time
        // (apply_calibration): each shape's share scaling.
        Dictionary scales;
        for (size_t si = 0; si < p.shapes.size(); ++si) scales[String(fkey(p.shapes[si].a, p.shapes[si].b).c_str())] = mult[si];
        (*report)["scales"] = scales;
        (*report)["version"] = CALIBRATION_VERSION;
    }
    return ms;
}

/// A calibration kept with the world (the settings' "calibrated": what
/// get_calibration gave, {scales, version}) applied instead of made again:
/// the same shares, none of the ~1.5 s. False when there is none, or it was
/// made by another version of the fill (CALIBRATION_VERSION).
bool apply_calibration(FitParams &p, const Dictionary &d) {
    if (!(bool)d.get("calibrate", false) || p.running) return false;
    const Dictionary kept = d.get("calibrated", Dictionary());
    if (kept.is_empty() || (int)kept.get("version", -1) != CALIBRATION_VERSION) return false;
    const Dictionary scales = kept.get("scales", Dictionary());
    if (scales.is_empty()) return false;
    for (size_t si = 0; si < p.shapes.size(); ++si) {
        const double m = (double)scales.get(String(fkey(p.shapes[si].a, p.shapes[si].b).c_str()), 1.0);
        for (Band &b : p.bands) b.share[si] *= m;
        p.shapes[si].share *= m;
    }
    return true;
}

} // namespace

namespace {
/// The world's fill (TerrainFit.configure), what the game's bricks will use.
/// Made on first use: a Godot Variant built when the library loads (before
/// Godot's interface is there) fails the DLL's initialisation.
struct World {
    /// Swapped whole by configure (atomic_load / atomic_store): a worker
    /// fitting keeps the one it started with.
    std::shared_ptr<const FitParams> params;
    Dictionary settings;
    Dictionary calibration;
    bool calibrated = false;
    /// The game's bricks from the fit (TerrainFit.set_enabled); off, the
    /// old pattern (terrain_bond.h). The lookup answers either way.
    std::atomic<bool> enabled{ false };
    /// The game's bricks (brick::PatternView), made with the calibrated
    /// shares when the fit is on; swapped whole like `params`.
    std::shared_ptr<const brick::PatternLib> lib;
    /// RUN ORDER (Docs/TerrainRegions.md 14.7): the world as it is now (its
    /// seed, generator and the generator's settings: world_key), the one the
    /// library was made for, and the one `settings` (their kept calibration)
    /// came with. A library of another world is made again on first use.
    std::atomic<uint32_t> now_key{ 0 }, lib_key{ 0 };
    uint32_t settings_key = 0;
};
std::unique_ptr<World> g_world;
/// Held while the library is made.
std::mutex g_remake;
/// Set on the thread making the library: its own reads of the ground get no
/// jagged caves (the calibration samples the ground without them, 14.9) and
/// no library (so nothing waits on itself).
thread_local bool t_making = false;
/// Bumped whenever `lib` is swapped: a thread's kept view checks this one
/// number, not the shared pointer (atomic_load of a shared_ptr is a lock,
/// and the generator asks for a cell's brick millions of times).
std::atomic<uint32_t> g_lib_serial{ 1 };

/// The world the ground is generated from now (main thread: it builds the
/// generator's settings as a Dictionary).
uint32_t world_key() {
    uint32_t h = (uint32_t)BrickTerrain::get_seed() * 2654435761u;
    h ^= (uint32_t)(BrickTerrain::get_generator() + 1) * 40503u;
    return h * 31u + (uint32_t)Variant(BrickTerrain::get_gen_params()).hash();
}

std::shared_ptr<const FitParams> world_params() {
    return g_world ? std::atomic_load(&g_world->params) : nullptr;
}

/// The settings calibrated (when asked) and the library made from them.
void make_world_library(FitParams &p) {
    const bool was = t_making;
    t_making = true;
    Dictionary rep;
    if (apply_calibration(p, g_world->settings)) {
        rep = Dictionary(g_world->settings["calibrated"]).duplicate(true);
        rep["calibration_ms"] = 0.0;
        rep["kept"] = true;
    } else {
        calibrate(p, g_world->settings, &rep);
    }
    auto lib = build_library(p);
    rep["library_ms"] = lib->ms;
    rep["patterns"] = (int)lib->pats.size();
    g_world->calibration = rep;
    g_world->calibrated = true;
    std::atomic_store(&g_world->lib, lib);
    g_lib_serial.fetch_add(1);
    brick::bump_gen_epoch();   // the jagged caves' kept bricks (14.9)
    t_making = was;
}

/// The settings as configured (not calibrated yet) and their library, for
/// the world as it is now (g_remake held).
void remake_world_library() {
    const uint32_t key = g_world->now_key.load();
    // A calibration kept with another world is not this one's.
    if (g_world->settings_key != key) g_world->settings.erase("calibrated");
    g_world->settings_key = key;
    auto p = std::make_shared<FitParams>(parse(g_world->settings));
    p->patterns = true;   // the game picks from the library
    make_world_library(*p);
    std::atomic_store(&g_world->params, std::shared_ptr<const FitParams>(p));
    g_world->lib_key.store(key);
}

std::shared_ptr<const brick::PatternLib> world_library() {
    if (!g_world) return nullptr;
    // RUN ORDER (14.7): a library made before the world was set (every
    // probe's --fitted turns the fit on first) was calibrated on that other
    // world's ground -- other bricks, other caves. Made again here, once, at
    // set-up: the world does not change during play.
    if (!t_making && g_world->enabled.load() && g_world->lib_key.load() != g_world->now_key.load()
            && world_params()) {
        std::lock_guard<std::mutex> lk(g_remake);
        if (g_world->lib_key.load() != g_world->now_key.load()) remake_world_library();
    }
    return std::atomic_load(&g_world->lib);
}
} // namespace

namespace {
/// JAGGED CAVES (Docs/TerrainRegions.md 14.9): the generator's hook. The
/// whole pattern brick over (x, yb, z) -- a pure function of the world, no
/// cells read -- for the generator to keep whole or cut out whole.
bool cave_brick(int x, int yb, int z, int &bx, int &bc, int &bz, int &sx, int &sh, int &sz) {
    if (t_making) return false;
    // Plain thread_locals (a pointer, not a unique_ptr): no first-use check
    // on each of the millions of calls. A thread's view is replaced when the
    // library is; the last one is freed at the thread's end (its band map
    // grows, and it holds the library).
    thread_local uint32_t t_serial = 0;
    thread_local brick::PatternView *t_view = nullptr;
    thread_local bool t_view_freed = false;
    const uint32_t serial = g_lib_serial.load(std::memory_order_acquire);
    if (serial != t_serial || t_view == nullptr || g_world->lib_key.load(std::memory_order_relaxed)
            != g_world->now_key.load(std::memory_order_relaxed)) {
        // Rarely: a new library (or one to make again for another world).
        if (!brick::fit_enabled()) return false;
        std::shared_ptr<const brick::PatternLib> lib = world_library();
        if (!lib) return false;
        delete t_view;
        t_view = new brick::PatternView(std::move(lib));
        t_serial = serial;
        if (!t_view_freed) {
            t_view_freed = true;
            brick::thread_cache_free_at_exit([](void *) {
                delete t_view;
                t_view = nullptr;
            }, nullptr);
        }
    }
    brick::FitBrick b;
    if (!t_view->brick(x, yb, z, b)) return false;
    bx = b.x;
    bc = b.c;
    bz = b.z;
    sx = b.sx;
    sh = b.h;
    sz = b.sz;
    return true;
}

/// The hook in while the fit is on with the setting; out, the generator
/// pays nothing for it.
void update_cave_hook() {
    const std::shared_ptr<const FitParams> P = world_params();
    brick::set_cave_hook(g_world && g_world->enabled.load() && P && P->jagged ? &cave_brick : nullptr);
    // The brick-jagged surface (15): the same bricks for the column's top.
    brick::set_surface_hook(g_world && g_world->enabled.load() && P && P->jagged_surface ? &cave_brick : nullptr);
}
} // namespace

void TerrainFit::configure(const Dictionary &settings) {
    if (!g_world) g_world = std::make_unique<World>();
    {
        std::lock_guard<std::mutex> lk(g_remake);
        g_world->now_key.store(world_key());
        g_world->settings = settings.duplicate(true);
        g_world->settings_key = g_world->now_key.load();   // a kept calibration is this world's
        // The calibration and the library only when the game's bricks come from
        // the fit: off, nobody reads them (set_enabled makes them later).
        g_world->calibrated = false;
        g_world->calibration = Dictionary();
        std::atomic_store(&g_world->lib, std::shared_ptr<const brick::PatternLib>()); g_lib_serial.fetch_add(1);
        if (g_world->enabled) {
            remake_world_library();
            // Other bricks, maybe other ground (the jagged caves and surface):
            // every kept tile, pack and generated top is the old settings'.
            brick::bump_field_version();
        } else {
            auto p = std::make_shared<FitParams>(parse(settings));
            p->patterns = true;
            std::atomic_store(&g_world->params, std::shared_ptr<const FitParams>(p));
        }
    }
    update_cave_hook();
}

void brick::fit_world_changed() {
    if (g_world) g_world->now_key.store(world_key());
}

void TerrainFit::set_enabled(bool on) {
    if (!g_world) g_world = std::make_unique<World>();
    // The calibration samples the ground WITHOUT the jagged caves (they come
    // with the library it makes): the hook answers no on the thread making it.
    if (on && world_params()
            && (!g_world->calibrated || g_world->lib_key.load() != g_world->now_key.load())) {
        std::lock_guard<std::mutex> lk(g_remake);
        remake_world_library();
    }
    const bool was = g_world->enabled.exchange(on);
    // The jagged caves come with the library (the generator's cells change with it).
    update_cave_hook();
    if (was != on) {
        brick::bump_field_version();   // every tile drawn again, with the other bricks
    }
}

bool TerrainFit::get_enabled() { return brick::fit_enabled(); }

Dictionary TerrainFit::get_calibration() {
    if (brick::fit_enabled()) world_library();   // one of another world made again first (14.7)
    return g_world ? g_world->calibration.duplicate(true) : Dictionary();
}

Dictionary TerrainFit::get_configured() {
    return g_world ? g_world->settings.duplicate(true) : Dictionary();
}

// --- the top course (Docs/TerrainRegions.md 12.3) ----------------------------

brick::TopFitMemo::TopFitMemo() = default;
brick::TopFitMemo::~TopFitMemo() = default;

// The pattern library's brick over the cell, cut to the cells of the
// column's class in this one course (a tall pattern brick is cut to its top
// course here). One view a class: a view keeps each brick's cut, and a
// brick's cells of another class are cut out of this class's view only.
bool brick::fit_top(TopFitMemo &memo, int x, int course, int z, uint64_t cls,
        const std::function<int(int, int)> &group, FitBrick &out) {
    std::unique_ptr<PatternView> &pv = memo.views[cls];
    if (!pv) pv = std::make_unique<PatternView>();
    if (!pv->on()) return false;
    BondRect r;
    if (!pv->rect(x, course, z, [&](int cx, int cc, int cz) {
                return cc == course ? group(cx, cz) : (int)BOND_NONE;
            }, r)) {
        return false;
    }
    out = FitBrick{ r.x, r.z, r.c, r.sx, r.sz, 1, (int)((cls >> 16) & 0xFFFFFF) };
    return true;
}

// Each column's generated top plate and material, a tile at a time, kept
// (the top course is fitted from what was generated: an edit cuts the bricks
// it touches, it does not re-lay its neighbours).
namespace {
struct TopTile {
    int16_t plate[TILE * TILE];
    uint8_t mat[TILE * TILE];
};
struct TopCache {
    std::mutex lock;
    struct Entry { uint64_t used; uint32_t field; std::shared_ptr<const TopTile> t; };
    std::unordered_map<int64_t, Entry> tiles;
    uint64_t clock = 0;
};
TopCache &top_cache() {
    static TopCache *c = new TopCache();
    return *c;
}
} // namespace

bool brick::generated_top(int x, int z, int &plate, int &mat) {
    const int tx = fdiv(x, TILE), tz = fdiv(z, TILE);
    // The bake's part (Docs/TerrainGen2.md 18): an island piece fits to the
    // islands' tops, the ground under them to its own.
    const int64_t k = (((int64_t)tx << 32) ^ (int64_t)(uint32_t)tz) ^ ((int64_t)brick::bake_part() << 62);
    const uint32_t f = brick::field_serial();
    TopCache &tc = top_cache();
    std::shared_ptr<const TopTile> t;
    {
        std::lock_guard<std::mutex> lk(tc.lock);
        auto it = tc.tiles.find(k);
        if (it != tc.tiles.end() && it->second.field == f) {
            it->second.used = ++tc.clock;
            t = it->second.t;
        }
    }
    if (!t) {
        auto made = std::make_shared<TopTile>();
        if (!brick::generated_tops(tx, tz, made->plate, made->mat)) return false;
        for (int i = 0; i < TILE * TILE; ++i) {
            if (made->mat[i] == 255) made->mat[i] = 0;
        }
        t = made;
        std::lock_guard<std::mutex> lk(tc.lock);
        if (tc.tiles.size() >= 512) {
            std::vector<uint64_t> used;
            for (const auto &e : tc.tiles) used.push_back(e.second.used);
            const size_t q = used.size() / 4;
            std::nth_element(used.begin(), used.begin() + q, used.end());
            const uint64_t cut = used[q];
            for (auto it = tc.tiles.begin(); it != tc.tiles.end();)
                it = (it->second.used <= cut || it->second.field != f) ? tc.tiles.erase(it) : std::next(it);
        }
        tc.tiles[k] = TopCache::Entry{ ++tc.clock, f, made };
    }
    const int i = (x - tx * TILE) + TILE * (z - tz * TILE);
    plate = t->plate[i];
    mat = t->mat[i];
    return true;
}

bool brick::generated_top_kept(int x, int z, int &plate) {
    const int tx = fdiv(x, TILE), tz = fdiv(z, TILE);
    const int64_t k = (((int64_t)tx << 32) ^ (int64_t)(uint32_t)tz) ^ ((int64_t)brick::bake_part() << 62);
    TopCache &tc = top_cache();
    std::lock_guard<std::mutex> lk(tc.lock);
    auto it = tc.tiles.find(k);
    if (it == tc.tiles.end() || it->second.field != brick::field_serial()) return false;
    plate = it->second.t->plate[(x - tx * TILE) + TILE * (z - tz * TILE)];
    return true;
}

int brick::PatternView::medium_max() const {
    return lib_ ? lib_->medium_max : 8;
}

bool brick::fit_whole_steps() {
    if (!g_world || !g_world->enabled.load(std::memory_order_relaxed)) return false;
    const std::shared_ptr<const FitParams> P = world_params();
    return P && P->jagged_surface && P->fit_top;
}

bool brick::fit_top_enabled() {
    const std::shared_ptr<const FitParams> P = world_params();
    return brick::fit_enabled() && P && P->fit_top;
}

int brick::fit_float_cells() {
    const std::shared_ptr<const FitParams> P = world_params();
    return P ? P->float_cells : 500;
}

bool brick::fit_enabled() {
    return g_world != nullptr && g_world->enabled && world_params() != nullptr;
}

int brick::fit_square() {
    return fit_enabled() && world_library() ? SQ : -1;
}

int brick::fit_square_offset() {
    if (!fit_enabled()) return -1;
    const std::shared_ptr<const PatternLib> L = world_library();
    return L ? L->offset : -1;
}

Vector3i TerrainFit::surface_at(int x, int z) {
    if (!brick::biomes_on()) return Vector3i(INT_MIN, INT_MIN, 0);
    const uint32_t seed = (uint32_t)BrickTerrain::get_seed();
    const brick::BColumn c = brick::biome_column(seed, x, z);
    return Vector3i(brick::smooth_top(seed, x, z), c.sb, c.amp);
}

int TerrainFit::jag_at(int x, int course, int z) {
    return brick::jag_at((uint32_t)BrickTerrain::get_seed(), x, course, z);
}

Dictionary TerrainFit::brick_at(int x, int course, int z) {
    brick::FitBrick b;
    Dictionary d;
    brick::PatternView view;
    if (!view.brick(x, course, z, b)) return d;
    d["x"] = b.x; d["z"] = b.z; d["c"] = b.c;
    d["sx"] = b.sx; d["sz"] = b.sz; d["h"] = b.h;
    d["mat"] = b.mat;
    return d;
}

Dictionary TerrainFit::check_generated(Vector2i tile, int y_lo, int y_hi) {
    Dictionary d;
    std::vector<uint8_t> kept, made;
    std::vector<int16_t> kt, mt;
    if (!brick::generated_cells(tile.x, tile.y, y_lo, y_hi, kept, kt)) { d["error"] = "no generator"; return d; }
    brick::set_generated_made_only(true);
    brick::generated_cells(tile.x, tile.y, y_lo, y_hi, made, mt);
    brick::set_generated_made_only(false);
    int64_t cells = 0, tops = 0;
    for (size_t i = 0; i < kept.size(); ++i) cells += kept[i] != made[i];
    for (size_t i = 0; i < kt.size(); ++i) tops += kt[i] != mt[i];
    d["cells"] = (int64_t)kept.size();
    d["cells_differ"] = cells;
    d["tops_differ"] = tops;
    return d;
}

Array TerrainFit::run(const Array &areas, const Array &variants) {
    std::vector<Area> as(areas.size());
    for (int i = 0; i < areas.size(); ++i) {
        const Vector2i t = areas[i];
        sample_area(t.x, t.y, as[(size_t)i]);
    }
    Array out;
    for (int v = 0; v < variants.size(); ++v) {
        FitParams p = parse(variants[v]);
        Dictionary cal;
        calibrate(p, variants[v], &cal);
        Sums s;
        Dictionary r;
        std::shared_ptr<const brick::PatternLib> lib;
        for (size_t i = 0; i < as.size(); ++i) {
            Fit f;
            fit_area(as[i], p, f, lib);
            measure(as[i], f, s);
            if (i == 0) {
                int w = 0, h = 0;
                const int lz = best_slice(as[i]);
                r["slice"] = slice_picture(as[i], f, lz, w, h);
                r["slice_w"] = w;
                r["slice_h"] = h;
                r["slice_z"] = as[i].oz + lz;
                // What the area is made of: cells by kind, and full cells next to air.
                Array kinds;
                int64_t kc[5] = { 0, 0, 0, 0, 0 };
                int64_t open = 0;
                const Area &A = as[i];
                for (int lc = 1; lc + 1 < A.nc; ++lc) {
                    for (int lz2 = 1; lz2 + 1 < A.d; ++lz2) {
                        for (int lx = 1; lx + 1 < A.w; ++lx) {
                            const int k = A.kind[(size_t)A.idx(lx, lz2, lc)];
                            ++kc[k];
                            if (k >= K_MEDIUM && (A.kind[(size_t)A.idx(lx + 1, lz2, lc)] == K_AIR
                                    || A.kind[(size_t)A.idx(lx, lz2, lc + 1)] == K_AIR)) ++open;
                        }
                    }
                }
                for (int k = 0; k < 5; ++k) kinds.append(kc[k]);
                kinds.append(open);
                kinds.append(A.c0);
                kinds.append(A.nc);
                r["kinds"] = kinds;
            }
        }
        r["name"] = String(p.name.c_str());
        r["calibration"] = cal;
        r["library_ms"] = lib ? lib->ms : 0.0;
        if (lib) {
            Dictionary ls;
            for (const auto &e : lib->count) ls[String(e.first.c_str())] = (double)e.second / (double)std::max<int64_t>(1, lib->bricks0);
            r["library_share"] = ls;
            r["library_mixed"] = lib->mixed;
            r["library_turned"] = (double)lib->turned;
        }
        r["bricks"] = s.bricks;
        r["visible"] = s.vis;
        r["loose"] = s.loose;
        r["per_tile"] = (double)(s.bricks + s.loose) / (9.0 * (double)as.size());
        r["mean_cells"] = s.bricks > 0 ? (double)s.cells / (double)s.bricks : 0.0;
        r["ones"] = s.bricks > 0 ? (double)s.ones / (double)s.bricks : 0.0;
        r["ore_ones"] = s.bricks > 0 ? (double)s.ore_ones / (double)s.bricks : 0.0;
        r["stacked_share"] = s.seams > 0 ? (double)s.stacked / (double)s.seams : 0.0;
        Dictionary share, share_vis;
        for (const auto &e : s.share) share[String(e.first.c_str())] = (double)e.second / (double)std::max<int64_t>(1, s.bricks);
        for (const auto &e : s.share_vis) share_vis[String(e.first.c_str())] = (double)e.second / (double)std::max<int64_t>(1, s.vis);
        r["share"] = share;
        r["share_vis"] = share_vis;
        Array hs;
        for (int k = 0; k < 3; ++k) hs.append((double)s.heights[k] / (double)std::max<int64_t>(1, s.bricks));
        r["heights"] = hs;
        r["along_x"] = s.oriented > 0 ? (double)s.along_x / (double)s.oriented : 0.5;
        r["joints"] = s.joints;
        r["stacked_k"] = s.joints > 0 ? 1000.0 * (double)s.stacked / (double)s.joints : 0.0;
        r["long_k"] = s.joints > 0 ? 1000.0 * (double)s.long_stacked / (double)s.joints : 0.0;
        r["joints_per_brick"] = s.bricks > 0 ? 2.0 * (double)s.joints / (double)s.bricks : 0.0;
        r["cross_tile"] = s.bricks > 0 ? (double)s.cross_tile / (double)s.bricks : 0.0;
        r["in4"] = s.bricks > 0 ? (double)s.in4 / (double)s.bricks : 0.0;
        r["cross_sec"] = s.bricks > 0 ? (double)s.cross_sec / (double)s.bricks : 0.0;
        r["chunks_per_brick"] = s.bricks > 0 ? (double)s.chunks / (double)s.bricks : 0.0;
        r["ms_tile"] = s.ms / (double)std::max<int64_t>(1, s.tiles);
        r["us_region"] = s.regions > 0 ? 1000.0 * s.ms / (double)s.regions : 0.0;
        out.append(r);
    }
    return out;
}

void TerrainFit::_bind_methods() {
    ClassDB::bind_static_method("TerrainFit", D_METHOD("run", "areas", "variants"), &TerrainFit::run);
    ClassDB::bind_static_method("TerrainFit", D_METHOD("configure", "settings"), &TerrainFit::configure);
    ClassDB::bind_static_method("TerrainFit", D_METHOD("get_configured"), &TerrainFit::get_configured);
    ClassDB::bind_static_method("TerrainFit", D_METHOD("get_calibration"), &TerrainFit::get_calibration);
    ClassDB::bind_static_method("TerrainFit", D_METHOD("brick_at", "x", "course", "z"), &TerrainFit::brick_at);
    ClassDB::bind_static_method("TerrainFit", D_METHOD("jag_at", "x", "course", "z"), &TerrainFit::jag_at);
    ClassDB::bind_static_method("TerrainFit", D_METHOD("surface_at", "x", "z"), &TerrainFit::surface_at);
    ClassDB::bind_static_method("TerrainFit", D_METHOD("set_enabled", "on"), &TerrainFit::set_enabled);
    ClassDB::bind_static_method("TerrainFit", D_METHOD("check_generated", "tile", "y_lo", "y_hi"), &TerrainFit::check_generated);
    ClassDB::bind_static_method("TerrainFit", D_METHOD("get_enabled"), &TerrainFit::get_enabled);
}
