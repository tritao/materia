#include "cadkit.h"
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <limits>
#include <string>
#include <vector>

namespace {
void check_at(bool condition, const char* expression, int line) {
    if (!condition) {
        std::fprintf(stderr, "modeling test failed at line %d: %s (%s)\n", line, expression, cad_last_error());
        std::abort();
    }
}
#define check(condition) check_at((condition), #condition, __LINE__)
void ok(cad_result result) { check(result == CAD_OK); }
std::vector<cad_shape> owned;
cad_shape keep(cad_shape shape) { owned.push_back(shape); return shape; }
cad_shape circle(double x, double y, double z, double radius) {
    cad_shape edge=0, wire=0;
    ok(cad_circle({x,y,z},{0,0,1},radius,&edge)); keep(edge);
    cad_shape_ref refs[]={{edge}};
    ok(cad_wire(refs,1,&wire)); return keep(wire);
}
void valid(cad_shape shape) { uint8_t result=0; ok(cad_shape_valid(shape,&result)); check(result==1); }
void near(double actual,double expected,double tolerance=1e-6) {
    if (std::abs(actual-expected)>=tolerance) std::fprintf(stderr,"expected %.17g, got %.17g (tolerance %.3g)\n",expected,actual,tolerance);
    check(std::abs(actual-expected)<tolerance);
}
// Ball-mill (radius r, height h) cross-section in the vertical plane through
// `o` along +x: material from x-r(z) to x+r(z), or from the axis if `half`.
cad_shape ball_section(cad_vec3 o,double offset,double r,double h,bool half) {
    const double m=r*std::sqrt(0.5);
    auto p=[&](double s,double z){ return cad_vec3{o.x+offset+s,o.y,o.z+z}; };
    std::vector<cad_shape_ref> edges;
    auto line=[&](cad_vec3 a,cad_vec3 b){ cad_shape e=0; ok(cad_line(a,b,&e)); edges.push_back({keep(e)}); };
    auto arc=[&](cad_vec3 a,cad_vec3 mid,cad_vec3 b){ cad_shape e=0; ok(cad_arc(a,mid,b,&e)); edges.push_back({keep(e)}); };
    arc(p(0,0),p(m,r-m),p(r,r)); line(p(r,r),p(r,h));
    if(half) { line(p(r,h),p(0,h)); line(p(0,h),p(0,0)); }
    else { line(p(r,h),p(-r,h)); line(p(-r,h),p(-r,r)); arc(p(-r,r),p(-m,r-m),p(0,0)); }
    cad_shape wire=0, face=0; ok(cad_wire(edges.data(),edges.size(),&wire)); keep(wire);
    ok(cad_planar_face(wire,nullptr,0,&face)); return keep(face);
}
cad_shape revolve(cad_shape face,cad_vec3 origin,double angle) {
    cad_shape solid=0; ok(cad_shape_revolve(face,origin,{0,0,1},angle,&solid)); return keep(solid);
}

void transverse_bore_faces() {
    cad_shape outer=0, inner=0, tube=0;
    ok(cad_cylinder(5,8,&outer)); keep(outer);
    ok(cad_cylinder(3,8,&inner)); keep(inner);
    ok(cad_cut(outer,inner,&tube)); keep(tube);
    uint32_t faces=0, tested=0;
    ok(cad_shape_subshape_count(tube,CAD_SHAPE_FACE,&faces));
    for(uint32_t index=0;index<faces;++index) {
        cad_shape face=0; ok(cad_shape_subshape_at(tube,CAD_SHAPE_FACE,index,&face)); keep(face);
        cad_surface_kind kind=CAD_SURFACE_UNKNOWN; ok(cad_face_surface_kind(face,&kind));
        if(kind!=CAD_SURFACE_CYLINDER) continue;
        for(int sign:{-1,1}) {
            cad_shape box=0, clip=0, common=0;
            ok(cad_box(100,100,200,&box)); keep(box);
            ok(cad_shape_translate(box,{sign<0 ? -100.0 : 0.0,0,-100},&clip)); keep(clip);
            ok(cad_common(face,clip,&common)); keep(common);
            uint32_t quarters=0; ok(cad_shape_subshape_count(common,CAD_SHAPE_FACE,&quarters));
            check(quarters==1);
            cad_shape quarter=0; ok(cad_shape_subshape_at(common,CAD_SHAPE_FACE,0,&quarter)); keep(quarter);
            valid(quarter);
            cad_bounds bounds{}; ok(cad_shape_bounds(quarter,&bounds));
            const double expected=20*(bounds.max.y-bounds.min.y)*8;
            cad_shape fast=0; ok(cad_shape_extrude(quarter,{20,0,0},&fast)); keep(fast); valid(fast);
            double volume=0; ok(cad_shape_volume(fast,&volume)); near(volume,expected);
            cad_operation operation=0; ok(cad_shape_extrude_operation(quarter,{20,0,0},&operation));
            cad_shape result=0; ok(cad_operation_result_shape(operation,&result)); keep(result); valid(result);
            ok(cad_shape_volume(result,&volume)); near(volume,expected);
            cad_operation_destroy(operation); valid(quarter); ++tested;
        }
    }
    check(tested==4);
}
}
int main() {
    transverse_bore_faces();
    cad_vec3 points[]={{-40,-25,0},{40,-25,0},{40,25,0},{-40,25,0}};
    cad_shape outer=0; ok(cad_polyline(points,4,1,&outer)); keep(outer);
    cad_shape_ref holes[4]; int i=0;
    for(double x:{-30.,30.}) for(double y:{-15.,15.}) holes[i++]={circle(x,y,0,3)};
    cad_shape face=0; ok(cad_planar_face(outer,holes,4,&face)); keep(face); valid(face);
    double area=0; ok(cad_shape_area(face,&area)); near(area,4000-36*std::acos(-1));
    cad_shape plate=0; ok(cad_shape_extrude(face,{0,0,6},&plate)); keep(plate); valid(plate);
    double volume=0; ok(cad_shape_volume(plate,&volume)); near(volume,area*6);
    // Pick only the four outer vertical edges, excluding cylindrical seam edges.
    uint32_t edge_count=0; ok(cad_shape_subshape_count(plate,CAD_SHAPE_EDGE,&edge_count));
    std::vector<cad_shape_ref> selected;
    for(uint32_t n=0;n<edge_count;++n) {
        cad_shape edge=0; ok(cad_shape_subshape_at(plate,CAD_SHAPE_EDGE,n,&edge)); keep(edge);
        cad_curve_kind kind; ok(cad_edge_curve_kind(edge,&kind));
        if(kind!=CAD_CURVE_LINE) continue;
        cad_vec3 tangent; ok(cad_edge_tangent_at(edge,0.5,&tangent));
        cad_bounds bounds; ok(cad_shape_bounds(edge,&bounds));
        if(std::abs(tangent.z)>0.99 && std::abs(bounds.min.x)>39) selected.push_back({edge});
    }
    check(selected.size()==4);
    cad_shape rounded=0; ok(cad_shape_fillet_edges(plate,selected.data(),selected.size(),2,&rounded)); keep(rounded); valid(rounded);
    double rounded_volume=0; ok(cad_shape_volume(rounded,&rounded_volume)); check(rounded_volume<volume);
    const auto path=std::filesystem::temp_directory_path()/"cadkit-modeling-smoke.step";
    ok(cad_step_export(rounded,path.string().c_str()));
    cad_shape imported=0; ok(cad_step_import(path.string().c_str(),&imported)); keep(imported); valid(imported);
    double imported_volume=0; ok(cad_shape_volume(imported,&imported_volume)); near(imported_volume,rounded_volume);
    std::filesystem::remove(path);
    // Reversed hole winding is accepted; disjoint, intersecting, nonplanar and open boundaries fail.
    cad_shape bad=99;
    cad_shape_ref outside[]={{circle(100,0,0,2)}};
    check(cad_planar_face(outer,outside,1,&bad)!=CAD_OK && bad==0);
    cad_shape_ref elevated[]={{circle(0,0,1,2)}};
    check(cad_planar_face(outer,elevated,1,&bad)!=CAD_OK && bad==0);
    cad_shape_ref overlap[]={{holes[0].shape},{holes[0].shape}};
    check(cad_planar_face(outer,overlap,2,&bad)!=CAD_OK && bad==0);
    cad_shape_ref touching[]={{circle(38,0,0,2)}};
    check(cad_planar_face(outer,touching,1,&bad)!=CAD_OK && bad==0);
    cad_vec3 reversed_points[]={{-2,-2,0},{-2,2,0},{2,2,0},{2,-2,0}};
    cad_shape reversed=0; ok(cad_polyline(reversed_points,4,1,&reversed)); keep(reversed);
    cad_shape_ref reversed_hole[]={{reversed}};
    cad_shape reverse_face=0; ok(cad_planar_face(outer,reversed_hole,1,&reverse_face)); keep(reverse_face);
    ok(cad_shape_area(reverse_face,&area)); near(area,3984);
    cad_shape a=0,b=0; ok(cad_line({0,0,0},{1,0,0},&a)); keep(a);
    ok(cad_line({3,0,0},{4,0,0},&b)); keep(b);
    cad_shape_ref disconnected[]={{a},{b}};
    check(cad_wire(disconnected,2,&bad)!=CAD_OK && bad==0);
    cad_shape open=0; ok(cad_polyline(points,4,0,&open)); keep(open);
    check(cad_planar_face(open,nullptr,0,&bad)!=CAD_OK && bad==0);
    points[2].z=1;
    cad_shape skew=0; ok(cad_polyline(points,4,1,&skew)); keep(skew);
    check(cad_planar_face(skew,nullptr,0,&bad)!=CAD_OK && bad==0);
    check(cad_circle({0,0,0},{0,0,0},1,&bad)==CAD_ERROR_INVALID_ARGUMENT && bad==0);
    check(cad_line({0,0,0},{0,0,0},&bad)==CAD_ERROR_INVALID_ARGUMENT && bad==0);
    check(cad_line({0,0,0},{NAN,0,0},&bad)==CAD_ERROR_INVALID_ARGUMENT && bad==0);
    check(cad_polyline(nullptr,2,0,&bad)==CAD_ERROR_INVALID_ARGUMENT && bad==0);
    cad_shape_ref stale[]={{0}};
    check(cad_wire(stale,1,&bad)==CAD_ERROR_INVALID_HANDLE && bad==0);
    check(cad_shape_place(plate,{0,0,0},{1,0,0},{1,0,0},&bad)==CAD_ERROR_INVALID_ARGUMENT && bad==0);
    cad_shape placed=0; ok(cad_shape_place(plate,{0,0,0},{1,0,0},{0,-1,0},&placed)); keep(placed); valid(placed);
    cad_bounds bounds; ok(cad_shape_bounds(placed,&bounds)); near(bounds.min.y,-6); near(bounds.max.z,25);
    cad_shape mirrored=0; ok(cad_shape_mirror(plate,{0,0,0},{1,0,0},&mirrored)); keep(mirrored); valid(mirrored);
    ok(cad_shape_bounds(mirrored,&bounds)); near(bounds.min.x,-40); near(bounds.max.x,40);
    check(cad_shape_mirror(plate,{0,0,0},{0,0,0},&bad)==CAD_ERROR_INVALID_ARGUMENT && bad==0);
    cad_operation mirror_operation=0; ok(cad_shape_mirror_operation(plate,{0,0,0},{1,0,0},&mirror_operation));
    cad_shape mirrored_result=0; ok(cad_operation_result_shape(mirror_operation,&mirrored_result)); keep(mirrored_result); valid(mirrored_result);
    cad_operation_destroy(mirror_operation);
    cad_shape arc=0; ok(cad_arc({1,0,0},{0,1,0},{-1,0,0},&arc)); keep(arc);
    double length=0; ok(cad_edge_length(arc,&length)); near(length,std::acos(-1));
    check(cad_arc({0,0,0},{1,0,0},{2,0,0},&bad)!=CAD_OK && bad==0);
    cad_vec3 spline_points[]={{0,0,0},{1,1,0},{2,0,0}};
    cad_shape spline=0; ok(cad_spline(spline_points,3,&spline)); keep(spline); valid(spline);
    cad_curve_kind spline_kind=CAD_CURVE_UNKNOWN;
    ok(cad_edge_curve_kind(spline,&spline_kind)); check(spline_kind==CAD_CURVE_BSPLINE);
    cad_vec3 straight_points[]={{0,0,0},{2,0,0}};
    cad_shape straight_spline=0; ok(cad_spline(straight_points,2,&straight_spline)); keep(straight_spline);
    ok(cad_edge_curve_kind(straight_spline,&spline_kind)); check(spline_kind==CAD_CURVE_LINE);
    cad_shape_ref loft_wires[]={{circle(0,0,0,2)},{circle(0,0,5,2)}};
    cad_shape loft=0; ok(cad_loft(loft_wires,2,1,0,&loft)); keep(loft); valid(loft);
    ok(cad_shape_volume(loft,&volume)); near(volume,20*std::acos(-1));
    cad_shape disk=0; ok(cad_planar_face(loft_wires[0].shape,nullptr,0,&disk)); keep(disk);
    cad_vec3 path_points[]={{0,0,0},{0,0,5}};
    cad_shape spine=0; ok(cad_polyline(path_points,2,0,&spine)); keep(spine);
    cad_shape pipe=0; ok(cad_sweep(disk,spine,&pipe)); keep(pipe); valid(pipe);
    ok(cad_shape_volume(pipe,&volume)); near(volume,20*std::acos(-1));
    cad_shape offset=0; ok(cad_wire_offset(loft_wires[0].shape,1,&offset)); keep(offset); valid(offset);
    // A ball mill swept round a half circle and fused with whole tools at its
    // ends. The tool spheres are tangent to the swept torus, and OCCT 8.0.1
    // reports success for this fuse while returning two solids with invalid
    // topology. CadKit must reject it rather than return it.
    {
        const double pi=std::acos(-1);
        auto swept_arc=[&](double unit,cad_vec3 c,cad_shape* out) {
            const double r=0.003*unit, h=0.02*unit, rho=0.005*unit;
            c={c.x*unit,c.y*unit,c.z*unit};
            cad_shape body=revolve(ball_section(c,rho,r,h,false),c,pi);
            cad_shape start=revolve(ball_section({c.x+rho,c.y,c.z},0,r,h,true),{c.x+rho,c.y,c.z},2*pi);
            cad_shape end=revolve(ball_section({c.x-rho,c.y,c.z},0,r,h,true),{c.x-rho,c.y,c.z},2*pi);
            cad_shape caps=0; ok(cad_fuse(start,end,&caps)); keep(caps);
            const cad_result result=cad_fuse(caps,body,out);
            if(result==CAD_OK) {
                keep(*out); valid(*out);
                ok(cad_shape_volume(*out,&volume));
                near(volume,2*(pi*r*r/4+r*(h-r))*rho*pi+2.0/3*pi*r*r*r+pi*r*r*(h-r),1e-7*volume);
            }
            return result;
        };
        cad_shape swept=99;
        check(swept_arc(1,{0.02,0,0},&swept)==CAD_ERROR_OPERATION_FAILED && swept==0);
        check(std::string(cad_last_error()).find("invalid topology")!=std::string::npos);
        // The same sweep in millimetres fuses correctly.
        ok(swept_arc(1000,{0.02,0.01,-0.004},&swept));
    }
    // A ball-mill section whose inner edge meets the revolution axis
    // tangentially revolves into a horn torus. OCCT 8.0.1 builds it invalid at
    // this position; CadKit must fail or return a valid solid of the right
    // volume.
    {
        const double pi=std::acos(-1), r=0.003, h=0.02;
        const cad_vec3 c{0.27,0.108,-0.054};
        cad_shape horn=99;
        const cad_result result=cad_shape_revolve(ball_section(c,r,r,h,false),c,{0,0,1},pi/2,&horn);
        if(result==CAD_OK) {
            keep(horn); valid(horn);
            ok(cad_shape_volume(horn,&volume)); near(volume,2*(pi*r*r/4+r*(h-r))*r*pi/2,1e-7*volume);
        } else {
            check(result==CAD_ERROR_OPERATION_FAILED && horn==0);
            std::printf("horn torus revolve rejected: %s\n",cad_last_error());
        }
    }
    cad_shape box=0; ok(cad_box(10,10,10,&box)); keep(box);
    uint32_t face_count=0; ok(cad_shape_subshape_count(box,CAD_SHAPE_FACE,&face_count));
    cad_shape top=0;
    for(uint32_t n=0;n<face_count;++n) {
        cad_shape f=0; ok(cad_shape_subshape_at(box,CAD_SHAPE_FACE,n,&f)); keep(f);
        cad_vec3 center; ok(cad_face_center(f,&center)); if(center.z>9.9) top=f;
    }
    check(top!=0); cad_shape_ref removed[]={{top}};
    cad_shape shell=0; ok(cad_shell(box,removed,1,-1,&shell)); keep(shell); valid(shell);
    ok(cad_shape_volume(shell,&volume)); near(volume,1000-8*8*9);
    cad_shape projected=0; ok(cad_project(loft_wires[1].shape,disk,{0,0,-1},&projected)); keep(projected); valid(projected);
    // Tilt the top about x = 0. Check the wedge volume, history and rejection of an invalid pull.
    cad_operation taper=0;
    ok(cad_draft_operation(box,top,{1,0,0},0,std::atan(0.1),&taper));
    uint32_t tapered_count=0; ok(cad_operation_history_count(taper,CAD_HISTORY_GENERATED,&tapered_count));
    check(tapered_count>0);
    cad_shape tapered=0; ok(cad_operation_result_shape(taper,&tapered)); keep(tapered);
    cad_operation_destroy(taper); valid(tapered);
    ok(cad_shape_volume(tapered,&volume)); near(volume,950);
    check(cad_draft_operation(box,top,{0,0,1},0,0.1,&taper)==CAD_ERROR_INVALID_ARGUMENT && taper==0);
    check(cad_draft_operation(box,top,{1,0,0},0,0,&taper)==CAD_ERROR_INVALID_ARGUMENT && taper==0);
    check(cad_draft_operation(box,disk,{1,0,0},0,0.1,&taper)==CAD_ERROR_INVALID_ARGUMENT && taper==0);
    // History owns its result independently of caller-owned handles.
    cad_operation operation=0;
    ok(cad_loft_operation(loft_wires,2,1,0,&operation));
    uint32_t generated=0; ok(cad_operation_history_count(operation,CAD_HISTORY_GENERATED,&generated));
    check(generated>0);
    cad_shape operation_result=0; ok(cad_operation_result_shape(operation,&operation_result)); keep(operation_result);
    cad_operation_destroy(operation); valid(operation_result);
    operation=99;
    check(cad_sweep_operation(0,spine,&operation)==CAD_ERROR_INVALID_HANDLE && operation==0);
    check(cad_loft_operation(loft_wires,1,1,0,&operation)==CAD_ERROR_INVALID_ARGUMENT && operation==0);
    check(cad_shell_operation(box,stale,1,-1,&operation)==CAD_ERROR_INVALID_HANDLE && operation==0);
    check(cad_shape_place_operation(box,{0,0,0},{1,0,0},{0,0,1},nullptr)==CAD_ERROR_INVALID_ARGUMENT);
    cad_shape empty=0; ok(cad_compound(nullptr,0,&empty)); keep(empty); valid(empty);
    check(cad_shape_valid(0,nullptr)==CAD_ERROR_INVALID_ARGUMENT);
    // Developed circular holes remain analytic pcurves on both bend skins.
    cad_vec3 strip_points[] = {{0,0,0},{4,0,0},{4,20,0},{0,20,0}};
    cad_shape strip_wire=0; ok(cad_polyline(strip_points,4,1,&strip_wire)); keep(strip_wire);
    cad_shape_ref strip_holes[]={{circle(2,10,0,0.5)}};
    cad_shape strip_face=0; ok(cad_planar_face(strip_wire,strip_holes,1,&strip_face)); keep(strip_face);
    for (double bend_angle : {std::acos(-1.0)/2, -std::acos(-1.0)/2, std::acos(-1.0)/4}) {
        cad_operation mapped=0;
        ok(cad_sheet_bend_region_operation(strip_face,1.5,bend_angle,4,1,&mapped));
        cad_shape bent=0; ok(cad_operation_result_shape(mapped,&bent)); keep(bent); valid(bent);
        double bent_volume=0; ok(cad_shape_volume_with_tolerance(bent,1e-10,&bent_volume));
        near(bent_volume,(80-std::acos(-1.0)/4)*1.5*1.75*std::abs(bend_angle)/4,1e-6);
        uint32_t count=0; ok(cad_operation_history_count(mapped,CAD_HISTORY_GENERATED,&count));
        check(count==7); // Four rectangle edges, one circle, two radial skins.
        uint32_t result_faces=0; ok(cad_shape_subshape_count(bent,CAD_SHAPE_FACE,&result_faces));
        for (uint32_t relation=0; relation<count; ++relation) {
            cad_shape target=0; ok(cad_operation_history_target_at(mapped,CAD_HISTORY_GENERATED,relation,&target)); keep(target);
            bool found=false;
            for (uint32_t index=0; index<result_faces; ++index) {
                cad_shape candidate=0; ok(cad_shape_subshape_at(bent,CAD_SHAPE_FACE,index,&candidate)); keep(candidate);
                uint8_t same=0; ok(cad_shape_is_same(target,candidate,&same)); if (same) found=true;
            }
            check(found);
        }
        cad_operation_destroy(mapped);
    }
    cad_shape radial_profile=0; ok(cad_planar_face(strip_wire,nullptr,0,&radial_profile)); keep(radial_profile);
    for (double bend_angle : {std::acos(-1.0), -std::acos(-1.0)}) {
        cad_operation radial=0; ok(cad_sheet_bend_region_operation(radial_profile,1.5,bend_angle,4,0,&radial));
        cad_shape sector=0; ok(cad_operation_result_shape(radial,&sector)); keep(sector); valid(sector);
        double sector_volume=0; ok(cad_shape_volume_with_tolerance(sector,1e-10,&sector_volume));
        near(sector_volume,20*std::abs(bend_angle)*1.5*1.5/2,1e-6); cad_operation_destroy(radial);
    }
    cad_operation invalid_mapped=99;
    check(cad_sheet_bend_region_operation(strip_face,1.5,0,4,1,&invalid_mapped)==CAD_ERROR_INVALID_ARGUMENT && invalid_mapped==0);
    for(auto shape:owned) cad_shape_destroy(shape);
}
