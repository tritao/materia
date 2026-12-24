// Swept wire slabs, connected components, material witnesses, segment exposure,
// mass properties and rectangular material enclosures through the C ABI.
#include "test_support.h"

#include <limits>
#include <random>

namespace {

using namespace sk_test;

struct MeshData {
    std::vector<float> positions, normals;
    std::vector<uint32_t> indices, sources, colors;
};

template <typename T>
std::vector<T> mesh_stream(sk_mesh_handle m, sk_result (*copy)(sk_mesh_handle, uint8_t *, uint32_t *)) {
    uint32_t size = 0;
    copy(m, nullptr, &size);
    std::vector<T> values(size / sizeof(T));
    check(copy(m, reinterpret_cast<uint8_t *>(values.data()), &size) == SK_OK, "mesh stream");
    return values;
}

MeshData mesh_of(sk_stock_handle s, uint32_t tx, uint32_t ty, uint32_t nx, uint32_t ny, uint32_t flags,
    sk_mesh_handle *keep = nullptr) {
    sk_mesh_handle m{};
    check(sk_stock_mesh(s, tx, ty, nx, ny, flags, &m) == SK_OK, "mesh");
    MeshData d;
    d.positions = mesh_stream<float>(m, sk_mesh_copy_positions);
    d.indices = mesh_stream<uint32_t>(m, sk_mesh_copy_indices);
    d.sources = mesh_stream<uint32_t>(m, sk_mesh_copy_triangle_sources);
    d.colors = mesh_stream<uint32_t>(m, sk_mesh_copy_colors);
    if (keep) *keep = m;
    else sk_mesh_destroy(m);
    return d;
}

double enclosed(const MeshData &d) {
    double total = 0;
    for (size_t k = 0; k < d.indices.size(); k += 3) {
        const float *a = &d.positions[3 * d.indices[k]], *b = &d.positions[3 * d.indices[k + 1]];
        const float *c = &d.positions[3 * d.indices[k + 2]];
        total += (double(a[0]) * (double(b[1]) * c[2] - double(b[2]) * c[1]) -
                     double(a[1]) * (double(b[0]) * c[2] - double(b[2]) * c[0]) +
                     double(a[2]) * (double(b[0]) * c[1] - double(b[1]) * c[0])) /
            6;
    }
    return total;
}

bool closed_surface(const std::vector<const MeshData *> &parts) {
    std::map<std::array<float, 3>, uint32_t> welded;
    std::map<std::pair<uint32_t, uint32_t>, int> edges;
    for (const MeshData *d : parts)
        for (size_t k = 0; k < d->indices.size(); k += 3) {
            uint32_t id[3];
            for (int c = 0; c < 3; ++c) {
                const float *p = &d->positions[3 * d->indices[k + c]];
                id[c] = welded.emplace(std::array<float, 3>{p[0], p[1], p[2]}, uint32_t(welded.size())).first->second;
            }
            if (id[0] == id[1] || id[1] == id[2] || id[2] == id[0]) continue;
            for (int c = 0; c < 3; ++c) {
                uint32_t a = id[c], b = id[(c + 1) % 3];
                if (a < b) ++edges[{a, b}];
                else --edges[{b, a}];
            }
        }
    for (const auto &e : edges)
        if (e.second != 0) return false;
    return true;
}

bool same_rays(sk_stock_handle a, sk_stock_handle b) {
    Rays x = read_all(a), y = read_all(b);
    return x.counts == y.counts && x.intervals.size() == y.intervals.size() &&
        std::memcmp(x.intervals.data(), y.intervals.data(), x.intervals.size() * sizeof(sk_interval)) == 0;
}

sk_move wire_move(std::array<double, 3> a, std::array<double, 3> b,
    std::array<double, 3> c, std::array<double, 3> d, double radius = 0.25, double tolerance = 0.001) {
    sk_move m{};
    m.struct_size = sizeof m;
    m.kind = SK_MOVE_WIRE;
    m.source = 73;
    std::copy(a.begin(), a.end(), m.start);
    std::copy(b.begin(), b.end(), m.start_b);
    std::copy(c.begin(), c.end(), m.end);
    std::copy(d.begin(), d.end(), m.end_b);
    m.wire_radius = radius;
    m.wire_tolerance = tolerance;
    return m;
}

void remaining_segment_exposure() {
    auto s = box_stock(lattice(0.5, 0.5, 0.5, 1, 10, 10, 10), 0, 0, 0, 10, 10, 10);
    uint32_t axis = 99, work = 0, count = 8;
    double margin = 0;
    sk_fraction_interval spans[8]{};
    auto query = [&](double x, double y0, double y1, double radius, uint32_t budget = 100000) {
        count = 8;
        return sk_stock_segment_exposure(s, x, y0, 5, x, y1, 5, radius, budget, &axis, &work, &margin, spans, &count);
    };
    sk_stock_info before{}, after{};
    sk_stock_get_info(s, &before);
    check(query(5, -5, 15, 0) == SK_OK && axis == SK_AXIS_Y && count == 1, "dominant-axis remaining material exposure");
    near(spans[0].from, 0.25, 1e-12, "exposure enters exact dexel depth");
    near(spans[0].to, 0.75, 1e-12, "exposure exits exact dexel depth");
    near(margin, 1 / std::sqrt(2.0), 1e-12, "exposure reports transverse column resolution");
    for (uint32_t along = 0; along < 3; ++along) {
        double a[3] = {5, 5, 5}, b[3] = {5, 5, 5};
        a[along] = -5;
        b[along] = 15;
        count = 8;
        check(sk_stock_segment_exposure(s, a[0], a[1], a[2], b[0], b[1], b[2], 0, 100000,
            &axis, &work, &margin, spans, &count) == SK_OK && axis == along && count == 1,
            "rotated exposure uses its matching grid");
        near(spans[0].to - spans[0].from, 0.5, 1e-12, "rotating a wire preserves box contact length");
    }
    count = 8;
    check(sk_stock_segment_exposure(s, -5, -5, -5, 15, 15, 15, 0, 100000, &axis, &work, &margin, spans, &count) == SK_OK && count == 1,
        "a tilted wire unions neighboring material columns without artificial gaps");
    near(spans[0].from, 0.25, 1e-12, "tilted wire contact entry");
    near(spans[0].to, 0.75, 1e-12, "tilted wire contact exit");
    check(query(-0.5, -5, 15, 1) == SK_OK && count == 1, "finite-radius exposure reaches material beside the line");
    near(spans[0].from, (5 - std::sqrt(0.75)) / 20, 1e-12, "rounded box contact entry is Euclidean");
    near(spans[0].to, (15 + std::sqrt(0.75)) / 20, 1e-12, "rounded box contact exit is Euclidean");
    check(query(-2, -5, 15, 1) == SK_OK && count == 0, "distant line has no material exposure");
    check(query(5, -5, 15, 0, 1) == SK_ERROR_LIMIT && count == 0, "exposure work is bounded");
    check(query(5, 5, 5, 0) == SK_ERROR_INVALID_ARGUMENT, "zero-length exposure refuses");
    check(query(5, -5, 15, -1) == SK_ERROR_INVALID_ARGUMENT, "negative radius refuses");
    sk_stock_get_info(s, &after);
    check(before.volume == after.volume && before.rays_tested == after.rays_tested &&
        before.rays_changed == after.rays_changed, "exposure queries do not change stock or cut statistics");
    auto t = flat(1, 10);
    auto move = wire_move({-1, 3, -1}, {11, 3, -1}, {-1, 3, 11}, {11, 3, 11}, 0.25);
    cut_results(s, t, {move}, "cut a sub-grid gap through the material");
    check(query(5, -5, 15, 0) == SK_OK && count == 2, "remaining exposure sees a kerf thinner than the grid spacing");
    near(spans[0].to, (5 + 2.75) / 20, 1e-12, "first remaining piece ends at the cut face");
    near(spans[1].from, (5 + 3.25) / 20, 1e-12, "second remaining piece starts beyond the kerf");
    check(query(5, 15, -5, 0) == SK_OK && count == 2, "reversed wire retains sorted axial fractions");
    near(spans[0].to, (15 - 3.25) / 20, 1e-12, "reversed wire first contact");
    near(spans[1].from, (15 - 2.75) / 20, 1e-12, "reversed wire second contact");
    count = 0;
    check(sk_stock_segment_exposure(s, 5, -5, 5, 5, 15, 5, 0, 100000, &axis, &work, &margin, nullptr, &count) == SK_ERROR_LIMIT && count == 2,
        "exposure reports queried output capacity");
    check(query(5, -5, 15, 0.1) == SK_OK && count == 2, "near-field exposure retains the remaining material gap");
    near(spans[1].from - spans[0].to, 0.3 / 20, 1e-12, "Euclidean influence radius reduces the gap at both faces");
    sk_stock_destroy(s);
    sk_tool_destroy(t);
    auto large = box_stock(lattice(0.5, 0.5, 0.5, 1, 100, 100, 100), 0, 0, 0, 100, 100, 100);
    count = 8;
    check(sk_stock_segment_exposure(large, 0, -10, 0, 100, 110, 100, 0, 2000, &axis, &work, &margin, spans, &count) == SK_OK && count == 1,
        "tilted exposure visits a narrow footprint within its work budget");
    near(spans[0].from, 1.0 / 12, 1e-12, "long tilted exposure entry");
    near(spans[0].to, 11.0 / 12, 1e-12, "long tilted exposure exit");
    sk_stock_destroy(large);
    auto si = box_stock(lattice(0.0005, 0.0005, 0.0005, 0.001, 10, 10, 10), 0, 0, 0, 0.01, 0.01, 0.01);
    auto si_tool = flat(0.001, 0.01);
    auto si_move = wire_move({-0.001, 0.003, -0.001}, {0.011, 0.003, -0.001},
        {-0.001, 0.003, 0.011}, {0.011, 0.003, 0.011}, 0.00025);
    cut_results(si, si_tool, {si_move}, "SI-scale exposure cut");
    count = 8;
    check(sk_stock_segment_exposure(si, 0.005, -0.005, 0.005, 0.005, 0.015, 0.005, 0, 100000,
        &axis, &work, &margin, spans, &count) == SK_OK && count == 2, "SI-scale exposure retains its two actual intervals");
    near((spans[0].to - spans[0].from + spans[1].to - spans[1].from) * 0.02, 0.0095, 1e-14,
        "zero-radius SI contact has no cancellation-induced extra coverage");
    sk_stock_destroy(si);
    sk_tool_destroy(si_tool);
}

void pending_wire_exposure() {
    for (double scale : {1.0, 0.001}) for (bool z_only : {false, true}) {
        auto grid = lattice(.5 * scale, .5 * scale, .5 * scale, scale, 10, 10, 10);
        if (z_only) grid.axes = SK_AXES_Z;
        auto source = box_stock(grid, 0, 0, 0, 10 * scale, 10 * scale, 10 * scale);
        auto actual = box_stock(grid, 0, 0, 0, 10 * scale, 10 * scale, 10 * scale);
        auto tool = flat(scale, 10 * scale);
        auto scaled = [&](std::array<double, 3> a, std::array<double, 3> b,
                std::array<double, 3> c, std::array<double, 3> d, double radius) {
            for (auto *p : {&a, &b, &c, &d}) for (auto &v : *p) v *= scale;
            return wire_move(a, b, c, d, radius * scale, .01 * scale);
        };
        auto initial = scaled({-1, 2, -1}, {11, 2, -1}, {-1, 2, 11}, {11, 2, 11}, .1);
        cut_results(source, tool, {initial}, "pending exposure initial source");
        cut_results(actual, tool, {initial}, "pending exposure initial oracle");
        std::vector<sk_move> pending{
            scaled({-1, 3, -1}, {11, 3, -1}, {-1, 3, 11}, {11, 3, 11}, .25),
            scaled({-1, 7, -1}, {11, 6, -1}, {-1, 7, 11}, {11, 8, 11}, .18),
            scaled({4, -1, -1}, {4, 11, -1}, {4, -1, 11}, {4, 11, 11}, .12),
            scaled({-1, 3, -1}, {11, 3, -1}, {-1, 3, 11}, {11, 3, 11}, .25),
            scaled({6, -1, 5}, {6, 11, 5}, {6, -1, 5}, {6, 11, 5}, .4),
            scaled({-10, 0, 0}, {-10, 10, 0}, {-10, 0, 10}, {-10, 10, 10}, .3)};
        const auto before = info_of(source);
        const auto revisions = revisions_of(source);
        for (size_t prefix = 0; prefix <= pending.size(); ++prefix) {
            if (prefix) cut_results(actual, tool, {pending[prefix - 1]}, "pending exposure immediate oracle");
            for (uint32_t along = 0; along < 4; ++along) for (bool reverse : {false, true}) for (double radius : {0., .13 * scale}) {
                double a[3] = {5 * scale, 5 * scale, 5 * scale}, b[3] = {5 * scale, 5 * scale, 5 * scale};
                if (along < 3) { a[along] = -5 * scale; b[along] = 15 * scale; }
                else { a[0] = -2 * scale; a[1] = -3 * scale; a[2] = -4 * scale; b[0] = 12 * scale; b[1] = 13 * scale; b[2] = 14 * scale; }
                if (reverse) for (int k = 0; k < 3; ++k) std::swap(a[k], b[k]);
                uint32_t axis1 = 99, axis2 = 99, work1 = 0, work2 = 0, n1 = 64, n2 = 64;
                double margin1 = 0, margin2 = 0;
                sk_fraction_interval x[64]{}, y[64]{};
                auto query = [&](uint32_t budget, sk_fraction_interval *out, uint32_t &count) {
                    return sk_stock_segment_exposure_after_wire(source, pending.data(), uint32_t(prefix),
                        a[0], a[1], a[2], b[0], b[1], b[2], radius, budget, &axis1, &work1, &margin1, out, &count);
                };
                check(query(1000000, x, n1) == SK_OK, "read pending wire exposure");
                const auto required_work = work1;
                check(sk_stock_segment_exposure(actual, a[0], a[1], a[2], b[0], b[1], b[2], radius, 1000000,
                    &axis2, &work2, &margin2, y, &n2) == SK_OK, "read immediately cut exposure");
                check(axis1 == axis2 && margin1 == margin2 && n1 == n2, "pending and cut exposures have identical partition");
                if (n1 == n2) for (uint32_t n = 0; n < n1; ++n)
                    check(x[n].from == y[n].from && x[n].to == y[n].to, "pending exposure is bit-identical to immediate cutting");
                if (required_work > 0) {
                    uint32_t count = 64;
                    check(query(required_work, x, count) == SK_OK, "exact pending work budget succeeds");
                    count = 64;
                    check(query(required_work - 1, x, count) == SK_ERROR_LIMIT && count == 0, "one less pending work unit refuses without partial output");
                }
                if (n1) {
                    uint32_t count = 0;
                    check(query(1000000, nullptr, count) == SK_ERROR_LIMIT && count == n1, "pending exposure reports required capacity");
                }
            }
        }
        uint32_t axis = 0, work = 0, count = 64;
        double margin = 0;
        sk_fraction_interval out[64]{};
        auto invalid = [&](const sk_move *moves, uint32_t size) {
            count = 64;
            return sk_stock_segment_exposure_after_wire(source, moves, size, 0, 0, 0, scale, scale, scale, 0, 1000000,
                &axis, &work, &margin, out, &count);
        };
        check(invalid(nullptr, 1) == SK_ERROR_INVALID_ARGUMENT, "null pending array refuses");
        auto bad = pending.front();
        bad.kind = SK_MOVE_LINE;
        check(invalid(&bad, 1) == SK_ERROR_INVALID_ARGUMENT, "nonwire pending move refuses");
        bad = pending.front();
        bad.wire_radius = 0;
        check(invalid(&bad, 1) == SK_ERROR_INVALID_ARGUMENT, "invalid pending wire refuses");
        bad = pending.front();
        bad.end[0] = std::numeric_limits<double>::quiet_NaN();
        check(invalid(&bad, 1) == SK_ERROR_INVALID_ARGUMENT, "nonfinite pending wire refuses");
        const auto after = info_of(source);
        check(before.volume == after.volume && before.rays_tested == after.rays_tested && before.rays_changed == after.rays_changed,
            "successful and refused pending queries preserve source statistics");
        check(revisions == revisions_of(source), "pending queries leave tile revisions unchanged");
        auto pristine = box_stock(grid, 0, 0, 0, 10 * scale, 10 * scale, 10 * scale);
        cut_results(pristine, tool, {initial}, "pending exposure untouched oracle");
        check(same_rays(source, pristine), "pending queries preserve source surfaces and provenance");
        sk_stock_destroy(pristine);
        sk_stock_destroy(source);
        sk_stock_destroy(actual);
        sk_tool_destroy(tool);
    }
}

std::vector<sk_component> components_of(sk_stock_handle s) {
    uint32_t n = 0;
    sk_result r = sk_stock_components(s, nullptr, &n);
    check(r == SK_OK || r == SK_ERROR_LIMIT, "component size query");
    std::vector<sk_component> out(n);
    check(sk_stock_components(s, out.data(), &n) == SK_OK, "component read");
    return out;
}

std::vector<sk_component> scalar_components(sk_stock_handle stock, const sk_lattice &l,
        std::vector<uint32_t> *interval_labels = nullptr) {
    std::array<Rays, 3> rays = {read_all(stock, 0), read_all(stock, 1), read_all(stock, 2)};
    uint32_t base[3] = {0, uint32_t(rays[0].intervals.size()), uint32_t(rays[0].intervals.size() + rays[1].intervals.size())};
    uint32_t total = base[2] + uint32_t(rays[2].intervals.size());
    std::vector<uint32_t> parent(total);
    std::vector<uint8_t> sampled(total, 0);
    for (uint32_t n = 0; n < total; ++n) parent[n] = n;
    auto find = [&](uint32_t id) { while (parent[id] != id) { parent[id] = parent[parent[id]]; id = parent[id]; } return id; };
    auto join = [&](uint32_t a, uint32_t b) { a = find(a); b = find(b); if (a != b) parent[std::max(a, b)] = std::min(a, b); };
    auto id = [&](uint32_t axis, uint32_t i, uint32_t j, uint32_t n) { return base[axis] + rays[axis].offsets[size_t(j) * rays[axis].ni + i] + n; };
    uint32_t us[3] = {1, 0, 0}, vs[3] = {2, 2, 1};
    for (uint32_t axis = 0; axis < 2; ++axis) {
        uint32_t nu = l.count[us[axis]], nv = l.count[2];
        for (uint32_t j = 0; j < nv; ++j) for (uint32_t i = 0; i < nu; ++i) {
            uint32_t count;
            auto r = rays[axis].at(i, j, count);
            double z = l.origin[2] + j * l.spacing;
            for (uint32_t n = 0; n < count; ++n) {
                double first = std::ceil((r[n].lo - l.origin[axis]) / l.spacing);
                double last = std::floor((r[n].hi - l.origin[axis]) / l.spacing);
                int64_t a = int64_t(std::max(0.0, std::min(first, double(l.count[axis]))));
                int64_t b = int64_t(std::max(-1.0, std::min(last, double(l.count[axis]) - 1)));
                for (int64_t k = a; k <= b; ++k) {
                    uint32_t x = axis == 0 ? uint32_t(k) : i, y = axis == 0 ? i : uint32_t(k), zn;
                    auto zr = rays[2].at(x, y, zn);
                    uint32_t m = 0;
                    while (m < zn && zr[m].hi < z) ++m;
                    if (m < zn && zr[m].lo <= z) {
                        auto aid = id(axis, i, j, n), zid = id(2, x, y, m);
                        sampled[aid] = sampled[zid] = 1;
                        join(aid, zid);
                    }
                }
            }
        }
    }
    for (uint32_t axis = 0; axis < 3; ++axis) {
        uint32_t nu = l.count[us[axis]], nv = l.count[vs[axis]];
        auto link = [&](uint32_t i, uint32_t j, uint32_t ni, uint32_t nj) {
            uint32_t an, bn;
            auto a = rays[axis].at(i, j, an), b = rays[axis].at(ni, nj, bn);
            auto plane = [&](uint32_t x, uint32_t y, bool high) {
                auto na = high ? a[x].hi_normal : a[x].lo_normal, nb = high ? b[y].hi_normal : b[y].lo_normal;
                double length = 0;
                for (uint32_t k = 0; k < 3; ++k) { if (std::fabs(na[k] - nb[k]) > 1e-7) return false; length += na[k] * na[k]; }
                if (length < 0.99) return false;
                double along = (high ? a[x].hi : a[x].lo) - (high ? b[y].hi : b[y].lo);
                double distance = na[axis] * along +
                    na[us[axis]] * ((l.origin[us[axis]] + i * l.spacing) - (l.origin[us[axis]] + ni * l.spacing)) +
                    na[vs[axis]] * ((l.origin[vs[axis]] + j * l.spacing) - (l.origin[vs[axis]] + nj * l.spacing));
                return std::fabs(distance) <= 1e-6 * l.spacing;
            };
            uint32_t x = 0, y = 0;
            while (x < an && y < bn) {
                auto aid = id(axis, i, j, x), bid = id(axis, ni, nj, y);
                if (sampled[aid] != sampled[bid] && std::min(a[x].hi, b[y].hi) > std::max(a[x].lo, b[y].lo) &&
                    plane(x, y, false) && plane(x, y, true)) join(aid, bid);
                if (a[x].hi < b[y].hi) ++x; else ++y;
            }
        };
        for (uint32_t j = 0; j < nv; ++j) for (uint32_t i = 0; i < nu; ++i) {
            if (i + 1 < nu) link(i, j, i + 1, j);
            if (j + 1 < nv) link(i, j, i, j + 1);
        }
    }
    std::vector<sk_component> pieces;
    std::vector<uint32_t> labels(total), ids(total, UINT32_MAX);
    for (uint32_t n = 0; n < total; ++n) {
        auto root = find(n);
        if (ids[root] == UINT32_MAX) {
            ids[root] = uint32_t(pieces.size());
            sk_component p{};
            p.struct_size = sizeof p;
            p.id = ids[root];
            for (int k = 0; k < 3; ++k) { p.min[k] = INFINITY; p.max[k] = -INFINITY; }
            pieces.push_back(p);
        }
        labels[n] = ids[root];
    }
    for (uint32_t axis = 0; axis < 3; ++axis) {
        uint32_t nu = l.count[us[axis]], nv = l.count[vs[axis]];
        for (uint32_t j = 0; j < nv; ++j) for (uint32_t i = 0; i < nu; ++i) {
            uint32_t count;
            auto r = rays[axis].at(i, j, count);
            for (uint32_t n = 0; n < count; ++n) {
                auto &p = pieces[labels[id(axis, i, j, n)]];
                double lo[3]{}, hi[3]{};
                lo[axis] = r[n].lo;
                hi[axis] = r[n].hi;
                lo[us[axis]] = hi[us[axis]] = l.origin[us[axis]] + i * l.spacing;
                lo[vs[axis]] = hi[vs[axis]] = l.origin[vs[axis]] + j * l.spacing;
                for (int k = 0; k < 3; ++k) { p.min[k] = std::min(p.min[k], lo[k]); p.max[k] = std::max(p.max[k], hi[k]); }
                if (axis == 2) p.volume += (r[n].hi - r[n].lo) * l.spacing * l.spacing;
            }
        }
    }
    if (interval_labels) *interval_labels = labels;
    return pieces;
}

void component_union_retention() {
    auto tool = flat(1, 10);
    std::mt19937_64 random(0x718fa102);
    for (uint32_t scenario = 0; scenario < 32; ++scenario) {
        const double step = scenario % 3 == 0 ? 1 : scenario % 3 == 1 ? .125 : .001;
        const double origin = scenario % 7 == 0 ? 1e9 : -step / 2;
        auto grid = lattice(origin, origin, origin, step, 8, 9, 7);
        auto stock = scenario % 8 == 0 ? box_stock(grid, origin + .1 * step, origin + .1 * step, origin + .1 * step,
            origin + .2 * step, origin + 7.7 * step, origin + 5.7 * step) :
            box_stock(grid, origin + .1 * step, origin + .1 * step, origin + .1 * step,
                origin + 6.7 * step, origin + 7.7 * step, origin + 5.7 * step);
        sk_stock_set_threads(stock, 1);
        for (uint32_t k = 0; k < 4; ++k) {
            uint32_t axis = k % 3, u = axis == 0 ? 1 : 0, v = axis == 2 ? 1 : 2;
            double position = origin + (1.3 + double(random() % 400) / 100) * step;
            std::array<double, 3> a{}, b{}, c{}, d{};
            a[axis] = b[axis] = position;
            c[axis] = d[axis] = position + .17 * step;
            a[u] = c[u] = origin - step;
            b[u] = d[u] = origin + 10 * step;
            a[v] = b[v] = origin - step;
            c[v] = d[v] = origin + 10 * step;
            auto move = wire_move(a, b, c, d, .07 * step);
            move.source = 83 + k;
            cut(stock, tool, {move}, "union fixture cutting");
        }
        std::vector<uint32_t> labels;
        auto pieces = scalar_components(stock, grid, &labels);
        std::array<Rays, 3> before = {read_all(stock, 0), read_all(stock, 1), read_all(stock, 2)};
        double initial = info_of(stock).volume;
        sk_snapshot_handle saved{};
        check(sk_stock_snapshot(stock, &saved) == SK_OK, "union source snapshot");
        for (uint32_t selection = 0; selection < 5; ++selection) {
            check(sk_stock_restore(stock, saved) == SK_OK, "union restores independent selection");
            std::vector<uint32_t> ids;
            std::vector<uint8_t> selected(pieces.size(), 0);
            double expected_volume = 0;
            for (uint32_t id = 0; id < pieces.size(); ++id) {
                bool keep = selection == 0 || (selection == 1 && id % 2 == 0) ||
                    (selection == 2 && id % 2 != 0) || (selection == 3 && random() % 3 == 0);
                if (keep) { selected[id] = 1; ids.push_back(id); expected_volume += pieces[id].volume; }
            }
            std::reverse(ids.begin(), ids.end());
            if (!ids.empty()) ids.push_back(ids[0]);
            const auto count = info_of(stock).grids[2].tiles[0] * info_of(stock).grids[2].tiles[1];
            std::vector<uint64_t> revisions(count), after(count);
            sk_stock_read_revisions(stock, 2, revisions.data(), count);
            double removed = -1;
            check(sk_stock_retain_components(stock, ids.data(), uint32_t(ids.size()), &removed) == SK_OK, "retain raw component union");
            near(info_of(stock).volume, expected_volume, 1e-10, "union Z volume from independent scalar labels");
            near(removed, initial - info_of(stock).volume, 0, "union reports actual discarded quadrature");
            uint32_t base = 0;
            for (uint32_t axis = 0; axis < 3; ++axis) {
                auto actual = read_all(stock, axis);
                const auto &original = before[axis];
                for (uint32_t j = 0; j < original.counts.size() / original.ni; ++j) for (uint32_t i = 0; i < original.ni; ++i) {
                    uint32_t n, m;
                    auto a = original.at(i, j, n), b = actual.at(i, j, m);
                    uint32_t kept = 0;
                    for (uint32_t k = 0; k < n; ++k) if (selected[labels[base + original.offsets[size_t(j) * original.ni + i] + k]]) {
                        check(kept < m && std::memcmp(a + k, b + kept, sizeof(sk_interval)) == 0,
                            "union preserves exact interval depths, normals and sources on every axis");
                        ++kept;
                    }
                    check(kept == m, "union neither loses selected intervals nor keeps discarded intervals");
                }
                base += uint32_t(original.intervals.size());
            }
            sk_stock_read_revisions(stock, 2, after.data(), count);
            if (selection == 0) check(after == revisions, "keeping all raw components does not invalidate previews");
            if (selection == 4 && !labels.empty()) check(after != revisions, "empty selection invalidates even transverse-only material");
        }
        check(sk_stock_restore(stock, saved) == SK_OK, "union restore before invalid selection");
        auto current = read_all(stock, 0);
        uint32_t invalid[] = {0, uint32_t(pieces.size())};
        double removed = 42;
        check(sk_stock_retain_components(stock, invalid, 2, &removed) == SK_ERROR_INVALID_ARGUMENT, "invalid member refuses whole union");
        auto unchanged = read_all(stock, 0);
        check(current.counts == unchanged.counts && current.intervals.size() == unchanged.intervals.size() &&
            std::memcmp(current.intervals.data(), unchanged.intervals.data(), current.intervals.size() * sizeof(sk_interval)) == 0 && removed == 42,
            "invalid union preserves source intervals and output");
        check(sk_stock_retain_components(stock, nullptr, 1, &removed) == SK_ERROR_INVALID_ARGUMENT, "nonempty union needs IDs");
        check(sk_stock_retain_components(stock, invalid, 1, nullptr) == SK_ERROR_INVALID_ARGUMENT, "union needs output storage");
        sk_snapshot_destroy(saved);
        sk_stock_destroy(stock);
        check(sk_stock_retain_components(stock, nullptr, 0, &removed) == SK_ERROR_INVALID_HANDLE, "union rejects disposed source");
    }
    auto g = lattice(-.5, -.5, -.5, 1, 12, 12, 12);
    auto rounded = box_stock(g, 0, 0, 0, 10, 10, 10);
    auto move = wire_move({-1, -1, 5}, {-1, 11, 5}, {9.6, -1, 5}, {9.6, 11, 5}, .6);
    cut(rounded, tool, {move}, "rounded wire front leaves sub-cell fringes");
    auto pieces = components_of(rounded);
    uint32_t mass_bearing = 0, fringes = 0;
    double lower_volume = 0;
    std::vector<uint32_t> lower;
    for (const auto &piece : pieces) {
        if (piece.volume > 0) { ++mass_bearing; if (piece.max[2] < 5) lower_volume = piece.volume; }
        else {
            ++fringes;
            const double x = (piece.min[0] + piece.max[0]) / 2, y = piece.min[1], z = piece.min[2];
            auto spans = sweep_axis(tool, move, 2, x, y);
            check(spans.size() == 1, "rounded-front witness has one exact swept interval");
            if (spans.size() == 1) check(z < 5 ? spans[0].lo > z : spans[0].hi < z,
                "vertical path from fringe away from the kerf is outside the complete cut");
        }
        if (piece.max[2] < 5) lower.push_back(piece.id);
    }
    check(mass_bearing == 2 && fringes == 20, "rounded front has two massive components and twenty raw fringes");
    double discarded = 0;
    check(sk_stock_retain_components(rounded, lower.data(), uint32_t(lower.size()), &discarded) == SK_OK,
        "retain main piece together with all its geometry-witnessed fringes");
    near(info_of(rounded).volume, lower_volume, 1e-9, "attached fringes do not invent Z mass");
    check(components_of(rounded).size() == 11, "main piece retains every one of its ten raw fringes");
    sk_stock_destroy(rounded);
    auto zonly = box_stock(grid(.5, .5, 1, 4, 4), 0, 0, 0, 4, 4, 4);
    double removed = 0;
    check(sk_stock_retain_components(zonly, nullptr, 0, &removed) == SK_ERROR_UNSUPPORTED, "union requires tri-dexel labels");
    sk_stock_destroy(zonly);
    sk_tool_destroy(tool);
}

std::vector<uint32_t> witnessed_groups(sk_stock_handle stock, uint32_t *used = nullptr) {
    uint32_t n = 0, work = 99;
    auto result = sk_stock_component_groups(stock, 10000000, &work, nullptr, &n);
    check(result == SK_OK || result == SK_ERROR_LIMIT, "witnessed group sizing");
    check(work == 0 || n == 0, "group sizing does no witness work");
    std::vector<uint32_t> groups(n);
    check(sk_stock_component_groups(stock, 10000000, &work, groups.data(), &n) == SK_OK, "geometry-backed groups");
    groups.resize(n);
    if (used) *used = work;
    return groups;
}

/** A stock large enough to share its graph among threads builds what one thread does, to the bit. */
void shared_graph() {
    auto tool = flat(1, 10);
    auto analyse = [&](uint32_t threads) {
        auto stock = box_stock(lattice(-.5, -.5, -.5, 1, 162, 162, 162), 0, 0, 0, 160, 160, 160);
        sk_stock_set_threads(stock, threads);
        std::vector<double> facts;
        const std::vector<sk_move> moves = {
            wire_move({-1, -1, 80}, {-1, 161, 80}, {159.6, -1, 80}, {159.6, 161, 80}, .6),
            wire_move({41.2, -1, -1}, {41.2, 161, -1}, {47.9, -1, 161}, {47.9, 161, 161}, .7),
            wire_move({-1, 23.4, 161}, {161, 23.4, 161}, {-1, 61.7, 40.6}, {161, 61.7, 40.6}, .6),
        };
        for (const auto &move : moves) {
            cut(stock, tool, {move}, "shared graph cut");
            for (const auto &piece : components_of(stock)) {
                facts.insert(facts.end(), {double(piece.id), piece.volume});
                facts.insert(facts.end(), piece.min, piece.min + 3);
                facts.insert(facts.end(), piece.max, piece.max + 3);
            }
            uint32_t used = 0;
            for (uint32_t group : witnessed_groups(stock, &used)) facts.push_back(group);
            facts.push_back(used);
            sk_mass_properties mass{};
            check(sk_stock_mass_properties(stock, 20, &mass) == SK_OK, "shared graph mass");
            facts.insert(facts.end(), {mass.volume, mass.mass});
            facts.insert(facts.end(), mass.center, mass.center + 3);
            facts.insert(facts.end(), mass.inertia, mass.inertia + 9);
            facts.push_back(info_of(stock).volume);
        }
        sk_stock_destroy(stock);
        return facts;
    };
    const auto one = analyse(1);
    check(one.size() > 1000, "shared graph has fragments to agree on");
    for (uint32_t threads : {2u, 3u, 8u}) check(analyse(threads) == one, "graph on " + std::to_string(threads) + " threads matches one");
    sk_tool_destroy(tool);
}

/** A stock grouped after every edit reuses earlier proofs; a copy grouped once has none to reuse. */
void remembered_witnesses() {
    auto grid = lattice(-.5, -.5, -.5, 1, 12, 12, 12);
    auto tool = flat(1, 10);
    auto stock = box_stock(grid, 0, 0, 0, 10, 10, 10);
    auto distinct = [](std::vector<uint32_t> groups) {
        std::sort(groups.begin(), groups.end());
        return std::unique(groups.begin(), groups.end()) - groups.begin();
    };
    auto agree = [&](const std::string &when) {
        uint32_t used = 0, again = 0, unaided = 0;
        auto groups = witnessed_groups(stock, &used);
        sk_snapshot_handle state{};
        sk_stock_handle fresh{};
        check(sk_stock_snapshot(stock, &state) == SK_OK && sk_stock_create_empty(&grid, &fresh) == SK_OK &&
            sk_stock_restore(fresh, state) == SK_OK, "unremembering copy " + when);
        check(witnessed_groups(fresh, &unaided) == groups, "remembered proofs group as fresh ones do " + when);
        check(used <= unaided, "remembered proofs never take more work than fresh ones " + when);
        check(witnessed_groups(stock, &again) == groups && again == used, "a repeated grouping charges the same work " + when);
        std::vector<uint32_t> output(groups.size());
        uint32_t n = uint32_t(output.size()), work = 0;
        check(used < 3 || (sk_stock_component_groups(stock, used - 1, &work, output.data(), &n) == SK_ERROR_LIMIT && work == used - 1),
            "remembered proofs still refuse at their work boundary " + when);
        check(witnessed_groups(stock, &again) == groups && again == used, "an exhausted grouping forgets nothing " + when);
        sk_stock_destroy(fresh);
        sk_snapshot_destroy(state);
        return groups;
    };
    auto front = [](double z, double x, double radius) {
        return wire_move({-1, -1, z}, {-1, 11, z}, {x, -1, z}, {x, 11, z}, radius);
    };
    // Rounded fronts leave fringes that only proofs attach to their bodies.
    cut(stock, tool, {front(5, 9.6, .6)}, "first remembered front");
    auto once = agree("after the first front");
    check(distinct(once) == 2 && once.size() > 2, "the first front leaves two bodies and their fringes");
    sk_snapshot_handle first{};
    check(sk_stock_snapshot(stock, &first) == SK_OK, "first front snapshot");
    cut(stock, tool, {front(2, 4.6, .6)}, "distant remembered front");
    agree("after a front elsewhere");
    // This one removes the material the first front's upper fringes were proved through.
    cut(stock, tool, {wire_move({8.75, -1, 6}, {8.75, 11, 6}, {11, -1, 6}, {11, 11, 6}, .3)}, "front through proved links");
    agree("after a cut through proved links");
    cut(stock, tool, {wire_move({4.5, -1, -1}, {4.5, 11, -1}, {4.5, -1, 11}, {4.5, 11, 11}, .2)}, "remembered upright cut");
    agree("after an upright cut");
    auto split = witnessed_groups(stock);
    std::vector<uint32_t> kept;
    for (uint32_t id = 0; id < split.size(); ++id)
        if (split[id] == split[0]) kept.push_back(id);
    double removed = 0;
    check(kept.size() < split.size() && sk_stock_retain_components(stock, kept.data(), uint32_t(kept.size()), &removed) == SK_OK,
        "retain one remembered body");
    agree("after discarding the other bodies");
    cut(stock, tool, {front(8, 3.6, .6)}, "front in the retained body");
    agree("after cutting the retained body");
    check(sk_stock_restore(stock, first) == SK_OK && agree("after restoring the first front") == once,
        "a restore forgets proofs of the history it left");
    cut(stock, tool, {front(3, 9.6, .6)}, "front in another history");
    agree("in another history");
    // A program groups after every advance of its wire. The work of proofs
    // carried through all of them must not add up, least of all what it takes
    // to build the many strips of a twisted cut.
    for (uint32_t step = 0; step < 24; ++step) {
        double x = 1 + step * .25, z = 6.5;
        auto advance = wire_move({x, -1, z}, {x, 11, z + 1}, {x + .25, -1, z + .2}, {x + .25, 11, z + .8}, .3);
        advance.wire_tolerance = 1e-4;
        cut(stock, tool, {advance}, "advancing twisted front");
        agree("after advance " + std::to_string(step));
    }
    sk_snapshot_destroy(first);
    sk_stock_destroy(stock);
    sk_tool_destroy(tool);
}

void material_witnesses() {
    {
        auto stock = box_stock(lattice(0, 0, 0, 1, 128, 128, 128), 1, 1, 1, 126, 126, 126);
        double original_volume = info_of(stock).volume;
        uint32_t group = UINT32_MAX, n = 1, work = 0;
        check(sk_stock_component_groups(stock, 50000, &work, &group, &n) == SK_OK && n == 1 && group == 0,
            "large connected source groups within a column-scan budget");
        check(work > 0 && work < 50000, "empty margins and uniform interiors retain bounded accounting");
        group = UINT32_MAX;
        n = 1;
        check(sk_stock_component_groups(stock, 2, &work, &group, &n) == SK_OK && n == 1 && group == 0 && work == 2,
            "an already connected raw graph needs no material history or neighbour scan");
        uint32_t exact = work;
        group = UINT32_MAX;
        n = 1;
        check(sk_stock_component_groups(stock, exact - 1, &work, &group, &n) == SK_ERROR_LIMIT && n == 0 && group == UINT32_MAX,
            "fast grouping still refuses atomically at its work boundary");
        near(info_of(stock).volume, original_volume, 0, "fast grouping preserves the complete source");
        sk_stock_destroy(stock);
    }
    auto tool = flat(1, 10);
    for (uint32_t scenario = 0; scenario < 6; ++scenario) {
        const bool mesh = scenario % 2 != 0;
        const double step = scenario / 2 == 1 ? .001 : 1, origin = scenario / 2 == 2 ? 1e9 : 0;
        auto grid = lattice(origin - .5 * step, origin - .5 * step, origin - .5 * step, step, 12, 12, 12);
        sk_stock_handle stock{};
        if (mesh) {
            std::vector<double> positions = {0, 0, 10, 0, 10, 0, 0, 0, 0, 0, 10, 10, 10, 0, 10, 10, 0, 0, 10, 10, 0, 10, 10, 10};
            for (auto &value : positions) value = origin + value * step;
            std::vector<uint32_t> indices = {0, 1, 2, 0, 3, 1, 4, 5, 6, 4, 6, 7, 4, 2, 5, 4, 0, 2, 7, 6, 1, 7, 1, 3, 6, 2, 1, 6, 5, 2, 7, 3, 0, 7, 0, 4};
            check(sk_stock_create_mesh(&grid, positions.data(), uint32_t(positions.size()), indices.data(), uint32_t(indices.size()), &stock) == SK_OK, "witness mesh source");
            std::fill(positions.begin(), positions.end(), NAN);
            std::fill(indices.begin(), indices.end(), UINT32_MAX);
        } else stock = box_stock(grid, origin, origin, origin, origin + 10 * step, origin + 10 * step, origin + 10 * step);
        sk_stock_set_threads(stock, 1);
        auto point = [&](double x, double y, double z) { return std::array<double, 3>{origin + x * step, origin + y * step, origin + z * step}; };
        auto proof = [&](sk_stock_handle s, uint32_t axis, std::array<double, 3> p, double end, bool expected, const std::string &message) {
            uint32_t work = 0, proved = 99;
            check(sk_stock_material_segment(s, axis, p[0], p[1], p[2], origin + end * step, 1000000, &work, &proved) == SK_OK && proved == uint32_t(expected), message);
            check(work > 0, "material segment accounts work");
            return work;
        };
        proof(stock, 2, point(2, 2, 8), 9, true, "source certifies interior path");
        proof(stock, 2, point(2, 2, 8), 11, false, "source does not certify exterior path");
        proof(stock, 2, point(0, 2, 8), 9, false, "edge-on source surface is not strict interior material");
        proof(stock, 0, point(2, 2, 2), 3, true, "source certificate works on X rays");
        proof(stock, 1, point(2, 2, 2), 3, true, "source certificate handles the Y projection reflection");
        auto move = wire_move(point(-1, -1, 5), point(-1, 11, 5), point(9.6, -1, 5), point(9.6, 11, 5), .6 * step);
        cut(stock, tool, {move}, "geometry witness rounded front");
        auto pieces = components_of(stock);
        check(pieces.size() == 22, "witness source has two bodies plus twenty fringes");
        auto info = info_of(stock);
        std::vector<uint64_t> revisions(info.grids[2].tiles[0] * info.grids[2].tiles[1]);
        sk_stock_read_revisions(stock, 2, revisions.data(), uint32_t(revisions.size()));
        uint32_t used = 0;
        auto groups = witnessed_groups(stock, &used);
        check(groups.size() == pieces.size(), "one group entry per raw component");
        std::vector<uint32_t> unique = groups;
        std::sort(unique.begin(), unique.end());
        unique.erase(std::unique(unique.begin(), unique.end()), unique.end());
        check(unique.size() == 2, "source-minus-cuts attaches all fringes to two distinct pieces");
        std::vector<uint32_t> lower;
        double lower_volume = 0;
        uint32_t low_group = UINT32_MAX, high_group = UINT32_MAX;
        for (const auto &piece : pieces) {
            bool low = piece.max[2] < origin + 5 * step;
            auto &group = low ? low_group : high_group;
            if (group == UINT32_MAX) group = groups[piece.id];
            check(groups[piece.id] == group, "every fringe stays with its correct kerf side");
            if (low) { lower.push_back(piece.id); lower_volume += piece.volume; }
            if (piece.volume == 0) {
                std::array<double, 3> p{};
                for (int k = 0; k < 3; ++k) p[k] = (piece.min[k] + piece.max[k]) / 2;
                proof(stock, 2, p, low ? 3.5 : 6.5, true, "exact fringe path remains certified with numerical margins");
            }
        }
        check(low_group != high_group, "sub-cell gap is never a witness link");
        proof(stock, 2, point(2, 2, 4), 6, false, "witness refuses crossing the actual swept cut");
        std::vector<uint32_t> output(groups.size(), UINT32_MAX);
        uint32_t n = uint32_t(output.size()), work = 0;
        check(sk_stock_component_groups(stock, used, &work, output.data(), &n) == SK_OK && output == groups && work == used, "exact witness work budget succeeds");
        std::fill(output.begin(), output.end(), UINT32_MAX);
        n = uint32_t(output.size());
        check(sk_stock_component_groups(stock, used - 1, &work, output.data(), &n) == SK_ERROR_LIMIT && n == 0 && work == used - 1 &&
            std::all_of(output.begin(), output.end(), [](uint32_t id) { return id == UINT32_MAX; }), "exhausted proof returns no partial grouping");
        n = 1;
        output[0] = 123456;
        check(sk_stock_component_groups(stock, 0, &work, output.data(), &n) == SK_ERROR_LIMIT && n == groups.size() && work == 0 && output[0] == 123456,
            "capacity sizing precedes proof work without touching output");
        auto p = point(2, 2, 8);
        uint32_t proved = 777;
        check(sk_stock_material_segment(stock, 2, p[0], p[1], p[2], origin + 9 * step, 0, &work, &proved) == SK_ERROR_LIMIT && proved == 0 && work == 0, "segment exhaustion cannot publish a certificate");
        auto after = info_of(stock);
        std::vector<uint64_t> current(revisions.size());
        sk_stock_read_revisions(stock, 2, current.data(), uint32_t(current.size()));
        check(current == revisions && after.volume == info.volume && after.rays_changed == info.rays_changed && after.rays_tested == info.rays_tested,
            "successful and exhausted witnesses preserve material, revisions and cut statistics");
        sk_snapshot_handle complete{};
        check(sk_stock_snapshot(stock, &complete) == SK_OK, "witness complete source snapshot");
        double removed = 0;
        check(sk_stock_retain_components(stock, lower.data(), uint32_t(lower.size()), &removed) == SK_OK, "witness union retains lower piece");
        near(info_of(stock).volume, lower_volume, 1e-9, "witness grouping never changes quadrature mass");
        proof(stock, 2, point(2, 2, 8), 9, false, "discarded upper component cannot be used as ghost material");
        proof(stock, 2, point(2, 2, 2), 3, true, "retained lower material remains certifiable");
        auto retained_groups = witnessed_groups(stock);
        check(!retained_groups.empty() && std::all_of(retained_groups.begin(), retained_groups.end(), [&](uint32_t id) { return id == retained_groups[0]; }),
            "retained fringes still group after discarded-column exclusions");
        sk_snapshot_handle retained{};
        check(sk_stock_snapshot(stock, &retained) == SK_OK, "retained source and mask snapshot");
        auto recut = wire_move(point(5, -1, -1), point(5, 11, -1), point(5, -1, 11), point(5, 11, 11), .2 * step);
        cut(stock, tool, {recut}, "recut retained material");
        auto recut_groups = witnessed_groups(stock);
        std::sort(recut_groups.begin(), recut_groups.end());
        recut_groups.erase(std::unique(recut_groups.begin(), recut_groups.end()), recut_groups.end());
        check(recut_groups.size() == 2, "second cut splits retained piece without old ghost support");
        proof(stock, 2, point(2, 2, 8), 9, false, "recut cannot resurrect discarded upper component");
        proof(stock, 0, point(4, 2, 2), 6, false, "new cut joins original cut evidence");
        check(sk_stock_restore(stock, complete) == SK_OK, "restore pre-retention evidence");
        proof(stock, 2, point(2, 2, 8), 9, true, "restoring source removes later discard masks and recut trace");
        check(witnessed_groups(stock) == groups, "restoring complete snapshot restores original grouping");
        check(sk_stock_restore(stock, retained) == SK_OK, "restore retained masks");
        proof(stock, 0, point(4, 2, 2), 6, true, "retained snapshot forgets future recut");
        proof(stock, 2, point(2, 2, 8), 9, false, "retained snapshot remembers discarded material");
        cut(stock, tool, {line_move(origin + 20 * step, origin + 20 * step, origin, origin + 21 * step, origin + 20 * step, origin)}, "unsupported witness milling edit");
        n = uint32_t(output.size());
        check(sk_stock_component_groups(stock, 100000, &work, output.data(), &n) == SK_ERROR_UNSUPPORTED && n == 0, "milling edit conservatively invalidates wire evidence");
        check(sk_stock_restore(stock, retained) == SK_OK, "restore evidence after unsupported edit");
        double result = 0;
        sk_add_summary summary{};
        check(sk_stock_add(stock, tool, &move, 1, &result, &summary) == SK_OK, "additive edit for witness invalidation");
        check(sk_stock_material_segment(stock, 2, p[0], p[1], p[2], origin + 9 * step, 100000, &work, &proved) == SK_ERROR_UNSUPPORTED && proved == 0, "additive edit invalidates source-minus-cuts certificate");
        sk_stock_handle clone{};
        check(sk_stock_create_empty(&grid, &clone) == SK_OK && sk_stock_restore(clone, retained) == SK_OK, "snapshot transfers intrinsic evidence to empty clone");
        sk_stock_destroy(stock);
        sk_snapshot_destroy(complete);
        sk_snapshot_destroy(retained);
        proof(clone, 2, point(2, 2, 8), 9, false, "discard masks outlive source stock and snapshots");
        proof(clone, 2, point(2, 2, 2), 3, true, "source evidence outlives caller buffers and original stock");
        check(!witnessed_groups(clone).empty(), "grouping survives disposal of parent stock");
        sk_stock_destroy(clone);
    }

    auto g = lattice(-.5, -.5, -.5, 1, 12, 12, 12);
    auto saddle = box_stock(g, 0, 0, 0, 10, 10, 10);
    auto warped = wire_move({-1, -1, 5}, {11, -1, 5}, {-1, 11, 5}, {11, 11, 6}, .01);
    warped.wire_tolerance = .2;
    auto spans = sweep_axis(tool, warped, 2, 2, 5);
    check(spans.size() == 1 && spans[0].lo > 5.125, "triangulated saddle alone would miss a true wire point");
    cut(saddle, tool, {warped}, "nonplanar source witness allowance");
    uint32_t work = 0, proved = 99;
    check(sk_stock_material_segment(saddle, 2, 2, 5, 5.125, 5.125, 100000, &work, &proved) == SK_OK && proved == 0,
        "bilinear approximation margin refuses a false material certificate");
    check(sk_stock_material_segment(saddle, 2, 2, 5, 4, 4.5, 100000, &work, &proved) == SK_OK && proved == 1,
        "nonplanar wire still certifies sufficiently clear material");
    sk_stock_destroy(saddle);
    auto thin = box_stock(g, .1, 0, 0, .2, 4, 4);
    auto raw = components_of(thin);
    check(raw.size() > 1 && info_of(thin).volume == 0, "mask fixture has only X intervals");
    auto full = witnessed_groups(thin);
    check(std::all_of(full.begin(), full.end(), [&](uint32_t id) { return id == full[0]; }), "source can certify a connected thin feature without giving it mass");
    double discarded = 0;
    uint32_t keep = raw[0].id;
    check(sk_stock_retain_components(thin, &keep, 1, &discarded) == SK_OK && discarded == 0, "discard only zero-Z intervals");
    check(sk_stock_material_segment(thin, 0, .15, 1.5, 1.5, .18, 100000, &work, &proved) == SK_OK && proved == 0,
        "discard masks include transverse-only material, not just Z mass");
    check(sk_stock_material_segment(thin, 0, .12, .5, .5, .18, 100000, &work, &proved) == SK_OK && proved == 1,
        "retained transverse interval still has exact source evidence");
    check(sk_stock_material_segment(thin, 1, .15, .5, .5, 1.5, 100000, &work, &proved) == SK_OK && proved == 0,
        "path through discarded transverse cell is refused");
    check(sk_stock_material_segment(thin, 3, .15, .5, .5, 1.5, 100000, &work, &proved) == SK_ERROR_INVALID_ARGUMENT, "material path refuses invalid axis");
    check(sk_stock_material_segment(thin, 0, NAN, .5, .5, .18, 100000, &work, &proved) == SK_ERROR_INVALID_ARGUMENT, "material path refuses nonfinite point");
    check(sk_stock_material_segment(thin, 0, .15, .5, .5, INFINITY, 100000, &work, &proved) == SK_ERROR_INVALID_ARGUMENT, "material path refuses nonfinite endpoint");
    sk_stock_destroy(thin);

    const double edge = 1e9, ulp = std::nextafter(edge, INFINITY) - edge;
    std::vector<double> sliver_positions = {0, 0, 0, edge, edge, 0, edge + 1, edge + 1 + 2 * ulp, 0,
        0, 0, 1, edge, edge, 1, edge + 1, edge + 1 + 2 * ulp, 1};
    std::vector<uint32_t> sliver_indices = {0, 2, 1, 3, 4, 5, 0, 1, 4, 0, 4, 3, 1, 2, 5, 1, 5, 4, 2, 0, 3, 2, 3, 5};
    auto sliver_grid = lattice(edge - .5, edge - .5 + ulp, .5, 1, 1, 1, 1);
    sk_stock_handle sliver{};
    check(sk_stock_create_mesh(&sliver_grid, sliver_positions.data(), uint32_t(sliver_positions.size()), sliver_indices.data(), uint32_t(sliver_indices.size()), &sliver) == SK_OK,
        "ill-conditioned closed sliver source");
    check(sk_stock_material_segment(sliver, 2, edge - .5, edge - .5 + ulp, .25, .75, 100000, &work, &proved) == SK_OK && proved == 0,
        "uncertain sliver plane depth refuses rather than certifying its approximate height");
    sk_stock_destroy(sliver);
    auto sparse_grid = lattice(.5, .5, .5, 1, 1, 1, 1);
    auto sparse = box_stock(sparse_grid, 0, 0, 0, 10, 10, 10);
    check(sk_stock_material_segment(sparse, 2, 8, 8, 8, 9, 100000, &work, &proved) == SK_OK && proved == 1, "source witness can query between sparse columns");
    check(sk_stock_retain_components(sparse, nullptr, 0, &discarded) == SK_OK, "clear sparsely sampled source");
    check(sk_stock_material_segment(sparse, 2, 8, 8, 8, 9, 100000, &work, &proved) == SK_OK && proved == 0,
        "empty retention also clears source evidence beyond all represented columns");
    sk_stock_destroy(sparse);
    sk_tool_destroy(tool);
}

void component_grid_brackets() {
    for (double origin : {0.0, 1e9, -1e9}) for (uint32_t node = 1; node < 7; ++node)
        for (bool lower : {false, true}) for (int side : {-1, 0, 1}) {
            auto l = lattice(0, 0, origin, .001, 8, 8, 8);
            double plane = origin + node * l.spacing;
            double boundary = side < 0 ? std::nextafter(plane, -INFINITY) : side > 0 ? std::nextafter(plane, INFINITY) : plane;
            auto stock = box_stock(l, .0001, .0001, lower ? boundary : plane - .0004, .0069, .0069, lower ? plane + .0004 : boundary);
            auto reference = scalar_components(stock, l), actual = components_of(stock);
            uint32_t expected = (lower ? side <= 0 : side >= 0) ? 1 : 36;
            check(actual.size() == expected && actual.size() == reference.size(), "ULP-adjacent source face preserves exact shared-sample ownership");
            if (actual.size() == reference.size()) for (size_t i = 0; i < actual.size(); ++i) {
                check(actual[i].id == reference[i].id && actual[i].volume == reference[i].volume, "bracket fast path matches scalar IDs and quadrature");
                for (int k = 0; k < 3; ++k) check(actual[i].min[k] == reference[i].min[k] && actual[i].max[k] == reference[i].max[k],
                    "bracket fallback preserves every scalar component bound");
            }
            sk_stock_destroy(stock);
        }
}

void component_sweep_equivalence() {
    std::mt19937_64 random(0x5a18c96d);
    auto tool = flat(1, 10);
    for (uint32_t scenario = 0; scenario < 48; ++scenario) {
        double step = scenario % 3 == 0 ? 1 : scenario % 3 == 1 ? 0.125 : 0.001;
        double origin = scenario % 8 == 0 ? 1e9 : scenario % 2 == 0 ? 0 : -step / 2;
        auto grid = lattice(origin, origin, origin, step, 4 + random() % 7, 4 + random() % 6, 4 + random() % 5);
        double low[3], high[3];
        for (int k = 0; k < 3; ++k) { low[k] = origin + (scenario % 4 == 0 ? 0 : 0.25) * step; high[k] = origin + (grid.count[k] - 1.25) * step; }
        auto stock = box_stock(grid, low[0], low[1], low[2], high[0], high[1], high[2]);
        sk_stock_set_threads(stock, scenario % 2 == 0 ? 1 : 3);
        auto compare = [&]() {
            auto expected = scalar_components(stock, grid), actual = components_of(stock);
            check(actual.size() == expected.size(), "swept components match scalar shared-node count");
            if (actual.size() != expected.size()) return;
            for (size_t i = 0; i < actual.size(); ++i) {
                check(actual[i].id == expected[i].id && actual[i].volume == expected[i].volume, "scalar component identity and exact volume");
                for (int k = 0; k < 3; ++k) check(actual[i].min[k] == expected[i].min[k] && actual[i].max[k] == expected[i].max[k],
                    "scalar component bounds including transverse fringes");
            }
        };
        compare();
        sk_snapshot_handle saved{};
        sk_stock_snapshot(stock, &saved);
        for (uint32_t cut_index = 0; cut_index < 7; ++cut_index) {
            uint32_t axis = (cut_index + scenario) % 3, u = axis == 0 ? 1 : 0, v = axis == 2 ? 1 : 2;
            double position = origin + (0.5 + double(random() % 1000) / 1000 * (grid.count[axis] - 1)) * step;
            double tilt = (double(random() % 1000) / 1000 - 0.5) * step;
            std::array<double, 3> a{}, b{}, c{}, d{};
            a[axis] = b[axis] = position;
            c[axis] = d[axis] = position + tilt;
            a[u] = c[u] = origin - step;
            b[u] = d[u] = origin + grid.count[u] * step;
            a[v] = b[v] = origin - step;
            c[v] = d[v] = origin + grid.count[v] * step;
            cut(stock, tool, {wire_move(a, b, c, d, (0.02 + double(random() % 500) / 1000) * step)}, "swept component reference cut");
            compare();
        }
        double removed = 0;
        auto pieces = components_of(stock);
        if (!pieces.empty()) { check(sk_stock_retain_component(stock, pieces[pieces.size() / 2].id, &removed) == SK_OK, "reference retained component"); compare(); }
        check(sk_stock_restore(stock, saved) == SK_OK, "reference component snapshot restore");
        compare();
        sk_snapshot_destroy(saved);
        sk_stock_destroy(stock);
    }
    sk_tool_destroy(tool);
}

void wire_slabs() {
    auto t = flat(6, 20);
    auto m = wire_move({0, 0, 0}, {10, 0, 0}, {0, 10, 0}, {10, 10, 0}, 1);
    for (auto axis : {SK_AXIS_X, SK_AXIS_Y, SK_AXIS_Z}) {
        auto spans = sweep_axis(t, m, axis, 5, 0.6);
        check(spans.size() == 1, "rounded rectangular slab on each axis");
        if (spans.size() == 1) {
            if (axis == SK_AXIS_Z) { near(spans[0].lo, -1, 1e-12, "slab lower face"); near(spans[0].hi, 1, 1e-12, "slab upper face"); }
            else { near(spans[0].lo, -0.8, 1e-12, "slab capsule lower edge"); near(spans[0].hi, 10.8, 1e-12, "slab capsule upper edge"); }
        }
    }
    auto edge = sweep(t, m, -0.6, 5);
    check(edge.size() == 1, "rounded edge ray");
    if (edge.size() == 1) { near(edge[0].lo, -0.8, 1e-12, "rounded edge lower"); near(edge[0].hi, 0.8, 1e-12, "rounded edge upper"); }
    auto corner = sweep(t, m, -0.6, -0.6);
    check(corner.size() == 1, "rounded vertex ray");
    if (corner.size() == 1) near(corner[0].hi, std::sqrt(0.28), 1e-12, "rounded vertex sphere");
    check(sweep(t, m, -2, 5).empty(), "slab miss");
    auto tilted = wire_move({0, 0, 0}, {10, 0, 5}, {0, 10, 2}, {10, 10, 7}, 0.25);
    auto hit = sweep(t, tilted, 5, 5);
    check(hit.size() == 1, "tilted slab ray");
    if (hit.size() == 1) {
        double dz = 0.25 * std::sqrt(1 + 0.25 + 0.04);
        near(hit[0].lo, 3.5 - dz, 1e-12, "tilted slab exact lower");
        near(hit[0].hi, 3.5 + dz, 1e-12, "tilted slab exact upper");
        near(hit[0].lo_normal[2], 1 / std::sqrt(1.29), 1e-7, "slab inward normal");
        check(hit[0].lo_source == 73, "wire source retained");
    }
    auto still = wire_move({0, 0, 0}, {10, 0, 0}, {0, 0, 0}, {10, 0, 0}, 1);
    auto cap = sweep(t, still, 5, 0.6);
    check(cap.size() == 1, "stationary wire is a capsule");
    if (cap.size() == 1) near(cap[0].hi, 0.8, 1e-12, "stationary wire radius");
    auto translated = wire_move({0, 0, 1e9}, {10, 0, 1e9}, {0, 0, 1e9}, {10, 0, 1e9}, 1);
    auto distant = sweep(t, translated, 5, 0.6);
    check(distant.size() == 1, "distant capsule avoids discriminant cancellation");
    if (distant.size() == 1) near(distant[0].hi, 1e9 + 0.8, 1e-6, "distant capsule depth");
    auto point = wire_move({0, 0, 0}, {0, 0, 0}, {0, 0, 0}, {0, 0, 0}, 1);
    auto sphere = sweep(t, point, 0.6, 0.6);
    check(sphere.size() == 1, "zero-length wire is a sphere");
    if (sphere.size() == 1) near(sphere[0].hi, std::sqrt(0.28), 1e-12, "zero-length sphere depth");

    auto twisted = wire_move({0, 0, 0}, {10, 0, 0}, {0, 10, 0}, {10, 10, 10}, 0.1, 0.002);
    for (double x : {1.2, 3.7, 7.1, 8.6}) for (double y : {1.4, 4.3, 8.2}) {
        auto s = sweep(t, twisted, x, y);
        double z = x * y / 10;
        check(s.size() == 1 && s[0].lo < z && s[0].hi > z, "twisted patch covers analytic surface");
        if (s.size() == 1) check(s[0].lo <= z - 0.098 && s[0].hi >= z + 0.098, "twisted patch bounded subdivision error");
    }
    auto taper = wire_move({0, 0, 0}, {10, 0, 0}, {0, 10, 0}, {5, 10, 0}, 0.1, 1e-100);
    check(sweep(t, taper, 2, 5).size() == 1, "planar taper stays exact at arbitrarily fine tolerance");
    auto stock = box_stock(lattice(-0.5, -0.5, -0.5, 1, 12, 12, 12), 0, 0, 0, 10, 10, 10);
    double before = info_of(stock).volume;
    sk_move_result result{};
    sk_cut_summary summary{};
    auto invalid = m;
    invalid.wire_radius = -1;
    sk_move batch[2] = {m, invalid};
    sk_move_result results[2]{};
    check(sk_stock_cut(stock, t, batch, 2, results, &summary) == SK_ERROR_INVALID_ARGUMENT, "bad wire batch refused");
    near(info_of(stock).volume, before, 0, "bad wire batch atomic");
    invalid = m;
    invalid.wire_tolerance = 1e-100;
    invalid.end_b[2] = 10;
    check(sk_stock_cut(stock, t, &invalid, 1, &result, &summary) == SK_ERROR_LIMIT, "excessive subdivision refused");
    invalid = m;
    invalid.start_b[0] = INFINITY;
    check(sk_stock_cut(stock, t, &invalid, 1, &result, &summary) == SK_ERROR_INVALID_ARGUMENT, "nonfinite wire refused");
    sk_stock_destroy(stock);
    sk_tool_destroy(t);
}

void wire_components() {
    auto t = flat(6, 20);
    for (int axis = 0; axis < 4; ++axis) {
        auto g = lattice(-0.5, -0.5, -0.5, 1, 12, 12, 12);
        auto s = box_stock(g, 0, 0, 0, 10, 10, 10);
        sk_move m;
        if (axis == 0) m = wire_move({5, -1, -1}, {5, 11, -1}, {5, -1, 11}, {5, 11, 11});
        else if (axis == 1) m = wire_move({-1, 5, -1}, {11, 5, -1}, {-1, 5, 11}, {11, 5, 11});
        else if (axis == 2) m = wire_move({-1, -1, 5}, {11, -1, 5}, {-1, 11, 5}, {11, 11, 5});
        else m = wire_move({4, -1, -1}, {4, 11, -1}, {6, -1, 11}, {6, 11, 11});
        check(components_of(s).size() == 1, "uncut block connected");
        sk_stock_set_threads(s, 1);
        cut(s, t, {m}, "thin wire cut");
        auto pieces = components_of(s);
        check(pieces.size() == 2, "0.5 mm kerf on 1 mm grid separates axis " + std::to_string(axis) + " pieces " + std::to_string(pieces.size()));

        double sum = 0;
        for (auto p : pieces) sum += p.volume;
        near(sum, info_of(s).volume, 1e-9, "piece volumes sum to stock");
        sk_snapshot_handle snapshot{};
        sk_stock_snapshot(s, &snapshot);
        double removed = 0, before = info_of(s).volume;
        check(sk_stock_retain_point(s, 5, 5, 5, &removed) == SK_ERROR_INVALID_ARGUMENT, "anchor in kerf refused");
        near(info_of(s).volume, before, 0, "bad anchor unchanged");
        auto rev = info_of(s);
        std::vector<uint64_t> revisions(rev.grids[2].tiles[0] * rev.grids[2].tiles[1]);
        sk_stock_read_revisions(s, 2, revisions.data(), uint32_t(revisions.size()));
        check(sk_stock_retain_point(s, 2, 2, 2, &removed) == SK_OK, "retain fixture anchor");
        check(removed > 0, "offcut removed");
        near(info_of(s).volume + removed, before, 1e-9, "discard volume");
        check(components_of(s).size() == 1, "only fixture piece remains");
        std::vector<uint64_t> after(revisions.size());
        sk_stock_read_revisions(s, 2, after.data(), uint32_t(after.size()));
        check(after != revisions, "offcut removal remeshes preview");
        sk_stock_restore(s, snapshot);
        check(components_of(s).size() == 2, "snapshot restores offcut");
        check(sk_stock_retain_component(s, 999, &removed) == SK_ERROR_INVALID_ARGUMENT, "invalid piece refused");
        if (pieces.size() == 2) {
            for (auto p : pieces) {
                sk_stock_restore(s, snapshot);
                check(sk_stock_retain_component(s, p.id, &removed) == SK_OK, "extract either piece");
                near(info_of(s).volume, p.volume, 1e-9, "extracted piece volume");
                auto inf = info_of(s);
                auto mesh = mesh_of(s, 0, 0, inf.grids[2].tiles[0], inf.grids[2].tiles[1], SK_MESH_CONTOUR);
                check(closed_surface({&mesh}), "offcut contour is closed");
                double exact = (1000 - 100 * 0.5 * (axis == 3 ? std::sqrt(37. / 36) : 1)) / 2;
                near(enclosed(mesh), exact, axis == 3 ? 0.5 : 2e-4, "offcut contour matches analytic piece volume");
                if (axis < 3) for (size_t k = axis; k < mesh.positions.size(); k += 3)
                    check(!(mesh.positions[k] > 4.750001 && mesh.positions[k] < 5.249999), "offcut contour leaves sub-cell kerf open");
            }
        }
        sk_stock_restore(s, snapshot);
        if (axis == 2) {
            auto info = info_of(s);
            auto mesh = mesh_of(s, 0, 0, info.grids[2].tiles[0], info.grids[2].tiles[1], SK_MESH_BOTTOMS);
            bool lower = false, upper = false;
            for (size_t i = 2; i < mesh.positions.size(); i += 3) {
                lower = lower || std::fabs(mesh.positions[i] - 4.75) < 1e-6;
                upper = upper || std::fabs(mesh.positions[i] - 5.25) < 1e-6;
                check(!(mesh.positions[i] > 4.750001 && mesh.positions[i] < 5.249999), "preview leaves kerf empty");
            }
            check(lower && upper, "preview shows both sub-cell kerf faces");
        }
        sk_snapshot_destroy(snapshot);
        sk_stock_destroy(s);
    }
    auto g = lattice(-0.5, -0.5, -0.5, 1, 12, 12, 12);
    auto segmented = box_stock(g, 0, 0, 0, 10, 10, 10);
    std::vector<sk_move> segments;
    for (int k = 0; k < 4; ++k) {
        double x = 4 + 0.5 * k, z = -1 + 3 * k;
        auto m = wire_move({x, -1, z}, {x, 11, z}, {x + 0.5, -1, z + 3}, {x + 0.5, 11, z + 3});
        m.source = 100 + k;
        segments.push_back(m);
    }
    cut(segmented, t, segments, "sloping cut split across ticks");
    check(components_of(segmented).size() == 2, "sub-cell fringes join across different move sources");
    sk_stock_destroy(segmented);
    auto partial = box_stock(g, 0, 0, 0, 10, 10, 10);
    cut(partial, t, {wire_move({5, 2, -1}, {5, 8, -1}, {5, 2, 11}, {5, 8, 11})}, "incomplete cut");
    check(components_of(partial).size() == 1, "uncut bridges retain connectivity");
    sk_stock_destroy(partial);
    auto serial = box_stock(g, 0, 0, 0, 10, 10, 10), parallel = box_stock(g, 0, 0, 0, 10, 10, 10);
    std::vector<sk_move> crossed = {wire_move({5, -1, -1}, {5, 11, -1}, {5, -1, 11}, {5, 11, 11}),
        wire_move({-1, 5, -1}, {11, 5, -1}, {-1, 5, 11}, {11, 5, 11})};
    crossed.push_back(crossed[0]);
    crossed.push_back(crossed[1]);
    sk_stock_set_threads(serial, 1);
    sk_stock_set_threads(parallel, 3);
    cut(serial, t, crossed, "crossing kerfs serial");
    cut(parallel, t, crossed, "crossing kerfs parallel");
    check(components_of(serial).size() == 4, "crossing thin kerfs separate four pieces");
    for (uint32_t axis = 0; axis < 3; ++axis) {
        auto x = read_all(serial, axis), y = read_all(parallel, axis);
        check(x.counts == y.counts && x.intervals.size() == y.intervals.size() &&
            std::memcmp(x.intervals.data(), y.intervals.data(), x.intervals.size() * sizeof(sk_interval)) == 0,
            "wire cuts deterministic across threads on every grid");
    }
    auto a = components_of(serial), b = components_of(parallel);
    check(a.size() == b.size(), "piece count deterministic across threads");
    if (a.size() == b.size()) for (size_t k = 0; k < a.size(); ++k)
        check(a[k].volume == b[k].volume, "piece volumes deterministic across threads");
    sk_stock_destroy(serial);
    sk_stock_destroy(parallel);
    auto zonly = box_stock(grid(0.5, 0.5, 1, 10, 10), 0, 0, 0, 10, 10, 10);
    uint32_t n = 0;
    check(sk_stock_components(zonly, nullptr, &n) == SK_ERROR_UNSUPPORTED, "components refuse Z-only stock");
    sk_stock_destroy(zonly);
    sk_tool_destroy(t);
}

void wire_frustum() {
    auto t = flat(6, 20);
    double spacing = 0.5, radius = 0.1;
    auto g = lattice(-5.25, -5.25, -0.25, spacing, 22, 22, 22);
    auto s = box_stock(g, -5, -5, 0, 5, 5, 10);
    std::vector<sk_move> moves;
    for (int axis = 0; axis < 2; ++axis) for (double sign : {-1., 1.}) {
        std::array<double, 3> a{-7, -7, -1}, b{-7, -7, 11}, c{-7, 7, -1}, d{-7, 7, 11};
        a[axis] = c[axis] = sign * 4.2;
        b[axis] = d[axis] = sign * 1.8;
        a[1 - axis] = b[1 - axis] = -7;
        c[1 - axis] = d[1 - axis] = 7;
        moves.push_back(wire_move(a, b, c, d, radius));
    }
    cut(s, t, moves, "four planar tapered cuts");
    double removed;
    check(sk_stock_retain_point(s, 0, 0, 5, &removed) == SK_OK, "retain frustum");
    double inset = radius * std::sqrt(1.04);
    for (uint32_t axis = 0; axis < 3; ++axis) {
        uint32_t nu = g.count[axis == 0 ? 1 : 0], nv = g.count[axis == 2 ? 1 : 2];
        for (uint32_t j = 0; j < nv; ++j) for (uint32_t i = 0; i < nu; ++i) {
            uint32_t ua = axis == 0 ? 1 : 0, va = axis == 2 ? 1 : 2;
            double u = g.origin[ua] + i * spacing, v = g.origin[va] + j * spacing;
            double lo, hi;
            if (axis == 2) { lo = 0; hi = std::min(10., (4 - inset - std::max(std::fabs(u), std::fabs(v))) / 0.2); }
            else { double w = 4 - inset - 0.2 * v; lo = -w; hi = w; if (v < 0 || v > 10 || std::fabs(u) > w) hi = lo; }
            uint32_t count = 8, one = 0;
            sk_interval intervals[8]{};
            check(sk_stock_read_rays(s, axis, i, j, 1, 1, &one, 1, intervals, &count) == SK_OK, "frustum ray read");
            check(count == (hi > lo ? 1u : 0u), "frustum exact interval count");
            if (count == 1 && hi > lo) {
                near(intervals[0].lo, lo, 1e-9, "frustum exact lower depth");
                near(intervals[0].hi, hi, 1e-9, "frustum exact upper depth");
            }
        }
    }
    sk_stock_destroy(s);
    sk_tool_destroy(t);
}

void verify_material_boxes(sk_stock_handle stock, double expansion, uint32_t expected) {
    const auto before = info_of(stock);
    const auto revisions = revisions_of(stock);
    uint32_t count = 512, work = 0;
    double axial = 0, grid = 0;
    sk_material_box boxes[512]{};
    auto query = [&](uint32_t budget, uint32_t limit, sk_material_box *output, uint32_t &capacity) {
        return sk_stock_material_boxes(stock, expansion, limit, budget, &work, &axial, &grid, output, &capacity);
    };
    check(query(1000000, 512, boxes, count) == SK_OK && (expected == UINT32_MAX || count == expected), "compressed material box count");
    const auto needed = work;
    check(axial >= 0 && axial <= expansion, "compressed envelope reports bounded axial growth");
    near(grid, before.lattice.spacing / std::sqrt(2.), 1e-15, "box grid uncertainty remains explicit");
    const auto rays = read_all(stock);
    double measured_margin = 0;
    for (uint32_t j = 0; j < before.lattice.count[1]; ++j) for (uint32_t i = 0; i < rays.ni; ++i) {
        const double x = before.lattice.origin[0] + i * before.lattice.spacing, y = before.lattice.origin[1] + j * before.lattice.spacing;
        uint32_t n = 0;
        const auto *material = rays.at(i, j, n);
        std::vector<std::pair<double, double>> cover;
        for (uint32_t k = 0; k < count; ++k) if (x > boxes[k].min[0] && x < boxes[k].max[0] && y > boxes[k].min[1] && y < boxes[k].max[1])
            cover.push_back({boxes[k].min[2], boxes[k].max[2]});
        std::sort(cover.begin(), cover.end());
        check(cover.size() == n, "envelope does not fill a transverse hole or merge axial pieces");
        if (cover.size() == n) for (uint32_t k = 0; k < n; ++k) {
            check(cover[k].first <= material[k].lo && cover[k].second >= material[k].hi, "every material interval is enclosed");
            check(material[k].lo - cover[k].first <= expansion && cover[k].second - material[k].hi <= expansion,
                "every added point stays inside the requested axial envelope");
            measured_margin = std::max({measured_margin, material[k].lo - cover[k].first, cover[k].second - material[k].hi});
            if (k + 1 < n) {
                check(cover[k].second < cover[k + 1].first, "enclosure preserves a positive gap between axial pieces");
                check(cover[k + 1].first - cover[k].second >= (material[k + 1].lo - material[k].hi) / 2,
                    "enclosure retains at least half of every original axial gap");
            }
        }
    }
    check(axial == measured_margin, "reported envelope margin equals the worst actual column growth");
    uint32_t capacity = 512;
    check(query(needed, 512, boxes, capacity) == SK_OK && capacity == count, "exact box work budget succeeds");
    capacity = 512;
    check(query(needed - 1, 512, boxes, capacity) == SK_ERROR_LIMIT && capacity == 0, "one less box work unit refuses without partial output");
    if (count > 0) {
        capacity = 0;
        check(query(1000000, 512, nullptr, capacity) == SK_ERROR_LIMIT && capacity == count, "box query reports required output capacity");
    }
    if (count > 1) {
        capacity = 512;
        check(query(1000000, count - 1, boxes, capacity) == SK_ERROR_LIMIT && capacity == 0, "final box count is bounded");
    }
    const auto after = info_of(stock);
    check(before.volume == after.volume && before.rays_tested == after.rays_tested && before.rays_changed == after.rays_changed &&
        revisions == revisions_of(stock), "box queries and refusals preserve source revisions and statistics");
}

void remaining_material_boxes() {
    auto g = lattice(.5, .5, .5, 1, 10, 10, 10);
    auto stock = box_stock(g, 0, 0, 0, 10, 10, 10);
    verify_material_boxes(stock, 0, 1);
    auto tool = flat(1, 10);
    cut_results(stock, tool, {wire_move({-1, -1, 5}, {-1, 11, 5}, {11, -1, 5}, {11, 11, 5}, .00001)}, "thin axial gap for collision envelope");
    verify_material_boxes(stock, 1, 2);
    uint32_t count = 8, work = 0;
    double axial = 0, margin = 0;
    sk_material_box boxes[8]{};
    check(sk_stock_material_boxes(stock, 1, 8, 1000000, &work, &axial, &margin, boxes, &count) == SK_OK && count == 2, "read narrow separated envelopes");
    if (count == 2) near(boxes[1].min[2] - boxes[0].max[2], .00002, 1e-14, "sub-grid gap survives much larger compression tolerance");
    count = 8;
    check(sk_stock_material_boxes(stock, -1, 8, 1000000, &work, &axial, &margin, boxes, &count) == SK_ERROR_INVALID_ARGUMENT, "negative envelope expansion refuses");
    sk_stock_destroy(stock);
    sk_tool_destroy(tool);
    stock = box_stock(g, 0, 0, 0, 10, 10, 10);
    tool = flat(1, 10);
    cut_results(stock, tool, {wire_move({-1, -1, 5 - .000004}, {11, -1, 5 + .000020},
        {-1, 11, 5 + .000020}, {11, 11, 5 + .000044}, .0001, .000001)}, "two-direction sloping narrow gap");
    verify_material_boxes(stock, .1, 2);
    count = 8;
    check(sk_stock_material_boxes(stock, .1, 8, 1000000, &work, &axial, &margin, boxes, &count) == SK_OK &&
        axial > 0 && axial <= .00005, "sloping narrow-gap packing uses a bounded share of actual clearance");
    sk_stock_destroy(stock);
    sk_tool_destroy(tool);
    stock = box_stock(g, 0, 0, 0, 10, 10, 10);
    tool = flat(1, 10);
    cut_results(stock, tool, {
        wire_move({-1, -1, 4}, {11, -1, 6}, {-1, 11, 5}, {11, 11, 2}, .15, .1),
        wire_move({5, -1, -1}, {5, 11, -1}, {5, -1, 11}, {5, 11, 11}, .6),
        wire_move({0, 0, 1}, {2, 1, 1}, {0, 0, 9}, {2, 1, 9}, .7)}, "mixed holes and varying separated depths");
    verify_material_boxes(stock, 0, UINT32_MAX);
    verify_material_boxes(stock, .1, UINT32_MAX);
    sk_stock_destroy(stock);
    sk_tool_destroy(tool);
    std::vector<double> p;
    for (int z = 0; z < 2; ++z) for (double y : {0., 5.}) for (double x : {0., 10.}) p.insert(p.end(), {x, y, z ? 1 + .01 * x : 0.});
    const std::vector<uint32_t> triangles = {0, 2, 3, 0, 3, 1, 4, 5, 7, 4, 7, 6, 0, 1, 5, 0, 5, 4, 2, 6, 7, 2, 7, 3, 0, 4, 6, 0, 6, 2, 1, 3, 7, 1, 7, 5};
    auto slope = lattice(.5, .5, .5, 1, 10, 5, 3);
    check(sk_stock_create_mesh(&slope, p.data(), uint32_t(p.size()), triangles.data(), uint32_t(triangles.size()), &stock) == SK_OK, "sloped collision-envelope source");
    verify_material_boxes(stock, 0, 10);
    verify_material_boxes(stock, .1, 1);
    sk_stock_destroy(stock);
    for (double offset : {0., .031, .079, 1e9}) {
        std::vector<double> vertices;
        for (int z = 0; z < 2; ++z) for (double y : {0., 5.}) for (double x : {0., 10.})
            vertices.insert(vertices.end(), {x, y, offset + (z ? 1 + .004 * x + .008 * y : 0)});
        auto shifted = lattice(.5, .5, offset + .5, 1, 10, 5, 3);
        check(sk_stock_create_mesh(&shifted, vertices.data(), uint32_t(vertices.size()), triangles.data(), uint32_t(triangles.size()), &stock) == SK_OK,
            "two-direction sloping enclosure source");
        verify_material_boxes(stock, .1, 1);
        verify_material_boxes(stock, 0, 50);
        sk_stock_destroy(stock);
    }
    std::mt19937_64 random(0x4fe07ac1);
    for (uint32_t sample = 0; sample < 16; ++sample) {
        double offset = sample % 4 == 0 ? 1e9 : 0;
        auto small = lattice(offset - .5, offset - .5, offset - .5, 1, 7, 7, 7);
        stock = box_stock(small, offset, offset, offset, offset + 5, offset + 5, offset + 5);
        tool = flat(1, 10);
        for (uint32_t n = 0; n < 10; ++n) {
            uint32_t axis = (sample + n) % 3, u = axis == 0 ? 1 : 0, v = axis == 2 ? 1 : 2;
            double along = offset + double(random() % 5200) / 1000 - .1;
            double tilt = (double(random() % 600) - 300) / 1000;
            std::array<double, 3> a{}, b{}, c{}, d{};
            a[axis] = b[axis] = along;
            c[axis] = d[axis] = along + tilt;
            a[u] = c[u] = offset - 1;
            b[u] = d[u] = offset + 6;
            a[v] = b[v] = offset - 1;
            c[v] = d[v] = offset + 6;
            cut_results(stock, tool, {wire_move(a, b, c, d, .00001 + double(random() % 300) / 1000, .000001)}, "varying material enclosure cut");
            for (double expansion : {0., .1, 1.}) verify_material_boxes(stock, expansion, UINT32_MAX);
        }
        sk_stock_destroy(stock);
        sk_tool_destroy(tool);
    }
    check(sk_stock_create_empty(&g, &stock) == SK_OK, "empty box source");
    verify_material_boxes(stock, 0, 0);
    sk_stock_destroy(stock);
}

void remaining_mass_properties() {
    for (double scale : {1., .001}) for (double offset : {0., 1e9}) {
        if (scale < 1 && offset > 0) continue;
        auto g = lattice(offset + .5 * scale, offset + .5 * scale, offset + .5 * scale, scale, 10, 20, 30);
        auto stock = box_stock(g, offset, offset, offset, offset + 10 * scale, offset + 20 * scale, offset + 30 * scale);
        const auto before = info_of(stock);
        const auto revisions = revisions_of(stock);
        sk_mass_properties props{};
        check(sk_stock_mass_properties(stock, 2, &props) == SK_OK, "represented box mass properties");
        const double volume = 6000 * scale * scale * scale, mass = 2 * volume;
        near(props.volume, volume, volume * 1e-12, "box represented volume");
        near(props.mass, mass, mass * 1e-12, "density scales represented mass");
        const double dimensions[3] = {10 * scale, 20 * scale, 30 * scale};
        for (int k = 0; k < 3; ++k) {
            near(props.center[k], offset + dimensions[k] / 2, 1e-12 * scale, "box centroid is translation stable");
            const double expected = mass * (dimensions[(k + 1) % 3] * dimensions[(k + 1) % 3] + dimensions[(k + 2) % 3] * dimensions[(k + 2) % 3]) / 12;
            near(props.inertia[4 * k], expected, expected * 1e-12, "finite-column inertia matches the closed-form solid box");
        }
        for (int k : {1, 2, 3, 5, 6, 7}) near(props.inertia[k], 0, mass * scale * scale * 1e-12, "box off-diagonal tensor vanishes");
        sk_mass_properties doubled{};
        check(sk_stock_mass_properties(stock, 4, &doubled) == SK_OK, "second density");
        check(props.volume == doubled.volume && props.mass * 2 == doubled.mass, "density leaves geometry unchanged");
        for (int k = 0; k < 9; ++k) check(props.inertia[k] * 2 == doubled.inertia[k], "density scales every tensor entry");
        for (double invalid : {0., -1., std::numeric_limits<double>::infinity(), std::numeric_limits<double>::quiet_NaN()})
            check(sk_stock_mass_properties(stock, invalid, &props) == SK_ERROR_INVALID_ARGUMENT, "invalid density refuses");
        const auto large_density = sk_stock_mass_properties(stock, std::numeric_limits<double>::max(), &props);
        check(scale == 1 ? large_density == SK_ERROR_LIMIT && props.mass == 0 : large_density == SK_OK,
            "large density refuses only unrepresentable inertial data");
        check(sk_stock_mass_properties(stock, 1, nullptr) == SK_ERROR_INVALID_ARGUMENT, "mass query needs output storage");
        const auto after = info_of(stock);
        check(before.volume == after.volume && before.rays_tested == after.rays_tested && before.rays_changed == after.rays_changed &&
            revisions == revisions_of(stock), "successful and refused mass queries leave material and revisions unchanged");
        sk_stock_destroy(stock);
    }
    auto g = lattice(.5, .5, .5, 1, 10, 10, 10);
    auto stock = box_stock(g, 0, 0, 0, 10, 10, 10);
    auto tool = flat(1, 10);
    cut_results(stock, tool, {wire_move({5, -1, -1}, {5, 11, -1}, {5, -1, 11}, {5, 11, 11}, 1)}, "separate two mass-bearing pieces");
    sk_mass_properties props{};
    check(sk_stock_mass_properties(stock, 2, &props) == SK_OK, "mass of disconnected remaining material");
    near(props.mass, 1600, 1e-10, "removed kerf contributes no mass");
    near(props.center[0], 5, 1e-12, "symmetric separated pieces share centroid");
    near(props.inertia[0], 1600. * 200 / 12, 1e-8, "separated pieces axial inertia");
    near(props.inertia[4], 1600. * (116. / 12 + 9), 1e-8, "separated pieces use the parallel-axis theorem");
    double discarded = 0;
    check(sk_stock_retain_point(stock, 2, 5, 5, &discarded) == SK_OK, "retain one physical piece");
    check(sk_stock_mass_properties(stock, 2, &props) == SK_OK, "mass of the retained component");
    near(props.mass, 800, 1e-10, "retained piece actual mass");
    near(props.center[0], 2, 1e-12, "retained piece actual centroid");
    near(props.inertia[4], 800. * 116 / 12, 1e-8, "retained piece inertia excludes discarded material");
    sk_stock_destroy(stock);
    sk_tool_destroy(tool);

    std::vector<double> vertices;
    const double xy[6][2] = {{0, 0}, {2, 0}, {2, 1}, {1, 1}, {1, 2}, {0, 2}};
    for (double z : {0., 1.}) for (const auto &p : xy) vertices.insert(vertices.end(), {p[0], p[1], z});
    std::vector<uint32_t> indices;
    for (const std::array<uint32_t, 3> face : {std::array<uint32_t, 3>{0, 1, 3}, {1, 2, 3}, {0, 3, 5}, {3, 4, 5}}) {
        indices.insert(indices.end(), {face[2], face[1], face[0], face[0] + 6, face[1] + 6, face[2] + 6});
    }
    for (uint32_t i = 0; i < 6; ++i) { const auto j = (i + 1) % 6; indices.insert(indices.end(), {i, j, j + 6, i, j + 6, i + 6}); }
    auto small = lattice(-.5, -.5, -.5, 1, 4, 4, 3);
    check(sk_stock_create_mesh(&small, vertices.data(), uint32_t(vertices.size()), indices.data(), uint32_t(indices.size()), &stock) == SK_OK, "L prism stock");
    check(sk_stock_mass_properties(stock, 1, &props) == SK_OK, "L prism mass properties");
    near(props.volume, 3, 1e-12, "concave volume excludes its missing corner");
    near(props.center[0], 5. / 6, 1e-12, "concave centroid X");
    near(props.center[1], 5. / 6, 1e-12, "concave centroid Y");
    near(props.center[2], .5, 1e-12, "concave centroid Z");
    near(props.inertia[0], 7. / 6, 1e-12, "L prism Ixx");
    near(props.inertia[4], 7. / 6, 1e-12, "L prism Iyy");
    near(props.inertia[8], 11. / 6, 1e-12, "L prism Izz");
    near(props.inertia[1], 1. / 3, 1e-12, "L prism product of inertia sign");
    check(props.inertia[1] == props.inertia[3] && props.inertia[2] == props.inertia[6] && props.inertia[5] == props.inertia[7], "tensor is exactly symmetric");
    verify_material_boxes(stock, 0, 2);
    sk_stock_destroy(stock);
    auto z_only = g;
    z_only.axes = SK_AXES_Z;
    stock = box_stock(z_only, 0, 0, 0, 10, 10, 10);
    check(sk_stock_mass_properties(stock, 2, &props) == SK_OK && props.mass == 2000, "Z-only material has the same inertial measure");
    sk_stock_destroy(stock);
    stock = box_stock(g, .2, 0, 0, .3, 2, 2);
    const auto fringe = info_of(stock);
    check(fringe.grids[0].volume > 0 && fringe.volume == 0, "thin material exists only on transverse rays");
    check(sk_stock_mass_properties(stock, 20, &props) == SK_OK && props.mass == 0 && props.volume == 0,
        "unmatched transverse material cannot invent Z-represented dynamic mass");
    sk_stock_destroy(stock);
    check(sk_stock_create_empty(&g, &stock) == SK_OK, "empty mass fixture");
    check(sk_stock_mass_properties(stock, 20, &props) == SK_OK && props.mass == 0 && props.volume == 0, "empty stock has no invented mass");
    for (double value : props.center) check(value == 0, "empty centroid convention");
    for (double value : props.inertia) check(value == 0, "empty inertia");
    sk_stock_destroy(stock);
    check(sk_stock_mass_properties(stock, 1, &props) == SK_ERROR_INVALID_HANDLE, "destroyed mass handle refuses");
}

void remaining_material_prisms_and_compare_packed() {
    // Tilted planar cut: material_prisms should coalesce a gentle planar slope
    // into far fewer prisms than axis-aligned material_boxes while strictly
    // enclosing every column corner and respecting axial expansion and gaps.
    auto g = lattice(.5, .5, .5, 1, 20, 10, 20);
    auto stock = box_stock(g, 0, 0, 0, 20, 10, 20);
    auto tool = flat(1, 20);
    // Cut across Z = 10 + 0.2 * x with radius 0.4, leaving two separated tilted halves.
    cut_results(stock, tool, {wire_move({-1, -1, 9.8}, {-1, 11, 9.8}, {21, -1, 14.2}, {21, 11, 14.2}, .4)},
        "tilted planar wire cut for prism enclosure");
    uint32_t pcount = 256, work = 0;
    double axial = 0, grid_margin = 0;
    sk_material_prism prisms[256]{};
    check(sk_stock_material_prisms(stock, .35, 256, 1000000, &work, &axial, &grid_margin, prisms, &pcount) == SK_OK,
        "material_prisms succeeds on tilted planar cut");
    check(pcount == 2, "tilted planar cut coalesces into two single prisms");
    check(axial >= 0 && axial <= .35, "prism axial margin respects requested expansion");
    near(grid_margin, g.spacing / std::sqrt(2.), 1e-15, "prism grid uncertainty matches spacing / sqrt(2)");
    // Verify strict ray-center enclosure and gap preservation on every Z column.
    const auto rays = read_all(stock);
    for (uint32_t j = 0; j < g.count[1]; ++j) for (uint32_t i = 0; i < g.count[0]; ++i) {
        const double cx = g.origin[0] + i * g.spacing, cy = g.origin[1] + j * g.spacing;
        uint32_t n = 0;
        const auto *material = rays.at(i, j, n);
        std::vector<std::pair<double, double>> cover;
        for (uint32_t k = 0; k < pcount; ++k) {
            const auto &p = prisms[k];
            if (cx > p.min_x && cx < p.max_x && cy > p.min_y && cy < p.max_y) {
                auto eval = [&](const double z[4], double x, double y) {
                    if (z[0] == z[1] && z[0] == z[2] && z[0] == z[3]) return z[0];
                    const double u = (x - p.min_x) / (p.max_x - p.min_x);
                    const double v = (y - p.min_y) / (p.max_y - p.min_y);
                    return (1 - u) * (1 - v) * z[0] + u * (1 - v) * z[1] + (1 - u) * v * z[2] + u * v * z[3];
                };
                cover.push_back({eval(p.lo_z, cx, cy), eval(p.hi_z, cx, cy)});
            }
        }
        std::sort(cover.begin(), cover.end());
        check(cover.size() == n, "prism partition preserves every interval without filling holes");
        for (uint32_t k = 0; k < n; ++k) {
            check(cover[k].first <= material[k].lo && cover[k].second >= material[k].hi, "prism encloses interval");
            check(material[k].lo - cover[k].first <= .35 + 1e-12 && cover[k].second - material[k].hi <= .35 + 1e-12,
                "prism outward growth stays within expansion");
            if (k + 1 < n) {
                check(cover[k + 1].first - cover[k].second >= (material[k + 1].lo - material[k].hi) / 2 - 1e-12,
                    "prism retains at least half of every axial gap");
            }
        }
    }
    // Steep planar cut (~72 degrees, slope = 3.0): must also coalesce cleanly into
    // compact tilted prisms even when expansion is much smaller than slope * spacing.
    auto steep = box_stock(g, 0, 0, 0, 20, 10, 20);
    cut_results(steep, tool, {wire_move({3, -1, -1}, {3, 11, -1}, {10, -1, 20}, {10, 11, 20}, .4)},
        "steep 72-degree planar wire cut for prism enclosure");
    uint32_t scount = 256;
    check(sk_stock_material_prisms(steep, .25, 256, 1000000, &work, &axial, &grid_margin, prisms, &scount) == SK_OK,
        "material_prisms succeeds on steep planar cut");
    check(scount <= 6, "steep 72-degree planar cut coalesces into compact prisms");
    check(axial >= 0 && axial <= .25, "steep prism axial margin respects requested expansion");
    sk_stock_destroy(steep);
    check(sk_stock_material_prisms(stock, -1, 8, 1000000, &work, &axial, &grid_margin, prisms, &pcount) == SK_ERROR_INVALID_ARGUMENT,
        "negative prism expansion refuses");
    pcount = 256;
    check(sk_stock_material_prisms(stock, .35, 1, 1000000, &work, &axial, &grid_margin, prisms, &pcount) == SK_ERROR_LIMIT && pcount == 0,
        "prism count limit refuses cleanly");

    // Verify sk_stock_compare_packed matches sk_stock_compare bit-for-bit on all axes.
    auto target = box_stock(g, 0, 0, 0, 20, 10, 12);
    for (uint32_t axis = 0; axis < 3; ++axis) {
        const auto info = info_of(stock);
        const uint32_t nu = info.grids[axis].count[0], nv = info.grids[axis].count[1];
        std::vector<sk_ray_comparison> unpacked(size_t(nu) * nv);
        check(sk_stock_compare(stock, target, axis, 0, 0, nu, nv, unpacked.data(), uint32_t(unpacked.size())) == SK_OK,
            "unpacked compare succeeds");
        uint32_t cap = 0;
        check(sk_stock_compare_packed(stock, target, axis, 0, 0, nu, nv, nullptr, &cap) == SK_ERROR_LIMIT && cap == nu * nv * 36,
            "packed compare reports required byte size");
        std::vector<uint8_t> packed(cap);
        check(sk_stock_compare_packed(stock, target, axis, 0, 0, nu, nv, packed.data(), &cap) == SK_OK && cap == packed.size(),
            "packed compare fills buffer");
        for (size_t idx = 0; idx < unpacked.size(); ++idx) {
            double lo = 0, go = 0, llo = 0, lgo = 0;
            uint32_t src = 0;
            std::memcpy(&lo, packed.data() + idx * 36, 8);
            std::memcpy(&go, packed.data() + idx * 36 + 8, 8);
            std::memcpy(&llo, packed.data() + idx * 36 + 16, 8);
            std::memcpy(&lgo, packed.data() + idx * 36 + 24, 8);
            std::memcpy(&src, packed.data() + idx * 36 + 32, 4);
            check(lo == unpacked[idx].leftover && go == unpacked[idx].gouge &&
                llo == unpacked[idx].largest_leftover && lgo == unpacked[idx].largest_gouge &&
                src == unpacked[idx].gouge_source, "packed compare matches unpacked compare exactly");
        }
    }
    sk_stock_destroy(target);
    sk_stock_destroy(stock);
    sk_tool_destroy(tool);
}

void growing_wire_batches() {
    auto g = lattice(.5, .5, .5, 1, 10, 10, 10, 4);
    auto serial = box_stock(g, 0, 0, 0, 10, 10, 10), parallel = box_stock(g, 0, 0, 0, 10, 10, 10);
    auto tool = flat(1, 10);
    sk_stock_set_threads(serial, 1);
    sk_stock_set_threads(parallel, 8);
    uint32_t source = 0;
    for (unsigned count : {4u, 5u, 1u, 6u, 3u, 7u, 4u, 8u, 1u, 8u}) {
        std::vector<sk_move> moves;
        for (unsigned i = 0; i < count; ++i) {
            const double x = 2 + .08 * source;
            auto move = wire_move({x, -1, -1}, {x, 11, -1}, {x + .08, -1, 11}, {x + .08, 11, 11}, .12);
            move.source = source++;
            moves.push_back(move);
        }
        auto a = cut_results(serial, tool, moves, "serial variable wire batch");
        auto b = cut_results(parallel, tool, moves, "parallel variable wire batch");
        for (size_t i = 0; i < a.size(); ++i) check(a[i].removed == b[i].removed, "growing pool retains per-move removal");
        for (uint32_t axis = 0; axis < 3; ++axis) {
            auto x = read_all(serial, axis), y = read_all(parallel, axis);
            check(x.counts == y.counts && x.intervals.size() == y.intervals.size() &&
                std::memcmp(x.intervals.data(), y.intervals.data(), x.intervals.size() * sizeof(sk_interval)) == 0,
                "growing and shrinking batches preserve all grid surfaces");
        }
    }
    sk_stock_destroy(serial);
    sk_stock_destroy(parallel);
    sk_tool_destroy(tool);
}

} // namespace

/** A strip left between four cuts, thinner than the rays are apart and on a slant to them, shows only where it crosses a
 * line of rays. It is still one piece with the block it grows from, until a cut or a discarded part interrupts it. */
void slanted_strip() {
    auto tool = flat(1, 10);
    for (const bool mesh : {false, true}) {
        auto grid = lattice(-.5, -.5, -.5, 1, 24, 64, 12);
        sk_stock_handle stock{};
        if (mesh) {
            std::vector<double> positions = {0, 0, 10, 0, 60, 0, 0, 0, 0, 0, 60, 10, 20, 0, 10, 20, 0, 0, 20, 60, 0, 20, 60, 10};
            std::vector<uint32_t> indices = {0, 1, 2, 0, 3, 1, 4, 5, 6, 4, 6, 7, 4, 2, 5, 4, 0, 2, 7, 6, 1, 7, 1, 3, 6, 2, 1, 6, 5, 2, 7, 3, 0, 7, 0, 4};
            check(sk_stock_create_mesh(&grid, positions.data(), uint32_t(positions.size()), indices.data(), uint32_t(indices.size()), &stock) == SK_OK, "strip mesh source");
        } else stock = box_stock(grid, 0, 0, 0, 20, 60, 10);
        // The strip's middle, 0.3 wide and 0.05 thick at z 5.
        const auto middle = [](double y) { return 5 + y / 7; };
        const double y0 = 10, y1 = 62, radius = .6, above = 5 + .025 + radius, below = 5 - .025 - radius;
        const auto beside = [&](double side, double z0, double z1) {
            const double x = side * (.15 + radius);
            return wire_move({middle(y0) + x, y0, z0}, {middle(y1) + x, y1, z0}, {middle(y0) + x, y0, z1}, {middle(y1) + x, y1, z1}, radius);
        };
        cut(stock, tool, {wire_move({-2, y0, above}, {-2, y1, above}, {22, y0, above}, {22, y1, above}, radius),
                          wire_move({-2, y0, below}, {-2, y1, below}, {22, y0, below}, {22, y1, below}, radius),
                          beside(-1, 4, 6), beside(1, 4, 6)}, "slanted strip between four cuts");
        // Both faces of the slab beside the strip go too, so only the block and the strip are left.
        cut(stock, tool, {wire_move({-2, y0, 5}, {-2, y1, 5}, {middle(y0) - .75, y0, 5}, {middle(y1) - .75, y1, 5}, radius),
                          wire_move({22, y0, 5}, {22, y1, 5}, {middle(y0) + .75, y0, 5}, {middle(y1) + .75, y1, 5}, radius)}, "clear the slab beside the strip");
        const auto distinct = [&] {
            auto groups = witnessed_groups(stock);
            std::sort(groups.begin(), groups.end());
            groups.erase(std::unique(groups.begin(), groups.end()), groups.end());
            return groups.size();
        };
        const auto pieces = components_of(stock);
        check(pieces.size() > 5, "the rays see the strip as separate fragments");
        check(distinct() == 1, "chords along the strip join its fragments to the block");
        sk_snapshot_handle whole{};
        check(sk_stock_snapshot(stock, &whole) == SK_OK, "strip snapshot");
        cut(stock, tool, {wire_move({middle(38) - 1, 38, 4}, {middle(38) + 1, 38, 4}, {middle(38) - 1, 38, 6}, {middle(38) + 1, 38, 6}, .01)}, "sever the strip");
        check(distinct() == 2, "no chord crosses the thinnest cut");
        check(sk_stock_restore(stock, whole) == SK_OK, "restore the strip");
        // Discard the fragments a third of the way along: what lies beyond is within a chord's reach but no longer joined.
        std::vector<uint32_t> kept;
        for (const auto &piece : pieces) if (piece.max[1] - piece.min[1] > 20 || piece.min[1] < 28 || piece.max[1] > 38) kept.push_back(piece.id);
        check(kept.size() < pieces.size(), "part of the strip is discarded");
        double removed = 0;
        check(sk_stock_retain_components(stock, kept.data(), uint32_t(kept.size()), &removed) == SK_OK, "discard part of the strip");
        check(distinct() == 2, "no chord passes through discarded material");
        sk_snapshot_destroy(whole);
        sk_stock_destroy(stock);
    }
    sk_tool_destroy(tool);
}

int main() {
    check(sk_api_version() == SK_API_VERSION, "native API contract version matches its header");
    remaining_material_boxes();
    remaining_material_prisms_and_compare_packed();
    remaining_mass_properties();
    growing_wire_batches();
    remaining_segment_exposure();
    pending_wire_exposure();
    wire_slabs();
    wire_components();
    component_sweep_equivalence();
    component_grid_brackets();
    component_union_retention();
    material_witnesses();
    remembered_witnesses();
    slanted_strip();
    shared_graph();
    wire_frustum();
    return finish();
}
