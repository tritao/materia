#include "surface_lod.hpp"
#include <cassert>
#include <algorithm>
#include <cmath>
#include <limits>

using namespace nkscene;
using namespace nkscene::render_internal;

int main() {
    // A flat CAD face with many redundant triangles must simplify without
    // changing source storage, its outer boundary, or its normal field.
    struct Vertex { float p[3], n[3]; };
    std::vector<Vertex> vertices;
    std::vector<std::uint32_t> indices;
    constexpr unsigned side = 96;
    for (unsigned y=0; y<=side; ++y) for (unsigned x=0; x<=side; ++x)
        vertices.push_back({{float(x)/side, float(y)/side, 0}, {0,0,1}});
    for (unsigned y=0; y<side; ++y) for (unsigned x=0; x<side; ++x) {
        const auto a=y*(side+1)+x, b=a+1, c=a+side+1, d=c+1;
        indices.insert(indices.end(), {a,b,d,a,d,c});
    }
    const auto original = indices;
    const auto levels = build_surface_lods(vertices[0].p, vertices[0].n,
        vertices.size(), sizeof(Vertex), indices);
    assert(!levels.empty() && levels.back().indices.size() < indices.size()/2);
    assert(indices == original);
    std::vector<Vertex> soup;
    for (auto index : indices) soup.push_back(vertices[index]);
    const auto soup_levels = build_surface_lods(soup[0].p,soup[0].n,soup.size(),sizeof(Vertex),{});
    assert(!soup_levels.empty() && soup_levels.back().indices.size() < indices.size()/2);
    for (const auto &level : levels) {
        assert(std::isfinite(level.error) && level.error >= 0);
        for (auto index : level.indices) assert(index < vertices.size());
    }
    // A small triangle soup with a named internal corner. Neither the open
    // endpoints nor the turn may disappear when redundant samples collapse.
    std::vector<Vertex> patch;
    for (unsigned y=0; y<12; ++y) for (unsigned x=0; x<12; ++x) {
        const auto offset = (y*side+x)*6;
        patch.insert(patch.end(), soup.begin()+offset, soup.begin()+offset+6);
    }
    assert(build_surface_lods(patch[0].p, patch[0].n, patch.size(), sizeof(Vertex), {}).empty());
    const std::array<float,3> a{2.f/side,6.f/side,0}, b{6.f/side,6.f/side,0}, c{6.f/side,9.f/side,0};
    GeometryPayload::StrokeSegment strokes[] = {{a,b,1},{b,c,1}};
    const auto cad = build_surface_lods(patch[0].p, patch[0].n, patch.size(), sizeof(Vertex), {}, strokes);
    assert(!cad.empty());
    for (const auto &level : cad)
        for (const auto &point : {a,b,c})
            assert(std::any_of(level.indices.begin(),level.indices.end(),[&](auto index) {
                return std::equal(point.begin(),point.end(),patch.at(index).p);
            }));
    strokes[0].start[0] = std::numeric_limits<float>::quiet_NaN();
    assert(build_surface_lods(patch[0].p, patch[0].n, patch.size(), sizeof(Vertex), {}, strokes).empty());
    // A closed ring on a fitting may simplify along smooth runs. Splitting
    // the same ring into distinct edges makes every sample a locked endpoint.
    std::vector<Vertex> ring;
    std::vector<unsigned> wall;
    std::vector<GeometryPayload::StrokeSegment> rims;
    constexpr unsigned segments = 96;
    for (unsigned i=0; i<segments; ++i) {
        const float angle = 6.283185307f*i/segments;
        const float x = std::cos(angle), y = std::sin(angle);
        for (float z : {0.f,1.f}) ring.push_back({{x,y,z},{x,y,0}});
        const unsigned u=2*i, v=2*((i+1)%segments);
        wall.insert(wall.end(),{u,v,v+1,u,v+1,u+1});
    }
    for (unsigned i=0; i<ring.size(); ++i) {
        const auto *p = ring[i].p, *q = ring[(i+2)%ring.size()].p;
        rims.push_back({{p[0],p[1],p[2]}, {q[0],q[1],q[2]}, i%2});
    }
    // Close both ends so the separate open-border rule does not lock the rims.
    for (unsigned i=2; i+2<ring.size(); i+=2)
        wall.insert(wall.end(),{0,i+2,i,1,i+1,i+3});
    auto simplify_ring = [&] {
        return build_surface_lods(ring[0].p, ring[0].n, ring.size(), sizeof(Vertex), wall, rims);
    };
    assert(!simplify_ring().empty());
    for (unsigned i=0; i<rims.size(); ++i) rims[i].subelement = i;
    assert(simplify_ring().empty());
    indices[0] = unsigned(vertices.size());
    assert(build_surface_lods(vertices[0].p, vertices[0].n,
        vertices.size(), sizeof(Vertex), indices).empty());
    assert(build_surface_lods(nullptr, nullptr, 0, sizeof(Vertex), {}).empty());

    const std::array<float,16> identity{1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1};
    Bounds bounds{{-1,-1,-1}, {1,1,1}, true};
    const auto scale = surface_lod_pixel_scale(bounds, identity, identity, 800,600,0);
    assert(std::abs(scale-500) < 1e-6);
    auto model = identity;
    model[0] = -2; model[5] = 3; // Reflection and unequal instance scales.
    assert(surface_lod_pixel_scale(bounds, identity, model,800,600,0) >= 900);
    auto perspective = identity;
    perspective[11] = -1; perspective[15] = 0;
    assert(std::isinf(surface_lod_pixel_scale(bounds,perspective,identity,800,600,0)));
    model = identity; model[14] = -10;
    const auto far = surface_lod_pixel_scale(bounds,perspective,model,800,600,0.01);
    model[14] = -5;
    assert(surface_lod_pixel_scale(bounds,perspective,model,800,600,0.01) > far);
    model[0] = -2; model[5] = 0.7f; model[8] = 0.2f;
    const auto bound = surface_lod_pixel_scale(bounds,perspective,model,800,600,0.01);
    const auto screen = [&](double x, double y, double z) {
        const auto w = -(model[2]*x+model[6]*y+model[10]*z+model[14]);
        return std::array<double,2>{400*(model[0]*x+model[4]*y+model[8]*z+model[12])/w,
                                   300*(model[1]*x+model[5]*y+model[9]*z+model[13])/w};
    };
    for (unsigned sample=0; sample<1000; ++sample) {
        const auto x=std::sin(sample*1.1), y=std::cos(sample*1.7), z=std::sin(sample*0.3);
        const auto p0=screen(x,y,z), p1=screen(x+0.001,y-0.002,z+0.003);
        assert(std::hypot(p1[0]-p0[0],p1[1]-p0[1]) <= bound*std::sqrt(0.000014));
    }
    // The centre and extent form must give the bound of the eight projected corners.
    unsigned state = 1, finite = 0;
    const auto random = [&](double low, double high) {
        state = state * 1664525u + 1013904223u;
        return float(low + (high - low) * (state >> 8) / double(1u << 24));
    };
    for (unsigned sample=0; sample<20000; ++sample) {
        std::array<float,16> projection{}, placement{};
        for (auto &value : projection) value = random(-2,2);
        if (sample % 3 == 0) projection[3] = projection[7] = projection[11] = 0; // Orthographic.
        projection[15] = random(0,40);
        for (auto &value : placement) value = random(-3,3);
        Bounds box{{}, {}, true};
        for (unsigned axis=0; axis<3; ++axis) {
            box.minimum[axis] = random(-2,2);
            box.maximum[axis] = box.minimum[axis] + random(0,2);
        }
        const double radius = sample % 2 ? 0.05 : 0;
        std::array<double,16> clip{};
        for (unsigned column=0; column<4; ++column)
            for (unsigned row=0; row<4; ++row) {
                clip[column*4+row] = column == 3 ? projection[12+row] : 0;
                for (unsigned k=0; k<3; ++k)
                    clip[column*4+row] += double(projection[k*4+row]) * placement[column*4+k];
            }
        double min_w = INFINITY, max_x = 0, max_y = 0;
        for (unsigned corner=0; corner<8; ++corner) {
            const auto at = [&](unsigned row) {
                double value = clip[12+row];
                for (unsigned axis=0; axis<3; ++axis)
                    value += clip[axis*4+row] * (corner & (1u << axis) ? box.maximum[axis] : box.minimum[axis]);
                return value;
            };
            min_w = std::min(min_w, at(3));
            max_x = std::max(max_x, std::abs(at(0)));
            max_y = std::max(max_y, std::abs(at(1)));
        }
        const auto norm = [&](unsigned row) { return std::hypot(clip[row], clip[4+row], clip[8+row]); };
        min_w -= radius * norm(3); max_x += radius * norm(0); max_y += radius * norm(1);
        const auto actual = surface_lod_pixel_scale(box, projection, placement, 1320, 900, radius);
        if (std::abs(min_w) < 1e-6) continue; // Rounding decides the side of the camera plane.
        if (min_w < 0) { assert(std::isinf(actual)); continue; }
        const auto expected = std::hypot(660*(norm(0)/min_w + max_x*norm(3)/(min_w*min_w)),
                                         450*(norm(1)/min_w + max_y*norm(3)/(min_w*min_w)));
        assert(std::abs(actual - expected) <= expected * 1e-6);
        ++finite;
    }
    assert(finite > 5000);
    // Unusable input keeps the full mesh.
    auto broken = identity;
    broken[12] = NAN;
    assert(std::isinf(surface_lod_pixel_scale(bounds,identity,broken,800,600,0)));
    broken[12] = INFINITY;
    assert(std::isinf(surface_lod_pixel_scale(bounds,identity,broken,800,600,0)));
    bounds.valid = false;
    assert(std::isinf(surface_lod_pixel_scale(bounds,identity,identity,800,600,0)));
}
