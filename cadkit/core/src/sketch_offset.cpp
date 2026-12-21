#include "cadkit.h"

#include <BRepAdaptor_Curve.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakeVertex.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepOffsetAPI_MakeOffset.hxx>
#include <BRep_Tool.hxx>
#include <GeomAbs_JoinType.hxx>
#include <NCollection_HSequence.hxx>
#include <ShapeAnalysis_FreeBounds.hxx>
#include <Standard_Failure.hxx>
#include <NCollection_IndexedMap.hxx>
#include <TopExp.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <TopoDS_Wire.hxx>
#include <gp_Ax2.hxx>
#include <gp_Circ.hxx>
#include <gp_Pln.hxx>
#include <gp_Pnt.hxx>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <exception>
#include <limits>
#include <string>
#include <vector>

#include "handle.hpp"
#include "sketch2d.hpp"
#include "sketch_edge.hpp"

// Offsetting a chain of sketch curves via OCCT's wire offset, which trims and joins the offset curves where
// they meet, in both directions; the one on the side of the given point is kept. The result is plain lines, circles and arcs again.

using namespace cadkit_sketch;

namespace {

cad_result fail(cad_result result, const std::string& message) {
    cadkit_handles::set_last_error(message);
    return result;
}

// One edge of an offset result as a sketch curve; false for a curve that is not a line or circle.
bool to_curve(const TopoDS_Edge& edge, std::vector<cad_sketch_curve>& out, std::string& error) {
    BRepAdaptor_Curve adaptor(edge);
    const double first = adaptor.FirstParameter(), last = adaptor.LastParameter();
    const gp_Pnt s = adaptor.Value(first), e = adaptor.Value(last);
    cad_sketch_curve curve{};
    if (adaptor.GetType() == GeomAbs_Line) {
        if (s.Distance(e) < 1e-12)
            return true;
        curve.kind = CAD_SKETCH_LINE;
        curve.a = s.X();
        curve.b = s.Y();
        curve.c = e.X();
        curve.d = e.Y();
        out.push_back(curve);
        return true;
    }
    if (adaptor.GetType() == GeomAbs_Circle) {
        const gp_Circ circle = adaptor.Circle();
        const gp_Pnt centre = circle.Location();
        curve.a = centre.X();
        curve.b = centre.Y();
        curve.c = circle.Radius();
        if (std::abs((last - first) - kTwoPi) < 1e-9) {
            curve.kind = CAD_SKETCH_CIRCLE;
        } else {
            curve.kind = CAD_SKETCH_ARC;
            curve.d = std::atan2(s.Y() - centre.Y(), s.X() - centre.X());
            curve.e = std::atan2(e.Y() - centre.Y(), e.X() - centre.X());
            // The parameter runs about the circle's axis, which may point down.
            if (circle.Axis().Direction().Z() < 0)
                curve.flags |= CAD_SKETCH_CLOCKWISE;
        }
        out.push_back(curve);
        return true;
    }
    error = "the offset has a curve that is not a line, circle or arc";
    return false;
}

// A closed wire fixes its own plane and is offset by either sign (negative grows it, as OCCT defines). An open chain may be straight, which
// fixes no plane, so it is given the sketch plane as a face with no boundary of its own (which, for a closed wire, would make the sign meaningless).
bool offset_wire(const TopoDS_Wire& wire, double signed_distance, bool closed, TopoDS_Shape& result) {
    BRepOffsetAPI_MakeOffset maker;
    if (closed) {
        maker.Init(GeomAbs_Arc, false);
    } else {
        const TopoDS_Face plane = BRepBuilderAPI_MakeFace(gp_Pln());
        maker.Init(plane, GeomAbs_Arc, true);
    }
    maker.AddWire(wire);
    maker.Perform(signed_distance);
    if (!maker.IsDone())
        return false;
    result = maker.Shape();
    return !result.IsNull();
}

double distance_from(const TopoDS_Shape& shape, double x, double y) {
    TopoDS_Vertex point = BRepBuilderAPI_MakeVertex(gp_Pnt(x, y, 0));
    BRepExtrema_DistShapeShape distance(point, shape);
    return distance.IsDone() ? distance.Value() : std::numeric_limits<double>::infinity();
}

cad_result compute(const SketchData& data, const std::uint32_t* indices, std::uint32_t count, double distance, double side_x, double side_y,
    std::vector<cad_sketch_curve>& out, std::string& error) {
    occ::handle<NCollection_HSequence<TopoDS_Shape>> edges = new NCollection_HSequence<TopoDS_Shape>();
    for (std::uint32_t i = 0; i < count; ++i)
        edges->Append(make_edge(data.curves[indices[i]]));
    const occ::handle<NCollection_HSequence<TopoDS_Shape>> wires =
        ShapeAnalysis_FreeBounds::ConnectEdgesToWires(edges, std::max(data.tolerance, 1e-9), false);
    for (int w = 1; w <= wires->Length(); ++w) {
        const TopoDS_Wire wire = TopoDS::Wire(wires->Value(w));
        const bool closed = BRep_Tool::IsClosed(wire);
        TopoDS_Shape plus, minus;
        const bool got_plus = offset_wire(wire, std::abs(distance), closed, plus);
        // An open offset keeps to one side of the chain, and ignores the sign: the other side is that of the reversed chain.
        const bool got_minus = closed ? offset_wire(wire, -std::abs(distance), true, minus) : offset_wire(TopoDS::Wire(wire.Reversed()), std::abs(distance), false, minus);
        if (!got_plus && !got_minus) {
            error = "that distance cannot be offset (the curves collapse or the chain is not planar)";
            return CAD_ERROR_OPERATION_FAILED;
        }
        const TopoDS_Shape* chosen = got_plus ? &plus : &minus;
        if (got_plus && got_minus)
            chosen = distance_from(plus, side_x, side_y) <= distance_from(minus, side_x, side_y) ? &plus : &minus;
        // The result may be a face or a wire: take each edge once.
        NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> unique;
        TopExp::MapShapes(*chosen, TopAbs_EDGE, unique);
        for (int e = 1; e <= unique.Extent(); ++e)
            if (!to_curve(TopoDS::Edge(unique(e)), out, error))
                return CAD_ERROR_OPERATION_FAILED;
    }
    return CAD_OK;
}

} // namespace

extern "C" CADKIT_API cad_result cad_sketch_offset(cad_sketch sketch, const std::uint32_t* curves, std::uint32_t curve_count, double distance,
    double side_x, double side_y, std::uint32_t* out_count) {
    if (out_count == nullptr || (curve_count != 0 && curves == nullptr))
        return fail(CAD_ERROR_INVALID_ARGUMENT, "offset arguments must not be null");
    if (curve_count == 0)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "select curves to offset");
    if (!(std::abs(distance) > 0) || !std::isfinite(distance) || !std::isfinite(side_x) || !std::isfinite(side_y))
        return fail(CAD_ERROR_INVALID_ARGUMENT, "the offset distance must be finite and not zero");
    std::lock_guard lock(table_mutex());
    SketchData* data = lookup_sketch(sketch);
    if (data == nullptr)
        return fail(CAD_ERROR_INVALID_HANDLE, "invalid or destroyed sketch handle");
    for (std::uint32_t i = 0; i < curve_count; ++i)
        if (curves[i] >= data->curves.size())
            return fail(CAD_ERROR_INVALID_ARGUMENT, "curve index out of range");
    std::vector<cad_sketch_curve> result;
    std::string error;
    try {
        const cad_result status = compute(*data, curves, curve_count, distance, side_x, side_y, result, error);
        if (status != CAD_OK)
            return fail(status, error);
    } catch (const Standard_Failure& failure) {
        return fail(CAD_ERROR_OPERATION_FAILED, std::string("offset failed: ") + failure.what());
    } catch (const std::exception& failure) {
        return fail(CAD_ERROR_OPERATION_FAILED, failure.what());
    }
    data->offset = std::move(result);
    *out_count = static_cast<std::uint32_t>(data->offset->size());
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_sketch_copy_offset_bytes(cad_sketch sketch, std::uint8_t* output, std::uint32_t* byte_capacity) {
    if (byte_capacity == nullptr)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    std::lock_guard lock(table_mutex());
    SketchData* data = lookup_sketch(sketch);
    if (data == nullptr)
        return fail(CAD_ERROR_INVALID_HANDLE, "invalid or destroyed sketch handle");
    if (!data->offset)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "no offset has been computed");
    const std::uint64_t bytes = data->offset->size() * sizeof(cad_sketch_curve);
    const std::uint32_t required = static_cast<std::uint32_t>(bytes), capacity = *byte_capacity;
    *byte_capacity = required;
    if (capacity < required || (required != 0 && output == nullptr))
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "offset byte output buffer is too small");
    if (required != 0)
        std::memcpy(output, data->offset->data(), required);
    return CAD_OK;
}
