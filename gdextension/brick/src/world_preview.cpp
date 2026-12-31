#include "world_preview.h"
#include "brick_terrain.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <queue>

#include <godot_cpp/core/class_db.hpp>

using namespace godot;
using namespace brick;

namespace {
constexpr float STUD = 0.35f;
constexpr float BRICK = 0.42f;
inline int brick_of(float m) { return (int)std::floor(m / BRICK); }
inline int floor_to(int a, int b) { return a >= 0 ? a / b : -((-a + b - 1) / b); }
}

WorldPreview::WorldPreview() {
    design_ = std::make_shared<Design>();
    auto w = std::make_shared<World>();
    w->p = default_gen_params();
    w->mark = new_preview_mark();
    world_ = w;
}

std::shared_ptr<const WorldPreview::World> WorldPreview::get() const {
    std::lock_guard<std::mutex> lk(mx_);
    return world_;
}

void WorldPreview::publish(std::shared_ptr<const Design> d, bool ground) {
    auto w = std::make_shared<World>(*get());
    w->p.design = d->empty() ? nullptr : d;
    if (ground) {
        gen_params_renew(w->p);
    }
    w->mark = new_preview_mark();
    std::lock_guard<std::mutex> lk(mx_);
    design_ = d;
    world_ = w;
}

void WorldPreview::set_seed(int64_t seed, Dictionary params) {
    auto w = std::make_shared<World>();
    w->p = default_gen_params();
    if (!params.is_empty()) {
        apply_gen_dict(w->p, params);
    }
    w->seed = (uint32_t)(seed & 0xffffffff);
    w->p.design = design_->empty() ? nullptr : design_;
    gen_params_renew(w->p);
    w->mark = new_preview_mark();
    std::lock_guard<std::mutex> lk(mx_);
    world_ = w;
}

void WorldPreview::set_world(int64_t seed, Dictionary params, Dictionary design) {
    std::shared_ptr<const Design> d = design_from_dict(design);
    if (d == nullptr) {
        d = std::make_shared<Design>();
    }
    design_ = d;
    marks_.clear();
    set_seed(seed, params);
}

void WorldPreview::set_lists(Dictionary design) {
    Dictionary lists = design.duplicate();
    lists.erase("tiles");
    std::shared_ptr<Design> d = design_from_dict(lists);
    if (d == nullptr) {
        d = std::make_shared<Design>();
    }
    d->tiles = design_->tiles;
    publish(d, !d->same_ground(*design_));
}

Dictionary WorldPreview::get_tiles() const { return design_tiles_to_dict(*design_); }
int WorldPreview::tile_count() const { return (int)design_->tiles.size(); }

int WorldPreview::keep_tiles() {
    marks_.push_back(design_);
    return (int)marks_.size() - 1;
}

int WorldPreview::keep_no_tiles() {
    marks_.push_back(std::make_shared<Design>());
    return (int)marks_.size() - 1;
}

void WorldPreview::restore_tiles(int id) {
    if (id < 0 || id >= (int)marks_.size()) {
        return;
    }
    auto d = std::make_shared<Design>(*design_);
    d->tiles = marks_[(size_t)id]->tiles;
    publish(d);
}

Rect2i WorldPreview::brush(int op, int x, int z, double r_m, double soft, double amount, int biome) {
    const float r = std::min(std::max((float)r_m, 1.0f), 400.0f);
    const float sf = std::min(std::max((float)soft, 0.0f), 1.0f);
    const int rn = (int)std::ceil(r / (STUD * DESIGN_G)) + 1;
    const int cx = floor_to(x + DESIGN_G / 2, DESIGN_G), cz = floor_to(z + DESIGN_G / 2, DESIGN_G);
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark, true);
    // The ground as it is, with a margin for the smoothing's reach.
    const int blur = op == SMOOTH ? std::max(1, rn / 5) : 0;
    const int m = rn + blur, side = 2 * m + 1;
    std::vector<float> h;
    if (op == SMOOTH || op == FLATTEN) {
        h.resize((size_t)side * side);
        for (int j = -m; j <= m; ++j) {
            for (int i = -m; i <= m; ++i) {
                h[(size_t)(j + m) * side + (i + m)] =
                        base_ground_m(w->p, w->seed, (cx + i) * DESIGN_G, (cz + j) * DESIGN_G) - w->p.sea_m;
            }
        }
    }
    std::vector<float> soft_h;
    if (op == SMOOTH) {
        // A box each way, twice: near enough a bell.
        soft_h = h;
        std::vector<float> t(soft_h.size());
        for (int pass = 0; pass < 2; ++pass) {
            for (int dir = 0; dir < 2; ++dir) {
                for (int j = 0; j < side; ++j) {
                    for (int i = 0; i < side; ++i) {
                        float a = 0.0f;
                        int n = 0;
                        for (int k = -blur; k <= blur; ++k) {
                            const int ii = dir == 0 ? i + k : i, jj = dir == 0 ? j : j + k;
                            if (ii >= 0 && jj >= 0 && ii < side && jj < side) {
                                a += soft_h[(size_t)jj * side + ii];
                                ++n;
                            }
                        }
                        t[(size_t)j * side + i] = a / (float)n;
                    }
                }
                soft_h.swap(t);
            }
        }
    }
    auto d = std::make_shared<Design>(*design_);
    std::unordered_map<int64_t, std::shared_ptr<DesignTile>> touched;
    for (int j = -rn; j <= rn; ++j) {
        for (int i = -rn; i <= rn; ++i) {
            const float nx = (float)((cx + i) * DESIGN_G - x) * STUD, nz = (float)((cz + j) * DESIGN_G - z) * STUD;
            const float q = std::sqrt(nx * nx + nz * nz) / r;
            if (q >= 1.0f) {
                continue;
            }
            float k = sf <= 0.001f ? 1.0f : std::min(1.0f, (1.0f - q) / sf);
            k = k * k * (3.0f - 2.0f * k);
            const int gx = cx + i, gz = cz + j;
            const int tx = floor_to(gx, DESIGN_T), tz = floor_to(gz, DESIGN_T);
            const int64_t key = Design::key(tx, tz);
            std::shared_ptr<DesignTile> &t = touched[key];
            if (t == nullptr) {
                auto it = d->tiles.find(key);
                t = it != d->tiles.end() ? std::make_shared<DesignTile>(*it->second) : std::make_shared<DesignTile>();
            }
            const int o = (gz - tz * DESIGN_T) * DESIGN_T + (gx - tx * DESIGN_T);
            const float here = h.empty() ? 0.0f : h[(size_t)(j + m) * side + (i + m)];
            switch (op) {
                case RAISE:
                    t->h[o] = std::min(std::max(t->h[o] + (float)amount * k, -400.0f), 400.0f);
                    break;
                case SMOOTH:
                    t->h[o] += (soft_h[(size_t)(j + m) * side + (i + m)] - here) * k * std::min((float)amount, 1.0f);
                    break;
                case FLATTEN:
                    t->h[o] += ((float)amount - here) * k;
                    break;
                case BIOME:
                    if (k > 0.5f) {
                        t->biome[o] = (uint8_t)std::min(std::max(biome + 1, 0), 255);
                    }
                    break;
                case CAVES:
                    t->amount[o] = [&] {
                        const float was = t->amount[o] == 0 ? 1.0f : (float)(t->amount[o] - 1) / 32.0f;
                        const float now = was + ((float)amount - was) * k;
                        const int b = 1 + (int)std::lround(std::min(std::max(now, 0.0f), 4.0f) * 32.0f);
                        return (uint8_t)(b == 33 ? 0 : b);   // x1: as generated
                    }();
                    break;
                case CAVE_BIOME:
                    if (k > 0.5f) {
                        t->cave[o] = (uint8_t)std::min(std::max(biome + 1, 0), 255);
                    }
                    break;
                case ERASE:
                    t->h[o] *= 1.0f - k * std::min((float)amount, 1.0f);
                    if (std::fabs(t->h[o]) < 0.05f) {
                        t->h[o] = 0.0f;
                    }
                    if (k > 0.5f) {
                        t->biome[o] = t->cave[o] = t->amount[o] = 0;
                    }
                    break;
                default:
                    break;
            }
        }
    }
    static const DesignTile BLANK;
    for (auto &e : touched) {
        // A tile back to nothing is no tile.
        if (std::memcmp(e.second.get(), &BLANK, sizeof(DesignTile)) == 0) {
            d->tiles.erase(e.first);
        } else {
            d->tiles[e.first] = e.second;
        }
    }
    publish(d, op != CAVES && op != CAVE_BIOME);
    return Rect2i((cx - rn) * DESIGN_G, (cz - rn) * DESIGN_G, (2 * rn + 1) * DESIGN_G, (2 * rn + 1) * DESIGN_G);
}

PackedByteArray WorldPreview::map(int cx, int cz, int w, int h, int step, int mode, double depth_m) const {
    PackedByteArray out;
    w = std::min(std::max(w, 1), 2048);
    h = std::min(std::max(h, 1), 2048);
    step = std::max(step, 1);
    out.resize((int64_t)w * h * 3);
    const std::shared_ptr<const World> wd = get();
    const GenScope scope(wd->mark, step > 32);
    preview_map(wd->p, wd->seed, cx, cz, w, h, step, mode, (float)depth_m, out.ptrw());
    return out;
}

PackedInt32Array WorldPreview::tops(int x0, int z0, int step, int nx, int nz) const {
    PackedInt32Array out;
    out.resize((int64_t)nx * nz);
    int32_t *o = out.ptrw();
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark);
    for (int j = 0; j < nz; ++j) {
        for (int i = 0; i < nx; ++i) {
            o[(size_t)j * nx + i] = plain_column(w->p, w->seed, x0 + i * step, z0 + j * step).sb;
        }
    }
    return out;
}

bool WorldPreview::wet(int x0, int z0, int step, int nx, int nz) const {
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark);
    for (int j = 0; j < nz; ++j) {
        for (int i = 0; i < nx; ++i) {
            if (standing_water(w->p, w->seed, x0 + i * step, z0 + j * step)) {
                return true;
            }
        }
    }
    return false;
}

PackedByteArray WorldPreview::block(int x0, int z0, int step, int nx, int top_b, int step_b, int ny, int row0,
        int row1) const {
    PackedByteArray out;
    const int rows = std::max(row1 - row0, 0);
    out.resize((int64_t)rows * ny * nx * 4);
    out.fill(0);
    uint8_t *o = out.ptrw();
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark);
    for (int j = 0; j < rows; ++j) {
        for (int i = 0; i < nx; ++i) {
            int x = x0 + i * step, z = z0 + (row0 + j) * step;
            BColumn c = biome_column(w->p, w->seed, x, z);
            // A bridge is thinner than a cell: any of it in the cell is it.
            const bool span = w->p.design != nullptr && w->p.design->span_near_rect(x, z, x + step, z + step);
            for (int q = 0; span && c.span == 0 && q < 16; ++q) {
                const int sx = x + (q % 4) * step / 4, sz = z + (q / 4) * step / 4;
                if (w->p.design->span_near(sx, sz)) {
                    const BColumn s = biome_column(w->p, w->seed, sx, sz);
                    if (s.span > 0) {
                        c = s;
                        x = sx;
                        z = sz;
                    }
                }
            }
            for (int k = 0; k < ny; ++k) {
                uint8_t *q = o + (((size_t)j * ny + k) * nx + i) * 4;
                // The cell's courses are (yb - step_b, yb]: its top one, except
                // where the ground's own top is inside it -- the grass shows.
                int yb = top_b - k * step_b;
                if (yb > c.sb && yb - step_b < c.sb && !(c.river != INT_MIN && yb - step_b < c.river)) {
                    yb = c.sb;
                }
                if (c.span > 0) {   // its deck, not the rail over it
                    if (c.sky_hi[0] <= yb && c.sky_hi[0] > yb - step_b) {
                        yb = c.sky_hi[0];
                    }
                }
                q[3] = (uint8_t)preview_cell(w->p, c, w->seed, x, yb, z, q);
            }
        }
    }
    return out;
}

double WorldPreview::cave_share(int x, int z, double r_m) const {
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark);
    const float r = std::min(std::max((float)r_m, 2.0f), 2000.0f) * 0.7f / STUD;
    int64_t all = 0, open = 0;
    for (int j = 0; j < 14; ++j) {
        for (int i = 0; i < 14; ++i) {
            const int cx = x + (int)(((float)i - 6.5f) / 7.0f * r), cz = z + (int)(((float)j - 6.5f) / 7.0f * r);
            const BColumn c = biome_column(w->p, w->seed, cx, cz);
            for (int yb = c.sb - 8; yb > c.sb - brick_of(100.0f); yb -= 5) {
                uint8_t rgb[3];
                const int k = preview_cell(w->p, c, w->seed, cx, yb, cz, rgb);
                ++all;
                open += k >= PV_CAVE || k == PV_CAVE_WATER;
            }
        }
    }
    return all > 0 ? (double)open / (double)all : 0.0;
}

Dictionary WorldPreview::pick(PackedByteArray cells, Vector3i dims, Vector3 cm, Vector3 o, Vector3 d, Vector3i lo,
        Vector3i hi, bool xray, int shown) {
    Dictionary out;
    if (cells.size() != (int64_t)dims.x * dims.y * dims.z * 4) {
        return out;
    }
    lo = lo.clamp(Vector3i(), dims);
    hi = hi.clamp(Vector3i(), dims);
    double t0 = -1e30, t1 = 1e30;
    int c[3], st[3];
    double tm[3], td[3];
    int axis = 1;
    for (int a = 0; a < 3; ++a) {
        const double da = std::fabs((double)d[a]) < 1e-9 ? 1e-9 : (double)d[a];
        double q = ((double)lo[a] * cm[a] - o[a]) / da, r = ((double)hi[a] * cm[a] - o[a]) / da;
        if (q > r) {
            std::swap(q, r);
        }
        if (q > t0) {
            t0 = q;
            axis = a;
        }
        t1 = std::min(t1, r);
    }
    if (t0 >= t1) {
        return out;
    }
    for (int a = 0; a < 3; ++a) {
        const double da = std::fabs((double)d[a]) < 1e-9 ? 1e-9 : (double)d[a];
        const double p = o[a] + da * (t0 + 1e-4);
        c[a] = std::min(std::max((int)std::floor(p / cm[a]), lo[a]), hi[a] - 1);
        st[a] = da > 0 ? 1 : -1;
        tm[a] = ((double)(c[a] + (da > 0 ? 1 : 0)) * cm[a] - o[a]) / da;
        td[a] = cm[a] / std::fabs(da);
    }
    const uint8_t *s = cells.ptr();
    double t = t0;
    for (;;) {
        const int kind = s[(((int64_t)c[2] * dims.y + c[1]) * dims.x + c[0]) * 4 + 3];
        const bool on = kind >= PV_CAVE && ((shown >> (kind - PV_CAVE)) & 1);
        if (xray ? (on || kind == PV_BUILDING || kind == PV_CAVE_WATER) : (kind != PV_SKY && kind < PV_CAVE)) {
            out["pos"] = o + d * (real_t)t;
            out["cell"] = Vector3i(c[0], c[1], c[2]);
            out["kind"] = kind;
            out["axis"] = axis;
            return out;
        }
        const int a = tm[0] < tm[1] ? (tm[0] < tm[2] ? 0 : 2) : (tm[1] < tm[2] ? 1 : 2);
        t = tm[a];
        axis = a;
        c[a] += st[a];
        tm[a] += td[a];
        if (c[a] < lo[a] || c[a] >= hi[a]) {
            return out;
        }
    }
}

PackedByteArray WorldPreview::paste(PackedByteArray cells, Vector3i dims, PackedByteArray part, Vector3i at, Vector3i ps) {
    if (part.size() != (int64_t)ps.x * ps.y * ps.z * 4 || cells.size() != (int64_t)dims.x * dims.y * dims.z * 4
            || at.x < 0 || at.y < 0 || at.z < 0 || at.x + ps.x > dims.x || at.y + ps.y > dims.y || at.z + ps.z > dims.z) {
        return cells;
    }
    uint8_t *o = cells.ptrw();
    const uint8_t *s = part.ptr();
    for (int z = 0; z < ps.z; ++z) {
        for (int y = 0; y < ps.y; ++y) {
            std::memcpy(o + (((int64_t)(at.z + z) * dims.y + at.y + y) * dims.x + at.x) * 4,
                    s + ((int64_t)z * ps.y + y) * ps.x * 4, (size_t)ps.x * 4);
        }
    }
    return cells;
}

Dictionary WorldPreview::column(int x, int z) const {
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark);
    const BColumn c = biome_column(w->p, w->seed, x, z);
    Dictionary d;
    const float sea = w->p.sea_m;
    d["top_b"] = c.sb;
    d["height_m"] = (float)(c.sb + 1) * BRICK - sea;
    d["biome"] = c.biome;
    d["basin"] = c.basin;
    d["river"] = c.river != INT_MIN;
    d["trail"] = c.trail;
    d["caves"] = c.dcaves;
    Array ids;
    for (int depth = 5; depth <= 120; depth += 5) {
        const int id = cave_biome_at(w->p, c, w->seed, x, c.sb - brick_of((float)depth), z);
        if (id >= 0 && !ids.has(id)) {
            ids.push_back(id);
        }
    }
    d["cave_biomes"] = ids;
    return d;
}

PackedColorArray WorldPreview::cave_colours() const {
    PackedColorArray out;
    const std::shared_ptr<const World> w = get();
    for (int i = -1; i < (int)w->p.cave_biomes.size(); ++i) {
        out.push_back(cave_biome_colour(w->p, i));
    }
    return out;
}

// --- trails ---------------------------------------------------------------------------

namespace {
/// A column as a trail sees it.
enum Way : uint8_t { W_UNKNOWN = 0, W_OPEN, W_FORD, W_SHUT, W_TOWN };
inline bool no_way(uint8_t w) { return w >= W_SHUT; }
struct Step {
    float h = 0.0f;
    uint8_t way = W_UNKNOWN;
};
Step look(const GenParams &p, uint32_t seed, int x, int z) {
    const BColumn c = plain_column(p, seed, x, z);
    Step s;
    s.h = ((float)c.sb + 0.5f) * BRICK;
    s.way = W_OPEN;
    if (c.basin && c.sb < brick_of(p.sea_m) - 1) {
        s.way = W_SHUT;   // the sea
    } else if (c.pond) {
        s.way = W_SHUT;   // a lake: round it, not through its shallows
        s.h = ((float)c.river + 0.5f) * BRICK;
    } else if (c.river != INT_MIN) {
        s.way = c.river - c.sb <= 3 ? W_FORD : W_SHUT;
        s.h = ((float)c.river - 0.5f) * BRICK;
    } else if (c.lake && !c.chan && lake_level_at(p, seed, x, z) != INT_MIN) {
        s.way = W_SHUT;
    }
    return s;
}
}

Dictionary WorldPreview::route(Vector2i from, int from_r, Vector2i to, int to_r, Array blocked, double bridge_m) const {
    Dictionary out;
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark);
    // A trail already designed there is ground like any other: it is joined.
    const float dist = Vector2(from).distance_to(Vector2(to));
    const int pad = 200 + (int)(dist * 0.45f) + std::max(from_r, to_r);
    const int lo_x = std::min(from.x, to.x) - pad, hi_x = std::max(from.x, to.x) + pad;
    const int lo_z = std::min(from.y, to.y) - pad, hi_z = std::max(from.y, to.y) + pad;
    int g = 8;
    while (((int64_t)(hi_x - lo_x) / g) * ((hi_z - lo_z) / g) > 700000) {
        g *= 2;
    }
    const int x0 = floor_to(lo_x, g), z0 = floor_to(lo_z, g);
    const int nx = floor_to(hi_x, g) - x0 + 1, nz = floor_to(hi_z, g) - z0 + 1;
    const size_t n = (size_t)nx * nz;
    std::vector<Step> cell(n);
    std::vector<float> cost(n, 1e30f);
    std::vector<int32_t> came(n, -1);
    std::vector<uint8_t> over(n, 0);   // reached by a bridge
    std::vector<Rect2i> shut;
    for (int i = 0; i < blocked.size(); ++i) {
        shut.push_back(Rect2i(blocked[i]).grow(g / 2 + 2));
    }
    auto at = [&](int i) -> Step & {
        Step &s = cell[(size_t)i];
        if (s.way == W_UNKNOWN) {
            const int x = (x0 + i % nx) * g, z = (z0 + i / nx) * g;
            s = look(w->p, w->seed, x, z);
            for (const Rect2i &r : shut) {
                if (r.has_point(Vector2i(x, z))) {
                    s.way = W_TOWN;
                    break;
                }
            }
        }
        return s;
    };
    const float gm = (float)g * STUD;
    auto left = [&](int i) {
        const float dx = (float)((x0 + i % nx) * g - to.x), dz = (float)((z0 + i / nx) * g - to.y);
        return std::max(0.0f, std::sqrt(dx * dx + dz * dz) - (float)to_r) * STUD;
    };
    using QE = std::pair<float, int>;
    std::priority_queue<QE, std::vector<QE>, std::greater<QE>> q;
    const int fr = std::max(from_r / g, 0) + 1;
    const int fx = floor_to(from.x, g) - x0, fz = floor_to(from.y, g) - z0;
    for (int j = -fr; j <= fr; ++j) {
        for (int i = -fr; i <= fr; ++i) {
            const int cx = fx + i, cz = fz + j;
            if (cx < 0 || cz < 0 || cx >= nx || cz >= nz || i * i + j * j > fr * fr + 1) {
                continue;
            }
            const int id = cz * nx + cx;
            if (!no_way(at(id).way) && (bridge_m <= 0.0 || at(id).way == W_OPEN)) {
                cost[(size_t)id] = std::sqrt((float)(i * i + j * j)) * gm * 0.5f;
                q.push(QE(cost[(size_t)id] + left(id), id));
            }
        }
    }
    int best = -1, goal = -1;
    float best_left = 1e30f;
    while (!q.empty()) {
        const int c = q.top().second;
        const float f = q.top().first;
        q.pop();
        const float l = left(c);
        if (f > cost[(size_t)c] + l + 1e-3f) {
            continue;
        }
        if (l < best_left) {
            best_left = l;
            best = c;
        }
        if (l <= gm * 0.75f && (bridge_m <= 0.0 || at(c).way == W_OPEN)) {
            goal = c;
            break;
        }
        const int cx = c % nx, cz = c / nx;
        const Step a = at(c);
        for (int k = 0; k < 8; ++k) {
            static const int DX[8] = { 1, -1, 0, 0, 1, 1, -1, -1 }, DZ[8] = { 0, 0, 1, -1, 1, -1, 1, -1 };
            const int ex = cx + DX[k], ez = cz + DZ[k];
            if (ex < 0 || ez < 0 || ex >= nx || ez >= nz) {
                continue;
            }
            const int e = ez * nx + ex;
            const Step b = at(e);
            const float d = gm * (k < 4 ? 1.0f : 1.41421f);
            const float grade = std::fabs(b.h - a.h) / d;
            if (bridge_m > 0.0 && a.way == W_OPEN && b.way != W_TOWN
                    && (b.way != W_OPEN || (b.h < a.h && grade > 0.6f))) {
                // OVER IT: water or a gap, to the first good ground beyond.
                for (int j = 2; (float)j * d <= (float)bridge_m; ++j) {
                    const int fx2 = cx + DX[k] * j, fz2 = cz + DZ[k] * j;
                    if (fx2 < 0 || fz2 < 0 || fx2 >= nx || fz2 >= nz) {
                        break;
                    }
                    const int o = fz2 * nx + fx2;
                    const Step f2 = at(o);
                    if (f2.way == W_TOWN || f2.h > a.h + (float)j * d * 0.25f + 0.5f) {
                        break;   // ground in its way
                    }
                    if (f2.way != W_OPEN || f2.h < a.h - (float)j * d * 0.22f) {
                        continue;
                    }
                    const float nb = cost[(size_t)c] + (float)j * d * 2.5f + 22.0f;
                    if (nb < cost[(size_t)o]) {
                        cost[(size_t)o] = nb;
                        came[(size_t)o] = c;
                        over[(size_t)o] = 1;
                        q.push(QE(nb + left(o), o));
                    }
                    break;
                }
            }
            if (no_way(b.way)) {
                continue;
            }
            float t = d * (1.0f + std::max(0.0f, grade - 0.10f) * 10.0f + std::max(0.0f, grade - 0.45f) * 60.0f);
            if (b.way == W_FORD) {
                t += d * (bridge_m > 0.0 ? 40.0f : 6.0f);
            }
            const float nc = cost[(size_t)c] + t;
            if (nc < cost[(size_t)e]) {
                cost[(size_t)e] = nc;
                came[(size_t)e] = c;
                over[(size_t)e] = 0;
                q.push(QE(nc + left(e), e));
            }
        }
    }
    if (goal < 0 && best >= 0 && best_left <= gm * 0.75f) {
        goal = best;   // (asked to end in the water: it does)
    }
    const int end = goal >= 0 ? goal : best;
    out["ok"] = goal >= 0;
    PackedInt32Array pts;
    if (end < 0) {
        out["why"] = "its start is in water or a building";
        out["pts"] = pts;
        return out;
    }
    if (goal < 0) {
        out["why"] = "water in the way: no dry way round within reach";
    }
    std::vector<int> way;
    for (int c = end; c >= 0; c = came[(size_t)c]) {
        way.push_back(c);
    }
    std::reverse(way.begin(), way.end());
    std::vector<Vector2> v;
    std::vector<uint8_t> fixed(way.size(), 0);
    PackedInt32Array bridges;   // the points a bridge goes on from
    for (size_t i = 0; i < way.size(); ++i) {
        const int c = way[i];
        v.push_back(Vector2((float)((x0 + c % nx) * g), (float)((z0 + c / nx) * g)));
        if (i > 0 && over[(size_t)c] != 0) {
            bridges.push_back((int)i - 1);
            fixed[i] = fixed[i - 1] = 1;
        }
    }
    out["bridges"] = bridges;
    // The grid's corners rounded off, never into what the way went round.
    for (int pass = 0; pass < 4; ++pass) {
        std::vector<Vector2> s = v;
        for (size_t i = 1; i + 1 < v.size(); ++i) {
            if (fixed[i] != 0) {
                continue;
            }
            const Vector2 m = (v[i - 1] + v[i] * 2.0f + v[i + 1]) * 0.25f;
            const int cx = floor_to((int)std::lround(m.x) + g / 2, g) - x0, cz = floor_to((int)std::lround(m.y) + g / 2, g) - z0;
            if (cx >= 0 && cz >= 0 && cx < nx && cz < nz && !no_way(at(cz * nx + cx).way)) {
                s[i] = m;
            }
        }
        v.swap(s);
    }
    for (const Vector2 &m : v) {
        pts.push_back((int)std::lround(m.x));
        pts.push_back((int)std::lround(m.y));
    }
    out["pts"] = pts;
    out["grid"] = g;
    return out;
}

Dictionary WorldPreview::trail_profile(PackedInt32Array pts, PackedInt32Array bridges) const {
    Dictionary out;
    const std::shared_ptr<const World> held = get();
    // Over the ground WITHOUT the trails: a trail's height never comes from
    // its own bed.
    World w = *held;
    if (w.p.design != nullptr && !w.p.design->trails.empty()) {
        auto d = std::make_shared<Design>(*w.p.design);
        d->trails.clear();
        d->index();
        w.p.design = d->empty() ? nullptr : d;
        gen_params_renew(w.p);
        w.mark = new_preview_mark();
    }
    const GenScope scope(w.mark);
    const int n = (int)pts.size() / 2;
    std::vector<float> h((size_t)n), len((size_t)n, 0.0f);
    std::vector<Step> s((size_t)n);
    float total = 0.0f;
    for (int i = 0; i < n; ++i) {
        s[(size_t)i] = look(w.p, w.seed, pts[i * 2], pts[i * 2 + 1]);
        h[(size_t)i] = s[(size_t)i].h;
        if (i > 0) {
            const float dx = (float)(pts[i * 2] - pts[i * 2 - 2]), dz = (float)(pts[i * 2 + 1] - pts[i * 2 - 1]);
            len[(size_t)i] = std::max(std::sqrt(dx * dx + dz * dz) * STUD, 0.1f);
            total += len[(size_t)i];
        }
    }
    for (int pass = 0; pass < 6; ++pass) {
        std::vector<float> t = h;
        for (int i = 1; i + 1 < n; ++i) {
            if (s[(size_t)i].way != W_FORD) {
                t[(size_t)i] = (h[(size_t)i - 1] + 2.0f * h[(size_t)i] + h[(size_t)i + 1]) * 0.25f;
            }
        }
        h.swap(t);
    }
    // A bridge's ends stand clear of what it crosses.
    std::vector<uint8_t> spans((size_t)n, 0);
    for (int b = 0; b < bridges.size(); ++b) {
        const int i = bridges[b];
        if (i < 0 || i + 1 >= n) {
            continue;
        }
        spans[(size_t)i] = 1;
        float water = -1e9f;
        for (int k = 1; k < 16; ++k) {
            const int x = pts[i * 2] + (pts[i * 2 + 2] - pts[i * 2]) * k / 16, z = pts[i * 2 + 1] + (pts[i * 2 + 3] - pts[i * 2 + 1]) * k / 16;
            const BColumn c = plain_column(w.p, w.seed, x, z);
            if (c.river != INT_MIN) {
                water = std::max(water, (float)(c.river + 1) * BRICK);
            } else if (c.basin) {
                water = std::max(water, w.p.sea_m);
            }
        }
        h[(size_t)i] = std::max(h[(size_t)i], water + 1.1f);
        h[(size_t)i + 1] = std::max(h[(size_t)i + 1], water + 1.1f);
    }
    // No steeper than a course every 1.2 m: half taken by cutting the high
    // side, half by banking the low one.
    constexpr float MAX_GRADE = 0.35f;
    std::vector<float> lo = h, hi = h;
    for (int i = 1; i < n; ++i) {
        lo[(size_t)i] = std::min(lo[(size_t)i], lo[(size_t)i - 1] + MAX_GRADE * len[(size_t)i]);
        hi[(size_t)i] = std::max(hi[(size_t)i], hi[(size_t)i - 1] - MAX_GRADE * len[(size_t)i]);
    }
    for (int i = n - 2; i >= 0; --i) {
        lo[(size_t)i] = std::min(lo[(size_t)i], lo[(size_t)i + 1] + MAX_GRADE * len[(size_t)i + 1]);
        hi[(size_t)i] = std::max(hi[(size_t)i], hi[(size_t)i + 1] - MAX_GRADE * len[(size_t)i + 1]);
    }
    PackedFloat32Array ho, cut;
    Array bad;
    float grade = 0.0f;
    int fords = 0;
    float prev = 0.0f;
    for (int i = 0; i < n; ++i) {
        const Step &a = s[(size_t)i];
        const float v = (lo[(size_t)i] + hi[(size_t)i]) * 0.5f;
        ho.push_back(v);
        cut.push_back(v - a.h);
        if (i > 0) {
            grade = std::max(grade, std::fabs(v - prev) / len[(size_t)i]);
        }
        prev = v;
        const char *why = nullptr;
        if (i > 0 && spans[(size_t)i - 1] != 0 && std::fabs(v - ho[i - 1]) / len[(size_t)i] > 0.6f) {
            why = "steep bridge";
        }
        if (a.way == W_SHUT) {
            why = "deep water";
        } else if (std::fabs(v - a.h) > 8.0f) {
            why = "cliff";
        }
        if (a.way == W_FORD && (i == 0 || s[(size_t)i - 1].way != W_FORD)) {
            ++fords;
        }
        if (why != nullptr) {
            Array e;
            e.push_back(i);
            e.push_back(String(why));
            bad.push_back(e);
        }
    }
    out["h"] = ho;
    out["cut"] = cut;
    out["bad"] = bad;
    out["grade"] = grade;
    out["length_m"] = total;
    out["fords"] = fords;
    out["bridges"] = (int)bridges.size();
    return out;
}

// --- stamps, ways in and out ------------------------------------------------------------

Dictionary WorldPreview::grab(int x, int z, double r_m) const {
    Dictionary out;
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark, true);
    const int rn = (int)std::ceil(std::min(std::max((float)r_m, 3.0f), 400.0f) / (STUD * DESIGN_G));
    const int n = 2 * rn + 1;
    const int cx = floor_to(x + DESIGN_G / 2, DESIGN_G), cz = floor_to(z + DESIGN_G / 2, DESIGN_G);
    PackedFloat32Array h, amount;
    PackedByteArray biome, cave;
    for (int j = -rn; j <= rn; ++j) {
        for (int i = -rn; i <= rn; ++i) {
            const int sx = (cx + i) * DESIGN_G, sz = (cz + j) * DESIGN_G;
            h.push_back(base_ground_m(w->p, w->seed, sx, sz) - w->p.sea_m);
            const DesignAt a = w->p.design != nullptr ? w->p.design->at(sx, sz) : DesignAt();
            biome.push_back((uint8_t)(a.biome + 1));
            cave.push_back((uint8_t)(a.cave_biome + 1));
            amount.push_back(a.caves);
        }
    }
    out["n"] = n;
    out["x"] = cx * DESIGN_G;
    out["z"] = cz * DESIGN_G;
    out["y"] = h[(int64_t)rn * n + rn];
    out["h"] = h;
    out["biome"] = biome;
    out["cave"] = cave;
    out["amount"] = amount;
    return out;
}

void WorldPreview::stamp(Dictionary piece, int x, int z, int turns, bool flip, double dy) {
    const int n = piece.get("n", 0);
    const PackedFloat32Array h = piece.get("h", PackedFloat32Array()), amount = piece.get("amount", PackedFloat32Array());
    const PackedByteArray biome = piece.get("biome", PackedByteArray()), cave = piece.get("cave", PackedByteArray());
    const int64_t all = (int64_t)n * n;
    if (n < 3 || (n & 1) == 0 || n > 1001 || h.size() != all || amount.size() != all || biome.size() != all || cave.size() != all) {
        return;
    }
    const int rn = n / 2, cx = floor_to(x + DESIGN_G / 2, DESIGN_G), cz = floor_to(z + DESIGN_G / 2, DESIGN_G);
    const int biomes = (int)biome_names().size(), caves = (int)cave_biome_names().size();
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark, true);
    auto d = std::make_shared<Design>(*design_);
    std::unordered_map<int64_t, std::shared_ptr<DesignTile>> touched;
    for (int j = -rn; j <= rn; ++j) {
        for (int i = -rn; i <= rn; ++i) {
            const float q = std::sqrt((float)(i * i + j * j)) / (float)rn;
            if (q >= 1.0f) {
                continue;
            }
            float k = std::min(1.0f, (1.0f - q) / 0.35f);
            k = k * k * (3.0f - 2.0f * k);
            // Where this node was in the piece: turned back, then flipped back.
            int a = i, b = j;
            for (int t = 0; t < (turns & 3); ++t) {
                const int o = a;
                a = b;
                b = -o;
            }
            if (flip) {
                a = -a;
            }
            const int64_t s = (int64_t)(b + rn) * n + (a + rn);
            const int gx = cx + i, gz = cz + j;
            const int tx = floor_to(gx, DESIGN_T), tz = floor_to(gz, DESIGN_T);
            const int64_t key = Design::key(tx, tz);
            std::shared_ptr<DesignTile> &t = touched[key];
            if (t == nullptr) {
                auto it = d->tiles.find(key);
                t = it != d->tiles.end() ? std::make_shared<DesignTile>(*it->second) : std::make_shared<DesignTile>();
            }
            const int o = (gz - tz * DESIGN_T) * DESIGN_T + (gx - tx * DESIGN_T);
            const float here = base_ground_m(w->p, w->seed, gx * DESIGN_G, gz * DESIGN_G) - w->p.sea_m;
            if (std::isfinite(h[s])) {
                t->h[o] = std::min(std::max(t->h[o] + (h[s] + (float)dy - here) * k, -400.0f), 400.0f);
            }
            if (k > 0.5f) {
                if (biome[s] > 0 && biome[s] <= biomes) {
                    t->biome[o] = biome[s];
                }
                if (cave[s] > 0 && cave[s] <= caves) {
                    t->cave[o] = cave[s];
                }
                const int am = 1 + (int)std::lround(std::min(std::max(amount[s], 0.0f), 4.0f) * 32.0f);
                if (am != 33) {
                    t->amount[o] = (uint8_t)am;
                }
            }
        }
    }
    for (auto &e : touched) {
        d->tiles[e.first] = e.second;
    }
    publish(d);
}

namespace {
/// A world's cells as a body meets them (inside a GenScope).
struct Cells {
    const GenParams &p;
    uint32_t seed;
    int sea;   ///< the first course over the sea
    Cells(const GenParams &gp, uint32_t s) : p(gp), seed(s), sea((int)std::llround(gp.sea_m / BRICK)) {}
    enum Kind { AIR = 0, WATER, ROCK };
    BColumn column(int x, int z) const { return biome_column(p, seed, x, z); }
    Kind at(const BColumn &c, int x, int yb, int z) const {
        uint8_t rgb[3];
        const int k = preview_cell(p, c, seed, x, yb, z, rgb);
        if (k == PV_WATER || k == PV_CAVE_WATER) {
            return WATER;
        }
        if (k == PV_SKY || k >= PV_CAVE) {
            return p.water && c.sb + 1 < sea && yb > c.sb && yb < sea ? WATER : AIR;
        }
        return ROCK;
    }
    /// Room for a walker with its feet in course yb (4 courses of air, a floor
    /// of rock or water under it).
    bool stand(const BColumn &c, int x, int yb, int z) const {
        for (int k = 0; k < 4; ++k) {
            if (at(c, x, yb + k, z) != AIR) {
                return false;
            }
        }
        return at(c, x, yb - 1, z) != AIR;
    }
};
}

Dictionary WorldPreview::way_in(Vector3 at) const {
    Dictionary out;
    out["ok"] = false;
    out["seen"] = 0;
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark);
    const Cells cells(w->p, w->seed);
    const int x0 = (int)std::floor(at.x) & ~1, z0 = (int)std::floor(at.z) & ~1, y0 = brick_of(at.y);
    // Down to a floor, from the place or the open air nearest it.
    int start = INT_MIN, sx = x0, sz = z0;
    for (int ring = 0; ring <= 4 && start == INT_MIN; ++ring) {
        for (int k = 0; k < 9 && start == INT_MIN; ++k) {
            sx = x0 + (k % 3 - 1) * ring * 4;
            sz = z0 + (k / 3 - 1) * ring * 4;
            const BColumn c = cells.column(sx, sz);
            for (int yb = y0 + ring; yb > y0 - 90; --yb) {
                if (cells.stand(c, sx, yb, sz)) {
                    start = yb;
                    break;
                }
                if (yb < y0 - 6 && cells.at(c, sx, yb, sz) == Cells::ROCK) {
                    break;
                }
            }
        }
    }
    if (start == INT_MIN) {
        return out;
    }
    struct N { int x, y, z; };
    std::vector<N> q{ N{ sx, start, sz } };
    std::unordered_map<int64_t, uint8_t> seen;
    auto key = [&](int x, int y, int z) {
        return ((int64_t)((x - sx) / 2 + 100000) << 40) ^ ((int64_t)((z - sz) / 2 + 100000) << 18) ^ (int64_t)(y - start + 100000);
    };
    seen[key(sx, start, sz)] = 1;
    for (size_t i = 0; i < q.size() && q.size() < 30000; ++i) {
        const N a = q[i];
        const BColumn ca = cells.column(a.x, a.z);
        if (a.y > ca.sb + ca.amp && a.y > cells.sea - 1) {
            out["ok"] = true;
            out["seen"] = (int)i;
            out["at"] = Vector2i(a.x, a.z);
            return out;
        }
        static const int DX[4] = { 2, -2, 0, 0 }, DZ[4] = { 0, 0, 2, -2 };
        for (int k = 0; k < 4; ++k) {
            const int x = a.x + DX[k], z = a.z + DZ[k];
            const BColumn c = cells.column(x, z);
            for (int y = a.y + 2; y >= a.y - 8; --y) {
                if (!cells.stand(c, x, y, z)) {
                    continue;
                }
                if (seen.emplace(key(x, y, z), 1).second) {
                    q.push_back(N{ x, y, z });
                }
                break;
            }
        }
    }
    out["seen"] = (int)q.size();
    return out;
}

PackedFloat32Array WorldPreview::way_out(Vector3 at) const {
    PackedFloat32Array out;
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark);
    const float sea = w->p.sea_m;
    float best = 1e9f, bx = 0.0f, bz = 0.0f, by = 0.0f;
    for (int k = 0; k < 32; ++k) {
        const float a = (float)k / 32.0f * 6.2831853f;
        for (float s = 4.0f; s < std::min(best, 200.0f); s += 1.5f) {
            const float x = at.x + std::cos(a) * s / STUD, z = at.z + std::sin(a) * s / STUD;
            const BColumn c = biome_column(w->p, w->seed, (int)std::floor(x), (int)std::floor(z));
            const float top = (float)(c.sb + 1) * BRICK, y = at.y + 0.42f * s;
            if (top > y) {
                continue;
            }
            if (c.basin || c.river != INT_MIN || c.lake || c.trail || top < sea + 0.6f) {
                break;
            }
            best = s;
            bx = x;
            bz = z;
            by = top;
            break;
        }
    }
    if (best < 1e8f) {
        for (const float v : { (float)at.x, (float)at.z, (float)at.y, bx, bz, by + 0.8f }) {
            out.push_back(v);
        }
    }
    return out;
}

Dictionary WorldPreview::boat_way(int x, int z, double width_m, double high_m, double deep_m) const {
    Dictionary out;
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark);
    const Cells cells(w->p, w->seed);
    const int up = std::max(1, (int)std::ceil(high_m / BRICK)), down = std::max(1, (int)std::ceil(deep_m / BRICK));
    const int half = std::max(1, (int)std::lround(width_m * 0.5 / STUD));
    std::unordered_map<int64_t, uint8_t> open;   // 1 shut, 2 open, 3 open sea
    auto column = [&](int cx, int cz) -> int {
        uint8_t &o = open[Design::key(cx, cz)];
        if (o == 0) {
            o = 1;
            const BColumn c = cells.column(cx, cz);
            const bool open_sea = c.sb < cells.sea - down - 1 && c.sky_n == 0;
            bool ok = true;
            for (int y = cells.sea - down; ok && !open_sea && y < cells.sea; ++y) {
                ok = cells.at(c, cx, y, cz) == Cells::WATER;
            }
            for (int y = cells.sea; ok && !open_sea && y < cells.sea + up; ++y) {
                ok = cells.at(c, cx, y, cz) == Cells::AIR;
            }
            o = !ok ? 1 : open_sea ? 3 : 2;
        }
        return o;
    };
    auto fits = [&](int cx, int cz) -> int {
        int kind = column(cx, cz);
        for (int k = 0; kind > 1 && k < 8; ++k) {
            static const float C[8] = { 1, 0.707f, 0, -0.707f, -1, -0.707f, 0, 0.707f }, S[8] = { 0, 0.707f, 1, 0.707f, 0, -0.707f, -1, -0.707f };
            kind = std::min(kind, column(cx + (int)std::lround(C[k] * half), cz + (int)std::lround(S[k] * half)));
        }
        return kind;
    };
    out["ok"] = false;
    constexpr int G = 3;
    // From the nearest place it fits to where it was put.
    int bx = 0, bz = 0;
    bool found = false;
    for (int r = 0; r <= 10 && !found; ++r) {
        for (int k = 0; k < (r == 0 ? 1 : 8 * r) && !found; ++k) {
            const float a = r == 0 ? 0.0f : (float)k / (float)(8 * r) * 6.2831853f;
            bx = x + (int)std::lround(std::cos(a) * r * G);
            bz = z + (int)std::lround(std::sin(a) * r * G);
            found = fits(bx, bz) > 1;
        }
    }
    out["berth"] = found;
    out["at"] = Vector2i(x, z);
    if (!found) {
        return out;
    }
    std::vector<Vector2i> q{ Vector2i(bx, bz) };
    std::unordered_map<int64_t, uint8_t> seen{ { Design::key(0, 0), 1 } };
    float far = 0.0f;
    int deep = 0;   // places of open sea reached: a pit in the shelf is not it
    for (size_t i = 0; i < q.size() && q.size() < 20000; ++i) {
        const Vector2i a = q[i];
        const float d = Vector2(a - q[0]).length() * STUD;
        if (fits(a.x, a.y) == 3 && d > 6.0f && ++deep > 150) {
            out["ok"] = true;
            out["at"] = a;
            return out;
        }
        if (d > far) {
            far = d;
            out["at"] = a;
        }
        for (int k = 0; k < 4; ++k) {
            static const int DX[4] = { G, -G, 0, 0 }, DZ[4] = { 0, 0, G, -G };
            const Vector2i b(a.x + DX[k], a.y + DZ[k]);
            if (fits(b.x, b.y) > 1 && seen.emplace(Design::key((b.x - bx) / G, (b.y - bz) / G), 1).second) {
                q.push_back(b);
            }
        }
    }
    return out;
}

int WorldPreview::top_plate(int x, int z, bool islands) const {
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark);
    const BColumn c = biome_column(w->p, w->seed, x, z);
    const int from = islands || c.sky_n == 0 ? c.bound_p : std::min(c.ground_p, c.sky_lo[0] * 3 - 1);
    const int low = floor_to(c.low_p, 3) - 40;
    for (int yb = floor_to(from, 3); yb > low; --yb) {
        if (biome_cell(w->p, c, w->seed, x, yb, z) != 0) {
            return yb * 3 + 2;
        }
    }
    return low * 3 + 2;
}

double WorldPreview::roof_over(Vector3 at) const {
    const std::shared_ptr<const World> w = get();
    const GenScope scope(w->mark);
    const Cells cells(w->p, w->seed);
    const int x = (int)std::floor(at.x), z = (int)std::floor(at.z);
    const BColumn c = cells.column(x, z);
    int yb = brick_of(at.y);
    while (yb <= c.sb + c.amp && cells.at(c, x, yb, z) != Cells::ROCK) {
        ++yb;
    }
    int n = 0;
    while (yb <= c.sb + c.amp && cells.at(c, x, yb, z) == Cells::ROCK) {
        ++yb;
        ++n;
    }
    return (double)n * BRICK;
}

Array WorldPreview::moved_squares(const Ref<WorldPreview> &was, PackedByteArray records, int size) const {
    Array out;
    if (was.is_null() || size < 12) {
        return out;
    }
    constexpr int Q = 16;
    std::unordered_map<int64_t, Vector2i> held;
    const uint8_t *s = records.ptr();
    for (int64_t i = 0; i < records.size() / size; ++i) {
        int32_t v[3];
        std::memcpy(v, s + i * size, 12);
        const Vector2i q(floor_to(v[0], Q), floor_to(v[2], Q));
        held.emplace(Design::key(q.x, q.y), q);
    }
    for (const auto &e : held) {
        const int x = e.second.x * Q, z = e.second.y * Q;
        if (tops(x, z, 4, 5, 5) != was->tops(x, z, 4, 5, 5)) {
            out.push_back(Rect2i(x, z, Q, Q));
        }
    }
    return out;
}

PackedByteArray WorldPreview::drop_columns(PackedByteArray records, int size, Array rects) {
    PackedByteArray out;
    if (size < 12) {
        return records;
    }
    std::vector<Rect2i> rs;
    for (int i = 0; i < rects.size(); ++i) {
        rs.push_back(rects[i]);
    }
    const int64_t n = records.size() / size;
    out.resize(n * size);
    const uint8_t *s = records.ptr();
    uint8_t *o = out.ptrw();
    int64_t kept = 0;
    for (int64_t i = 0; i < n; ++i) {
        int32_t v[3];
        std::memcpy(v, s + i * size, 12);
        bool drop = false;
        for (const Rect2i &r : rs) {
            drop = drop || r.has_point(Vector2i(v[0], v[2]));
        }
        if (!drop) {
            std::memcpy(o + kept * size, s + i * size, (size_t)size);
            ++kept;
        }
    }
    out.resize(kept * size);
    return out;
}

PackedByteArray WorldPreview::drop_boxes(PackedByteArray records, int size, PackedInt32Array boxes) {
    PackedByteArray out;
    if (size < 12) {
        return records;
    }
    const int32_t *b = boxes.ptr();
    const int64_t m = boxes.size() / 6;
    const int64_t n = records.size() / size;
    out.resize(n * size);
    const uint8_t *s = records.ptr();
    uint8_t *o = out.ptrw();
    int64_t kept = 0;
    for (int64_t i = 0; i < n; ++i) {
        int32_t v[3];
        std::memcpy(v, s + i * size, 12);
        bool drop = false;
        for (int64_t k = 0; k < m && !drop; ++k) {
            const int32_t *q = b + k * 6;
            drop = v[0] >= q[0] && v[1] >= q[1] && v[2] >= q[2] && v[0] <= q[3] && v[1] <= q[4] && v[2] <= q[5];
        }
        if (!drop) {
            std::memcpy(o + kept * size, s + i * size, (size_t)size);
            ++kept;
        }
    }
    out.resize(kept * size);
    return out;
}

void WorldPreview::_bind_methods() {
    ClassDB::bind_static_method("WorldPreview", D_METHOD("drop_boxes", "records", "size", "boxes"),
            &WorldPreview::drop_boxes);
    ClassDB::bind_static_method("WorldPreview", D_METHOD("drop_columns", "records", "size", "rects"),
            &WorldPreview::drop_columns);
    ClassDB::bind_method(D_METHOD("set_world", "seed", "params", "design"), &WorldPreview::set_world);
    ClassDB::bind_method(D_METHOD("set_seed", "seed", "params"), &WorldPreview::set_seed);
    ClassDB::bind_method(D_METHOD("set_lists", "design"), &WorldPreview::set_lists);
    ClassDB::bind_method(D_METHOD("get_tiles"), &WorldPreview::get_tiles);
    ClassDB::bind_method(D_METHOD("tile_count"), &WorldPreview::tile_count);
    ClassDB::bind_method(D_METHOD("keep_tiles"), &WorldPreview::keep_tiles);
    ClassDB::bind_method(D_METHOD("keep_no_tiles"), &WorldPreview::keep_no_tiles);
    ClassDB::bind_method(D_METHOD("restore_tiles", "id"), &WorldPreview::restore_tiles);
    ClassDB::bind_method(D_METHOD("brush", "op", "x", "z", "r_m", "soft", "amount", "biome"), &WorldPreview::brush);
    ClassDB::bind_method(D_METHOD("map", "cx", "cz", "w", "h", "step", "mode", "depth_m"), &WorldPreview::map);
    ClassDB::bind_method(D_METHOD("tops", "x0", "z0", "step", "nx", "nz"), &WorldPreview::tops);
    ClassDB::bind_static_method("WorldPreview", D_METHOD("pick", "cells", "dims", "cell_m", "o", "d", "lo", "hi", "xray", "shown"),
            &WorldPreview::pick);
    ClassDB::bind_static_method("WorldPreview", D_METHOD("paste", "cells", "dims", "part", "at", "part_size"), &WorldPreview::paste);
    ClassDB::bind_method(D_METHOD("cave_share", "x", "z", "r_m"), &WorldPreview::cave_share);
    ClassDB::bind_method(D_METHOD("wet", "x0", "z0", "step", "nx", "nz"), &WorldPreview::wet);
    ClassDB::bind_method(D_METHOD("block", "x0", "z0", "step", "nx", "top_b", "step_b", "ny", "row0", "row1"),
            &WorldPreview::block);
    ClassDB::bind_method(D_METHOD("column", "x", "z"), &WorldPreview::column);
    ClassDB::bind_method(D_METHOD("cave_colours"), &WorldPreview::cave_colours);
    ClassDB::bind_method(D_METHOD("route", "from", "from_r", "to", "to_r", "blocked", "bridge_m"), &WorldPreview::route, DEFVAL(0.0));
    ClassDB::bind_method(D_METHOD("grab", "x", "z", "r_m"), &WorldPreview::grab);
    ClassDB::bind_method(D_METHOD("stamp", "piece", "x", "z", "turns", "flip", "dy"), &WorldPreview::stamp);
    ClassDB::bind_method(D_METHOD("way_in", "at"), &WorldPreview::way_in);
    ClassDB::bind_method(D_METHOD("way_out", "at"), &WorldPreview::way_out);
    ClassDB::bind_method(D_METHOD("boat_way", "x", "z", "width_m", "high_m", "deep_m"), &WorldPreview::boat_way);
    ClassDB::bind_method(D_METHOD("roof_over", "at"), &WorldPreview::roof_over);
    ClassDB::bind_method(D_METHOD("top_plate", "x", "z", "islands"), &WorldPreview::top_plate);
    ClassDB::bind_method(D_METHOD("moved_squares", "was", "records", "size"), &WorldPreview::moved_squares);
    ClassDB::bind_method(D_METHOD("trail_profile", "pts", "bridges"), &WorldPreview::trail_profile, DEFVAL(PackedInt32Array()));
    BIND_ENUM_CONSTANT(RAISE);
    BIND_ENUM_CONSTANT(SMOOTH);
    BIND_ENUM_CONSTANT(FLATTEN);
    BIND_ENUM_CONSTANT(BIOME);
    BIND_ENUM_CONSTANT(CAVES);
    BIND_ENUM_CONSTANT(CAVE_BIOME);
    BIND_ENUM_CONSTANT(ERASE);
}
