#include "world_design.h"
#include "brick_terrain.h"
#include "terrain_biomes.h"

#include <algorithm>
#include <cmath>
#include <cstring>

#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2i.hpp>

using namespace godot;

namespace brick {

namespace {
constexpr float DSTUD = 0.35f;
constexpr float FB = 256.0f;   ///< features' lookup buckets, metres
constexpr float LB = 32.0f;    ///< trail pieces' and tunnels'
constexpr float SHOULDER = 9.0f;   ///< a trail's widest shoulder, metres

inline int fdiv_i(int a, int b) { return a >= 0 ? a / b : -((-a + b - 1) / b); }
inline float clamp01(float v) { return v < 0.0f ? 0.0f : v > 1.0f ? 1.0f : v; }
inline float ease(float t) { return t * t * (3.0f - 2.0f * t); }

/// 1 in the middle, eased to 0 at the rim, over the outer `soft` of the radius.
inline float feature_weight(const DesignFeature &f, float fx, float fz) {
    const float dx = fx - f.x, dz = fz - f.z;
    const float d2 = dx * dx + dz * dz;
    if (d2 >= f.r * f.r) {
        return 0.0f;
    }
    const float d = std::sqrt(d2) / f.r;
    if (f.soft <= 0.001f) {
        return 1.0f;
    }
    return ease(clamp01((1.0f - d) / f.soft));
}

/// A patch of a biome or of caves: its edge wanders, so it is no circle.
inline float patch_weight(const DesignFeature &f, float fx, float fz) {
    const float w = std::max(f.r * 0.25f, 6.0f);
    const float push = f.soft * f.r * 0.35f;
    return feature_weight(f, fx + push * perlin2(fx / w, fz / w, f.salt + 11U),
            fz + push * perlin2(fx / w + 5.1f, fz / w - 2.7f, f.salt + 12U));
}

float line_point(const DesignLine &l, uint32_t s, float fx, float fz, float &t) {
    const float *a = &l.p[(size_t)s * 3], *b = a + 3;
    const float ex = b[0] - a[0], ez = b[1] - a[1];
    const float len2 = ex * ex + ez * ez;
    t = len2 > 1e-6f ? clamp01(((fx - a[0]) * ex + (fz - a[1]) * ez) / len2) : 0.0f;
    const float dx = fx - (a[0] + ex * t), dz = fz - (a[1] + ez * t);
    return std::sqrt(dx * dx + dz * dz);
}
} // namespace

const DesignTile *Design::tile_at(int nx, int nz, int &i) const {
    const int tx = fdiv_i(nx, DESIGN_T), tz = fdiv_i(nz, DESIGN_T);
    auto it = tiles.find(key(tx, tz));
    if (it == tiles.end()) {
        return nullptr;
    }
    i = (nz - tz * DESIGN_T) * DESIGN_T + (nx - tx * DESIGN_T);
    return it->second.get();
}

void Design::index() {
    fb_.clear();
    tb_.clear();
    ub_.clear();
    pieces_.clear();
    auto put = [](std::unordered_map<int64_t, std::vector<uint32_t>> &m, float g, float x0, float z0, float x1,
                       float z1, uint32_t id) {
        for (int bz = (int)std::floor(z0 / g); bz <= (int)std::floor(z1 / g); ++bz) {
            for (int bx = (int)std::floor(x0 / g); bx <= (int)std::floor(x1 / g); ++bx) {
                m[key(bx, bz)].push_back(id);
            }
        }
    };
    for (uint32_t i = 0; i < features.size(); ++i) {
        const DesignFeature &f = features[i];
        const float r = f.r * 1.4f;   // a patch's wandering edge reaches past it
        put(fb_, FB, f.x - r, f.z - r, f.x + r, f.z + r, i);
    }
    for (uint32_t l = 0; l < trails.size(); ++l) {
        for (int s = 0; s + 1 < trails[l].count(); ++s) {
            const float *a = &trails[l].p[(size_t)s * 3], *b = a + 3;
            const float r = trails[l].width * 0.5f + SHOULDER;
            pieces_.push_back(Piece{ l, (uint32_t)s });
            put(tb_, LB, std::min(a[0], b[0]) - r, std::min(a[1], b[1]) - r, std::max(a[0], b[0]) + r,
                    std::max(a[1], b[1]) + r, (uint32_t)pieces_.size() - 1);
        }
    }
    for (uint32_t i = 0; i < tunnels.size(); ++i) {
        const DesignTunnel &t = tunnels[i];
        const float r = t.r * 1.3f + 0.5f;
        put(ub_, LB, std::min(t.ax, t.bx) - r, std::min(t.az, t.bz) - r, std::max(t.ax, t.bx) + r,
                std::max(t.az, t.bz) + r, i);
    }
}

float Design::height(float h, int x, int z) const {
    const float fx = (float)x * DSTUD, fz = (float)z * DSTUD;
    if (!fb_.empty()) {
        auto it = fb_.find(key((int)std::floor(fx / FB), (int)std::floor(fz / FB)));
        if (it != fb_.end()) {
            for (uint32_t id : it->second) {
                const DesignFeature &f = features[id];
                if (f.kind != DK_RAISE && f.kind != DK_FLATTEN) {
                    continue;
                }
                const float w = feature_weight(f, fx, fz);
                if (w <= 0.0f) {
                    continue;
                }
                if (f.kind == DK_FLATTEN) {
                    h += (f.amount - h) * w;
                    continue;
                }
                float k = w;
                if (f.rough > 0.0f) {
                    // Ridges: folded noise, coarser on a bigger mountain, the
                    // height gathered to the middle.
                    const float s = std::max(f.r * 0.55f, 12.0f);
                    float ridge = 0.0f, a = 0.6f, q = 1.0f;
                    for (int o = 0; o < 4; ++o) {
                        ridge += a * (1.0f - std::min(1.0f, 2.2f * std::fabs(perlin2(fx * q / s, fz * q / s, f.salt + (uint32_t)o))));
                        a *= 0.5f;
                        q *= 2.1f;
                    }
                    k = w * (1.0f - f.rough) + w * std::sqrt(w) * f.rough * (0.35f + 0.75f * ridge);
                }
                h += f.amount * k;
            }
        }
    }
    if (!tiles.empty()) {
        const int nx = fdiv_i(x, DESIGN_G), nz = fdiv_i(z, DESIGN_G);
        const float tx = (float)(x - nx * DESIGN_G) / (float)DESIGN_G, tz = (float)(z - nz * DESIGN_G) / (float)DESIGN_G;
        float v[4] = {};
        for (int k = 0; k < 4; ++k) {
            int i = 0;
            const DesignTile *t = tile_at(nx + (k & 1), nz + (k >> 1), i);
            v[k] = t != nullptr ? t->h[i] : 0.0f;
        }
        h += (v[0] * (1.0f - tx) + v[1] * tx) * (1.0f - tz) + (v[2] * (1.0f - tx) + v[3] * tx) * tz;
    }
    return h;
}

DesignAt Design::at(int x, int z) const {
    DesignAt o;
    const float fx = (float)x * DSTUD, fz = (float)z * DSTUD;
    if (!fb_.empty()) {
        auto it = fb_.find(key((int)std::floor(fx / FB), (int)std::floor(fz / FB)));
        if (it != fb_.end()) {
            for (uint32_t id : it->second) {
                const DesignFeature &f = features[id];
                switch (f.kind) {
                    case DK_RAISE:
                        if (f.rough > 0.0f && f.amount > 0.0f) {
                            o.ridge = std::max(o.ridge, f.rough * feature_weight(f, fx, fz) * clamp01((f.amount - 15.0f) / 30.0f));
                        }
                        break;
                    case DK_BIOME:
                        if (patch_weight(f, fx, fz) > 0.5f) {
                            o.biome = f.biome;
                        }
                        break;
                    case DK_CAVES:
                        o.caves += (f.amount - o.caves) * patch_weight(f, fx, fz);
                        break;
                    case DK_CAVE_BIOME:
                        if (patch_weight(f, fx, fz) > 0.5f) {
                            o.cave_biome = f.biome;
                        }
                        break;
                    default:
                        break;
                }
            }
        }
    }
    if (!tiles.empty()) {
        // The nearest node of a point pushed about, so a painted edge is ragged.
        const float jx = 6.0f * perlin2(fx / 7.0f, fz / 7.0f, 9101U), jz = 6.0f * perlin2(fx / 7.0f + 3.3f, fz / 7.0f, 9103U);
        const int nx = (int)std::floor(((float)x + jx) / (float)DESIGN_G + 0.5f);
        const int nz = (int)std::floor(((float)z + jz) / (float)DESIGN_G + 0.5f);
        int i = 0;
        const DesignTile *t = tile_at(nx, nz, i);
        if (t != nullptr) {
            if (t->biome[i] != 0) {
                o.biome = (int)t->biome[i] - 1;
            }
            if (t->cave[i] != 0) {
                o.cave_biome = (int)t->cave[i] - 1;
            }
            if (t->amount[i] != 0) {
                o.caves = (float)(t->amount[i] - 1) / 32.0f;
            }
        }
    }
    if (!ub_.empty()) {
        auto it = ub_.find(key((int)std::floor(fx / LB), (int)std::floor(fz / LB)));
        if (it != ub_.end()) {
            for (uint32_t id : it->second) {
                // Across only: the column passes through it somewhere.
                const DesignTunnel &t = tunnels[id];
                const float ex = t.bx - t.ax, ez = t.bz - t.az, len2 = ex * ex + ez * ez;
                const float k = len2 > 1e-6f ? clamp01(((fx - t.ax) * ex + (fz - t.az) * ez) / len2) : 0.0f;
                const float dx = fx - (t.ax + ex * k), dz = fz - (t.az + ez * k), r = t.r * 1.3f + 1.0f;
                if (dx * dx + dz * dz < r * r) {
                    o.tunnel = true;
                    break;
                }
            }
        }
    }
    return o;
}

TrailAt Design::trail(int x, int z) const {
    TrailAt o;
    if (tb_.empty()) {
        return o;
    }
    const float fx = (float)x * DSTUD, fz = (float)z * DSTUD;
    auto it = tb_.find(key((int)std::floor(fx / LB), (int)std::floor(fz / LB)));
    if (it == tb_.end()) {
        return o;
    }
    for (uint32_t id : it->second) {
        const DesignLine &l = trails[pieces_[id].line];
        float t = 0.0f;
        const float d = line_point(l, pieces_[id].seg, fx, fz, t);
        const float half = l.width * 0.5f;
        if (d >= half + SHOULDER) {
            continue;
        }
        const float w = d <= half ? 1.0f + (half - d) * 0.01f : 1.0f - ease((d - half) / SHOULDER);
        if (w > o.w) {
            const float *a = &l.p[(size_t)pieces_[id].seg * 3];
            o.w = w;
            o.h = a[2] + (a[5] - a[2]) * t;
            o.material = l.material;
            o.on = d <= half;
        }
    }
    o.w = std::min(o.w, 1.0f);
    return o;
}

bool Design::dry(float fx, float fz) const {
    if (fb_.empty()) {
        return false;
    }
    auto it = fb_.find(key((int)std::floor(fx / FB), (int)std::floor(fz / FB)));
    if (it == fb_.end()) {
        return false;
    }
    for (uint32_t id : it->second) {
        const DesignFeature &f = features[id];
        if (f.kind == DK_NO_RIVER) {
            const float dx = fx - f.x, dz = fz - f.z;
            if (dx * dx + dz * dz < f.r * f.r) {
                return true;
            }
        }
    }
    return false;
}

/// How far (squared) a point is from a dig's line, and the height over it.
static inline float dig_d2(const DesignTunnel &t, float fx, float fy, float fz, float &dy) {
    const float ex = t.bx - t.ax, ey = t.by - t.ay, ez = t.bz - t.az;
    const float len2 = ex * ex + ey * ey + ez * ez;
    const float k = len2 > 1e-6f ? clamp01(((fx - t.ax) * ex + (fy - t.ay) * ey + (fz - t.az) * ez) / len2) : 0.0f;
    const float dx = fx - (t.ax + ex * k), dz = fz - (t.az + ez * k);
    dy = fy - (t.ay + ey * k);
    return dx * dx + dy * dy + dz * dz;
}

int Design::dug(float fx, float fy, float fz) const {
    auto it = ub_.find(key((int)std::floor(fx / LB), (int)std::floor(fz / LB)));
    if (it == ub_.end()) {
        return 0;
    }
    for (auto i = it->second.rbegin(); i != it->second.rend(); ++i) {   // the last laid first
        const DesignTunnel &t = tunnels[*i];
        if (t.op == DIG_BIOME) {
            continue;
        }
        float dy = 0.0f;
        const float d2 = dig_d2(t, fx, fy, fz, dy);
        if (t.op == DIG_TUNNEL) {
            // Rough walls, a flat enough floor.
            if (d2 >= t.r * t.r * 1.5f) {
                continue;
            }
            const float r = t.r * (1.0f + 0.22f * perlin3(fx / 3.1f, fy / 3.1f, fz / 3.1f, 9201U));
            if (d2 < r * r && dy > -r * 0.75f) {
                return 1;
            }
        } else if (d2 < t.r * t.r) {
            return t.op == DIG_CARVE ? 1 : -1;
        }
    }
    return 0;
}

int Design::dug_biome(float fx, float fy, float fz) const {
    auto it = ub_.find(key((int)std::floor(fx / LB), (int)std::floor(fz / LB)));
    if (it == ub_.end()) {
        return -1;
    }
    for (auto i = it->second.rbegin(); i != it->second.rend(); ++i) {
        const DesignTunnel &t = tunnels[*i];
        float dy = 0.0f;
        if (t.op == DIG_BIOME && dig_d2(t, fx, fy, fz, dy) < t.r * t.r) {
            return t.biome;
        }
    }
    return -1;
}

bool Design::same_ground(const Design &o) const {
    if (reroute != o.reroute || tiles != o.tiles || rivers.size() != o.rivers.size()) {
        return false;
    }
    for (size_t i = 0; i < rivers.size(); ++i) {
        if (rivers[i].p != o.rivers[i].p || rivers[i].width != o.rivers[i].width) {
            return false;
        }
    }
    auto under = [](const DesignFeature &f) { return f.kind == DK_CAVES || f.kind == DK_CAVE_BIOME; };
    size_t i = 0, j = 0;
    for (;;) {
        while (i < features.size() && under(features[i])) {
            ++i;
        }
        while (j < o.features.size() && under(o.features[j])) {
            ++j;
        }
        if (i == features.size() || j == o.features.size()) {
            return i == features.size() && j == o.features.size();
        }
        const DesignFeature &a = features[i++], &b = o.features[j++];
        if (a.kind != b.kind || a.x != b.x || a.z != b.z || a.r != b.r || a.soft != b.soft || a.amount != b.amount
                || a.rough != b.rough || a.biome != b.biome || a.salt != b.salt) {
            return false;
        }
    }
}

// --- Dictionary -> Design -----------------------------------------------------------

static const char *KIND_NAMES[DKIND_COUNT] = { "raise", "flatten", "biome", "caves", "cave_biome", "no_river" };

static int name_index(const PackedStringArray &names, const Variant &v) {
    if (v.get_type() == Variant::STRING || v.get_type() == Variant::STRING_NAME) {
        return names.find(String(v));
    }
    return (int)v;
}

static std::vector<float> line_points(const Array &pts, const Array &h) {
    std::vector<float> out;
    for (int i = 0; i + 1 < pts.size(); i += 2) {
        out.push_back((float)(double)pts[i] * DSTUD);
        out.push_back((float)(double)pts[i + 1] * DSTUD);
        out.push_back(i / 2 < h.size() ? (float)(double)h[i / 2] : 0.0f);
    }
    return out;
}

std::shared_ptr<Design> design_from_dict(const Dictionary &d) {
    auto out = std::make_shared<Design>();
    const PackedStringArray biomes = biome_names(), caves = cave_biome_names();
    const Array fs = d.get("features", Array());
    for (int i = 0; i < fs.size(); ++i) {
        const Dictionary e = fs[i];
        DesignFeature f;
        f.kind = -1;
        const String kind = e.get("kind", "");
        for (int k = 0; k < DKIND_COUNT; ++k) {
            if (kind == KIND_NAMES[k]) {
                f.kind = k;
            }
        }
        if (f.kind < 0) {
            continue;
        }
        f.x = (float)(double)e.get("x", 0) * DSTUD;
        f.z = (float)(double)e.get("z", 0) * DSTUD;
        f.r = std::min(std::max((float)(double)e.get("r", 100.0), 2.0f), 30000.0f);
        f.soft = clamp01((float)(double)e.get("soft", 0.5));
        f.amount = (float)(double)e.get("amount", 0.0);
        f.rough = clamp01((float)(double)e.get("rough", 0.0));
        f.salt = (uint32_t)(int64_t)e.get("salt", 0);
        if (f.kind == DK_BIOME || f.kind == DK_CAVE_BIOME) {
            const PackedStringArray &n = f.kind == DK_BIOME ? biomes : caves;
            f.biome = name_index(n, e.get("biome", ""));
            if (f.biome < 0 || f.biome >= n.size()) {
                continue;   // a biome this game no longer has
            }
        }
        if (f.kind == DK_CAVES) {
            f.amount = std::min(std::max(f.amount, 0.0f), 4.0f);
        }
        out->features.push_back(f);
    }
    for (int pass = 0; pass < 2; ++pass) {
        const Array ls = d.get(pass == 0 ? "rivers" : "trails", Array());
        for (int i = 0; i < ls.size(); ++i) {
            const Dictionary e = ls[i];
            DesignLine l;
            l.p = line_points(e.get("pts", Array()), e.get("h", Array()));
            l.width = std::min(std::max((float)(double)e.get("width", pass == 0 ? 8.0 : 3.0), 0.7f), 60.0f);
            l.material = std::min(std::max((int)e.get("material", 0), 0), (int)MATERIAL_COUNT - 1);
            if (l.count() >= 2) {
                (pass == 0 ? out->rivers : out->trails).push_back(l);
            }
        }
    }
    const Array ts = d.get("tunnels", Array());
    for (int i = 0; i < ts.size(); ++i) {
        const Dictionary e = ts[i];
        const Array p = e.get("pts", Array());   // x, z studs, y metres a point
        const float r = std::min(std::max((float)(double)e.get("r", 2.5), 0.7f), 100.0f);
        static const char *OPS[DIG_COUNT] = { "tunnel", "carve", "fill", "biome" };
        const String op = e.get("op", "tunnel");
        int kind = DIG_TUNNEL, dig_biome = -1;
        for (int k = 0; k < DIG_COUNT; ++k) {
            if (op == OPS[k]) {
                kind = k;
            }
        }
        if (kind == DIG_BIOME) {
            dig_biome = name_index(caves, e.get("biome", ""));
            if (dig_biome < 0 || dig_biome >= caves.size()) {
                continue;
            }
        }
        for (int k = 0; k + 2 < p.size(); k += 3) {
            const int n = k + 5 < p.size() ? k + 3 : k;
            if (n == k && k > 0) {
                break;
            }
            out->tunnels.push_back(DesignTunnel{ (float)(double)p[k] * DSTUD, (float)(double)p[k + 2],
                    (float)(double)p[k + 1] * DSTUD, (float)(double)p[n] * DSTUD, (float)(double)p[n + 2],
                    (float)(double)p[n + 1] * DSTUD, r, kind, dig_biome });
        }
    }
    out->reroute = (bool)d.get("reroute", false);
    const Dictionary tiles = d.get("tiles", Dictionary());
    const Array keys = tiles.keys();
    for (int i = 0; i < keys.size(); ++i) {
        const Vector2i k = keys[i];
        const PackedByteArray b = tiles[keys[i]];
        if (b.size() != (int64_t)sizeof(DesignTile)) {
            continue;
        }
        auto t = std::make_shared<DesignTile>();
        std::memcpy(t.get(), b.ptr(), sizeof(DesignTile));
        for (float &h : t->h) {
            if (!std::isfinite(h)) {
                h = 0.0f;
            }
        }
        for (int q = 0; q < DESIGN_T * DESIGN_T; ++q) {
            if (t->biome[q] > biomes.size()) {
                t->biome[q] = 0;
            }
            if (t->cave[q] > caves.size()) {
                t->cave[q] = 0;
            }
        }
        out->tiles[Design::key(k.x, k.y)] = t;
    }
    if (out->empty()) {
        return nullptr;
    }
    out->index();
    return out;
}

Dictionary design_tiles_to_dict(const Design &d) {
    Dictionary out;
    for (const auto &e : d.tiles) {
        PackedByteArray b;
        b.resize((int64_t)sizeof(DesignTile));
        std::memcpy(b.ptrw(), e.second.get(), sizeof(DesignTile));
        out[Vector2i((int)(e.first >> 32), (int)(uint32_t)(e.first & 0xffffffff))] = b;
    }
    return out;
}

} // namespace brick
