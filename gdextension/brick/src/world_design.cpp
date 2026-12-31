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
    sb_.clear();
    pieces_.clear();
    any_dry = false;
    for (const DesignFeature &f : features) {
        any_dry = any_dry || f.kind == DK_NO_RIVER;
    }
    any_sea = false;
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
            if ((size_t)s < trails[l].bridged.size() && trails[l].bridged[(size_t)s] != 0) {
                continue;
            }
            const float *a = &trails[l].p[(size_t)s * 3], *b = a + 3;
            const float r = trails[l].width * 0.5f + SHOULDER;
            pieces_.push_back(Piece{ l, (uint32_t)s });
            put(tb_, LB, std::min(a[0], b[0]) - r, std::min(a[1], b[1]) - r, std::max(a[0], b[0]) + r,
                    std::max(a[1], b[1]) + r, (uint32_t)pieces_.size() - 1);
        }
    }
    for (uint32_t i = 0; i < tunnels.size(); ++i) {
        const DesignTunnel &t = tunnels[i];
        const float r = t.reach();
        any_sea = any_sea || (t.op == DIG_ROOM && t.sea);
        put(ub_, LB, std::min(t.ax, t.bx) - r, std::min(t.az, t.bz) - r, std::max(t.ax, t.bx) + r,
                std::max(t.az, t.bz) + r, i);
    }
    for (uint32_t i = 0; i < spans.size(); ++i) {
        const DesignSpan &t = spans[i];
        const float r = t.reach();
        put(sb_, LB, std::min(t.ax, t.bx) - r, std::min(t.az, t.bz) - r, std::max(t.ax, t.bx) + r,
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
                    case DK_FLATTEN:
                        o.flat = std::max(o.flat, feature_weight(f, fx, fz));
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
                const float dx = fx - (t.ax + ex * k), dz = fz - (t.az + ez * k), r = t.reach();
                if (dx * dx + dz * dz < r * r) {
                    o.tunnel = true;
                    o.sea = o.sea || (t.op == DIG_ROOM && t.sea);
                    if (t.op != DIG_FILL && t.op != DIG_BIOME) {
                        o.dug_lo = std::min(o.dug_lo, std::min(t.ay, t.by) - (t.op == DIG_ROOM ? 1.0f : t.r * 1.3f));
                    }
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

/// Is a point inside a cavern, made `grow` metres bigger all round?
static bool in_room(const DesignTunnel &t, float fx, float fy, float fz, float grow) {
    const float ex = t.bx - t.ax, ez = t.bz - t.az, len2 = ex * ex + ez * ez;
    const float k = len2 > 1e-6f ? clamp01(((fx - t.ax) * ex + (fz - t.az) * ez) / len2) : 0.0f;
    float w = t.r + (t.r2 - t.r) * k + grow, h = t.h + (t.h2 - t.h) * k + grow;
    const float y = fy - (t.ay + (t.by - t.ay) * k) + grow;
    if (y < 0.0f || y > h * 1.3f + grow) {
        return false;
    }
    const float dx = fx - (t.ax + ex * k), dz = fz - (t.az + ez * k);
    const float d = std::sqrt(dx * dx + dz * dz);
    if (d > w * 1.3f) {
        return false;
    }
    if (t.rough > 0.0f) {
        const float n = perlin3(fx / 5.3f, fy / 4.1f, fz / 5.3f, 9301U) + 0.5f * perlin3(fx / 2.1f, fy / 1.9f, fz / 2.1f, 9302U);
        w *= 1.0f + 0.22f * t.rough * n;
        h *= 1.0f + 0.32f * t.rough * perlin2(fx / 6.0f, fz / 6.0f, 9303U);
    }
    const float q = d / std::max(w, 0.1f);
    if (q >= 1.0f) {
        return false;
    }
    // Its floor comes up a little at the walls; its roof is a vault.
    const float rim = std::max(0.0f, q - 0.7f) / 0.3f;
    const float floor = t.rough * std::min(1.6f, 0.25f * h) * rim * rim;
    return y >= floor && y < h * std::sqrt(1.0f - q * q * std::sqrt(q));
}

int Design::dug(float fx, float fy, float fz) const {
    auto it = ub_.find(key((int)std::floor(fx / LB), (int)std::floor(fz / LB)));
    if (it == ub_.end()) {
        return 0;
    }
    int else_is = 0;
    for (auto i = it->second.rbegin(); i != it->second.rend(); ++i) {   // the last laid first
        const DesignTunnel &t = tunnels[*i];
        if (t.op == DIG_BIOME) {
            continue;
        }
        if (t.op == DIG_ROOM) {
            if (in_room(t, fx, fy, fz, 0.0f)) {
                return 1;
            }
            // A sea cave's shell: the generator's caves do not meet its water
            // (what the player digs into it does). Thicker than a brick is long,
            // so no notch of the jagged caves reaches through it.
            if (t.sea && in_room(t, fx, fy, fz, 4.5f)) {
                else_is = -1;
            }
            continue;
        }
        float dy = 0.0f;
        const float d2 = dig_d2(t, fx, fy, fz, dy);
        if (t.op == DIG_TUNNEL) {
            // Rough walls, a flat enough floor -- kept whole where one of the
            // generator's caves passes under it (it was a pit nobody got over).
            if (dy <= -t.r * 0.75f && dy > -t.r * 0.75f - 1.0f && d2 - dy * dy < t.r * t.r * 0.6f) {
                else_is = -1;
            }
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
    return else_is;
}

bool Design::roof_holds(float x0, float y0, float z0, float x1, float y1, float z1) const {
    for (const DesignTunnel &t : tunnels) {
        if (t.op != DIG_ROOM || !t.hold) {
            continue;
        }
        const float w = std::max(t.r, t.r2) * 1.2f + 1.0f;
        if (x1 < std::min(t.ax, t.bx) - w || x0 > std::max(t.ax, t.bx) + w
                || z1 < std::min(t.az, t.bz) - w || z0 > std::max(t.az, t.bz) + w
                || y1 < std::min(t.ay, t.by) || y0 > std::max(t.ay, t.by) + std::max(t.h, t.h2) * 1.3f + 40.0f) {
            continue;
        }
        return true;
    }
    return false;
}

int Design::dug_floor(float fx, float fy, float fz) const {
    auto it = ub_.find(key((int)std::floor(fx / LB), (int)std::floor(fz / LB)));
    if (it == ub_.end()) {
        return 0;
    }
    for (auto i = it->second.rbegin(); i != it->second.rend(); ++i) {
        const DesignTunnel &t = tunnels[*i];
        if (t.op == DIG_ROOM && t.floor > 0 && in_room(t, fx, fy + 0.42f, fz, 0.0f)) {
            return t.floor;
        }
    }
    return 0;
}

bool Design::sea_wet(float fx, float fy, float fz) const {
    if (!any_sea) {
        return false;
    }
    auto it = ub_.find(key((int)std::floor(fx / LB), (int)std::floor(fz / LB)));
    if (it == ub_.end()) {
        return false;
    }
    bool near = false;
    for (uint32_t id : it->second) {
        const DesignTunnel &t = tunnels[id];
        if (t.op != DIG_ROOM || !t.sea) {
            continue;
        }
        // (The brick-jagged walls open cells of the shell: they are wet too.)
        if (in_room(t, fx, fy, fz, 2.8f)) {
            return true;
        }
        near = near || in_room(t, fx, fy, fz, 6.0f);
    }
    return near && dug(fx, fy, fz) > 0;
}

// --- bridges ------------------------------------------------------------------------

bool Design::span_near(int x, int z) const {
    if (sb_.empty()) {
        return false;
    }
    const float fx = (float)x * DSTUD, fz = (float)z * DSTUD;
    auto it = sb_.find(key((int)std::floor(fx / LB), (int)std::floor(fz / LB)));
    if (it == sb_.end()) {
        return false;
    }
    for (uint32_t id : it->second) {
        const DesignSpan &t = spans[id];
        const float ex = t.bx - t.ax, ez = t.bz - t.az, len2 = ex * ex + ez * ez;
        const float k = len2 > 1e-6f ? clamp01(((fx - t.ax) * ex + (fz - t.az) * ez) / len2) : 0.0f;
        const float dx = fx - (t.ax + ex * k), dz = fz - (t.az + ez * k), r = t.reach();
        if (dx * dx + dz * dz < r * r) {
            return true;
        }
    }
    return false;
}

bool Design::span_near_rect(int x0, int z0, int x1, int z1) const {
    if (sb_.empty()) {
        return false;
    }
    const float ax = (float)x0 * DSTUD, az = (float)z0 * DSTUD, bx = (float)x1 * DSTUD, bz = (float)z1 * DSTUD;
    for (const DesignSpan &t : spans) {
        const float r = t.reach();
        if (std::max(t.ax, t.bx) + r >= ax && std::min(t.ax, t.bx) - r <= bx && std::max(t.az, t.bz) + r >= az
                && std::min(t.az, t.bz) - r <= bz) {
            return true;
        }
    }
    return false;
}

int Design::span_runs(int x, int z, SpanRun *out, int most) const {
    if (sb_.empty()) {
        return 0;
    }
    auto it = sb_.find(key((int)std::floor(((float)x + 0.5f) * DSTUD / LB), (int)std::floor(((float)z + 0.5f) * DSTUD / LB)));
    if (it == sb_.end()) {
        return 0;
    }
    int n = 0;
    auto course = [](float m) { return (int)std::floor(m / 0.42f + 0.001f); };
    auto put = [&](uint32_t id, int lo, int hi, bool leg, int top, int under, int stone, int ud) {
        if (n < most && hi >= lo) {
            out[n++] = SpanRun{ lo, hi, leg, (uint8_t)top, (uint8_t)under, (uint8_t)stone, (uint8_t)ud, (uint16_t)id };
        }
    };
    for (uint32_t id : it->second) {
        const DesignSpan &t = spans[id];
        const bool rock = t.kind == SPAN_ROCK;
        // Rock on the 2-stud grid (as the islands): its edges run along seams.
        const float fx = rock ? ((float)(x & ~1) + 1.0f) * DSTUD : ((float)x + 0.5f) * DSTUD;
        const float fz = rock ? ((float)(z & ~1) + 1.0f) * DSTUD : ((float)z + 0.5f) * DSTUD;
        const float ex = t.bx - t.ax, ez = t.bz - t.az, len = std::sqrt(ex * ex + ez * ez);
        if (len < 0.5f) {
            continue;
        }
        const float ux = ex / len, uz = ez / len;
        const float s = (fx - t.ax) * ux + (fz - t.az) * uz;    // along it, metres
        const float a = std::fabs((fz - t.az) * ux - (fx - t.ax) * uz);
        const float half = t.width * 0.5f;
        const float k = clamp01(s / len);
        const float bow = 4.0f * k * (1.0f - k);
        const float line = t.ay + (t.by - t.ay) * k;
        if (rock) {
            const float u = std::fabs(2.0f * k - 1.0f), end = u * u * u;
            const float off = s < 0.0f ? -s : s > len ? s - len : 0.0f;   // past its ends: rounded
            const float d = std::sqrt(a * a + off * off);
            const float w = half * (1.0f + 0.6f * end) * (1.0f + 0.18f * perlin2(fx / 3.7f, fz / 3.7f, t.salt + 21U));
            const float q = d / std::max(w, 0.4f);
            if (q >= 1.0f) {
                continue;
            }
            const float top = line + t.rise * bow + 0.35f * bow * perlin2(fx / 4.3f, fz / 4.3f, t.salt + 22U);
            const float deep = t.thick * (1.0f + 3.0f * end) * (0.35f + 0.65f * std::sqrt(1.0f - q * q))
                    * (0.9f + 0.35f * perlin2(fx / 2.9f, fz / 2.9f, t.salt + 23U));
            const int hi = course(top);
            put(id, std::min(hi - 1, course(top - std::max(deep, 0.6f))), hi, false, 0, 0, 0, 1);
            continue;
        }
        const float rail = 1.4f * DSTUD;   // the rails' band outside the deck
        if (s < -0.7f || s > len + 0.7f || a >= half + rail) {
            continue;
        }
        const bool on_rail = a >= half;
        const float sag = t.kind == SPAN_ROPE ? -std::fabs(t.rise) : t.rise;
        const int hi = course(line + sag * bow);
        // Which leg is nearest, and how far: even steps between the ends.
        const int legs = t.gap > 0.5f && t.kind != SPAN_ROPE ? std::max(1, (int)std::lround(len / t.gap)) : 1;
        const float step = len / (float)legs;
        const int li = (int)std::lround(s / step);
        const float from = std::fabs(s - (float)li * step);
        const bool inner = li > 0 && li < legs;
        const float post = s - std::floor(s / 2.1f) * 2.1f;
        switch (t.kind) {
            case SPAN_WOOD: {
                const bool leg = inner && from < 0.36f && a > half - 0.75f;
                const bool post_here = on_rail && post < 0.36f;
                put(id, hi, post_here ? hi + 2 : hi, leg, on_rail ? MAT_WOOD : MAT_PALE_WOOD, MAT_WOOD, MAT_WOOD, 1);
                if (on_rail) {
                    put(id, hi + 3, hi + 3, false, MAT_PALE_WOOD, MAT_WOOD, MAT_WOOD, 0);
                }
                break;
            }
            case SPAN_STONE: {
                // Arches between its legs, a wall two courses high each side.
                const float arch = std::min(step * 0.5f, 3.4f);
                const float v = clamp01(1.0f - from / (step * 0.5f));   // 1 at a leg, 0 mid-way
                const float fill = legs > 1 || t.gap > 0.5f ? arch * (1.0f - std::sqrt(1.0f - v * v)) : 0.0f;
                const bool leg = inner && from < 0.75f;
                put(id, hi - 1 - (int)(fill / 0.42f), on_rail ? hi + 2 : hi, leg, on_rail ? MAT_DARK_STONE : MAT_STONE, MAT_STONE,
                        MAT_STONE, 1);
                break;
            }
            default: {   // rope: planks, a hand rope each side, a post at each corner
                const bool corner = on_rail && (s < 0.7f || s > len - 0.7f);
                const bool tie = on_rail && post < 0.36f;
                if (corner) {
                    put(id, hi, hi + 4, false, MAT_WOOD, MAT_WOOD, MAT_WOOD, 0);
                } else if (on_rail) {
                    if (tie) {
                        put(id, hi, hi + 2, false, MAT_PALE_WOOD, MAT_PALE_WOOD, MAT_PALE_WOOD, 0);
                    }
                    put(id, hi + 3, hi + 3, false, MAT_PALE_WOOD, MAT_PALE_WOOD, MAT_PALE_WOOD, 0);
                } else {
                    const bool dark = ((int)std::floor(s / 0.7f) & 1) != 0;
                    put(id, hi, hi, false, dark ? MAT_WOOD : MAT_PALE_WOOD, MAT_WOOD, MAT_WOOD, 0);
                }
                break;
            }
        }
    }
    return n;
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

static void span_kind(const String &name, DesignSpan &s) {
    static const char *NAMES[SPAN_COUNT] = { "rock", "wood", "stone", "rope" };
    for (int k = 0; k < SPAN_COUNT; ++k) {
        if (name == NAMES[k]) {
            s.kind = k;
        }
    }
}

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
            // A trail's bridges: the pieces (by their first point) that cross
            // over, not on the ground.
            const Array br = e.get("bridges", Array());
            if (pass == 1 && !br.is_empty() && Array(e.get("h", Array())).size() >= l.count()) {
                l.bridged.assign((size_t)std::max(l.count() - 1, 0), 0);
                const String style = e.get("style", "wood");
                for (int b = 0; b < br.size(); ++b) {
                    const int s = br[b];
                    if (s < 0 || s + 1 >= l.count()) {
                        continue;
                    }
                    l.bridged[(size_t)s] = 1;
                    const float *a = &l.p[(size_t)s * 3], *z = a + 3;
                    DesignSpan sp{ a[0], a[2], a[1], z[0], z[2], z[1] };
                    span_kind(style, sp);
                    const float len = std::sqrt((z[0] - a[0]) * (z[0] - a[0]) + (z[1] - a[1]) * (z[1] - a[1]));
                    sp.width = std::max(l.width, 2.1f);
                    sp.rise = sp.kind == SPAN_ROPE ? len * 0.04f : std::min(len * 0.07f, (float)(double)e.get("clear", 1.5));
                    sp.gap = (float)(double)e.get("gap", 8.0);
                    sp.thick = std::max(1.6f, len * 0.05f);
                    sp.salt = (uint32_t)(i * 131 + s);
                    out->spans.push_back(sp);
                }
            }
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
        static const char *OPS[DIG_COUNT] = { "tunnel", "carve", "fill", "biome", "room" };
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
            DesignTunnel dig{ (float)(double)p[k] * DSTUD, (float)(double)p[k + 2],
                    (float)(double)p[k + 1] * DSTUD, (float)(double)p[n] * DSTUD, (float)(double)p[n + 2],
                    (float)(double)p[n + 1] * DSTUD, r, kind, dig_biome };
            if (kind == DIG_ROOM) {
                const Array rs = e.get("rs", Array()), hs = e.get("hs", Array());
                auto at = [](const Array &v, int i, double none) {
                    return std::min(std::max((float)(i < v.size() ? (double)v[i] : none), 0.8f), 100.0f);
                };
                dig.r = at(rs, k / 3, r);
                dig.r2 = at(rs, n / 3, r);
                dig.h = at(hs, k / 3, e.get("h", 5.0));
                dig.h2 = at(hs, n / 3, e.get("h", 5.0));
                dig.rough = clamp01((float)(double)e.get("rough", 0.7));
                dig.sea = (bool)e.get("sea", false);
                dig.hold = (bool)e.get("hold", true);
                dig.floor = std::min(std::max((int)e.get("floor", 0), 0), (int)MATERIAL_COUNT - 1);
            }
            out->tunnels.push_back(dig);
        }
    }
    const Array sps = d.get("spans", Array());
    for (int i = 0; i < sps.size(); ++i) {
        const Dictionary e = sps[i];
        const Array p = e.get("pts", Array());   // x, z studs, y metres: its two ends
        if (p.size() < 6) {
            continue;
        }
        DesignSpan sp{ (float)(double)p[0] * DSTUD, (float)(double)p[2], (float)(double)p[1] * DSTUD,
                (float)(double)p[3] * DSTUD, (float)(double)p[5], (float)(double)p[4] * DSTUD };
        span_kind(e.get("kind", "rock"), sp);
        sp.width = std::min(std::max((float)(double)e.get("width", 3.0), 1.4f), 40.0f);
        sp.rise = std::min(std::max((float)(double)e.get("rise", 0.0), -30.0f), 60.0f);
        sp.thick = std::min(std::max((float)(double)e.get("thick", 2.0), 0.8f), 30.0f);
        sp.gap = std::min(std::max((float)(double)e.get("gap", 8.0), 0.0f), 100.0f);
        sp.salt = (uint32_t)(int64_t)e.get("salt", 0);
        out->spans.push_back(sp);
    }
    const Array spr = d.get("springs", Array());   // [{x, z (studs), y (metres)}]
    for (int i = 0; i < spr.size(); ++i) {
        const Dictionary e = spr[i];
        out->springs[Design::key((int)e.get("x", 0), (int)e.get("z", 0))] = (int)std::floor((double)e.get("y", 0.0) / 0.42);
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
