#include "cadkit.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

// Planar regions for slicing: section, offset, booleans and exact boundaries.
namespace {
void check_at(bool condition, const char* expression, int line) {
    if (!condition) {
        std::fprintf(stderr, "planar test failed at line %d: %s (%s)\n", line, expression, cad_last_error());
        std::abort();
    }
}
#define check(condition) check_at((condition), #condition, __LINE__)
void ok(cad_result result) { check(result == CAD_OK); }
std::vector<cad_shape> owned;
cad_shape keep(cad_shape shape) { owned.push_back(shape); return shape; }
void near(double actual, double expected, double tolerance = 1e-6) {
    if (!(std::abs(actual - expected) < tolerance)) std::fprintf(stderr, "%g vs %g\n", actual, expected);
    check(std::abs(actual - expected) < tolerance);
}
double area(cad_shape shape) { double value = 0; ok(cad_shape_area(shape, &value)); return value; }
uint32_t faces(cad_shape shape) { uint32_t count = 0; ok(cad_shape_subshape_count(shape, CAD_SHAPE_FACE, &count)); return count; }
std::vector<double> boundary(cad_shape shape) {
    uint32_t bytes = 0;
    check(cad_planar_copy_boundary_bytes(shape, 1e-5, nullptr, &bytes) == CAD_ERROR_BUFFER_TOO_SMALL || bytes == 0);
    std::vector<double> values(bytes / sizeof(double));
    ok(cad_planar_copy_boundary_bytes(shape, 1e-5, reinterpret_cast<uint8_t*>(values.data()), &bytes));
    return values;
}
}

int main() {
    // A 20 mm cube with a 6 mm through hole, sectioned halfway up and just above its top.
    cad_shape cube = 0, hole = 0, part = 0;
    ok(cad_box(20, 20, 20, &cube)); keep(cube);
    ok(cad_cylinder(3, 40, &hole)); keep(hole);
    cad_shape moved = 0; ok(cad_shape_translate(hole, {10, 10, -10}, &moved)); keep(moved);
    ok(cad_cut(cube, moved, &part)); keep(part);

    cad_shape section = 0;
    ok(cad_shape_section(part, {0, 0, 7.5}, {0, 0, 1}, &section)); keep(section);
    check(faces(section) == 1);
    near(area(section), 400.0 - M_PI * 9.0, 1e-6);

    // The same section far from the origin, where a plane through the origin is nowhere near the part.
    cad_shape far = 0, farSection = 0;
    ok(cad_shape_translate(part, {110, 110, 0}, &far)); keep(far);
    ok(cad_shape_section(far, {0, 0, 7.5}, {0, 0, 1}, &farSection)); keep(farSection);
    check(faces(farSection) == 1);
    near(area(farSection), 400.0 - M_PI * 9.0, 1e-6);

    // Sections of a prism at two heights, brought to one plane, are the same region made twice: their booleans must see it.
    cad_shape higher = 0, lower = 0, same = 0, rest = 0, together = 0;
    ok(cad_shape_section(part, {0, 0, 12.5}, {0, 0, 1}, &higher)); keep(higher);
    check(higher != section);
    ok(cad_shape_translate(higher, {0, 0, -5}, &lower)); keep(lower); // into the plane of the first
    ok(cad_planar_common(section, lower, &same)); keep(same);
    near(area(same), area(section), 1e-6);
    ok(cad_planar_cut(section, lower, &rest)); keep(rest);
    check(faces(rest) == 0);
    ok(cad_planar_fuse(section, lower, &together)); keep(together);
    near(area(together), area(section), 1e-6);
    check(faces(together) == 1);

    cad_shape above = 0;
    ok(cad_shape_section(part, {0, 0, 25}, {0, 0, 1}, &above)); keep(above);
    check(faces(above) == 0);

    // Exact boundaries: one outer wire of four lines, one hole of a single full arc, in the first face.
    auto records = boundary(section);
    check(records.size() % 14 == 0);
    int lines = 0, arcs = 0, outer = 0, inner = 0;
    for (size_t i = 0; i < records.size(); i += 14) {
        const double* r = &records[i];
        check(r[0] == 0.0);
        if (r[3] == 0.0) lines++;
        else {
            arcs++;
            near(r[11], 3.0, 1e-9);
            near(std::abs(r[13]), 2 * M_PI, 1e-9);
            near(r[9], 10.0, 1e-9);
            near(r[10], 10.0, 1e-9);
        }
        near(r[6], 7.5, 1e-9);
        if (r[2] == 1.0) outer++; else inner++;
    }
    check(lines == 4 && arcs == 1 && outer == 4 && inner == 1);

    // Offsets: inward shrinks the square and grows the hole; the area follows the perimeter.
    cad_shape inset = 0;
    ok(cad_planar_offset(section, -1.0, &inset)); keep(inset);
    check(faces(inset) == 1);
    near(area(inset), 18.0 * 18.0 - M_PI * 16.0, 1e-6);
    cad_shape grown = 0;
    ok(cad_planar_offset(section, 1.0, &grown)); keep(grown);
    near(area(grown), 22.0 * 22.0 - M_PI * 4.0 + 4.0 * 1.0 * 1.0 * (M_PI / 4.0 - 1.0) * 0.0, 5.0);
    check(area(grown) > area(section));
    // A region thinner than the offset vanishes.
    cad_shape gone = 0;
    ok(cad_planar_offset(section, -11.0, &gone)); keep(gone);
    check(faces(gone) == 0);
    // Round trip: shrinking and growing back stays inside the original and loses only the corners.
    cad_shape back = 0;
    ok(cad_planar_offset(inset, 1.0, &back)); keep(back);
    check(area(back) <= area(section) + 1e-6 && area(back) > area(section) - 4.0);

    // Booleans between regions: the band between the section and its inset.
    cad_shape band = 0;
    ok(cad_planar_cut(section, inset, &band)); keep(band);
    near(area(band), area(section) - area(inset), 1e-6);
    cad_shape common = 0;
    ok(cad_planar_common(section, inset, &common)); keep(common);
    near(area(common), area(inset), 1e-6);
    cad_shape fused = 0;
    ok(cad_planar_fuse(band, inset, &fused)); keep(fused);
    near(area(fused), area(section), 1e-6);
    check(faces(fused) == 1);
    // Whichever way a face was made to look, offsets go the same way.
    for (cad_shape region : {common, fused}) {
        cad_shape grown2 = 0, shrunk2 = 0;
        ok(cad_planar_offset(region, 0.1, &grown2)); keep(grown2);
        ok(cad_planar_offset(region, -0.1, &shrunk2)); keep(shrunk2);
        check(area(grown2) > area(region) && area(shrunk2) < area(region));
    }
    // Concentric and parallel boundaries have no well-defined medial axis: a ring and a band offset all the same.
    cad_shape rod = 0, bore = 0, tube = 0, ring = 0, ringIn = 0, ringOut = 0;
    ok(cad_cylinder(5, 10, &rod)); keep(rod);
    ok(cad_cylinder(2, 30, &bore)); keep(bore);
    cad_shape low = 0; ok(cad_shape_translate(bore, {0, 0, -10}, &low)); keep(low);
    ok(cad_cut(rod, low, &tube)); keep(tube);
    ok(cad_shape_section(tube, {0, 0, 5}, {0, 0, 1}, &ring)); keep(ring);
    near(area(ring), M_PI * (25.0 - 4.0), 1e-6);
    ok(cad_planar_offset(ring, -0.8, &ringIn)); keep(ringIn);
    near(area(ringIn), M_PI * (4.2 * 4.2 - 2.8 * 2.8), 1e-6);
    ok(cad_planar_offset(ring, 0.5, &ringOut)); keep(ringOut);
    near(area(ringOut), M_PI * (5.5 * 5.5 - 1.5 * 1.5), 1e-6);
    cad_shape bandIn = 0;
    ok(cad_planar_offset(band, -0.1, &bandIn)); keep(bandIn);
    check(area(bandIn) < area(band));
    cad_shape nothing = 0;
    ok(cad_planar_common(inset, gone, &nothing)); keep(nothing);
    check(faces(nothing) == 0);

    // Pinching: a dumbbell inset enough to cut the neck becomes two faces.
    cad_vec3 shape[] = {{0, 0, 0}, {10, 0, 0}, {10, 4, 0}, {14, 4, 0}, {14, 0, 0}, {24, 0, 0}, {24, 10, 0}, {14, 10, 0}, {14, 6, 0}, {10, 6, 0}, {10, 10, 0}, {0, 10, 0}};
    cad_shape wire = 0, base = 0, dumbbell = 0;
    ok(cad_polyline(shape, 12, 1, &wire)); keep(wire);
    ok(cad_planar_face(wire, nullptr, 0, &base)); keep(base);
    cad_shape solid = 0; ok(cad_shape_extrude(base, {0, 0, 2}, &solid)); keep(solid);
    ok(cad_shape_section(solid, {0, 0, 1}, {0, 0, 1}, &dumbbell)); keep(dumbbell);
    check(faces(dumbbell) == 1);
    cad_shape pinched = 0;
    ok(cad_planar_offset(dumbbell, -1.5, &pinched)); keep(pinched);
    check(faces(pinched) == 2);

    // A cylinder turned upside down sections to circles about -Z: they offset like any other, whole or as arcs.
    cad_shape upright = 0, turned = 0, disc = 0, discIn = 0, discOut = 0;
    ok(cad_cylinder(30, 10, &upright)); keep(upright);
    ok(cad_shape_rotate(upright, {1, 0, 0}, M_PI, &turned)); keep(turned);
    ok(cad_shape_section(turned, {0, 0, -5}, {0, 0, 1}, &disc)); keep(disc);
    near(area(disc), M_PI * 900.0, 1e-6);
    ok(cad_planar_offset(disc, -5.0, &discIn)); keep(discIn);
    near(area(discIn), M_PI * 625.0, 1e-6);
    ok(cad_planar_offset(disc, 5.0, &discOut)); keep(discOut);
    near(area(discOut), M_PI * 1225.0, 1e-6);
    cad_shape slab = 0, slabMoved = 0, half = 0, halfSection = 0, halfIn = 0;
    ok(cad_box(100, 100, 40, &slab)); keep(slab);
    ok(cad_shape_translate(slab, {0, -50, -20}, &slabMoved)); // x >= 0 keep(slabMoved);
    ok(cad_common(turned, slabMoved, &half)); keep(half);
    ok(cad_shape_section(half, {0, 0, -5}, {0, 0, 1}, &halfSection)); keep(halfSection);
    near(area(halfSection), M_PI * 450.0, 1e-6);
    ok(cad_planar_offset(halfSection, -5.0, &halfIn)); keep(halfIn);
    // What stays 5 mm inside a half disc of radius 30: the segment of radius 25 beyond the chord 5 mm in.
    near(area(halfIn), 625.0 * std::acos(0.2) - 5.0 * std::sqrt(600.0), 1e-6);

    // A solid turned over sections onto a surface looking down; its offsets still look up and keep their area's sign.
    cad_shape plate = 0, over = 0, overSection = 0, overGrown = 0, overShrunk = 0;
    ok(cad_box(100, 60, 20, &plate)); keep(plate);
    ok(cad_shape_rotate(plate, {1, 0, 0}, M_PI, &over)); keep(over);
    ok(cad_shape_section(over, {0, 0, -10}, {0, 0, 1}, &overSection)); keep(overSection);
    near(area(overSection), 6000.0, 1e-6);
    ok(cad_planar_offset(overSection, 8.0, &overGrown)); keep(overGrown);
    near(area(overGrown), 116.0 * 76.0 - (4.0 - M_PI) * 64.0, 1e-6);
    ok(cad_planar_offset(overSection, -8.0, &overShrunk)); keep(overShrunk);
    near(area(overShrunk), 84.0 * 44.0, 1e-6);

    // Faces grown into each other come back as one region, which booleans can use: a disc between two slabs, grown
    // until they meet, then cut from a band beside them.
    cad_shape rod2 = 0, slab2 = 0, slabLeft = 0, slabRight = 0, pair = 0, joined = 0, apart = 0, met = 0;
    ok(cad_cylinder(10, 4, &rod2)); keep(rod2);
    ok(cad_box(20, 40, 4, &slab2)); keep(slab2);
    ok(cad_shape_translate(slab2, {-35, -20, 0}, &slabLeft)); keep(slabLeft);
    ok(cad_shape_translate(slab2, {15, -20, 0}, &slabRight)); keep(slabRight);
    ok(cad_fuse(rod2, slabLeft, &pair)); keep(pair);
    ok(cad_fuse(pair, slabRight, &joined)); keep(joined);
    ok(cad_shape_section(joined, {0, 0, 2}, {0, 0, 1}, &apart)); keep(apart);
    check(faces(apart) == 3);
    ok(cad_planar_offset(apart, 4.0, &met)); keep(met);
    check(faces(met) == 1);
    cad_shape strip = 0, stripMoved = 0, stripSection = 0, clear = 0, crossing = 0, crossingMoved = 0, crossingSection = 0, kept = 0;
    ok(cad_box(80, 6, 4, &strip)); keep(strip);
    ok(cad_shape_translate(strip, {-40, 30, 0}, &stripMoved)); keep(stripMoved);
    ok(cad_shape_section(stripMoved, {0, 0, 2}, {0, 0, 1}, &stripSection)); keep(stripSection);
    ok(cad_planar_cut(stripSection, met, &clear)); keep(clear);
    near(area(clear), 80.0 * 6.0, 1e-6); // the slabs grown by 4 reach y = 24
    ok(cad_box(80, 4, 4, &crossing)); keep(crossing);
    ok(cad_shape_translate(crossing, {-40, -2, 0}, &crossingMoved)); keep(crossingMoved);
    ok(cad_shape_section(crossingMoved, {0, 0, 2}, {0, 0, 1}, &crossingSection)); keep(crossingSection);
    ok(cad_planar_cut(crossingSection, met, &kept)); keep(kept);
    // The grown slabs (x from -39 to -11 and 11 to 39) and disc (r 14) cover the band but its last millimetre each end.
    check(faces(kept) == 2);
    near(area(kept), 2 * 1.0 * 4.0, 1e-6);
    for (auto it = owned.rbegin(); it != owned.rend(); ++it) cad_shape_destroy(*it);
    std::puts("planar regions passed");
    return 0;
}
