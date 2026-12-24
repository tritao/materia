#include "sweep.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

namespace stockkit {

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kTwoPi = 2 * kPi;
constexpr double kInf = std::numeric_limits<double>::infinity();

/** Golden-section minimum of f on [a, b], to the resolution of doubles. */
template <typename F>
double golden(F &&f, double a, double b, double &best) {
    const double ratio = 0.6180339887498949;
    double c = b - ratio * (b - a), d = a + ratio * (b - a);
    double fc = f(c), fd = f(d);
    for (int i = 0; i < 100 && b - a > 1e-16 * std::max(1.0, std::fabs(a) + std::fabs(b)); ++i) {
        if (fc <= fd) {
            b = d;
            d = c;
            fd = fc;
            c = b - ratio * (b - a);
            fc = f(c);
        } else {
            a = c;
            c = d;
            fc = fd;
            d = a + ratio * (b - a);
            fd = f(d);
        }
    }
    if (fc <= fd) {
        best = fc;
        return c;
    }
    best = fd;
    return d;
}

void add_range(std::vector<double> &cuts, double lo, double hi) {
    if (hi >= lo) cuts.insert(cuts.end(), {lo, hi});
}

/** Sorts spans and merges those that overlap or touch. */
void merge(std::vector<Span> &out) {
    if (out.size() < 2) return;
    std::sort(out.begin(), out.end(), [](const Span &a, const Span &b) { return a.lo < b.lo; });
    size_t kept = 0;
    for (size_t k = 1; k < out.size(); ++k) {
        Span &last = out[kept];
        if (out[k].lo <= last.hi) {
            if (out[k].hi > last.hi) {
                last.hi = out[k].hi;
                std::copy(out[k].hi_normal, out[k].hi_normal + 3, last.hi_normal);
            }
        } else {
            out[++kept] = out[k];
        }
    }
    out.resize(kept + 1);
}

/** The motion with x and y exchanged, so a Y ray can be treated as an X ray. */
Motion swapped(const Motion &m) {
    Motion s = m;
    std::swap(s.p0[0], s.p0[1]);
    std::swap(s.p1[0], s.p1[1]);
    std::swap(s.cx, s.cy);
    // x = cx + r cos(a) becomes the second coordinate: cos(a) = sin(pi/2 - a).
    s.start_angle = kPi / 2 - m.start_angle;
    s.sweep = -m.sweep;
    return s;
}

/** The motion turned about Z by the angle whose cosine and sine are (c, s): x' = c x + s y, y' = c y - s x. */
Motion turned(const Motion &m, double c, double s) {
    Motion r = m;
    auto turn = [&](double &x, double &y) {
        double tx = c * x + s * y, ty = c * y - s * x;
        x = tx;
        y = ty;
    };
    turn(r.p0[0], r.p0[1]);
    turn(r.p1[0], r.p1[1]);
    turn(r.cx, r.cy);
    r.start_angle = m.start_angle - std::atan2(s, c);
    return r;
}

/** Whether an arc's sweep passes through `angle`, modulo full turns. */
bool within_sweep(const Motion &m, double angle) {
    if (std::fabs(m.sweep) >= kTwoPi) return true;
    double lo = std::min(m.start_angle, m.start_angle + m.sweep);
    double hi = std::max(m.start_angle, m.start_angle + m.sweep);
    return angle + std::ceil((lo - angle) / kTwoPi) * kTwoPi <= hi;
}

/** Parameter of a point on the path whose xy position is nearest (x, y). */
double nearest(const Motion &m, double x, double y) {
    if (!m.arc) {
        double dx = m.p1[0] - m.p0[0], dy = m.p1[1] - m.p0[1];
        double squared = dx * dx + dy * dy;
        if (!(squared > 0)) return 0;
        return std::max(0.0, std::min(1.0, ((x - m.p0[0]) * dx + (y - m.p0[1]) * dy) / squared));
    }
    if (m.radius == 0 || m.sweep == 0 || (x == m.cx && y == m.cy)) return 0;
    double phi = std::atan2(y - m.cy, x - m.cx);
    if (within_sweep(m, phi)) {
        // The first time the sweep reaches phi.
        double turns = (m.start_angle - phi) / kTwoPi;
        double angle = phi + (m.sweep > 0 ? std::ceil(turns) : std::floor(turns)) * kTwoPi;
        return std::max(0.0, std::min(1.0, (angle - m.start_angle) / m.sweep));
    }
    double x0, y0, z0, x1, y1, z1;
    m.position(0, x0, y0, z0);
    m.position(1, x1, y1, z1);
    return std::hypot(x - x0, y - y0) <= std::hypot(x - x1, y - y1) ? 0 : 1;
}

double path_distance(const Motion &m, double x, double y) {
    double px, py, pz;
    m.position(nearest(m, x, y), px, py, pz);
    return std::hypot(x - px, y - py);
}

/**
 * Intervals in x of the line y = c within `reach` of a level path: the
 * path's 2D offset, a capsule for a line and an annular sector with end
 * discs for an arc. Its boundary crossings are found in closed form and
 * each stretch between them is tested at its middle. Pairs go to `out`.
 */
void offset_spans(const Motion &m, double reach, double c, std::vector<double> &out) {
    if (!m.arc) {
        // A capsule is convex: its end discs and the strip between them meet
        // the line in overlapping intervals, whose union is one.
        double lo = kInf, hi = -kInf;
        double ax, ay, az, bx, by, bz;
        m.position(0, ax, ay, az);
        m.position(1, bx, by, bz);
        for (const double *end : {&ax, &bx}) {
            double x0 = *end, y0 = end == &ax ? ay : by, dy = c - y0;
            if (std::fabs(dy) > reach) continue;
            double w = std::sqrt(reach * reach - dy * dy);
            lo = std::min(lo, x0 - w);
            hi = std::max(hi, x0 + w);
        }
        double dx = bx - ax, dy = by - ay, length = std::hypot(dx, dy);
        if (length > 0) {
            dx /= length;
            dy /= length;
            double a = -kInf, b = kInf;
            // Sides of the strip, where (x - ax) dy - (c - ay) dx = +-reach.
            if (dy != 0) {
                double p = ax + (-reach + (c - ay) * dx) / dy, q = ax + (reach + (c - ay) * dx) / dy;
                a = std::max(a, std::min(p, q));
                b = std::min(b, std::max(p, q));
            } else if (std::fabs((c - ay) * dx) > reach) {
                b = -kInf;
            }
            // Ends of the strip, where (x - ax) dx + (c - ay) dy = 0 or length.
            if (dx != 0) {
                double p = ax + (0.0 - (c - ay) * dy) / dx, q = ax + (length - (c - ay) * dy) / dx;
                a = std::max(a, std::min(p, q));
                b = std::min(b, std::max(p, q));
            } else if ((c - ay) * dy < 0 || (c - ay) * dy > length) {
                b = -kInf;
            }
            if (a <= b) {
                lo = std::min(lo, a);
                hi = std::max(hi, b);
            }
        }
        out.clear();
        if (lo < hi) out.insert(out.end(), {lo, hi});
        return;
    }
    thread_local std::vector<double> cuts;
    cuts.clear();
    auto disc = [&](double x0, double y0, double r) {
        double dy = c - y0;
        if (std::fabs(dy) > r) return;
        double w = std::sqrt(r * r - dy * dy);
        cuts.insert(cuts.end(), {x0 - w, x0 + w});
    };
    double ax, ay, az, bx, by, bz;
    m.position(0, ax, ay, az);
    m.position(1, bx, by, bz);
    disc(ax, ay, reach);
    disc(bx, by, reach);
    if (!m.arc) {
        double dx = bx - ax, dy = by - ay, length = std::hypot(dx, dy);
        if (length > 0) {
            dx /= length;
            dy /= length;
            // Sides of the strip, where (x - ax) dy - (c - ay) dx = +-reach.
            if (dy != 0)
                for (double side : {-reach, reach}) cuts.push_back(ax + (side + (c - ay) * dx) / dy);
            // Ends of the strip, where (x - ax) dx + (c - ay) dy = 0 or length.
            if (dx != 0)
                for (double along : {0.0, length}) cuts.push_back(ax + (along - (c - ay) * dy) / dx);
        }
    } else {
        disc(m.cx, m.cy, m.radius + reach);
        if (m.radius > reach) disc(m.cx, m.cy, m.radius - reach);
        cuts.push_back(m.cx);
        // Where the sector's edges, rays from the centre, cross the line.
        double dy = c - m.cy;
        for (double angle : {m.start_angle, m.start_angle + m.sweep}) {
            double sine = std::sin(angle);
            if (sine != 0 && dy / sine > 0) cuts.push_back(m.cx + std::cos(angle) * dy / sine);
        }
    }
    std::sort(cuts.begin(), cuts.end());
    out.clear();
    for (size_t k = 0; k + 1 < cuts.size(); ++k) {
        double a = cuts[k], b = cuts[k + 1];
        if (!(b > a) || path_distance(m, 0.5 * (a + b), c) > reach) continue;
        if (!out.empty() && out.back() == a) out.back() = b;
        else out.insert(out.end(), {a, b});
    }
}

/**
 * A stretch [t0, t1] of a straight motion over which the disc meeting a level ray changes radius evenly, from r0 to r1:
 * a cylindrical or conical flank passing the ray's height.
 */
struct RampStretch {
    double t0, t1, r0, r1;

    /**
     * The interval of x swept over the line y = c, with the parameters giving its ends; false when the discs miss it.
     * A disc meets the line while its half chord w = sqrt((r - e)(r + e)) exists, e being the line's offset from the
     * centre. Both factors are linear in t, which bounds the meeting poses directly and makes w concave: x - w has one
     * minimum and x + w one maximum, each at an end or where its slope vanishes.
     */
    bool sweep(const Motion &m, double c, double &t_lo, double &lo, double &t_hi, double &hi) const {
        const double dt = t1 - t0, dx = m.p1[0] - m.p0[0], dy = m.p1[1] - m.p0[1], dr = (r1 - r0) / dt;
        auto x = [&](double t) { return m.p0[0] + t * dx; };
        auto e = [&](double t) { return c - (m.p0[1] + t * dy); };
        auto r = [&](double t) { return dr == 0 ? r0 : r0 + (t - t0) * dr; };
        auto w = [&](double t) {
            const double radius = std::max(0.0, r(t)), offset = e(t);
            return std::sqrt(std::max(0.0, radius * radius - offset * offset));
        };
        double a = t0, b = t1;
        for (double side : {-1.0, 1.0}) {
            const double f0 = r(t0) + side * e(t0), f1 = r(t1) + side * e(t1);
            if (f0 < 0 && f1 < 0) return false;
            if (f0 < 0) a = std::max(a, std::min(t1, t0 + dt * (f0 / (f0 - f1))));
            else if (f1 < 0) b = std::min(b, std::max(t0, t0 + dt * (f0 / (f0 - f1))));
        }
        if (a > b) return false;
        // The end of the interval on `side` of the centres, where side * x + w is greatest.
        auto end = [&](double side, double &at) {
            // The sign of the slope of side * x + w.
            auto slope = [&](double t) { return side * dx * w(t) + r(t) * dr + e(t) * dy; };
            if (slope(a) <= 0) at = a;
            else if (slope(b) >= 0) at = b;
            else if (dr == 0) {
                // The point whose normal is square to the motion.
                const double offset = -side * std::copysign(r0, dy) * dx / std::hypot(dx, dy);
                at = std::max(a, std::min(b, (c - offset - m.p0[1]) / dy));
            } else {
                double rising = a, falling = b;
                for (int i = 0; i < 100; ++i) {
                    at = 0.5 * (rising + falling);
                    if (at == rising || at == falling) break;
                    (slope(at) > 0 ? rising : falling) = at;
                }
            }
            return x(at) + side * w(at);
        };
        lo = end(-1, t_lo);
        hi = end(1, t_hi);
        return true;
    }
};

/** Minimum of f on [a, b]: n samples, then golden section around each sampled local minimum. */
template <typename F>
double scan_minimum(F &&f, double a, double b, int n, double &at) {
    at = a;
    double best = f(a);
    if (!(b > a)) return best;
    thread_local std::vector<double> values;
    values.resize(n + 1);
    for (int k = 0; k <= n; ++k) values[k] = f(a + (b - a) * k / n);
    for (int k = 0; k <= n; ++k) {
        if (k > 0 && values[k] > values[k - 1]) continue;
        if (k < n && values[k] > values[k + 1]) continue;
        double lo = a + (b - a) * std::max(0, k - 1) / n, hi = a + (b - a) * std::min(n, k + 1) / n;
        double value;
        double t = golden(f, lo, hi, value);
        if (values[k] < value) {
            value = values[k];
            t = a + (b - a) * k / n;
        }
        if (value < best) {
            best = value;
            at = t;
        }
    }
    return best;
}

} // namespace

void Motion::position(double t, double &x, double &y, double &z) const {
    if (!arc) {
        x = p0[0] + t * (p1[0] - p0[0]);
        y = p0[1] + t * (p1[1] - p0[1]);
        z = p0[2] + t * (p1[2] - p0[2]);
        return;
    }
    double angle = start_angle + t * sweep;
    x = cx + radius * std::cos(angle);
    y = cy + radius * std::sin(angle);
    z = z0 + t * rise;
}

double Motion::height(double t) const {
    return arc ? z0 + t * rise : p0[2] + t * (p1[2] - p0[2]);
}

SweptVolume::SweptVolume(const Profile &profile, const Motion &motion)
    : profile_(profile), motion_(motion) {
    if (motion.wire) { build_wire(); return; }
    double reach = profile.radius();
    if (!motion.arc) {
        length_ = std::hypot(motion.p1[0] - motion.p0[0], motion.p1[1] - motion.p0[1]);
        level_ = motion.p0[2] == motion.p1[2];
        fixed_distance_ = length_ == 0;
        if (length_ > 0) {
            direction_[0] = (motion.p1[0] - motion.p0[0]) / length_;
            direction_[1] = (motion.p1[1] - motion.p0[1]) / length_;
        }
        for (int k = 0; k < 3; ++k) {
            bounds_.min[k] = std::min(motion.p0[k], motion.p1[k]);
            bounds_.max[k] = std::max(motion.p0[k], motion.p1[k]);
        }
    } else {
        level_ = motion.rise == 0;
        fixed_distance_ = motion.radius == 0 || motion.sweep == 0;
        double x, y, z;
        motion.position(0, x, y, z);
        bounds_.min[0] = bounds_.max[0] = x;
        bounds_.min[1] = bounds_.max[1] = y;
        motion.position(1, x, y, z);
        bounds_.min[0] = std::min(bounds_.min[0], x);
        bounds_.max[0] = std::max(bounds_.max[0], x);
        bounds_.min[1] = std::min(bounds_.min[1], y);
        bounds_.max[1] = std::max(bounds_.max[1], y);
        // Axis-extreme angles inside the sweep.
        double lo = std::min(motion.start_angle, motion.start_angle + motion.sweep);
        double hi = std::max(motion.start_angle, motion.start_angle + motion.sweep);
        for (double k = std::ceil(lo / (kPi / 2)); k * (kPi / 2) <= hi; k += 1) {
            int quadrant = ((static_cast<long long>(k) % 4) + 4) % 4;
            double px = motion.cx + motion.radius * (quadrant == 0 ? 1 : quadrant == 2 ? -1 : 0);
            double py = motion.cy + motion.radius * (quadrant == 1 ? 1 : quadrant == 3 ? -1 : 0);
            bounds_.min[0] = std::min(bounds_.min[0], px);
            bounds_.max[0] = std::max(bounds_.max[0], px);
            bounds_.min[1] = std::min(bounds_.min[1], py);
            bounds_.max[1] = std::max(bounds_.max[1], py);
        }
        bounds_.min[2] = std::min(motion.z0, motion.z0 + motion.rise);
        bounds_.max[2] = std::max(motion.z0, motion.z0 + motion.rise);
    }
    for (int k = 0; k < 2; ++k) {
        bounds_.min[k] -= reach;
        bounds_.max[k] += reach;
    }
    tip_low_ = bounds_.min[2];
    bounds_.min[2] += profile.base();
    bounds_.max[2] += profile.height();
    if (motion.framed) {
        // The box of the turned box's corners.
        for (int k = 0; k < 3; ++k) {
            stock_bounds_.min[k] = kInf;
            stock_bounds_.max[k] = -kInf;
        }
        for (int corner = 0; corner < 8; ++corner) {
            const double p[3] = {(corner & 1) ? bounds_.max[0] : bounds_.min[0], (corner & 2) ? bounds_.max[1] : bounds_.min[1],
                (corner & 4) ? bounds_.max[2] : bounds_.min[2]};
            for (int k = 0; k < 3; ++k) {
                const double *row = &motion.rotation[3 * k];
                double v = row[0] * p[0] + row[1] * p[1] + row[2] * p[2] + motion.translation[k];
                stock_bounds_.min[k] = std::min(stock_bounds_.min[k], v);
                stock_bounds_.max[k] = std::max(stock_bounds_.max[k], v);
            }
        }
    }
}

double SweptVolume::distance(double t, double x, double y) const {
    double px, py, pz;
    motion_.position(t, px, py, pz);
    double dx = x - px, dy = y - py;
    return std::sqrt(dx * dx + dy * dy);
}

double SweptVolume::floor_bound(double x, double y) const {
    if (motion_.wire) return bounds_.min[2];
    if (motion_.framed) return stock_bounds_.min[2];
    // Smallest xy distance from the ray to the tool axis over the motion, or
    // a lower bound on it.
    double d;
    if (!motion_.arc) {
        if (fixed_distance_) {
            d = distance(0, x, y);
        } else {
            double rx = x - motion_.p0[0], ry = y - motion_.p0[1];
            double u = std::max(0.0, std::min(length_, rx * direction_[0] + ry * direction_[1]));
            double px = rx - u * direction_[0], py = ry - u * direction_[1];
            d = std::sqrt(px * px + py * py);
        }
    } else {
        double ox = x - motion_.cx, oy = y - motion_.cy;
        d = std::fabs(std::sqrt(ox * ox + oy * oy) - motion_.radius);
    }
    double floor = kInf;
    for (const Run &run : profile_.runs()) {
        if (d > run.dmax) continue;
        floor = std::min(floor, run.widening ? run.envelope(d) : run.za);
    }
    return tip_low_ + floor;
}

/** Stretches of t in [0, 1] where the axis is within `reach` of (x, y). */
void SweptVolume::components(double x, double y, double reach, std::vector<Range> &out) const {
    out.clear();
    if (fixed_distance_) {
        if (distance(0, x, y) <= reach) out.push_back({0, 1});
        return;
    }
    if (!motion_.arc) {
        double dx = direction_[0], dy = direction_[1];
        double rx = x - motion_.p0[0], ry = y - motion_.p0[1];
        double along = rx * dx + ry * dy;
        double across = std::fabs(rx * dy - ry * dx);
        if (across > reach) return;
        double half = std::sqrt(reach * reach - across * across);
        double t0 = std::max(0.0, (along - half) / length_);
        double t1 = std::min(1.0, (along + half) / length_);
        if (t0 <= t1) out.push_back({t0, t1});
        return;
    }
    const double rho = motion_.radius;
    double ox = x - motion_.cx, oy = y - motion_.cy;
    double D = std::sqrt(ox * ox + oy * oy);
    if (D == 0) {
        if (rho <= reach) out.push_back({0, 1});
        return;
    }
    double c = (D * D + rho * rho - reach * reach) / (2 * rho * D);
    if (c > 1) return;
    if (c <= -1) {
        out.push_back({0, 1});
        return;
    }
    double phi = std::atan2(y - motion_.cy, x - motion_.cx);
    double alpha = std::acos(c);
    std::vector<double> cuts;
    double lo = std::min(motion_.start_angle, motion_.start_angle + motion_.sweep);
    double hi = std::max(motion_.start_angle, motion_.start_angle + motion_.sweep);
    for (double m = std::floor((lo - phi - alpha) / kTwoPi); phi + m * kTwoPi - alpha <= hi; m += 1) {
        double a = phi + m * kTwoPi - alpha, b = phi + m * kTwoPi + alpha;
        add_range(cuts, std::max(a, lo), std::min(b, hi));
    }
    for (size_t k = 0; k < cuts.size(); k += 2) {
        double t0 = (cuts[k] - motion_.start_angle) / motion_.sweep;
        double t1 = (cuts[k + 1] - motion_.start_angle) / motion_.sweep;
        if (t0 > t1) std::swap(t0, t1);
        out.push_back({std::max(0.0, t0), std::min(1.0, t1)});
    }
    std::sort(out.begin(), out.end(), [](const Range &a, const Range &b) { return a.t0 < b.t0; });
    // Merge stretches that meet (a full turn wrapping around).
    thread_local std::vector<Range> merged;
    merged.clear();
    for (const Range &r : out) {
        if (!merged.empty() && r.t0 <= merged.back().t1) merged.back().t1 = std::max(merged.back().t1, r.t1);
        else merged.push_back(r);
    }
    out.swap(merged);
}

/** Sub-ranges of `within` where the xy distance lies in the piece's [d0, d1]. */
void SweptVolume::piece_ranges(double x, double y, const Piece &piece, const Range &within,
    std::vector<Range> &out) const {
    out.clear();
    thread_local std::vector<Range> outer, inner;
    inner.clear();
    // Where distance <= d1, minus where distance < d0.
    components(x, y, piece.d1, outer);
    if (piece.d0 > 0) components(x, y, piece.d0, inner);
    for (const Range &o : outer) {
        double t0 = std::max(o.t0, within.t0), t1 = std::min(o.t1, within.t1);
        if (t0 > t1) continue;
        double start = t0;
        for (const Range &i : inner) {
            if (i.t1 < start || i.t0 > t1) continue;
            // The inner range's ends have distance exactly d0, which belongs to the piece.
            if (i.t0 >= start) out.push_back({start, i.t0});
            start = std::max(start, i.t1);
        }
        if (start <= t1) out.push_back({start, t1});
    }
}

/** t in `range` with the smallest xy distance to (x, y). */
double SweptVolume::closest(const Range &range, double x, double y) const {
    if (fixed_distance_) return range.t0;
    if (!motion_.arc) {
        double t = ((x - motion_.p0[0]) * direction_[0] + (y - motion_.p0[1]) * direction_[1]) / length_;
        return std::max(range.t0, std::min(range.t1, t));
    }
    if (x == motion_.cx && y == motion_.cy) return range.t0;
    double phi = std::atan2(y - motion_.cy, x - motion_.cx);
    double a0 = motion_.start_angle + range.t0 * motion_.sweep;
    double a1 = motion_.start_angle + range.t1 * motion_.sweep;
    double lo = std::min(a0, a1), hi = std::max(a0, a1);
    double m = std::ceil((lo - phi) / kTwoPi);
    double angle = phi + m * kTwoPi;
    if (angle <= hi) {
        double t = (angle - motion_.start_angle) / motion_.sweep;
        return std::max(range.t0, std::min(range.t1, t));
    }
    return std::cos(a0 - phi) >= std::cos(a1 - phi) ? range.t0 : range.t1;
}

/** Minimum over t in `range` of sigma * tip height + g(xy distance). */
SweptVolume::Minimum SweptVolume::minimise(const Run &run, double sigma, const Range &range,
    double x, double y) const {
    Minimum best{kInf, range.t0, nullptr};
    auto consider = [&](double t) {
        const Piece *piece = nullptr;
        double g = run.envelope(distance(t, x, y), &piece);
        double value = sigma * motion_.height(t) + g;
        if (value < best.value) best = {value, t, piece};
    };
    if (fixed_distance_ || (motion_.arc && x == motion_.cx && y == motion_.cy)) {
        consider(range.t0);
        consider(range.t1);
        return best;
    }
    if (level_) {
        // g is nondecreasing, so the closest point is lowest.
        consider(closest(range, x, y));
        return best;
    }
    thread_local std::vector<Range> ranges;
    for (const Piece &piece : run.pieces) {
        piece_ranges(x, y, piece, range, ranges);
        auto f = [&](double t) {
            double d = std::max(piece.d0, std::min(piece.d1, distance(t, x, y)));
            return sigma * motion_.height(t) + piece.value(d);
        };
        auto take = [&](double t, double value) {
            if (value < best.value) best = {value, t, &piece};
        };
        for (const Range &r : ranges) {
            take(r.t0, f(r.t0));
            take(r.t1, f(r.t1));
            if (r.t1 <= r.t0) continue;
            if (!motion_.arc && piece.convex) {
                // Convex nondecreasing g of a convex distance, plus a linear height.
                double value;
                double t = golden(f, r.t0, r.t1, value);
                take(t, value);
                continue;
            }
            // Scan for local minima and refine each bracket.
            double span = motion_.arc ? std::fabs(motion_.sweep) * (r.t1 - r.t0) : 1.0;
            int samples = std::max(32, static_cast<int>(std::ceil(64 * span / kPi)));
            std::vector<double> values(samples + 1);
            for (int k = 0; k <= samples; ++k) values[k] = f(r.t0 + (r.t1 - r.t0) * k / samples);
            for (int k = 0; k <= samples; ++k) {
                bool left = k == 0 || values[k] <= values[k - 1];
                bool right = k == samples || values[k] <= values[k + 1];
                if (!left || !right) continue;
                double a = r.t0 + (r.t1 - r.t0) * std::max(0, k - 1) / samples;
                double b = r.t0 + (r.t1 - r.t0) * std::min(samples, k + 1) / samples;
                double value;
                double t = golden(f, a, b, value);
                take(t, value);
            }
        }
    }
    return best;
}

void SweptVolume::normal_at(const Minimum &minimum, double sigma, double x, double y, float out[3]) const {
    double nr = 0, nz = -sigma;
    double px, py, pz;
    motion_.position(minimum.t, px, py, pz);
    double ex = x - px, ey = y - py;
    double d = std::sqrt(ex * ex + ey * ey);
    if (minimum.piece) minimum.piece->normal(d, sigma, nr, nz);
    if (d > 0) {
        ex /= d;
        ey /= d;
    } else {
        ex = 1;
        ey = 0;
    }
    // The remaining material's normal points into the tool.
    out[0] = static_cast<float>(-nr * ex);
    out[1] = static_cast<float>(-nr * ey);
    out[2] = static_cast<float>(-nz);
}

void SweptVolume::intersect_z(double x, double y, std::vector<Span> &out) const {
    if (motion_.wire) { intersect_wire(2, x, y, out); return; }
    out.clear();
    thread_local std::vector<Range> stretches;
    for (const Run &run : profile_.runs()) {
        components(x, y, run.dmax, stretches);
        for (const Range &range : stretches) {
            Span span;
            if (run.widening) {
                Minimum low = minimise(run, 1, range, x, y);
                if (!std::isfinite(low.value)) continue;
                span.lo = low.value;
                normal_at(low, 1, x, y, span.lo_normal);
                span.hi = std::max(motion_.height(range.t0), motion_.height(range.t1)) + run.zb;
                span.hi_normal[0] = span.hi_normal[1] = 0;
                span.hi_normal[2] = -1;
            } else {
                Minimum high = minimise(run, -1, range, x, y);
                if (!std::isfinite(high.value)) continue;
                span.hi = -high.value;
                normal_at(high, -1, x, y, span.hi_normal);
                span.lo = std::min(motion_.height(range.t0), motion_.height(range.t1)) + run.za;
                span.lo_normal[0] = span.lo_normal[1] = 0;
                span.lo_normal[2] = 1;
            }
            if (span.hi > span.lo) out.push_back(span);
        }
    }
    merge(out);
}

void SweptVolume::intersect(uint32_t axis, double u, double v, std::vector<Span> &out) const {
    if (motion_.wire) { intersect_wire(axis, u, v, out); return; }
    if (!motion_.framed) {
        if (axis == 2) intersect_z(u, v, out);
        else intersect_horizontal(axis, u, v, out);
        return;
    }
    // The stock ray, at its own coordinate s, taken into the motion's frame: p = R^T (q - translation).
    double q[3] = {0, 0, 0}, e[3] = {0, 0, 0};
    if (axis == 2) {
        q[0] = u;
        q[1] = v;
    } else if (axis == 0) {
        q[1] = u;
        q[2] = v;
    } else {
        q[0] = u;
        q[2] = v;
    }
    e[axis] = 1;
    const double *r = motion_.rotation, *t = motion_.translation;
    double o[3], d[3];
    for (int k = 0; k < 3; ++k) {
        o[k] = r[k] * (q[0] - t[0]) + r[3 + k] * (q[1] - t[1]) + r[6 + k] * (q[2] - t[2]);
        d[k] = r[k] * e[0] + r[3 + k] * e[1] + r[6 + k] * e[2];
    }
    intersect_line(o, d, out);
    for (Span &span : out)
        for (float *n : {span.lo_normal, span.hi_normal}) {
            const double l[3] = {n[0], n[1], n[2]};
            for (int k = 0; k < 3; ++k) n[k] = static_cast<float>(r[3 * k] * l[0] + r[3 * k + 1] * l[1] + r[3 * k + 2] * l[2]);
        }
}

void SweptVolume::intersect_horizontal(uint32_t axis, double across, double z, std::vector<Span> &out) const {
    out.clear();
    const int side = axis == 0 ? 1 : 0; // world axis of `across`
    if (!(z >= bounds_.min[2] && z <= bounds_.max[2] && across >= bounds_.min[side] && across <= bounds_.max[side]))
        return;
    // In this frame the ray runs along +x at y = across.
    along_x(axis == 0 ? motion_ : swapped(motion_), across, z, out);
    for (Span &span : out)
        for (float *n : {span.lo_normal, span.hi_normal}) {
            const float x = n[0], y = n[1];
            n[axis] = x;
            n[side] = y;
        }
}

void SweptVolume::along_x(const Motion &m, double across, double z, std::vector<Span> &out) const {
    out.clear();
    if (!(z >= bounds_.min[2] && z <= bounds_.max[2])) return;
    const int axis = 0, side = 1;
    auto normal = [&](double s, double t, double h, double outward, float n[3]) {
        double px, py, pz;
        m.position(t, px, py, pz);
        double ex = s - px, ey = across - py, length = std::hypot(ex, ey);
        if (length > 0) {
            ex /= length;
            ey /= length;
        } else {
            ex = outward;
            ey = 0;
        }
        const Section *section = nullptr;
        double nr = 1, nz = 0;
        profile_.section_radius(h, &section);
        if (section) section->normal(h, nr, nz);
        // The remaining material's normal points into the tool.
        n[axis] = static_cast<float>(-nr * ex);
        n[side] = static_cast<float>(-nr * ey);
        n[2] = static_cast<float>(-nz);
    };
    auto add = [&](double lo, double t_lo, double h_lo, double hi, double t_hi, double h_hi) {
        if (!(hi > lo)) return;
        Span span;
        span.lo = lo;
        span.hi = hi;
        normal(lo, t_lo, h_lo, -1, span.lo_normal);
        normal(hi, t_hi, h_hi, 1, span.hi_normal);
        out.push_back(span);
    };

    if (fixed_distance_) {
        // A plunge sweeps its widest section over the heights it passes.
        double px, py, pz;
        m.position(0, px, py, pz);
        double h0 = z - std::max(m.height(0), m.height(1)), h1 = z - std::min(m.height(0), m.height(1));
        double at = 0;
        double r = profile_.largest_radius(h0, h1, at, nullptr);
        double dy = across - py;
        if (r < std::fabs(dy)) return;
        double w = std::sqrt(r * r - dy * dy);
        add(px - w, 0, at, px + w, 0, at);
        return;
    }

    if (level_) {
        double h = z - m.height(0);
        double r = profile_.section_radius(h);
        if (!(r > 0)) return;
        thread_local std::vector<double> ends;
        offset_spans(m, r, across, ends);
        for (size_t k = 0; k < ends.size(); k += 2)
            add(ends[k], nearest(m, ends[k], across), h, ends[k + 1], nearest(m, ends[k + 1], across), h);
        return;
    }

    // Ramps and helices. The pose at t meets the ray where the section at
    // height h(t) reaches it: margin(t) = R(h(t)) - |across - y(t)| >= 0.
    const double z0 = m.height(0), rise = m.height(1) - z0;
    auto height = [&](double t) { return z - (z0 + t * rise); };
    auto margin = [&](double t) {
        double px, py, pz;
        m.position(t, px, py, pz);
        return profile_.section_radius(height(t)) - std::fabs(across - py);
    };
    auto reach = [&](double t, double &px) {
        double py, pz;
        m.position(t, px, py, pz);
        double r = std::max(0.0, profile_.section_radius(height(t))), dy = across - py;
        return std::sqrt(std::max(0.0, r * r - dy * dy));
    };
    auto samples = [&](double a, double b) {
        double turn = m.arc ? std::fabs(m.sweep) * (b - a) : 0;
        return std::max(32, static_cast<int>(std::ceil(64 * turn / kPi)));
    };
    // Split where the section stops being smooth or the axis crosses the
    // ray's vertical plane (where |across - y| has its corner).
    thread_local std::vector<double> breaks;
    breaks.assign({0.0, 1.0});
    auto split = [&](double t) {
        if (t > 0 && t < 1) breaks.push_back(t);
    };
    for (double b : profile_.breaks()) split((z - z0 - b) / rise);
    if (!m.arc) {
        double dy = m.p1[1] - m.p0[1];
        if (dy != 0) split((across - m.p0[1]) / dy);
    } else if (m.radius > 0 && m.sweep != 0) {
        double sine = (across - m.cy) / m.radius;
        if (std::fabs(sine) <= 1) {
            double lo = std::min(m.start_angle, m.start_angle + m.sweep);
            double hi = std::max(m.start_angle, m.start_angle + m.sweep);
            for (double angle : {std::asin(sine), kPi - std::asin(sine)})
                for (double k = std::ceil((lo - angle) / kTwoPi); angle + k * kTwoPi <= hi; k += 1)
                    split((angle + k * kTwoPi - m.start_angle) / m.sweep);
        }
    }
    std::sort(breaks.begin(), breaks.end());
    breaks.erase(std::unique(breaks.begin(), breaks.end()), breaks.end());

    // Stretches of t where the pose meets the ray.
    auto bisect = [&](double in, double out) {
        for (int i = 0; i < 200; ++i) {
            double mid = 0.5 * (in + out);
            if (mid == in || mid == out) break;
            if (margin(mid) >= 0) in = mid;
            else out = mid;
        }
        return in;
    };
    thread_local std::vector<Range> parts;
    thread_local std::vector<double> ts, fs;
    parts.clear();
    for (size_t k = 0; k + 1 < breaks.size(); ++k) {
        const double a = breaks[k], b = breaks[k + 1];
        double mid = height(0.5 * (a + b));
        if (mid < profile_.base() || mid > profile_.height()) continue;
        if (!m.arc) {
            // A machine's measured motion is never quite level, so nearly every segment a simulation cuts is a ramp:
            // straight flanks are worth their closed form.
            const Section *section = nullptr;
            const double radius = profile_.section_radius(mid, &section);
            const bool flank = section && section->z1 > section->z0 && section->radius_at(mid) == radius;
            if (!(flank && section->arc)) {
                RampStretch stretch;
                stretch.t0 = a;
                stretch.t1 = b;
                stretch.r0 = flank ? section->radius_at(height(a)) : radius;
                stretch.r1 = flank ? section->radius_at(height(b)) : radius;
                double t_lo, t_hi, lo, hi;
                if (stretch.sweep(m, across, t_lo, lo, t_hi, hi)) add(lo, t_lo, height(t_lo), hi, t_hi, height(t_hi));
                // Where the profile steps, the pose at the step has the wider disc.
                for (double t : {a, b}) {
                    if (!(profile_.section_radius(height(t)) > (t == a ? stretch.r0 : stretch.r1))) continue;
                    double px;
                    const double w = reach(t, px);
                    add(px - w, t, height(t), px + w, t, height(t));
                }
                continue;
            }
        }
        const int n = samples(a, b);
        ts.resize(n + 1);
        fs.resize(n + 1);
        for (int i = 0; i <= n; ++i) {
            ts[i] = i == n ? b : a + (b - a) * i / n;
            fs[i] = margin(ts[i]);
        }
        bool inside = fs[0] >= 0;
        double start = a;
        for (int i = 1; i <= n; ++i) {
            bool now = fs[i] >= 0;
            if (now == inside) continue;
            if (now) start = bisect(ts[i], ts[i - 1]);
            else parts.push_back({start, bisect(ts[i - 1], ts[i])});
            inside = now;
        }
        if (inside) parts.push_back({start, b});
        // Stretches the samples step over, around local maxima that sampled short.
        for (int i = 0; i <= n; ++i) {
            if (fs[i] >= 0 || (i > 0 && fs[i] < fs[i - 1]) || (i < n && fs[i] < fs[i + 1])) continue;
            double lo = ts[std::max(0, i - 1)], hi = ts[std::min(n, i + 1)];
            double value;
            double t = golden([&](double t) { return -margin(t); }, lo, hi, value);
            if (-value >= 0) parts.push_back({bisect(t, lo), bisect(t, hi)});
        }
    }

    // Over each stretch the swept interval runs from the least x - w to the greatest x + w.
    for (const Range &part : parts) {
        const int n = samples(part.t0, part.t1);
        double t_lo, t_hi;
        double lo = scan_minimum([&](double t) {
            double px;
            double w = reach(t, px);
            return px - w;
        }, part.t0, part.t1, n, t_lo);
        double hi = -scan_minimum([&](double t) {
            double px;
            double w = reach(t, px);
            return -(px + w);
        }, part.t0, part.t1, n, t_hi);
        add(lo, t_lo, height(t_lo), hi, t_hi, height(t_hi));
    }
    merge(out);
}

void SweptVolume::intersect_line(const double o[3], const double d[3], std::vector<Span> &out) const {
    out.clear();
    // The stretch of the line inside the bounds.
    double s0 = -kInf, s1 = kInf;
    for (int k = 0; k < 3; ++k) {
        if (std::fabs(d[k]) < 1e-15) {
            if (o[k] < bounds_.min[k] || o[k] > bounds_.max[k]) return;
            continue;
        }
        double a = (bounds_.min[k] - o[k]) / d[k], b = (bounds_.max[k] - o[k]) / d[k];
        s0 = std::max(s0, std::min(a, b));
        s1 = std::min(s1, std::max(a, b));
    }
    if (!(s1 > s0)) return;
    const double across = std::hypot(d[0], d[1]);
    if (across < 1e-12) {
        // Along the tool axis: the vertical ray through the point, its heights read as s.
        intersect_z(o[0], o[1], out);
        for (Span &span : out) {
            span.lo -= o[2];
            span.hi -= o[2];
            if (d[2] < 0) {
                double lo = -span.hi, hi = -span.lo;
                float low[3], high[3];
                std::copy_n(span.hi_normal, 3, low);
                std::copy_n(span.lo_normal, 3, high);
                span.lo = lo;
                span.hi = hi;
                std::copy_n(low, 3, span.lo_normal);
                std::copy_n(high, 3, span.hi_normal);
            }
        }
        if (d[2] < 0) std::reverse(out.begin(), out.end());
        return;
    }
    if (std::fabs(d[2]) < 1e-12) {
        // Level: turn the motion about Z so that the line runs along +x.
        const double c = d[0] / across, sn = d[1] / across;
        const double start = c * o[0] + sn * o[1], offset = c * o[1] - sn * o[0];
        along_x(turned(motion_, c, sn), offset, o[2], out);
        for (Span &span : out) {
            span.lo -= start;
            span.hi -= start;
            for (float *n : {span.lo_normal, span.hi_normal}) {
                const double x = n[0], y = n[1];
                n[0] = static_cast<float>(c * x - sn * y);
                n[1] = static_cast<float>(sn * x + c * y);
            }
        }
        return;
    }

    // Sloped across the tool axis. How far inside the swept tool the point at s lies (>= 0 inside), and the motion
    // parameter and height above the tip that give it.
    const double h_lo = std::min(motion_.height(0), motion_.height(1)), h_hi = std::max(motion_.height(0), motion_.height(1));
    auto point = [&](double s, double p[3]) {
        for (int k = 0; k < 3; ++k) p[k] = o[k] + s * d[k];
    };
    auto margin = [&](double s, double &t_at, double &w_at) -> double {
        double p[3];
        point(s, p);
        if (level_) {
            t_at = nearest(motion_, p[0], p[1]);
            w_at = p[2] - h_lo;
            return profile_.section_radius(w_at) - path_distance(motion_, p[0], p[1]);
        }
        if (fixed_distance_) {
            t_at = 0;
            double r = profile_.largest_radius(p[2] - h_hi, p[2] - h_lo, w_at, nullptr);
            return r - distance(0, p[0], p[1]);
        }
        // Ramps and helices: the best pose.
        auto at = [&](double t) {
            return profile_.section_radius(p[2] - motion_.height(t)) - distance(t, p[0], p[1]);
        };
        const int n = motion_.arc ? std::max(32, static_cast<int>(std::ceil(64 * std::fabs(motion_.sweep) / kPi))) : 32;
        int best = 0;
        double best_value = -kInf;
        for (int i = 0; i <= n; ++i) {
            double v = at(double(i) / n);
            if (v > best_value) {
                best_value = v;
                best = i;
            }
        }
        double value;
        t_at = golden([&](double t) { return -at(t); }, double(std::max(0, best - 1)) / n, double(std::min(n, best + 1)) / n, value);
        w_at = p[2] - motion_.height(t_at);
        return std::max(best_value, -value);
    };
    auto inside = [&](double s) {
        double t, w;
        return margin(s, t, w) >= 0;
    };
    auto normal = [&](double s, float n[3]) {
        double t, w, p[3];
        margin(s, t, w);
        point(s, p);
        const Section *section = nullptr;
        double nr = 1, nz = 0;
        if (std::fabs(w - profile_.height()) < 1e-9) {
            nr = 0;
            nz = 1;
        } else if (std::fabs(w - profile_.base()) < 1e-9) {
            nr = 0;
            nz = -1;
        } else {
            profile_.section_radius(w, &section);
            if (section) section->normal(w, nr, nz);
        }
        double px, py, pz;
        motion_.position(t, px, py, pz);
        double ex = p[0] - px, ey = p[1] - py, length = std::hypot(ex, ey);
        if (length > 0) {
            ex /= length;
            ey /= length;
        } else {
            ex = 1;
            ey = 0;
        }
        // The remaining material's normal points into the tool.
        n[0] = static_cast<float>(-nr * ex);
        n[1] = static_cast<float>(-nr * ey);
        n[2] = static_cast<float>(-nz);
    };
    auto bisect = [&](double in, double out_s) {
        for (int i = 0; i < 200; ++i) {
            double mid = 0.5 * (in + out_s);
            if (mid == in || mid == out_s) break;
            if (inside(mid)) in = mid;
            else out_s = mid;
        }
        return in;
    };
    // Split where the section stops being smooth: heights above the tip at the profile's breaks and ends.
    thread_local std::vector<double> breaks;
    breaks.assign({s0, s1});
    auto split = [&](double height) {
        for (double h : {h_lo, h_hi}) {
            double s = (h + height - o[2]) / d[2];
            if (s > s0 && s < s1) breaks.push_back(s);
        }
    };
    for (double b : profile_.breaks()) split(b);
    split(profile_.base());
    split(profile_.height());
    std::sort(breaks.begin(), breaks.end());
    breaks.erase(std::unique(breaks.begin(), breaks.end()), breaks.end());
    // Steps small against the tool: a sloped line crosses its narrowest section in a few of them.
    const double step = std::max(1e-6, profile_.radius() / 8);
    thread_local std::vector<double> ss, fs;
    thread_local std::vector<std::pair<double, double>> parts;
    parts.clear();
    for (size_t k = 0; k + 1 < breaks.size(); ++k) {
        const double a = breaks[k], b = breaks[k + 1];
        const int n = std::max(8, static_cast<int>(std::ceil((b - a) / step)));
        ss.resize(n + 1);
        fs.resize(n + 1);
        for (int i = 0; i <= n; ++i) {
            ss[i] = i == n ? b : a + (b - a) * i / n;
            double t, w;
            fs[i] = margin(ss[i], t, w);
        }
        bool in = fs[0] >= 0;
        double start = a;
        for (int i = 1; i <= n; ++i) {
            bool now = fs[i] >= 0;
            if (now == in) continue;
            if (now) start = bisect(ss[i], ss[i - 1]);
            else parts.push_back({start, bisect(ss[i - 1], ss[i])});
            in = now;
        }
        if (in) parts.push_back({start, b});
        // Stretches the samples step over, around local maxima that sampled short.
        for (int i = 0; i <= n; ++i) {
            if (fs[i] >= 0 || (i > 0 && fs[i] < fs[i - 1]) || (i < n && fs[i] < fs[i + 1])) continue;
            double lo = ss[std::max(0, i - 1)], hi = ss[std::min(n, i + 1)];
            double value;
            double peak = golden([&](double s) {
                double t, w;
                return -margin(s, t, w);
            }, lo, hi, value);
            if (-value >= 0) parts.push_back({bisect(peak, lo), bisect(peak, hi)});
        }
    }
    for (const auto &part : parts) {
        if (!(part.second > part.first)) continue;
        Span span;
        span.lo = part.first;
        span.hi = part.second;
        normal(span.lo, span.lo_normal);
        normal(span.hi, span.hi_normal);
        out.push_back(span);
    }
    merge(out);
}

} // namespace stockkit
