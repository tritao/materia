#pragma once

#include <BRepBuilderAPI_MakeEdge.hxx>
#include <Geom_BSplineCurve.hxx>
#include <TopoDS_Edge.hxx>
#include <gp_Ax2.hxx>
#include <gp_Circ.hxx>
#include <gp_Elips.hxx>
#include <gp_Pnt.hxx>

#include "sketch2d.hpp"

namespace cadkit_sketch {

// A sketch curve as an OCCT edge in the plane z = 0 (the parameter of a circle is its angle, an ellipse's its eccentric angle).
inline TopoDS_Edge make_edge(const Curve& curve) {
    if (curve.kind == CAD_SKETCH_LINE)
        return BRepBuilderAPI_MakeEdge(gp_Pnt(curve.x0, curve.y0, 0), gp_Pnt(curve.x0 + curve.dx, curve.y0 + curve.dy, 0));
    if (is_spline(curve)) {
        // The same curve in the plane z = 0; the edge's parameter is the spline's, 0 to 1.
        NCollection_Array1<gp_Pnt> poles(1, static_cast<int>(curve.poles.size()));
        for (std::size_t i = 0; i < curve.poles.size(); ++i)
            poles(static_cast<int>(i) + 1) = gp_Pnt(curve.poles[i].x, curve.poles[i].y, 0);
        NCollection_Array1<double> knots;
        NCollection_Array1<int> mults;
        clamped_uniform_knots(static_cast<int>(curve.poles.size()), curve.degree, knots, mults);
        occ::handle<Geom_BSplineCurve> spline;
        if (curve.weights.empty()) {
            spline = new Geom_BSplineCurve(poles, knots, mults, curve.degree);
        } else {
            NCollection_Array1<double> weights(1, static_cast<int>(curve.weights.size()));
            for (std::size_t i = 0; i < curve.weights.size(); ++i)
                weights(static_cast<int>(i) + 1) = curve.weights[i];
            spline = new Geom_BSplineCurve(poles, weights, knots, mults, curve.degree);
        }
        return BRepBuilderAPI_MakeEdge(spline);
    }
    if (is_ellipse(curve)) {
        const gp_Elips ellipse(gp_Ax2(gp_Pnt(curve.cx, curve.cy, 0), gp_Dir(0, 0, 1), gp_Dir(std::cos(curve.psi), std::sin(curve.psi), 0)), curve.ea, curve.eb);
        if (curve.full)
            return BRepBuilderAPI_MakeEdge(ellipse);
        return BRepBuilderAPI_MakeEdge(ellipse, curve.start, curve.start + curve.sweep);
    }
    const gp_Circ circle(gp_Ax2(gp_Pnt(curve.cx, curve.cy, 0), gp_Dir(0, 0, 1), gp_Dir(1, 0, 0)), curve.radius);
    if (curve.full)
        return BRepBuilderAPI_MakeEdge(circle);
    return BRepBuilderAPI_MakeEdge(circle, curve.start, curve.start + curve.sweep);
}

} // namespace cadkit_sketch
