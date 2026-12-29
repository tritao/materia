#include "spine_loft.hpp"

#include <BRepBuilderAPI_FindPlane.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepGProp.hxx>
#include <GProp_GProps.hxx>
#include <GeomAPI_PointsToBSpline.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Geom_Plane.hxx>
#include <NCollection_Array1.hxx>
#include <TopoDS_Edge.hxx>
#include <gp_Ax2.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>
#include <gp_Vec.hxx>

#include <cmath>
#include <cstddef>
#include <utility>

namespace cadkit_internal {

namespace {

// Whether the sections lie in parallel planes and the spine advances from each point to the next along their `normal`.
bool stays_parallel(const std::vector<cad_vec3>& points, const std::vector<TopoDS_Wire>& sections, gp_Dir& normal) {
    for (std::size_t k = 0; k < sections.size(); ++k) {
        const BRepBuilderAPI_FindPlane plane(sections[k]);
        if (!plane.Found()) return false;
        const gp_Dir direction = plane.Plane()->Axis().Direction();
        if (k == 0) {
            normal = direction;
        } else if (!direction.IsParallel(normal, 1e-9)) {
            return false;
        }
    }
    const auto step = [&](std::size_t k) {
        return gp_Vec(points[k + 1].x - points[k].x, points[k + 1].y - points[k].y, points[k + 1].z - points[k].z)
            .Dot(gp_Vec(normal));
    };
    const double sign = step(0) < 0.0 ? -1.0 : 1.0;
    for (std::size_t k = 0; k + 1 < points.size(); ++k) {
        if (!(sign * step(k) > 1e-9)) return false;
    }
    return true;
}

} // namespace

const char* build_spine_loft(
    const std::vector<cad_vec3>& points,
    const std::vector<TopoDS_Wire>& sections,
    std::unique_ptr<BRepOffsetAPI_MakePipeShell>& out_pipe) {
    out_pipe.reset();
    TopoDS_Edge spine;
    if (points.size() == 2u) {
        spine = BRepBuilderAPI_MakeEdge(
            gp_Pnt(points[0].x, points[0].y, points[0].z), gp_Pnt(points[1].x, points[1].y, points[1].z));
    } else {
        NCollection_Array1<gp_Pnt> poles(1, static_cast<int>(points.size()));
        for (std::size_t k = 0; k < points.size(); ++k) {
            poles(static_cast<int>(k) + 1) = gp_Pnt(points[k].x, points[k].y, points[k].z);
        }
        const GeomAPI_PointsToBSpline curve(poles, 3, 8, GeomAbs_C2, 1e-5);
        if (!curve.IsDone()) return "could not draw a smooth curve through the spine's points";
        const occ::handle<Geom_Curve> geometry(curve.Curve());
        spine = BRepBuilderAPI_MakeEdge(geometry);
    }
    auto pipe = std::make_unique<BRepOffsetAPI_MakePipeShell>(BRepBuilderAPI_MakeWire(spine).Wire());
    gp_Dir normal;
    if (stays_parallel(points, sections, normal)) {
        // Turning such sections with the spine would fold the solid once it bends by a right angle between them.
        pipe->SetMode(gp_Ax2(gp_Pnt(), normal));
    } else {
        // The corrected Frenet frame: the plain one flips where a spine changes the way it bends.
        pipe->SetMode(false);
    }
    for (const auto& section : sections) pipe->Add(section);
    if (!pipe->IsReady()) return "the spine does not cross the loft's sections";
    pipe->Build();
    if (!pipe->IsDone() || !pipe->MakeSolid()) return "OCCT could not carry the sections along the spine";
    GProp_GProps volume;
    GProp_GProps area;
    BRepGProp::VolumeProperties(pipe->Shape(), volume);
    BRepGProp::SurfaceProperties(pipe->Shape(), area);
    // OCCT calls a solid valid that turns inside out halfway, where one half cancels the other.
    if (!(std::abs(volume.Mass()) > 1e-6 * std::pow(area.Mass(), 1.5))) {
        return "the solid folds over itself; bend the spine less between sections";
    }
    out_pipe = std::move(pipe);
    return nullptr;
}

} // namespace cadkit_internal
