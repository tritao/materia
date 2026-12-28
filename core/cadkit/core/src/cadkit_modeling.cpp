#include <BRepOffsetAPI_DraftAngle.hxx>
#include "cadkit_internal.hpp"
#include <Geom_BSplineCurve.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBndLib.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <Bnd_Box.hxx>
#include <Geom_Plane.hxx>
#include <gp_Pln.hxx>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepOffsetAPI_MakePipe.hxx>
#include <BRepOffsetAPI_MakeOffset.hxx>
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <BRepProj_Projection.hxx>
#include <gp_Circ.hxx>
#include <BRep_Builder.hxx>
#include <GC_MakeArcOfCircle.hxx>
#include <GeomAPI_Interpolate.hxx>
#include <NCollection_HArray1.hxx>
#include <gp_Ax2.hxx>
#include <gp_Ax3.hxx>
#include <gp_Elips.hxx>
#include <TopoDS_Compound.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRep_Tool.hxx>
#include <BRepGProp.hxx>
#include <cerrno>
#include <cstdlib>
#include <ctime>
#include <gp_Ax1.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>
#include <GProp_GProps.hxx>
#include <GeomAbs_CurveType.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <Geom_Surface.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp_Explorer.hxx>
#include <TopExp.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Shape.hxx>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <exception>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>
#include "feature_graph_op_support.hpp"
#include "naming_adapters.hpp"
#include "spine_loft.hpp"
#include <memory>

using namespace cadkit_internal;

extern "C" CADKIT_API cad_result cad_line(cad_vec3 start, cad_vec3 end, cad_shape* output) {
    return model_output(output, [&]() -> TopoDS_Shape {
        auto a = model_point(start), b = model_point(end);
        require_model(a.Distance(b) > 1e-7, "line endpoints must be distinct");
        return BRepBuilderAPI_MakeEdge(a, b).Shape();
    });
}
extern "C" CADKIT_API cad_result cad_arc(cad_vec3 start, cad_vec3 middle, cad_vec3 end, cad_shape* output) {
    return model_output(output, [&]() -> TopoDS_Shape {
        GC_MakeArcOfCircle arc(model_point(start), model_point(middle), model_point(end));
        require_model(arc.IsDone(), "arc requires three distinct non-collinear points");
        return BRepBuilderAPI_MakeEdge(arc.Value()).Shape();
    });
}
extern "C" CADKIT_API cad_result cad_circle(cad_vec3 center, cad_vec3 normal, double radius, cad_shape* output) {
    return model_output(output, [&]() -> TopoDS_Shape {
        require_model(std::isfinite(radius) && radius > 1e-7, "circle radius must be positive");
        return BRepBuilderAPI_MakeEdge(gp_Circ(gp_Ax2(model_point(center), model_direction(normal)), radius)).Shape();
    });
}
extern "C" CADKIT_API cad_result cad_ellipse(cad_vec3 center, cad_vec3 normal, cad_vec3 major_direction, double major_radius, double minor_radius,
    double start_angle, double end_angle, uint8_t full, cad_shape* output) {
    return model_output(output, [&]() -> TopoDS_Shape {
        require_model(std::isfinite(major_radius) && std::isfinite(minor_radius) && minor_radius > 1e-7 && major_radius >= minor_radius,
            "ellipse radii must be positive, the major one the longer");
        require_model(std::isfinite(start_angle) && std::isfinite(end_angle), "ellipse angles must be finite");
        const gp_Elips ellipse(gp_Ax2(model_point(center), model_direction(normal), model_direction(major_direction)), major_radius, minor_radius);
        if (full)
            return BRepBuilderAPI_MakeEdge(ellipse).Shape();
        require_model(std::abs(end_angle - start_angle) > 1e-9, "an elliptic arc needs a sweep");
        return BRepBuilderAPI_MakeEdge(ellipse, start_angle, end_angle).Shape();
    });
}
extern "C" CADKIT_API cad_result cad_bspline(const cad_vec3* poles, uint32_t count, uint32_t degree, double start, double end, cad_shape* output) {
    return model_output(output, [&]() -> TopoDS_Shape {
        require_model(poles && count >= 2 && count <= INT32_MAX, "a B-spline needs at least two control points");
        require_model(degree >= 1 && degree < count, "a B-spline's degree must be at least 1 and less than its control point count");
        require_model(std::isfinite(start) && std::isfinite(end) && start >= 0 && end <= 1 && start < end, "a B-spline's parameter range must lie in 0..1 and have length");
        NCollection_Array1<gp_Pnt> points(1, static_cast<int>(count));
        for (uint32_t i = 0; i < count; ++i) points(static_cast<int>(i) + 1) = model_point(poles[i]);
        // Clamped uniform knots on 0..1.
        const int interior = static_cast<int>(count) - static_cast<int>(degree) - 1;
        NCollection_Array1<double> knots(1, interior + 2);
        NCollection_Array1<int> mults(1, interior + 2);
        for (int i = 0; i < interior + 2; ++i) {
            knots(i + 1) = static_cast<double>(i) / (interior + 1);
            mults(i + 1) = (i == 0 || i == interior + 1) ? static_cast<int>(degree) + 1 : 1;
        }
        occ::handle<Geom_BSplineCurve> curve = new Geom_BSplineCurve(points, knots, mults, static_cast<int>(degree));
        if (start <= 0 && end >= 1)
            return BRepBuilderAPI_MakeEdge(curve).Shape();
        return BRepBuilderAPI_MakeEdge(curve, start, end).Shape();
    });
}
extern "C" CADKIT_API cad_result cad_conic(cad_vec3 start, cad_vec3 apex, cad_vec3 end, double weight, double t0, double t1, cad_shape* output) {
    return model_output(output, [&]() -> TopoDS_Shape {
        require_model(std::isfinite(weight) && weight > 0, "a conic's weight must be positive");
        require_model(std::isfinite(t0) && std::isfinite(t1) && t0 >= 0 && t1 <= 1 && t0 < t1, "a conic's parameter range must lie in 0..1 and have length");
        NCollection_Array1<gp_Pnt> poles(1, 3);
        poles(1) = model_point(start);
        poles(2) = model_point(apex);
        poles(3) = model_point(end);
        NCollection_Array1<double> weights(1, 3);
        weights(1) = 1;
        weights(2) = weight;
        weights(3) = 1;
        NCollection_Array1<double> knots(1, 2);
        knots(1) = 0;
        knots(2) = 1;
        NCollection_Array1<int> mults(1, 2);
        mults(1) = 3;
        mults(2) = 3;
        occ::handle<Geom_BSplineCurve> curve = new Geom_BSplineCurve(poles, weights, knots, mults, 2);
        if (t0 <= 0 && t1 >= 1)
            return BRepBuilderAPI_MakeEdge(curve).Shape();
        return BRepBuilderAPI_MakeEdge(curve, t0, t1).Shape();
    });
}
extern "C" CADKIT_API cad_result cad_spline(const cad_vec3* points, uint32_t count, cad_shape* output) {
    return model_output(output, [&]() -> TopoDS_Shape {
        require_model(points && count >= 2 && count <= INT32_MAX, "spline requires at least two points");
        occ::handle<NCollection_HArray1<gp_Pnt>> values = new NCollection_HArray1<gp_Pnt>(1, static_cast<int>(count));
        for (uint32_t i = 0; i < count; ++i) values->SetValue(i + 1, model_point(points[i]));
        GeomAPI_Interpolate interpolation(values, false, 1e-7);
        interpolation.Perform();
        require_model(interpolation.IsDone(), "spline interpolation failed");
        return BRepBuilderAPI_MakeEdge(interpolation.Curve()).Shape();
    });
}
extern "C" CADKIT_API cad_result cad_polyline(const cad_vec3* points, uint32_t count, uint8_t closed, cad_shape* output) {
    naming::ElementMapPtr names;
    return model_output(output, [&]() -> TopoDS_Shape {
        require_model(points && count >= (closed ? 3u : 2u) && closed <= 1, "invalid polyline points or closed flag");
        BRepBuilderAPI_MakePolygon polygon;
        for (uint32_t i = 0; i < count; ++i) {
            auto p = model_point(points[i]);
            if (i) require_model(p.Distance(model_point(points[i-1])) > 1e-7, "duplicate consecutive points");
            polygon.Add(p);
        }
        if (closed) {
            require_model(model_point(points[0]).Distance(model_point(points[count-1])) > 1e-7,
                          "closed polyline must not repeat its first point");
            polygon.Close();
        }
        // Segments and points in authored order (strong: authored, not enumerated).
        auto shape = polygon.Shape();
        auto map = naming::editable_copy(*naming::index_names(shape));
        naming::ShapeIndex edgeIndex, vertexIndex;
        TopExp::MapShapes(shape, TopAbs_EDGE, edgeIndex);
        TopExp::MapShapes(shape, TopAbs_VERTEX, vertexIndex);
        const auto segments = closed ? count : count - 1;
        for (int e = 1; e <= edgeIndex.Extent(); ++e) {
            TopoDS_Vertex a, b;
            TopExp::Vertices(TopoDS::Edge(edgeIndex(e)), a, b);
            const auto pa = BRep_Tool::Pnt(a), pb = BRep_Tool::Pnt(b);
            for (uint32_t k = 0; k < segments; ++k) {
                const auto p = model_point(points[k]), q = model_point(points[(k + 1) % count]);
                if ((pa.Distance(p) < 1e-7 && pb.Distance(q) < 1e-7) || (pa.Distance(q) < 1e-7 && pb.Distance(p) < 1e-7))
                    map->edges[static_cast<std::size_t>(e - 1)] = "seg." + std::to_string(k);
            }
        }
        for (int v = 1; v <= vertexIndex.Extent(); ++v) {
            const auto position = BRep_Tool::Pnt(TopoDS::Vertex(vertexIndex(v)));
            for (uint32_t k = 0; k < count; ++k) {
                if (position.Distance(model_point(points[k])) < 1e-7)
                    map->vertices[static_cast<std::size_t>(v - 1)] = "pt." + std::to_string(k);
            }
        }
        names = map;
        return shape;
    }, &names);
}
extern "C" CADKIT_API cad_result cad_wire(const cad_shape_ref* edges, uint32_t count, cad_shape* output) {
    naming::ElementMapPtr names;
    return model_output(output, [&]() -> TopoDS_Shape {
        require_model(edges && count > 0, "wire requires edges");
        BRepBuilderAPI_MakeWire wire;
        std::vector<naming::NamedShape> inputs;
        for (uint32_t i = 0; i < count; ++i) {
            auto edge = model_named(edges[i].shape);
            require_model(edge.shape.ShapeType() == TopAbs_EDGE, "wire input must be edges");
            wire.Add(TopoDS::Edge(edge.shape));
            require_model(wire.IsDone(), "wire edges must connect in input order");
            inputs.push_back(edge);
        }
        auto shape = wire.Shape();
        naming::SharedCurveHistory history(shape);
        names = naming::propagate(inputs, &history, shape);
        return shape;
    }, &names);
}
extern "C" CADKIT_API cad_result cad_planar_face(cad_shape outer, const cad_shape_ref* holes, uint32_t count, cad_shape* output) {
    naming::ElementMapPtr names;
    return model_output(output, [&]() -> TopoDS_Shape {
        std::vector<naming::NamedShape> inputs{model_named(outer)};
        for (uint32_t i = 0; holes && i < count; ++i) inputs.push_back(model_named(holes[i].shape));
        require_model(count == 0 || holes, "holes array is null");
        auto boundary = model_wire(outer);
        require_model(boundary.Closed(), "outer wire must be closed");
        BRepBuilderAPI_MakeFace face(boundary, true);
        require_model(face.IsDone(), "outer wire must be planar");
        TopoDS_Shape result = face.Shape();
        if (count > 0) {
            const TopoDS_Face outer_face = TopoDS::Face(face.Shape());
            occ::handle<Geom_Plane> outer_plane = occ::down_cast<Geom_Plane>(BRep_Tool::Surface(outer_face));
            require_model(!outer_plane.IsNull(), "outer wire must be planar");
            const gp_Pln plane = outer_plane->Pln();
            constexpr double tol = 1e-7;

            struct HoleInfo {
                TopoDS_Wire wire;
                TopoDS_Face face;
                Bnd_Box box;
                gp_Pnt sample;
            };
            std::vector<HoleInfo> hole_infos;
            hole_infos.reserve(count);
            bool fallback = false;

            const gp_Dir outer_normal =
                outer_face.Orientation() == TopAbs_REVERSED ? plane.Axis().Direction().Reversed() : plane.Axis().Direction();
            for (uint32_t i = 0; i < count; ++i) {
                auto hole = model_wire(holes[i].shape);
                require_model(hole.Closed(), "hole wire must be closed");
                BRepBuilderAPI_MakeFace hole_maker(hole, true);
                require_model(hole_maker.IsDone(), "hole must be planar");
                const TopoDS_Face hole_face = TopoDS::Face(hole_maker.Shape());
                occ::handle<Geom_Plane> hole_plane = occ::down_cast<Geom_Plane>(BRep_Tool::Surface(hole_face));
                require_model(!hole_plane.IsNull(), "hole must be planar");
                const gp_Pln h_pln = hole_plane->Pln();
                require_model(std::abs(plane.Distance(h_pln.Location())) <= tol &&
                              plane.Axis().Direction().IsParallel(h_pln.Axis().Direction(), tol),
                              "holes must be coplanar, inside the outer wire, and non-overlapping");

                TopExp_Explorer vexp(hole, TopAbs_VERTEX);
                require_model(vexp.More(), "hole wire has no vertices");
                const gp_Pnt sample = BRep_Tool::Pnt(TopoDS::Vertex(vexp.Current()));
                require_model(std::abs(plane.Distance(sample)) <= tol,
                              "holes must be coplanar, inside the outer wire, and non-overlapping");

                BRepExtrema_DistShapeShape dist_outer(hole, boundary);
                require_model(dist_outer.IsDone() && dist_outer.Value() > tol,
                              "holes must not touch each other or the outer boundary");

                BRepClass_FaceClassifier cls_outer(outer_face, sample, tol);
                require_model(cls_outer.State() == TopAbs_IN,
                              "holes must be coplanar, inside the outer wire, and non-overlapping");

                Bnd_Box hbox;
                BRepBndLib::Add(hole, hbox);
                hbox.Enlarge(tol);

                for (const auto& prev : hole_infos) {
                    if (!hbox.IsOut(prev.box)) {
                        BRepExtrema_DistShapeShape dist_hh(hole, prev.wire);
                        require_model(dist_hh.IsDone() && dist_hh.Value() > tol,
                                      "holes must not touch each other or the outer boundary");
                        BRepClass_FaceClassifier cls_in_prev(prev.face, sample, tol);
                        require_model(cls_in_prev.State() == TopAbs_OUT,
                                      "holes must be coplanar, inside the outer wire, and non-overlapping");
                        BRepClass_FaceClassifier cls_prev_in_cur(hole_face, prev.sample, tol);
                        require_model(cls_prev_in_cur.State() == TopAbs_OUT,
                                      "holes must be coplanar, inside the outer wire, and non-overlapping");
                    }
                }

                // Orient the hole wire opposite to the outer face using the already-built hole face.
                TopExp_Explorer wexp(hole_face, TopAbs_WIRE);
                if (!wexp.More()) {
                    fallback = true;
                    break;
                }
                const gp_Dir hole_normal =
                    hole_face.Orientation() == TopAbs_REVERSED ? h_pln.Axis().Direction().Reversed() : h_pln.Axis().Direction();
                TopoDS_Wire oriented_hole = TopoDS::Wire(
                    outer_normal.Dot(hole_normal) > 0 ? wexp.Current().Reversed() : wexp.Current());
                hole_infos.push_back({oriented_hole, hole_face, hbox, sample});
            }

            if (!fallback) {
                BRepBuilderAPI_MakeFace direct(outer_face);
                for (const auto& info : hole_infos) direct.Add(info.wire);
                if (direct.IsDone()) {
                    TopoDS_Shape candidate = direct.Shape();
                    if (BRepCheck_Analyzer(candidate).IsValid()) {
                        result = candidate;
                    } else {
                        fallback = true;
                    }
                } else {
                    fallback = true;
                }
            }

            if (fallback) {
                result = outer_face;
                for (uint32_t i = 0; i < count; ++i) {
                    auto hole = model_wire(holes[i].shape);
                    BRepBuilderAPI_MakeFace hole_face(hole, true);
                    require_model(hole_face.IsDone(), "hole must be planar");
                    BRepAlgoAPI_Cut remainder(hole_face.Shape(), result);
                    remainder.Build();
                    require_model(remainder.IsDone() && !remainder.HasErrors(), "hole containment check failed");
                    GProp_GProps removed, uncovered;
                    BRepGProp::SurfaceProperties(hole_face.Shape(), removed);
                    BRepGProp::SurfaceProperties(remainder.Shape(), uncovered);
                    require_model(removed.Mass() > 0 && uncovered.Mass() <= removed.Mass() * 1e-7,
                                  "holes must be coplanar, inside the outer wire, and non-overlapping");
                    BRepAlgoAPI_Cut cut(result, hole_face.Shape());
                    cut.Build();
                    require_model(cut.IsDone() && !cut.HasErrors(), "hole subtraction failed");
                    result = cut.Shape();
                }
            }
        }
        NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> faces;
        TopExp::MapShapes(result, TopAbs_FACE, faces);
        require_model(faces.Extent() == 1, "boundaries must produce one face");
        NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> boundaries;
        TopExp::MapShapes(faces(1), TopAbs_WIRE, boundaries);
        require_model(static_cast<uint64_t>(boundaries.Extent()) == static_cast<uint64_t>(count) + 1,
                      "holes must not touch each other or the outer boundary");
        // Edges keep the wires' names; the face is the caller's to name (weak until seeded).
        naming::SharedCurveHistory history(faces(1));
        // A face from one outer wire is the only face: `face` unless the caller names it (a sketch region).
        names = naming::with_face_roles(faces(1), *naming::propagate(inputs, &history, faces(1)), {{faces(1), "face"}});
        return faces(1);
    }, &names);
}
extern "C" CADKIT_API cad_result cad_compound(const cad_shape_ref* shapes, uint32_t count, cad_shape* output) {
    naming::ElementMapPtr names;
    return model_output(output, [&]() -> TopoDS_Shape {
        require_model(count == 0 || shapes, "shapes array is null");
        BRep_Builder builder;
        TopoDS_Compound compound;
        builder.MakeCompound(compound);
        std::vector<naming::NamedShape> inputs;
        for (uint32_t i = 0; i < count; ++i) {
            inputs.push_back(model_named(shapes[i].shape));
            builder.Add(compound, inputs.back().shape);
        }
        names = naming::propagate(inputs, nullptr, compound);
        return compound;
    }, &names);
}
static cad_result do_cad_shape_place(cad_shape handle, cad_vec3 origin, cad_vec3 x, cad_vec3 z, cad_shape* output, cad_operation* history) {
    naming::ElementMapPtr names;
    // An unnamed shape is placed without reading names; carry_rigid keeps it unnamed.
    const bool unnamed = all_unnamed({handle});
    return model_record(output, history, [&](OperationData* record) -> TopoDS_Shape {
        auto dx = model_direction(x), dz = model_direction(z);
        require_model(std::abs(dx.Dot(dz)) < 1e-10, "placement axes must be perpendicular");
        auto dy = dz.Crossed(dx);
        auto p = model_point(origin);
        gp_Trsf transform;
        transform.SetValues(dx.X(),dy.X(),dz.X(),p.X(), dx.Y(),dy.Y(),dz.Y(),p.Y(), dx.Z(),dy.Z(),dz.Z(),p.Z());
        auto named = model_named(handle, !unnamed);
        const auto& source = named.shape;
        // A rigid move of a valid shape is valid, so each source is checked once, not once per placement.
        if (!shape_known_valid(handle)) {
            require_model(BRepCheck_Analyzer(source).IsValid(), "modeling operation produced invalid topology");
            mark_shape_valid(handle);
        }
        // A proper rigid placement preserves geometry and tolerances through TopLoc.
        // Copying the geometry can invalidate trimmed STEP faces after translation.
        BRepBuilderAPI_Transform operation(source, transform, false);
        if (record) collect_operation_history(operation, source, nullptr, *record);
        // The move is rigid and does not copy: the result's elements are the source's, in the same order.
        names = naming::carry_rigid(named, operation.Shape());
        return operation.Shape();
    }, &names, true);
}
extern "C" CADKIT_API cad_result cad_shape_place(cad_shape handle, cad_vec3 origin, cad_vec3 x, cad_vec3 z, cad_shape* output) {
    return do_cad_shape_place(handle, origin, x, z, output, nullptr);
}
extern "C" CADKIT_API cad_result cad_shape_place_operation(cad_shape handle, cad_vec3 origin, cad_vec3 x, cad_vec3 z, cad_operation* output) {
    return do_cad_shape_place(handle, origin, x, z, nullptr, output);
}
extern "C" CADKIT_API cad_result cad_shape_valid(cad_shape handle, uint8_t* output) {
    if (output) *output = 0;
    return model_guard([&]() {
        require_model(output != nullptr, "out_valid must not be null");
        *output = BRepCheck_Analyzer(model_shape(handle)).IsValid() ? 1 : 0;
        return CAD_OK;
    });
}
static cad_result do_cad_loft(const cad_shape_ref* wires, uint32_t count, uint8_t solid, uint8_t ruled, cad_shape* output, cad_operation* history) {
    naming::ElementMapPtr names;
    return model_record(output, history, [&](OperationData* record) -> TopoDS_Shape {
        require_model(wires && count >= 2 && solid <= 1 && ruled <= 1, "loft requires two or more wires and boolean flags");
        BRepOffsetAPI_ThruSections loft(solid != 0, ruled != 0);
        std::vector<TopoDS_Shape> sources;
        std::vector<naming::NamedShape> named;
        for (uint32_t i = 0; i < count; ++i) {
            auto wire = model_wire(wires[i].shape);
            require_model(!solid || wire.Closed(), "solid loft requires closed wires");
            loft.AddWire(wire); sources.push_back(wire);
            named.push_back(model_named(wires[i].shape));
        }
        loft.Build();
        if (record) for (const auto& source : sources) collect_operation_history(loft, source, nullptr, *record);
        names = naming::loft_names(named, loft);
        return loft.Shape();
    }, &names);
}
extern "C" CADKIT_API cad_result cad_loft(const cad_shape_ref* wires, uint32_t count, uint8_t solid, uint8_t ruled, cad_shape* output) {
    return do_cad_loft(wires, count, solid, ruled, output, nullptr);
}
extern "C" CADKIT_API cad_result cad_loft_operation(const cad_shape_ref* wires, uint32_t count, uint8_t solid, uint8_t ruled, cad_operation* output) {
    return do_cad_loft(wires, count, solid, ruled, nullptr, output);
}
extern "C" CADKIT_API cad_result cad_loft_along_operation(const cad_shape_ref* wires, uint32_t count,
    const cad_vec3* spine, uint32_t spine_count, cad_operation* output) {
    naming::ElementMapPtr names;
    return model_record(nullptr, output, [&](OperationData* record) -> TopoDS_Shape {
        require_model(wires && count >= 2, "loft requires two or more wires");
        require_model(spine && spine_count >= 2, "a loft's spine requires two or more points");
        std::vector<cad_vec3> points;
        for (uint32_t i = 0; i < spine_count; ++i) {
            const auto at = model_point(spine[i]);
            require_model(i == 0 || at.Distance(model_point(spine[i - 1])) > 1e-9, "the spine's points must be distinct");
            points.push_back(spine[i]);
        }
        std::vector<TopoDS_Wire> sections;
        for (uint32_t i = 0; i < count; ++i) {
            sections.push_back(model_wire(wires[i].shape));
            require_model(sections.back().Closed(), "solid loft requires closed wires");
        }
        std::unique_ptr<BRepOffsetAPI_MakePipeShell> pipe;
        const char* reason = build_spine_loft(points, sections, pipe);
        require_model(reason == nullptr, reason);
        if (record) for (const auto& section : sections) collect_operation_history(*pipe, section, nullptr, *record);
        auto result = pipe->Shape();
        feature_graph_ops::ensure_positive_solid_orientation(result);
        names = naming::pipe_shell_names(model_named(wires[0].shape), *pipe, result);
        return result;
    }, &names);
}
static cad_result do_cad_sweep(cad_shape profile, cad_shape spine, cad_shape* output, cad_operation* history) {
    naming::ElementMapPtr names;
    return model_record(output, history, [&](OperationData* record) -> TopoDS_Shape {
        auto section = model_shape(profile);
        require_model(section.ShapeType() == TopAbs_FACE || section.ShapeType() == TopAbs_WIRE, "sweep profile must be a face or wire");
        auto path = model_wire(spine);
        BRepOffsetAPI_MakePipe pipe(path, section);
        if (record) collect_operation_history(pipe, section, &path, *record);
        names = naming::pipe_names(model_named(profile), model_named(spine), pipe);
        return pipe.Shape();
    }, &names);
}
extern "C" CADKIT_API cad_result cad_sweep(cad_shape profile, cad_shape spine, cad_shape* output) {
    return do_cad_sweep(profile, spine, output, nullptr);
}
extern "C" CADKIT_API cad_result cad_sweep_operation(cad_shape profile, cad_shape spine, cad_operation* output) {
    return do_cad_sweep(profile, spine, nullptr, output);
}
static cad_result do_cad_wire_offset(cad_shape wire, double distance, cad_shape* output, cad_operation* history) {
    naming::ElementMapPtr names;
    return model_record(output, history, [&](OperationData* record) -> TopoDS_Shape {
        require_model(std::isfinite(distance) && std::abs(distance) > 1e-7, "offset must be finite and nonzero");
        auto source = model_wire(wire);
        BRepOffsetAPI_MakeOffset offset(source, GeomAbs_Arc);
        offset.Perform(distance);
        if (record) collect_operation_history(offset, source, nullptr, *record);
        names = naming::offset_names(model_named(wire), offset);
        return offset.Shape();
    }, &names);
}
extern "C" CADKIT_API cad_result cad_wire_offset(cad_shape wire, double distance, cad_shape* output) {
    return do_cad_wire_offset(wire, distance, output, nullptr);
}
extern "C" CADKIT_API cad_result cad_wire_offset_operation(cad_shape wire, double distance, cad_operation* output) {
    return do_cad_wire_offset(wire, distance, nullptr, output);
}
static cad_result do_cad_shell(cad_shape solid, const cad_shape_ref* faces, uint32_t count, double thickness, cad_shape* output, cad_operation* history) {
    naming::ElementMapPtr names;
    return model_record(output, history, [&](OperationData* record) -> TopoDS_Shape {
        require_model(std::isfinite(thickness) && std::abs(thickness) > 1e-7 && faces && count > 0,
                      "shell requires removed faces and finite nonzero thickness");
        auto source = model_shape(solid);
        require_model(source.ShapeType() == TopAbs_SOLID, "shell requires one solid");
        NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> members;
        TopExp::MapShapes(source, TopAbs_FACE, members);
        NCollection_List<TopoDS_Shape> removed;
        for (uint32_t i = 0; i < count; ++i) {
            auto face = model_shape(faces[i].shape);
            require_model(face.ShapeType() == TopAbs_FACE && members.Contains(face), "removed face must belong to solid");
            removed.Append(face);
        }
        BRepOffsetAPI_MakeThickSolid shell;
        shell.MakeThickSolidByJoin(source, removed, thickness, 1e-7);
        if (record) collect_operation_history(shell, source, nullptr, *record);
        names = naming::shell_names(model_named(solid), shell);
        return shell.Shape();
    }, &names);
}
extern "C" CADKIT_API cad_result cad_shell(cad_shape solid, const cad_shape_ref* faces, uint32_t count, double thickness, cad_shape* output) {
    return do_cad_shell(solid, faces, count, thickness, output, nullptr);
}
extern "C" CADKIT_API cad_result cad_shell_operation(cad_shape solid, const cad_shape_ref* faces, uint32_t count, double thickness, cad_operation* output) {
    return do_cad_shell(solid, faces, count, thickness, nullptr, output);
}
extern "C" CADKIT_API cad_result cad_draft_operation(cad_shape solid, cad_shape face, cad_vec3 pull,
                                                     double offset, double angle, cad_operation* output) {
    naming::ElementMapPtr names;
    return model_record(nullptr, output, [&](OperationData* record) -> TopoDS_Shape {
        require_model(std::isfinite(offset) && std::isfinite(angle) && std::abs(angle) > 1e-10
                      && std::abs(angle) < std::acos(0.0), "draft needs a finite offset and a nonzero angle below 90 degrees");
        const auto source = model_shape(solid);
        const auto picked = model_shape(face);
        require_model(source.ShapeType() == TopAbs_SOLID, "draft requires one solid");
        NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> members;
        TopExp::MapShapes(source, TopAbs_FACE, members);
        require_model(picked.ShapeType() == TopAbs_FACE && members.Contains(picked), "draft face must belong to solid");
        const auto wall = TopoDS::Face(picked);
        const auto direction = model_direction(pull);
        BRepAdaptor_Surface surface(wall);
        require_model(surface.GetType() == GeomAbs_Plane, "select a planar wall for draft");
        require_model(std::abs(direction.Dot(surface.Plane().Axis().Direction())) < 1e-8,
                      "pull direction must lie along the wall");
        const gp_Pln neutral(gp_Pnt(direction.XYZ() * offset), direction);
        BRepOffsetAPI_DraftAngle draft(source);
        draft.Add(wall, direction, angle, neutral);
        require_model(draft.AddDone(), "cannot taper the selected wall");
        draft.Build();
        require_model(draft.IsDone(), "draft failed to rebuild the solid");
        collect_operation_history(draft, source, nullptr, *record);
        names = naming::draft_names(model_named(solid), draft);
        return draft.Shape();
    }, &names);
}
extern "C" CADKIT_API cad_result cad_project(cad_shape curve, cad_shape target, cad_vec3 direction, cad_shape* output) {
    return model_output(output, [&]() -> TopoDS_Shape {
        auto source = model_shape(curve);
        require_model(source.ShapeType() == TopAbs_EDGE || source.ShapeType() == TopAbs_WIRE, "projection requires an edge or wire");
        BRepProj_Projection projection(source, model_shape(target), model_direction(direction));
        require_model(projection.IsDone(), "projection did not intersect target");
        return projection.Shape();
    });
}
