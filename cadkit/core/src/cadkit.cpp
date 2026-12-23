#include "cadkit.h"

#include <BRepBuilderAPI_MakeSolid.hxx>
#include <BRepBuilderAPI_Sewing.hxx>
#include <BRepFill.hxx>
#include <BRepLib.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <ElSLib.hxx>
#include <GeomConvert.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Geom_TrimmedCurve.hxx>
#include <Geom_RectangularTrimmedSurface.hxx>
#include <NCollection_Array2.hxx>
#include <Geom2dConvert.hxx>
#include <Geom2d_BSplineCurve.hxx>
#include <Geom2d_TrimmedCurve.hxx>
#include <ShapeFix_Shell.hxx>
#include <TopoDS_Solid.hxx>
#include <gp_Pln.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <ElCLib.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepOffsetAPI_MakePipe.hxx>
#include <BRepOffsetAPI_MakeOffset.hxx>
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <BRepProj_Projection.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <ShapeFix_Face.hxx>
#include <ShapeUpgrade_UnifySameDomain.hxx>
#include <TopoDS_Face.hxx>
#include <gp_Pln.hxx>
#include <gp_Circ.hxx>
#include <BRep_Builder.hxx>
#include <GC_MakeArcOfCircle.hxx>
#include <GeomAPI_Interpolate.hxx>
#include <NCollection_HArray1.hxx>
#include <gp_Ax2.hxx>
#include <gp_Ax3.hxx>
#include <gp_Circ.hxx>
#include <gp_Cone.hxx>
#include <gp_Cylinder.hxx>
#include <gp_Elips.hxx>
#include <gp_Sphere.hxx>
#include <gp_Torus.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Wire.hxx>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <GCPnts_QuasiUniformDeflection.hxx>
#include <Poly_PolygonOnTriangulation.hxx>
#include <Poly_Triangulation.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <BRepTools.hxx>
#include <BinTools.hxx>
#include <BinTools_FormatVersion.hxx>
#include <Standard_Version.hxx>
#include <BRep_Tool.hxx>
#include <BRepGProp.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakeSphere.hxx>
#include <Bnd_Box.hxx>
#include <DESTEP_ConfigurationNode.hxx>
#include <DESTEP_Provider.hxx>
#include <IFSelect_ReturnStatus.hxx>
#include <STEPControl_Reader.hxx>
#include <STEPControl_Writer.hxx>
#include <APIHeaderSection_MakeHeader.hxx>
#include <StepData_StepModel.hxx>
#include <StepBasic_Product.hxx>
#include <StepRepr_NextAssemblyUsageOccurrence.hxx>
#include <TCollection_HAsciiString.hxx>
#include <XSControl_WorkSession.hxx>
#include <cerrno>
#include <cstdlib>
#include <ctime>
#include <gp_Ax1.hxx>
#include <gp_Dir.hxx>
#include <gp_Mat.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>
#include <GProp_GProps.hxx>
#include <Geom_BezierSurface.hxx>
#include <Geom_BezierCurve.hxx>
#include <Geom_BSplineSurface.hxx>
#include <GeomAbs_CurveType.hxx>
#include <GeomAbs_SurfaceType.hxx>
#include <Geom_ConicalSurface.hxx>
#include <Geom_CylindricalSurface.hxx>
#include <Geom_Plane.hxx>
#include <Geom_SphericalSurface.hxx>
#include <Geom_Surface.hxx>
#include <Geom_ToroidalSurface.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopExp.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <NCollection_IndexedDataMap.hxx>
#include <TCollection_AsciiString.hxx>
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

#include "handle.hpp"
#include "naming.hpp"
#include "naming_adapters.hpp"

namespace {

namespace naming = cadkit_naming;

struct ShapeEntry {
    std::uint16_t generation = 1;
    std::optional<TopoDS_Shape> shape;
    // Null until first asked for: shapes from operations without a naming
    // adapter yet get weak index names then.
    naming::ElementMapPtr names;
    // The shape passed BRepCheck_Analyzer, here or where it was made: a rigid move of it needs no second check.
    bool valid = false;
    // Carries no names by design (`cad_shape_without_names`): a solid that only feeds a mesh, a measurement or further booleans.
    // An operation whose shape inputs are all unnamed makes an unnamed result (naming::unnamed_marker); booleans also skip OCCT
    // history. Anything that asks for its names gets weak index names.
    bool unnamed = false;
};

struct MeshData {
    std::vector<cad_vec3> vertices;
    std::vector<cad_vec3> normals;
    std::vector<std::uint32_t> indices;
    std::vector<cad_mesh_face_range> face_ranges;
    std::vector<cad_vec3> edge_segment_endpoints;
    std::vector<std::uint32_t> edge_segment_ids;
};

struct MeshEntry {
    std::uint16_t generation = 1;
    std::optional<MeshData> mesh;
};

struct HistoryRelation {
    TopoDS_Shape source;
    TopoDS_Shape target;
};

struct OperationData {
    TopoDS_Shape result;
    naming::ElementMapPtr result_names;
    std::vector<HistoryRelation> generated;
    std::vector<HistoryRelation> modified;
    std::vector<HistoryRelation> deleted;
};

struct OperationEntry {
    std::uint16_t generation = 1;
    std::optional<OperationData> operation;
};

std::mutex g_shapes_mutex;
std::vector<ShapeEntry> g_shapes;
std::vector<std::uint16_t> g_free_slots;
std::mutex g_meshes_mutex;
std::vector<MeshEntry> g_meshes;
std::vector<std::uint16_t> g_free_mesh_slots;
std::mutex g_operations_mutex;
std::vector<OperationEntry> g_operations;
std::vector<std::uint16_t> g_free_operation_slots;
thread_local std::string g_last_error;

using cadkit_handles::HandleKind;
using cadkit_handles::decode_handle;
using cadkit_handles::encode_handle;
using cadkit_handles::advance_generation;
using cadkit_handles::kGenerationMask;
using cadkit_handles::kSlotMask;

void clear_error() {
    g_last_error.clear();
}

cad_result fail(cad_result result, const char* message) {
    g_last_error = message;
    return result;
}

cad_result fail(cad_result result, const std::exception& error) {
    g_last_error = error.what();
    return result;
}

cad_result fail_occt(cad_result result, const Standard_Failure& error) {
    g_last_error = error.what();
    if (g_last_error.empty()) {
        g_last_error = "OCCT operation failed";
    }
    return result;
}

ShapeEntry* lookup_locked(cad_shape handle) {
    std::uint16_t slot = 0;
    std::uint16_t generation = 0;
    if (!decode_handle(handle, HandleKind::Shape, slot, generation)) {
        return nullptr;
    }

    const auto index = static_cast<std::size_t>(slot - 1);
    if (index >= g_shapes.size()) {
        return nullptr;
    }

    auto& entry = g_shapes[index];
    if (entry.generation != generation || !entry.shape.has_value()) {
        return nullptr;
    }
    return &entry;
}

MeshEntry* lookup_mesh_locked(cad_mesh handle) {
    std::uint16_t slot = 0;
    std::uint16_t generation = 0;
    if (!decode_handle(handle, HandleKind::Mesh, slot, generation)) {
        return nullptr;
    }

    const auto index = static_cast<std::size_t>(slot - 1);
    if (index >= g_meshes.size()) {
        return nullptr;
    }

    auto& entry = g_meshes[index];
    if (entry.generation != generation || !entry.mesh.has_value()) {
        return nullptr;
    }
    return &entry;
}

OperationEntry* lookup_operation_locked(cad_operation handle) {
    std::uint16_t slot = 0;
    std::uint16_t generation = 0;
    if (!decode_handle(handle, HandleKind::Operation, slot, generation)) {
        return nullptr;
    }

    const auto index = static_cast<std::size_t>(slot - 1);
    if (index >= g_operations.size()) {
        return nullptr;
    }

    auto& entry = g_operations[index];
    if (entry.generation != generation || !entry.operation.has_value()) {
        return nullptr;
    }
    return &entry;
}

cad_result insert_shape(TopoDS_Shape shape, cad_shape* out_shape, naming::ElementMapPtr names = nullptr, bool valid = false) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    // The unnamed marker (naming::unnamed_marker) makes an unnamed entry: no names stored.
    const bool unnamed = naming::is_unnamed_marker(names);
    if (unnamed) names = nullptr;

    std::lock_guard lock(g_shapes_mutex);
    try {
        std::uint16_t slot = 0;
        if (!g_free_slots.empty()) {
            slot = g_free_slots.back();
            g_free_slots.pop_back();
            auto& entry = g_shapes[slot - 1];
            entry.shape.emplace(std::move(shape));
            entry.names = std::move(names);
            entry.valid = valid;
            entry.unnamed = unnamed;
            *out_shape = encode_handle(HandleKind::Shape, slot, entry.generation);
            return CAD_OK;
        }

        if (g_shapes.size() >= kSlotMask) {
            return fail(CAD_ERROR_OUT_OF_MEMORY, "shape handle table is full");
        }

        g_shapes.emplace_back();
        auto& entry = g_shapes.back();
        entry.shape.emplace(std::move(shape));
        entry.names = std::move(names);
        entry.valid = valid;
        entry.unnamed = unnamed;
        slot = static_cast<std::uint16_t>(g_shapes.size());
        *out_shape = encode_handle(HandleKind::Shape, slot, entry.generation);
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

cad_result copy_shape(cad_shape handle, TopoDS_Shape& out_shape) {
    std::lock_guard lock(g_shapes_mutex);
    auto* entry = lookup_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "shape handle is invalid or stale");
    }

    try {
        out_shape = *entry->shape;
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

// A shape and its names; a shape nothing named gets weak index names now.
// `need_names` false: the caller makes an unnamed result and reads no names, so an unnamed shape is not given index names.
cad_result copy_named_shape(cad_shape handle, naming::NamedShape& out_shape, bool need_names = true) {
    std::lock_guard lock(g_shapes_mutex);
    auto* entry = lookup_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "shape handle is invalid or stale");
    }

    try {
        if (!entry->names && (need_names || !entry->unnamed)) {
            entry->names = naming::index_names(*entry->shape);
        }
        out_shape.shape = *entry->shape;
        out_shape.names = entry->names;
        out_shape.unnamed = entry->unnamed;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

// Whether every shape in `handles` was made unnamed (an invalid handle counts as named; the operation reports it).
bool all_unnamed(std::initializer_list<cad_shape> handles) {
    std::lock_guard lock(g_shapes_mutex);
    for (auto handle : handles) {
        auto* entry = lookup_locked(handle);
        if (entry == nullptr || !entry->unnamed) return false;
    }
    return true;
}

cad_result import_step_shape(const char* path, cad_shape* out_shape) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (path == nullptr || path[0] == '\0') {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "STEP path must not be null or empty");
    }

    try {
        TopoDS_Shape imported;
        DESTEP_Provider provider(new DESTEP_ConfigurationNode());
        if (!provider.Read(TCollection_AsciiString(path), imported) || imported.IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STEP import failed");
        }
        return insert_shape(std::move(imported), out_shape);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

cad_result export_step_shape(cad_shape handle, const char* path) {
    if (path == nullptr || path[0] == '\0') {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "STEP path must not be null or empty");
    }

    TopoDS_Shape source;
    const auto copy_result = copy_shape(handle, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        // Reproducible exports use the same public build timestamp convention as other artifacts.
        // Without SOURCE_DATE_EPOCH, preserve OCCT's normal creation-time header.
        char timestamp[32] = {};
        const char* epoch_text = std::getenv("SOURCE_DATE_EPOCH");
        if (epoch_text != nullptr && epoch_text[0] != '\0') {
            char* end = nullptr;
            errno = 0;
            const auto seconds = std::strtoll(epoch_text, &end, 10);
            const auto epoch = static_cast<std::time_t>(seconds);
            if (errno != 0 || end == epoch_text || *end != '\0' || seconds < 0 ||
                static_cast<long long>(epoch) != seconds) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "Invalid SOURCE_DATE_EPOCH for STEP export");
            }
            std::tm utc = {};
#ifdef _WIN32
            const bool valid_time = gmtime_s(&utc, &epoch) == 0;
#else
            const bool valid_time = gmtime_r(&epoch, &utc) != nullptr;
#endif
            if (!valid_time || std::strftime(timestamp, sizeof(timestamp), "%Y-%m-%dT%H:%M:%S", &utc) == 0) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "SOURCE_DATE_EPOCH is outside STEP timestamp range");
            }
        }
        DESTEP_Provider provider(new DESTEP_ConfigurationNode());
        Handle(XSControl_WorkSession) session;
        if (!provider.Write(TCollection_AsciiString(path), source, session)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STEP export failed");
        }
        if (timestamp[0] != '\0') {
            // Retain the provider's units, transfer settings and model. OCCT also uses
            // process-global counters for generated product/usage ids; number these per file.
            STEPControl_Writer writer(session, false);
            const auto model = writer.Model();
            int product_id = 0, occurrence_id = 0;
            for (int index = 1; index <= model->NbEntities(); ++index) {
                const auto entity = model->Value(index);
                const auto product = occ::down_cast<StepBasic_Product>(entity);
                if (!product.IsNull()) {
                    const auto name = new TCollection_HAsciiString(("Product " + std::to_string(++product_id)).c_str());
                    product->SetId(name);
                    product->SetName(name);
                }
                const auto occurrence = occ::down_cast<StepRepr_NextAssemblyUsageOccurrence>(entity);
                if (!occurrence.IsNull()) {
                    occurrence->SetId(new TCollection_HAsciiString(std::to_string(++occurrence_id).c_str()));
                }
            }
            APIHeaderSection_MakeHeader header(model);
            header.SetTimeStamp(new TCollection_HAsciiString(timestamp));
            header.Apply(writer.Model());
            if (writer.Write(path) != IFSelect_RetDone) {
                return fail(CAD_ERROR_OPERATION_FAILED, "Reproducible STEP export failed");
            }
        }
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

void release_shape_locked(cad_shape handle) {
    auto* entry = lookup_locked(handle);
    if (entry == nullptr) {
        return;
    }

    const auto slot = static_cast<std::uint16_t>(handle & kSlotMask);
    entry->shape.reset();
    entry->names.reset();
    entry->unnamed = false;
    if (advance_generation(entry->generation)) {
        g_free_slots.push_back(slot);
    }
}

bool shape_kind_to_occt(cad_shape_kind kind, TopAbs_ShapeEnum& out_kind) {
    switch (kind) {
    case CAD_SHAPE_COMPOUND:
        out_kind = TopAbs_COMPOUND;
        return true;
    case CAD_SHAPE_COMPSOLID:
        out_kind = TopAbs_COMPSOLID;
        return true;
    case CAD_SHAPE_SOLID:
        out_kind = TopAbs_SOLID;
        return true;
    case CAD_SHAPE_SHELL:
        out_kind = TopAbs_SHELL;
        return true;
    case CAD_SHAPE_FACE:
        out_kind = TopAbs_FACE;
        return true;
    case CAD_SHAPE_WIRE:
        out_kind = TopAbs_WIRE;
        return true;
    case CAD_SHAPE_EDGE:
        out_kind = TopAbs_EDGE;
        return true;
    case CAD_SHAPE_VERTEX:
        out_kind = TopAbs_VERTEX;
        return true;
    case CAD_SHAPE_UNKNOWN:
        return false;
    }
    return false;
}

cad_shape_kind shape_kind_from_occt(TopAbs_ShapeEnum kind) {
    switch (kind) {
    case TopAbs_COMPOUND:
        return CAD_SHAPE_COMPOUND;
    case TopAbs_COMPSOLID:
        return CAD_SHAPE_COMPSOLID;
    case TopAbs_SOLID:
        return CAD_SHAPE_SOLID;
    case TopAbs_SHELL:
        return CAD_SHAPE_SHELL;
    case TopAbs_FACE:
        return CAD_SHAPE_FACE;
    case TopAbs_WIRE:
        return CAD_SHAPE_WIRE;
    case TopAbs_EDGE:
        return CAD_SHAPE_EDGE;
    case TopAbs_VERTEX:
        return CAD_SHAPE_VERTEX;
    case TopAbs_SHAPE:
        return CAD_SHAPE_UNKNOWN;
    }
    return CAD_SHAPE_UNKNOWN;
}

// A ruled line/line loft is stored by OCCT as a degree-one B-spline even
// when its complete boundary patch is planar. Coplanarity of every control
// point certifies the whole patch (the rational basis is a convex combination);
// checking corners or sampled normals alone would accept twisted surfaces.
bool planar_bilinear_surface(const Handle(Geom_BSplineSurface)& surface) {
    if (surface->UDegree() != 1 || surface->VDegree() != 1) {
        return false;
    }
    const auto origin = surface->Pole(1, 1);
    gp_Vec first;
    double maximum_distance_squared = 0.0;
    for (int u = 1; u <= surface->NbUPoles(); ++u) {
        for (int v = 1; v <= surface->NbVPoles(); ++v) {
            const gp_Vec delta(origin, surface->Pole(u, v));
            if (delta.SquareMagnitude() > maximum_distance_squared) {
                maximum_distance_squared = delta.SquareMagnitude();
                first = delta;
            }
        }
    }
    if (maximum_distance_squared <= 1e-24) {
        return false;
    }
    gp_Vec normal;
    double maximum_cross_squared = 0.0;
    for (int u = 1; u <= surface->NbUPoles(); ++u) {
        for (int v = 1; v <= surface->NbVPoles(); ++v) {
            const auto cross = first.Crossed(gp_Vec(origin, surface->Pole(u, v)));
            if (cross.SquareMagnitude() > maximum_cross_squared) {
                maximum_cross_squared = cross.SquareMagnitude();
                normal = cross;
            }
        }
    }
    if (maximum_cross_squared <= 1e-24 * maximum_distance_squared) {
        return false;
    }
    normal.Normalize();
    // Round-off allowance for the control-point plane test, not a fit allowance.
    const double tolerance = 128 * std::numeric_limits<double>::epsilon()
        * std::max(1.0, std::sqrt(maximum_distance_squared));
    for (int u = 1; u <= surface->NbUPoles(); ++u) {
        for (int v = 1; v <= surface->NbVPoles(); ++v) {
            if (std::abs(normal.Dot(gp_Vec(origin, surface->Pole(u, v)))) > tolerance) {
                return false;
            }
        }
    }
    return true;
}

cad_surface_kind surface_kind_from_occt(const Handle(Geom_Surface)& surface) {
    if (surface.IsNull()) {
        return CAD_SURFACE_UNKNOWN;
    }
    // Ruled circular sections retain an analytic cone/cylinder under a UV
    // trimming wrapper. The wrapper changes bounds, not the supporting surface.
    if (surface->IsKind(STANDARD_TYPE(Geom_RectangularTrimmedSurface))) {
        const auto trimmed = Handle(Geom_RectangularTrimmedSurface)::DownCast(surface);
        return surface_kind_from_occt(trimmed->BasisSurface());
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_Plane))) {
        return CAD_SURFACE_PLANE;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_CylindricalSurface))) {
        return CAD_SURFACE_CYLINDER;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_ConicalSurface))) {
        return CAD_SURFACE_CONE;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_SphericalSurface))) {
        return CAD_SURFACE_SPHERE;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_ToroidalSurface))) {
        return CAD_SURFACE_TORUS;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_BezierSurface))) {
        return CAD_SURFACE_BEZIER;
    }
    if (surface->IsKind(STANDARD_TYPE(Geom_BSplineSurface))) {
        if (planar_bilinear_surface(Handle(Geom_BSplineSurface)::DownCast(surface))) {
            return CAD_SURFACE_PLANE;
        }
        return CAD_SURFACE_BSPLINE;
    }
    return CAD_SURFACE_UNKNOWN;
}

// A non-periodic degree-one curve with two distinct poles is exactly a line
// segment. Positive rational weights change only its parameterization. Do not
// infer straightness from sampled points or endpoints of higher-degree curves.
template<typename Curve>
bool linear_two_pole_curve(const Curve& curve) {
    if (curve.IsNull() || curve->Degree() != 1 || curve->NbPoles() != 2 || curve->IsPeriodic()) return false;
    for (int index = 1; index <= 2; ++index) {
        const auto pole = curve->Pole(index);
        if (!std::isfinite(pole.X()) || !std::isfinite(pole.Y()) || !std::isfinite(pole.Z())
            || !std::isfinite(curve->Weight(index)) || !(curve->Weight(index) > 0)) return false;
    }
    const auto length = curve->Pole(1).Distance(curve->Pole(2));
    return std::isfinite(length) && length > 0;
}

cad_curve_kind curve_kind_from_occt(GeomAbs_CurveType kind) {
    switch (kind) {
    case GeomAbs_Line:
        return CAD_CURVE_LINE;
    case GeomAbs_Circle:
        return CAD_CURVE_CIRCLE;
    case GeomAbs_Ellipse:
        return CAD_CURVE_ELLIPSE;
    case GeomAbs_Hyperbola:
        return CAD_CURVE_HYPERBOLA;
    case GeomAbs_Parabola:
        return CAD_CURVE_PARABOLA;
    case GeomAbs_BezierCurve:
        return CAD_CURVE_BEZIER;
    case GeomAbs_BSplineCurve:
        return CAD_CURVE_BSPLINE;
    case GeomAbs_OffsetCurve:
        return CAD_CURVE_OFFSET;
    case GeomAbs_OtherCurve:
        return CAD_CURVE_UNKNOWN;
    }
    return CAD_CURVE_UNKNOWN;
}

cad_result collect_ancestors(const TopoDS_Shape& source, const TopoDS_Shape& sub,
    cad_shape_kind kind, std::vector<TopoDS_Shape>& output) {
    TopAbs_ShapeEnum ancestor_kind = TopAbs_SHAPE;
    if (!shape_kind_to_occt(kind, ancestor_kind) || ancestor_kind >= sub.ShapeType()) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "ancestor kind must strictly contain the subshape kind");
    }
    NCollection_IndexedDataMap<TopoDS_Shape, NCollection_List<TopoDS_Shape>, TopTools_ShapeMapHasher> map;
    TopExp::MapShapesAndAncestors(source, sub.ShapeType(), ancestor_kind, map);
    if (!map.Contains(sub)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape is not a member of the source shape");
    }
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> unique;
    for (const auto& ancestor : map.FindFromKey(sub)) {
        if (!unique.Contains(ancestor)) {
            unique.Add(ancestor);
            output.push_back(ancestor);
        }
    }
    return CAD_OK;
}

cad_result collect_subshapes(
    const TopoDS_Shape& shape,
    cad_shape_kind kind,
    std::vector<TopoDS_Shape>& out_subshapes) {
    TopAbs_ShapeEnum occt_kind = TopAbs_SHAPE;
    if (!shape_kind_to_occt(kind, occt_kind)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape kind is invalid");
    }

    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> subshape_map;
    TopExp::MapShapes(shape, occt_kind, subshape_map);
    out_subshapes.reserve(static_cast<std::size_t>(subshape_map.Extent()));
    for (int index = 1; index <= subshape_map.Extent(); ++index) {
        out_subshapes.push_back(subshape_map(index));
    }
    return CAD_OK;
}

cad_result make_transformed_shape(
    cad_shape handle,
    const gp_Trsf& transform,
    cad_shape* out_shape) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    naming::NamedShape source;
    const auto copy_result = copy_named_shape(handle, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        BRepBuilderAPI_Transform operation(source.shape, transform, true);
        auto transformed = operation.Shape();
        naming::AlgorithmHistory<BRepBuilderAPI_Transform> history(operation);
        auto names = naming::propagate({source}, &history, transformed);
        return insert_shape(std::move(transformed), out_shape, std::move(names));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

cad_result insert_operation(OperationData operation, cad_operation* out_operation);

template <typename Operation>
cad_result collect_operation_history(
    Operation& operation,
    const TopoDS_Shape& first,
    const TopoDS_Shape* second,
    OperationData& out_data);

TopoDS_Shape extrusion_source(const TopoDS_Shape& source) {
    // A face extracted from a solid may inherit REVERSED orientation (a bore
    // wall, for example). That parent orientation is not a different sweep
    // region. MakePrism builds invalid side topology for reversed quarter-
    // cylinder faces; use the same face geometry with a standalone orientation.
    return source.ShapeType() == TopAbs_FACE ? source.Oriented(TopAbs_FORWARD) : source;
}

cad_result make_extruded_shape(
    cad_shape handle,
    const gp_Vec& delta,
    cad_shape* out_shape) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        BRepPrimAPI_MakePrism operation(extrusion_source(source), delta, true);
        if (operation.Shape().IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "extrusion produced a null shape");
        }
        return insert_shape(operation.Shape(), out_shape, operation_names(named, operation));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

cad_result make_revolved_shape(
    cad_shape handle,
    const gp_Ax1& axis,
    double angle,
    cad_shape* out_shape) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        BRepPrimAPI_MakeRevol operation(source, axis, angle, true);
        if (operation.Shape().IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "revolution produced a null shape");
        }
        // Profiles that meet the axis tangentially revolve into degenerate
        // surfaces (a horn torus) that OCCT sometimes builds invalid.
        if (!BRepCheck_Analyzer(operation.Shape()).IsValid()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "revolution produced invalid topology");
        }
        return insert_shape(operation.Shape(), out_shape, operation_names(named, operation));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

cad_result make_extrusion_operation(
    cad_shape handle,
    const gp_Vec& delta,
    cad_operation* out_operation) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        BRepPrimAPI_MakePrism operation(extrusion_source(source), delta, true);
        if (operation.Shape().IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "extrusion produced a null shape");
        }

        OperationData data;
        data.result = operation.Shape();
        data.result_names = operation_names(named, operation);
        const auto history_result = collect_operation_history(operation, source, nullptr, data);
        if (history_result != CAD_OK) {
            return history_result;
        }
        return insert_operation(std::move(data), out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

cad_result make_revolution_operation(
    cad_shape handle,
    const gp_Ax1& axis,
    double angle,
    cad_operation* out_operation) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        BRepPrimAPI_MakeRevol operation(source, axis, angle, true);
        if (operation.Shape().IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "revolution produced a null shape");
        }
        // Profiles that meet the axis tangentially revolve into degenerate
        // surfaces (a horn torus) that OCCT sometimes builds invalid.
        if (!BRepCheck_Analyzer(operation.Shape()).IsValid()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "revolution produced invalid topology");
        }

        OperationData data;
        data.result = operation.Shape();
        data.result_names = operation_names(named, operation);
        const auto history_result = collect_operation_history(operation, source, nullptr, data);
        if (history_result != CAD_OK) {
            return history_result;
        }
        return insert_operation(std::move(data), out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

template <typename Builder>
cad_result configure_all_edge_finish(
    Builder& operation,
    const TopoDS_Shape& source,
    double amount,
    const char* operation_name) {
    bool has_edge = false;
    for (TopExp_Explorer explorer(source, TopAbs_EDGE); explorer.More(); explorer.Next()) {
        operation.Add(amount, TopoDS::Edge(explorer.Current()));
        has_edge = true;
    }
    if (!has_edge) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "edge finish requires at least one edge");
    }

    operation.Build();
    if (!operation.IsDone() || operation.Shape().IsNull()) {
        return fail(CAD_ERROR_OPERATION_FAILED, operation_name);
    }
    return CAD_OK;
}

cad_result collect_selected_edges(
    const TopoDS_Shape& source,
    const cad_shape_ref* edge_handles,
    std::uint32_t edge_count,
    std::vector<TopoDS_Shape>& out_edges) {
    if (edge_handles == nullptr || edge_count == 0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "selected edge list must not be empty");
    }

    std::vector<TopoDS_Shape> source_edges;
    for (TopExp_Explorer explorer(source, TopAbs_EDGE); explorer.More(); explorer.Next()) {
        source_edges.push_back(explorer.Current());
    }
    if (source_edges.empty()) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "edge finish requires at least one edge");
    }

    out_edges.reserve(edge_count);
    for (std::uint32_t index = 0; index < edge_count; ++index) {
        TopoDS_Shape selected;
        const auto copy_result = copy_shape(edge_handles[index].shape, selected);
        if (copy_result != CAD_OK) {
            return copy_result;
        }
        if (selected.IsNull() || selected.ShapeType() != TopAbs_EDGE) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "selected edge handle is not an edge");
        }

        bool belongs_to_source = false;
        for (const auto& source_edge : source_edges) {
            if (selected.IsSame(source_edge)) {
                belongs_to_source = true;
                break;
            }
        }
        if (!belongs_to_source) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "selected edge does not belong to shape");
        }

        for (const auto& previous : out_edges) {
            if (selected.IsSame(previous)) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "selected edge list contains duplicates");
            }
        }
        out_edges.push_back(std::move(selected));
    }
    return CAD_OK;
}

template <typename Builder>
cad_result configure_selected_edge_finish(
    Builder& operation,
    const TopoDS_Shape& source,
    const cad_shape_ref* edge_handles,
    std::uint32_t edge_count,
    double amount,
    const char* operation_name) {
    std::vector<TopoDS_Shape> selected_edges;
    const auto collect_result = collect_selected_edges(
        source, edge_handles, edge_count, selected_edges);
    if (collect_result != CAD_OK) {
        return collect_result;
    }

    for (const auto& selected_edge : selected_edges) {
        operation.Add(amount, TopoDS::Edge(selected_edge));
    }
    operation.Build();
    if (!operation.IsDone() || operation.Shape().IsNull()) {
        return fail(CAD_ERROR_OPERATION_FAILED, operation_name);
    }
    return CAD_OK;
}

template <typename Builder>
cad_result make_edge_finish_shape(
    cad_shape handle,
    double amount,
    cad_shape* out_shape,
    const char* operation_name) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        Builder operation(source);
        const auto configure_result = configure_all_edge_finish(
            operation, source, amount, operation_name);
        if (configure_result != CAD_OK) {
            return configure_result;
        }
        return insert_shape(operation.Shape(), out_shape, operation_names(named, operation));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown edge finish exception");
    }
}

template <typename Builder>
cad_result make_edge_finish_operation(
    cad_shape handle,
    double amount,
    cad_operation* out_operation,
    const char* operation_name) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        Builder operation(source);
        const auto configure_result = configure_all_edge_finish(
            operation, source, amount, operation_name);
        if (configure_result != CAD_OK) {
            return configure_result;
        }

        OperationData data;
        data.result = operation.Shape();
        data.result_names = operation_names(named, operation);
        const auto history_result = collect_operation_history(operation, source, nullptr, data);
        if (history_result != CAD_OK) {
            return history_result;
        }
        return insert_operation(std::move(data), out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown edge finish exception");
    }
}

template <typename Builder>
cad_result make_selected_edge_finish_shape(
    cad_shape handle,
    const cad_shape_ref* edge_handles,
    std::uint32_t edge_count,
    double amount,
    cad_shape* out_shape,
    const char* operation_name) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        Builder operation(source);
        const auto configure_result = configure_selected_edge_finish(
            operation,
            source,
            edge_handles,
            edge_count,
            amount,
            operation_name);
        if (configure_result != CAD_OK) {
            return configure_result;
        }
        return insert_shape(operation.Shape(), out_shape, operation_names(named, operation));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown edge finish exception");
    }
}

template <typename Builder>
cad_result make_selected_edge_finish_operation(
    cad_shape handle,
    const cad_shape_ref* edge_handles,
    std::uint32_t edge_count,
    double amount,
    cad_operation* out_operation,
    const char* operation_name) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        Builder operation(source);
        const auto configure_result = configure_selected_edge_finish(
            operation,
            source,
            edge_handles,
            edge_count,
            amount,
            operation_name);
        if (configure_result != CAD_OK) {
            return configure_result;
        }

        OperationData data;
        data.result = operation.Shape();
        data.result_names = operation_names(named, operation);
        const auto history_result = collect_operation_history(operation, source, nullptr, data);
        if (history_result != CAD_OK) {
            return history_result;
        }
        return insert_operation(std::move(data), out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown edge finish exception");
    }
}

template <typename Operation>
cad_result collect_operation_history(
    Operation& operation,
    const TopoDS_Shape& first,
    const TopoDS_Shape* second,
    OperationData& out_data) {
    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> source_map;
    source_map.Add(first);
    TopExp::MapShapes(first, source_map);
    if (second != nullptr) {
        source_map.Add(*second);
        TopExp::MapShapes(*second, source_map);
    }

    for (int index = 1; index <= source_map.Extent(); ++index) {
        const auto source = source_map(index);

        const auto& generated = operation.Generated(source);
        for (NCollection_List<TopoDS_Shape>::Iterator iterator(generated);
             iterator.More();
             iterator.Next()) {
            if (!iterator.Value().IsNull()) {
                out_data.generated.push_back({source, iterator.Value()});
            }
        }

        const auto& modified = operation.Modified(source);
        for (NCollection_List<TopoDS_Shape>::Iterator iterator(modified);
             iterator.More();
             iterator.Next()) {
            if (!iterator.Value().IsNull()) {
                out_data.modified.push_back({source, iterator.Value()});
            }
        }

        if (operation.IsDeleted(source)) {
            out_data.deleted.push_back({source, TopoDS_Shape()});
        }
    }
    return CAD_OK;
}

// Distinct OCCT alert names from a boolean, as " (warnings: A, B)", or "".
template <typename Operation>
std::string boolean_warning_summary(const Operation& operation) {
    if (!operation.HasWarnings()) {
        return {};
    }
    std::ostringstream dump;
    operation.DumpWarnings(dump);
    std::istringstream lines(dump.str());
    std::vector<std::string> names;
    for (std::string line; std::getline(lines, line);) {
        if (!line.empty() && std::find(names.begin(), names.end(), line) == names.end()) {
            names.push_back(line);
        }
    }
    std::string summary = " (warnings:";
    for (size_t index = 0; index < names.size(); ++index) {
        summary += (index == 0 ? " " : ", ") + names[index];
    }
    return summary + ")";
}

template <typename Operation>
cad_result evaluate_boolean(
    cad_shape first_handle,
    cad_shape second_handle,
    bool include_history,
    OperationData& out_data,
    bool unnamed = false) {
    naming::NamedShape first_named;
    const auto first_result = copy_named_shape(first_handle, first_named, !unnamed);
    if (first_result != CAD_OK) {
        return first_result;
    }
    naming::NamedShape second_named;
    const auto second_result = copy_named_shape(second_handle, second_named, !unnamed);
    if (second_result != CAD_OK) {
        return second_result;
    }
    const auto& first = first_named.shape;
    const auto& second = second_named.shape;

    try {
        Operation operation;
        NCollection_List<TopoDS_Shape> arguments;
        arguments.Append(first);
        NCollection_List<TopoDS_Shape> tools;
        tools.Append(second);
        operation.SetArguments(arguments);
        operation.SetTools(tools);
        operation.SetNonDestructive(true);
        // Names need the history even when the caller does not (TN-D12); an unnamed result needs neither.
        operation.SetToFillHistory(include_history || !unnamed);
        // OCCT's parallel mode splits the intersection work across cores; the result is the same (measured on the hobber scene's
        // 38 slow fuses: same volume and face count, build time 33 s -> 12 s).
        operation.SetRunParallel(true);
        operation.Build();
        if (!operation.IsDone() || operation.HasErrors()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT boolean operation failed");
        }
        // OCCT can report success for a result with broken topology, notably
        // when argument surfaces are tangent along a curve. Its warnings do
        // not separate these cases from correct results (the same alerts
        // appear on both), so check the result and report the warnings to
        // help diagnose it. A result can also be valid but wrong; callers that
        // need certainty must check it against an independent measure.
        if (!BRepCheck_Analyzer(operation.Shape()).IsValid()) {
            const auto message = "OCCT boolean produced invalid topology" +
                boolean_warning_summary(operation);
            return fail(CAD_ERROR_OPERATION_FAILED, message.c_str());
        }

        out_data.result = operation.Shape();
        if (unnamed) {
            out_data.result_names = naming::unnamed_marker();
        } else {
            naming::AlgorithmHistory<Operation> naming_history(operation);
            out_data.result_names = naming::propagate({first_named, second_named}, &naming_history, out_data.result);
        }
        if (include_history) {
            const auto history_result = collect_operation_history(operation, first, &second, out_data);
            if (history_result != CAD_OK) {
                return history_result;
            }
        }
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

cad_result insert_operation(OperationData operation, cad_operation* out_operation);

template <typename Operation>
cad_result make_boolean_shape(
    cad_shape first_handle,
    cad_shape second_handle,
    cad_shape* out_shape) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    OperationData data;
    // Two unnamed inputs make an unnamed result: no history, no naming (see ShapeEntry::unnamed).
    const bool unnamed = all_unnamed({first_handle, second_handle});
    const auto result = evaluate_boolean<Operation>(first_handle, second_handle, false, data, unnamed);
    if (result != CAD_OK) {
        return result;
    }
    return insert_shape(std::move(data.result), out_shape, std::move(data.result_names));
}

template <typename Operation>
cad_result make_boolean_operation(
    cad_shape first_handle,
    cad_shape second_handle,
    cad_operation* out_operation) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;

    OperationData data;
    const auto result = evaluate_boolean<Operation>(first_handle, second_handle, true, data);
    if (result != CAD_OK) {
        return result;
    }
    return insert_operation(std::move(data), out_operation);
}

cad_result make_transform_operation(
    cad_shape handle,
    const gp_Trsf& transform,
    cad_operation* out_operation) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;

    naming::NamedShape named;
    const auto copy_result = copy_named_shape(handle, named);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    const auto& source = named.shape;

    try {
        BRepBuilderAPI_Transform operation(source, transform, true);
        if (!operation.IsDone()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT transform operation failed");
        }

        OperationData data;
        data.result = operation.Shape();
        naming::AlgorithmHistory<BRepBuilderAPI_Transform> naming_history(operation);
        data.result_names = naming::propagate({named}, &naming_history, data.result);
        const auto history_result = collect_operation_history(operation, source, nullptr, data);
        if (history_result != CAD_OK) {
            return history_result;
        }
        return insert_operation(std::move(data), out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

const std::vector<HistoryRelation>* history_relations(
    const OperationData& operation,
    cad_history_relation relation) {
    switch (relation) {
    case CAD_HISTORY_GENERATED:
        return &operation.generated;
    case CAD_HISTORY_MODIFIED:
        return &operation.modified;
    case CAD_HISTORY_DELETED:
        return &operation.deleted;
    }
    return nullptr;
}

cad_result copy_operation_result(
    cad_operation handle,
    TopoDS_Shape& out_shape,
    naming::ElementMapPtr* out_names = nullptr) {
    std::lock_guard lock(g_operations_mutex);
    auto* entry = lookup_operation_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "operation handle is invalid or stale");
    }
    try {
        out_shape = entry->operation->result;
        if (out_names != nullptr) *out_names = entry->operation->result_names;
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

cad_result copy_operation_history_shape(
    cad_operation handle,
    cad_history_relation relation,
    std::uint32_t index,
    bool target,
    TopoDS_Shape& out_shape) {
    std::lock_guard lock(g_operations_mutex);
    auto* entry = lookup_operation_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "operation handle is invalid or stale");
    }
    const auto* relations = history_relations(*entry->operation, relation);
    if (relations == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "history relation is invalid");
    }
    if (target && relation == CAD_HISTORY_DELETED) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "deleted history entries have no target");
    }
    if (index >= relations->size()) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "history index is out of range");
    }

    try {
        out_shape = target ? (*relations)[index].target : (*relations)[index].source;
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

template <typename Measure>
cad_result measure_shape(
    cad_shape handle,
    double* output,
    Measure measure) {
    if (output == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "output must not be null");
    }
    *output = 0.0;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(handle, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        GProp_GProps properties;
        measure(source, properties);
        const auto value = properties.Mass();
        if (!std::isfinite(value)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT measurement is not finite");
        }
        *output = value;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

cad_result insert_mesh(MeshData mesh, cad_mesh* out_mesh) {
    if (out_mesh == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_mesh must not be null");
    }

    std::lock_guard lock(g_meshes_mutex);
    try {
        std::uint16_t slot = 0;
        if (!g_free_mesh_slots.empty()) {
            slot = g_free_mesh_slots.back();
            g_free_mesh_slots.pop_back();
            auto& entry = g_meshes[slot - 1];
            entry.mesh.emplace(std::move(mesh));
            *out_mesh = encode_handle(HandleKind::Mesh, slot, entry.generation);
            return CAD_OK;
        }

        if (g_meshes.size() >= kSlotMask) {
            return fail(CAD_ERROR_OUT_OF_MEMORY, "mesh handle table is full");
        }

        g_meshes.emplace_back();
        auto& entry = g_meshes.back();
        entry.mesh.emplace(std::move(mesh));
        slot = static_cast<std::uint16_t>(g_meshes.size());
        *out_mesh = encode_handle(HandleKind::Mesh, slot, entry.generation);
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

cad_result insert_operation(OperationData operation, cad_operation* out_operation) {
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }

    std::lock_guard lock(g_operations_mutex);
    try {
        std::uint16_t slot = 0;
        if (!g_free_operation_slots.empty()) {
            slot = g_free_operation_slots.back();
            g_free_operation_slots.pop_back();
            auto& entry = g_operations[slot - 1];
            entry.operation.emplace(std::move(operation));
            *out_operation = encode_handle(HandleKind::Operation, slot, entry.generation);
            return CAD_OK;
        }

        if (g_operations.size() >= kSlotMask) {
            return fail(CAD_ERROR_OUT_OF_MEMORY, "operation handle table is full");
        }

        g_operations.emplace_back();
        auto& entry = g_operations.back();
        entry.operation.emplace(std::move(operation));
        slot = static_cast<std::uint16_t>(g_operations.size());
        *out_operation = encode_handle(HandleKind::Operation, slot, entry.generation);
        return CAD_OK;
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

void release_operation_locked(cad_operation handle) {
    auto* entry = lookup_operation_locked(handle);
    if (entry == nullptr) {
        return;
    }

    const auto slot = static_cast<std::uint16_t>(handle & kSlotMask);
    entry->operation.reset();
    if (advance_generation(entry->generation)) {
        g_free_operation_slots.push_back(slot);
    }
}

cad_result build_mesh(
    const TopoDS_Shape& shape,
    const cad_mesh_options& options,
    MeshData& out_mesh) {
    BRepMesh_IncrementalMesh mesher(
        shape,
        options.linear_deflection,
        false,
        options.angular_deflection,
        false);
    if (!mesher.IsDone()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "OCCT tessellation did not complete");
    }

    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> face_map;
    TopExp::MapShapes(shape, TopAbs_FACE, face_map);

    for (TopExp_Explorer explorer(shape, TopAbs_FACE); explorer.More(); explorer.Next()) {
        const auto face = TopoDS::Face(explorer.Current());
        const auto face_index = face_map.FindIndex(face);
        if (face_index <= 0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "tessellated face is missing from topology map");
        }

        const auto first_index = out_mesh.indices.size();
        TopLoc_Location location;
        const auto& triangulation = BRep_Tool::Triangulation(face, location);
        if (triangulation.IsNull() || !triangulation->HasGeometry()) {
            out_mesh.face_ranges.push_back({
                static_cast<std::uint32_t>(face_index - 1),
                static_cast<std::uint32_t>(first_index),
                0u});
            continue;
        }

        const auto location_transform = location.Transformation();

        // Curved faces are shaded from the surface itself: each vertex takes the surface normal at
        // its own parameters, so shading is smooth across the facets. Planar faces keep the flat
        // triangle normal, which is already exact for them.
        TopLoc_Location surface_location;
        occ::handle<Geom_Surface> surface;
        if (triangulation->HasUVNodes() &&
            BRepAdaptor_Surface(face, false).GetType() != GeomAbs_Plane) {
            surface = BRep_Tool::Surface(face, surface_location);
        }
        const bool smooth = !surface.IsNull();
        std::vector<gp_Vec> node_normals(smooth ? triangulation->NbNodes() : 0);
        // 0: not evaluated yet, 1: usable, 2: undefined here, as at a pole or apex.
        std::vector<char> node_state(node_normals.size(), 0);
        const auto surface_normal = [&](int node) -> const gp_Vec* {
            auto& state = node_state[static_cast<std::size_t>(node - 1)];
            if (state == 0) {
                state = 2;
                try {
                    const auto uv = triangulation->UVNode(node);
                    gp_Pnt point;
                    gp_Vec derivative_u;
                    gp_Vec derivative_v;
                    surface->D1(uv.X(), uv.Y(), point, derivative_u, derivative_v);
                    derivative_u.Transform(surface_location.Transformation());
                    derivative_v.Transform(surface_location.Transformation());
                    const auto length_u = derivative_u.Magnitude();
                    const auto length_v = derivative_v.Magnitude();
                    auto direction = derivative_u.Crossed(derivative_v);
                    if (length_u > 1e-12 && length_v > 1e-12 &&
                        direction.Magnitude() > 1e-9 * length_u * length_v) {
                        direction.Normalize();
                        if (std::isfinite(direction.X()) && std::isfinite(direction.Y()) &&
                            std::isfinite(direction.Z())) {
                            node_normals[static_cast<std::size_t>(node - 1)] = direction;
                            state = 1;
                        }
                    }
                } catch (const Standard_Failure&) {
                    state = 2;
                }
            }
            return state == 1 ? &node_normals[static_cast<std::size_t>(node - 1)] : nullptr;
        };

        for (int triangle_index = 1;
             triangle_index <= triangulation->NbTriangles();
             ++triangle_index) {
            int node1 = 0;
            int node2 = 0;
            int node3 = 0;
            triangulation->Triangle(triangle_index).Get(node1, node2, node3);

            gp_Pnt point1 = triangulation->Node(node1);
            gp_Pnt point2 = triangulation->Node(node2);
            gp_Pnt point3 = triangulation->Node(node3);
            point1.Transform(location_transform);
            point2.Transform(location_transform);
            point3.Transform(location_transform);

            if (face.Orientation() == TopAbs_REVERSED) {
                std::swap(point2, point3);
                std::swap(node2, node3);
            }

            const gp_Vec edge1(point1, point2);
            const gp_Vec edge2(point1, point3);
            auto normal = edge1.Crossed(edge2);
            if (normal.SquareMagnitude() <= 1e-30) {
                continue;
            }
            normal.Normalize();

            if (out_mesh.vertices.size() >
                std::numeric_limits<std::uint32_t>::max() - 3u) {
                return fail(CAD_ERROR_OPERATION_FAILED, "mesh exceeds 32-bit index range");
            }

            // The surface gives the direction at each vertex and the triangle gives the sign, so
            // a face's orientation cannot flip the shading. Where the surface normal is undefined,
            // or disagrees with the triangle by more than about 75 degrees, the flat normal stays.
            gp_Vec vertex_normals[3] = {normal, normal, normal};
            if (smooth) {
                const int nodes[3] = {node1, node2, node3};
                for (int corner = 0; corner < 3; ++corner) {
                    const auto* direction = surface_normal(nodes[corner]);
                    if (direction == nullptr) {
                        continue;
                    }
                    const auto alignment = direction->Dot(normal);
                    if (std::abs(alignment) >= 0.25) {
                        vertex_normals[corner] = alignment < 0.0 ? direction->Reversed() : *direction;
                    }
                }
            }

            const auto first_index = static_cast<std::uint32_t>(out_mesh.vertices.size());
            out_mesh.vertices.push_back({point1.X(), point1.Y(), point1.Z()});
            out_mesh.vertices.push_back({point2.X(), point2.Y(), point2.Z()});
            out_mesh.vertices.push_back({point3.X(), point3.Y(), point3.Z()});
            for (const auto& vertex_normal : vertex_normals) {
                out_mesh.normals.push_back({vertex_normal.X(), vertex_normal.Y(), vertex_normal.Z()});
            }
            out_mesh.indices.push_back(first_index);
            out_mesh.indices.push_back(first_index + 1u);
            out_mesh.indices.push_back(first_index + 2u);
        }

        const auto face_index_count = out_mesh.indices.size() - first_index;
        if (face_index_count > std::numeric_limits<std::uint32_t>::max()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "mesh face range exceeds 32-bit index range");
        }
        out_mesh.face_ranges.push_back({
            static_cast<std::uint32_t>(face_index - 1),
            static_cast<std::uint32_t>(first_index),
            static_cast<std::uint32_t>(face_index_count)});
    }

    NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> edge_map;
    TopExp::MapShapes(shape, TopAbs_EDGE, edge_map);
    for (int edge_index = 1; edge_index <= edge_map.Extent(); ++edge_index) {
        const auto edge = TopoDS::Edge(edge_map(edge_index));
        occ::handle<Poly_PolygonOnTriangulation> polygon;
        occ::handle<Poly_Triangulation> triangulation;
        TopLoc_Location location;
        BRep_Tool::PolygonOnTriangulation(edge, polygon, triangulation, location);
        if (polygon.IsNull() || triangulation.IsNull()) {
            BRepAdaptor_Curve curve(edge);
            GCPnts_QuasiUniformDeflection points(curve, options.linear_deflection);
            if (points.IsDone()) {
                for (int point_index = 1; point_index < points.NbPoints(); ++point_index) {
                    const auto first = points.Value(point_index);
                    const auto second = points.Value(point_index + 1);
                    if (first.SquareDistance(second) <= 1e-18)
                        continue;
                    out_mesh.edge_segment_endpoints.push_back({first.X(), first.Y(), first.Z()});
                    out_mesh.edge_segment_endpoints.push_back({second.X(), second.Y(), second.Z()});
                    out_mesh.edge_segment_ids.push_back(static_cast<std::uint32_t>(edge_index - 1));
                }
            }
            continue;
        }
        const auto transform = location.Transformation();
        for (int node_index = 1; node_index < polygon->NbNodes(); ++node_index) {
            auto first = triangulation->Node(polygon->Node(node_index));
            auto second = triangulation->Node(polygon->Node(node_index + 1));
            first.Transform(transform);
            second.Transform(transform);
            if (first.SquareDistance(second) <= 1e-18)
                continue;
            out_mesh.edge_segment_endpoints.push_back({first.X(), first.Y(), first.Z()});
            out_mesh.edge_segment_endpoints.push_back({second.X(), second.Y(), second.Z()});
            out_mesh.edge_segment_ids.push_back(static_cast<std::uint32_t>(edge_index - 1));
        }
    }

    if (out_mesh.vertices.empty()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "shape produced no triangles");
    }
    return CAD_OK;
}

template <typename Value, typename Values>
cad_result copy_mesh_values(
    cad_mesh handle,
    Value* output,
    std::uint32_t capacity,
    Values values) {
    std::lock_guard lock(g_meshes_mutex);
    auto* entry = lookup_mesh_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "mesh handle is invalid or stale");
    }

    const auto& source = values(*entry->mesh);
    if (source.size() > std::numeric_limits<std::uint32_t>::max()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "mesh buffer exceeds 32-bit count range");
    }
    if (capacity < source.size()) {
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "mesh output buffer is too small");
    }
    if (!source.empty() && output == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mesh output buffer must not be null");
    }

    if (!source.empty()) {
        std::copy(source.begin(), source.end(), output);
    }
    return CAD_OK;
}

template <typename Value, typename Values>
cad_result copy_mesh_bytes(
    cad_mesh handle,
    std::uint8_t* output,
    std::uint32_t* byte_capacity,
    Values values) {
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }

    std::lock_guard lock(g_meshes_mutex);
    auto* entry = lookup_mesh_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "mesh handle is invalid or stale");
    }

    const auto& source = values(*entry->mesh);
    if (source.size() > std::numeric_limits<std::uint32_t>::max() / sizeof(Value)) {
        return fail(CAD_ERROR_OPERATION_FAILED, "mesh byte buffer exceeds 32-bit range");
    }
    const auto required = static_cast<std::uint32_t>(source.size() * sizeof(Value));
    const auto capacity = *byte_capacity;
    *byte_capacity = required;
    if (capacity < required || (required != 0 && output == nullptr)) {
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "mesh byte output buffer is too small");
    }
    if (required != 0) {
        std::memcpy(output, source.data(), required);
    }
    return CAD_OK;
}

template <typename Values>
cad_result mesh_value_count(
    cad_mesh handle,
    std::uint32_t* out_count,
    Values values) {
    if (out_count == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    }

    std::lock_guard lock(g_meshes_mutex);
    auto* entry = lookup_mesh_locked(handle);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "mesh handle is invalid or stale");
    }

    const auto& source = values(*entry->mesh);
    if (source.size() > std::numeric_limits<std::uint32_t>::max()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "mesh buffer exceeds 32-bit count range");
    }
    *out_count = static_cast<std::uint32_t>(source.size());
    return CAD_OK;
}

} // namespace

void cadkit_handles::set_last_error(const std::string& message) {
    g_last_error = message;
}

extern "C" CADKIT_API cad_result cad_box(
    double width,
    double depth,
    double height,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(width) || !std::isfinite(depth) || !std::isfinite(height) ||
        width <= 0.0 || depth <= 0.0 || height <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "box dimensions must be finite and positive");
    }

    try {
        auto shape = BRepPrimAPI_MakeBox(width, depth, height).Shape();
        auto names = naming::box_names(shape);
        return insert_shape(std::move(shape), out_shape, std::move(names));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_cylinder(
    double radius,
    double height,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(radius) || !std::isfinite(height) ||
        radius <= 0.0 || height <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "cylinder dimensions must be finite and positive");
    }

    try {
        BRepPrimAPI_MakeCylinder builder(radius, height);
        auto shape = builder.Shape();
        auto& faces = builder.Cylinder();
        auto names = naming::role_names(shape, {{faces.LateralFace(), "cyl.side"},
                                                {faces.TopFace(), "cyl.top"},
                                                {faces.BottomFace(), "cyl.bottom"}});
        return insert_shape(std::move(shape), out_shape, std::move(names));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_sphere(
    double radius,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(radius) || radius <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "sphere radius must be finite and positive");
    }

    try {
        BRepPrimAPI_MakeSphere builder(radius);
        auto shape = builder.Shape();
        auto names = naming::role_names(shape, {{builder.Sphere().LateralFace(), "sphere"}});
        return insert_shape(std::move(shape), out_shape, std::move(names));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_step_import(
    const char* path,
    cad_shape* out_shape) {
    clear_error();
    return import_step_shape(path, out_shape);
}

extern "C" CADKIT_API cad_result cad_step_import_text(
    const char* text,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (text == nullptr || text[0] == '\0') {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "STEP text must not be null or empty");
    }

    try {
        std::istringstream stream(text);
        STEPControl_Reader reader;
        if (reader.ReadStream("cadkit-memory.step", stream) != IFSelect_RetDone) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STEP text import failed");
        }
        if (reader.TransferRoots() == 0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STEP text contains no transferable roots");
        }
        auto imported = reader.OneShape();
        if (imported.IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STEP text import produced an empty shape");
        }
        return insert_shape(std::move(imported), out_shape);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_step_export(
    cad_shape shape,
    const char* path) {
    clear_error();
    return export_step_shape(shape, path);
}

namespace {

// Bytes of a shape: magic, format, naming scheme, OCCT version text, name and B-rep section sizes, the sections, and an
// FNV-1a checksum of everything before it. Little-endian. See cadkit.h.
constexpr char kShapeMagic[4] = {'C', 'K', 'S', 'H'};
constexpr std::uint32_t kShapeFormat = 1;

std::uint64_t shape_checksum(const std::uint8_t* data, std::size_t size) {
    std::uint64_t hash = 1469598103934665603ull;
    for (std::size_t i = 0; i < size; ++i) {
        hash ^= data[i];
        hash *= 1099511628211ull;
    }
    return hash;
}

void put_u32(std::vector<std::uint8_t>& out, std::uint32_t value) {
    for (int i = 0; i < 4; ++i) out.push_back(static_cast<std::uint8_t>((value >> (8 * i)) & 0xffu));
}

void put_u64(std::vector<std::uint8_t>& out, std::uint64_t value) {
    for (int i = 0; i < 8; ++i) out.push_back(static_cast<std::uint8_t>((value >> (8 * i)) & 0xffu));
}

void put_text(std::vector<std::uint8_t>& out, const std::string& text) {
    put_u32(out, static_cast<std::uint32_t>(text.size()));
    out.insert(out.end(), text.begin(), text.end());
}

void put_texts(std::vector<std::uint8_t>& out, const std::vector<std::string>& texts) {
    put_u32(out, static_cast<std::uint32_t>(texts.size()));
    for (const auto& text : texts) put_text(out, text);
}

void put_text_lists(std::vector<std::uint8_t>& out, const std::vector<std::vector<std::string>>& lists) {
    put_u32(out, static_cast<std::uint32_t>(lists.size()));
    for (const auto& list : lists) put_texts(out, list);
}

struct ByteReader {
    const std::uint8_t* data;
    std::size_t size;
    std::size_t position = 0;

    bool u32(std::uint32_t& value) {
        if (size - position < 4) return false;
        value = 0;
        for (int i = 0; i < 4; ++i) value |= static_cast<std::uint32_t>(data[position + i]) << (8 * i);
        position += 4;
        return true;
    }
    bool text(std::string& value) {
        std::uint32_t length = 0;
        if (!u32(length) || size - position < length) return false;
        value.assign(reinterpret_cast<const char*>(data + position), length);
        position += length;
        return true;
    }
    bool texts(std::vector<std::string>& values) {
        std::uint32_t count = 0;
        // Every entry takes at least four bytes, so a count beyond that is damage, not a reason to allocate.
        if (!u32(count) || count > (size - position) / 4) return false;
        values.resize(count);
        for (auto& value : values) if (!text(value)) return false;
        return true;
    }
    bool text_lists(std::vector<std::vector<std::string>>& values) {
        std::uint32_t count = 0;
        if (!u32(count) || count > (size - position) / 4) return false;
        values.resize(count);
        for (auto& value : values) if (!texts(value)) return false;
        return true;
    }
};

std::string brep_bytes(const TopoDS_Shape& shape) {
    std::ostringstream stream(std::ios::out | std::ios::binary);
    BinTools::Write(shape, stream, false, false, BinTools_FormatVersion_CURRENT);
    return stream.str();
}

TopoDS_Shape brep_from_bytes(const char* data, std::size_t size) {
    std::istringstream stream(std::string(data, size), std::ios::in | std::ios::binary);
    TopoDS_Shape restored;
    BinTools::Read(restored, stream);
    return restored;
}

// OCCT's reader does not return what the writer was given: it rebuilds every location with gp_Trsf::SetValues (divide by the
// cube root of the determinant, then Gram-Schmidt) and every surface placement with gp_Ax3 (Y recomputed as N x X), which
// moves last bits and flips signed zeros. Round-off makes that converge over a few passes instead of one (a box with all its
// edges chamfered takes five). The bytes handed out are the fixed point, so reading them and writing again gives them back
// exactly, and everything built from a restored shape (meshes included) is the same whether it came from this process or a
// cache. The bound is generous: no shape has needed more than six writes.
constexpr int kCanonicalPasses = 32;

std::string canonical_brep_bytes(const TopoDS_Shape& shape) {
    auto bytes = brep_bytes(shape);
    for (int pass = 0; pass < kCanonicalPasses; ++pass) {
        const auto restored = brep_from_bytes(bytes.data(), bytes.size());
        auto next = brep_bytes(restored);
        if (next == bytes) return bytes;
        bytes = std::move(next);
    }
    throw std::runtime_error("shape did not reach a canonical form");
}

int subshape_count(const TopoDS_Shape& shape, TopAbs_ShapeEnum type) {
    naming::ShapeIndex index;
    TopExp::MapShapes(shape, type, index);
    return index.Extent();
}

}  // namespace

extern "C" CADKIT_API cad_result cad_shape_write_bytes(
    cad_shape shape,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }
    // An unnamed shape writes an empty names section (a named one always writes its counts), and reads back unnamed.
    const bool unnamed = all_unnamed({shape});
    naming::NamedShape named;
    const auto copied = copy_named_shape(shape, named, !unnamed);
    if (copied != CAD_OK) return copied;
    try {
        const auto brep = canonical_brep_bytes(named.shape);

        std::vector<std::uint8_t> names;
        if (!unnamed) {
            put_texts(names, named.names->faces);
            put_texts(names, named.names->edges);
            put_texts(names, named.names->vertices);
            put_texts(names, named.names->solids);
            put_text_lists(names, named.names->face_aliases);
            put_text_lists(names, named.names->solid_aliases);
        }

        if (brep.size() > 0x7fffffffu || names.size() > 0x7fffffffu) {
            return fail(CAD_ERROR_OUT_OF_MEMORY, "shape exceeds 32-bit range");
        }
        std::vector<std::uint8_t> bytes;
        bytes.reserve(brep.size() + names.size() + 128);
        bytes.insert(bytes.end(), kShapeMagic, kShapeMagic + 4);
        put_u32(bytes, kShapeFormat);
        put_u32(bytes, naming::kSchemeVersion);
        put_text(bytes, OCC_VERSION_STRING_EXT);
        put_u32(bytes, static_cast<std::uint32_t>(names.size()));
        put_u32(bytes, static_cast<std::uint32_t>(brep.size()));
        bytes.insert(bytes.end(), names.begin(), names.end());
        bytes.insert(bytes.end(), brep.begin(), brep.end());
        put_u64(bytes, shape_checksum(bytes.data(), bytes.size()));

        if (bytes.size() > 0xffffffffu) return fail(CAD_ERROR_OUT_OF_MEMORY, "shape exceeds 32-bit range");
        const auto required = static_cast<std::uint32_t>(bytes.size());
        const auto capacity = *byte_capacity;
        *byte_capacity = required;
        if (capacity < required || output == nullptr) {
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "shape output buffer is too small");
        }
        std::memcpy(output, bytes.data(), bytes.size());
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_read_bytes(
    const std::uint8_t* data,
    std::uint32_t byte_count,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    // magic, format, scheme, text length, names size, B-rep size, checksum
    constexpr std::size_t kMinimum = 4 + 4 + 4 + 4 + 4 + 4 + 8;
    if (data == nullptr || byte_count < kMinimum) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes are truncated");
    }
    if (std::memcmp(data, kShapeMagic, 4) != 0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "not shape bytes");
    }
    const std::size_t body = byte_count - 8;
    std::uint64_t stored = 0;
    for (int i = 0; i < 8; ++i) stored |= static_cast<std::uint64_t>(data[body + i]) << (8 * i);
    if (stored != shape_checksum(data, body)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes are damaged (checksum mismatch)");
    }
    try {
        ByteReader reader{data, body, 4};
        std::uint32_t format = 0, scheme = 0, names_size = 0, brep_size = 0;
        std::string occt;
        if (!reader.u32(format) || !reader.u32(scheme) || !reader.text(occt) || !reader.u32(names_size) ||
            !reader.u32(brep_size)) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes are truncated");
        }
        if (format != kShapeFormat) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes have an unsupported format version");
        if (scheme != naming::kSchemeVersion) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes use another naming scheme");
        if (occt != OCC_VERSION_STRING_EXT) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes were written by another OCCT version");
        if (body - reader.position != static_cast<std::uint64_t>(names_size) + brep_size) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes have inconsistent section sizes");
        }

        if (names_size == 0) {
            // An unnamed shape (see cad_shape_write_bytes).
            TopoDS_Shape restored =
                brep_from_bytes(reinterpret_cast<const char*>(data + reader.position), brep_size);
            if (restored.IsNull()) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes hold no shape");
            return insert_shape(std::move(restored), out_shape, naming::unnamed_marker());
        }
        ByteReader names_reader{data + reader.position, names_size, 0};
        auto names = std::make_shared<naming::ElementMap>();
        if (!names_reader.texts(names->faces) || !names_reader.texts(names->edges) || !names_reader.texts(names->vertices) ||
            !names_reader.texts(names->solids) || !names_reader.text_lists(names->face_aliases) ||
            !names_reader.text_lists(names->solid_aliases) || names_reader.position != names_size) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "shape name section is damaged");
        }

        TopoDS_Shape restored =
            brep_from_bytes(reinterpret_cast<const char*>(data + reader.position + names_size), brep_size);
        if (restored.IsNull()) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes hold no shape");

        const bool consistent =
            names->faces.size() == static_cast<std::size_t>(subshape_count(restored, TopAbs_FACE)) &&
            names->edges.size() == static_cast<std::size_t>(subshape_count(restored, TopAbs_EDGE)) &&
            names->vertices.size() == static_cast<std::size_t>(subshape_count(restored, TopAbs_VERTEX)) &&
            names->solids.size() == static_cast<std::size_t>(subshape_count(restored, TopAbs_SOLID)) &&
            names->face_aliases.size() == names->faces.size() && names->solid_aliases.size() == names->solids.size();
        if (!consistent) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape names do not match the shape");
        return insert_shape(std::move(restored), out_shape, naming::ElementMapPtr(std::move(names)));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_translate(
    cad_shape shape,
    cad_vec3 delta,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(delta.x) || !std::isfinite(delta.y) || !std::isfinite(delta.z)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "translation must be finite");
    }

    gp_Trsf transform;
    transform.SetTranslation(gp_Vec(delta.x, delta.y, delta.z));
    return make_transformed_shape(shape, transform, out_shape);
}

extern "C" CADKIT_API cad_result cad_shape_rotate(
    cad_shape shape,
    cad_vec3 axis,
    double angle,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(axis.x) || !std::isfinite(axis.y) || !std::isfinite(axis.z) ||
        !std::isfinite(angle)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "rotation axis and angle must be finite");
    }

    const auto axis_length = std::sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
    if (axis_length <= 1e-15) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "rotation axis must not be zero");
    }

    try {
        const gp_Dir direction(axis.x, axis.y, axis.z);
        gp_Trsf transform;
        transform.SetRotation(gp_Ax1(gp_Pnt(0.0, 0.0, 0.0), direction), angle);
        return make_transformed_shape(shape, transform, out_shape);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_mirror(
    cad_shape shape,
    cad_vec3 plane_origin,
    cad_vec3 plane_normal,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (!std::isfinite(plane_origin.x) || !std::isfinite(plane_origin.y) || !std::isfinite(plane_origin.z) ||
        !std::isfinite(plane_normal.x) || !std::isfinite(plane_normal.y) || !std::isfinite(plane_normal.z)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mirror plane must be finite");
    }
    try {
        gp_Trsf transform;
        transform.SetMirror(gp_Ax2(gp_Pnt(plane_origin.x, plane_origin.y, plane_origin.z),
                                   gp_Dir(plane_normal.x, plane_normal.y, plane_normal.z)));
        return make_transformed_shape(shape, transform, out_shape);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_shape_clone(
    cad_shape shape,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    // A clone is the same shape: unnamed stays unnamed.
    const bool unnamed = all_unnamed({shape});
    naming::NamedShape source;
    const auto copy_result = copy_named_shape(shape, source, !unnamed);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    return insert_shape(std::move(source.shape), out_shape, unnamed ? naming::unnamed_marker() : std::move(source.names));
}

extern "C" CADKIT_API cad_result cad_shape_is_unnamed(cad_shape shape, uint8_t* out_unnamed) {
    clear_error();
    if (out_unnamed == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_unnamed must not be null");
    std::lock_guard lock(g_shapes_mutex);
    auto* entry = lookup_locked(shape);
    if (entry == nullptr) return fail(CAD_ERROR_INVALID_HANDLE, "shape handle is invalid or stale");
    *out_unnamed = entry->unnamed ? 1 : 0;
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_shape_without_names(
    cad_shape shape,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    naming::NamedShape source;
    const auto copy_result = copy_named_shape(shape, source, false);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    return insert_shape(std::move(source.shape), out_shape, naming::unnamed_marker());
}

extern "C" CADKIT_API cad_result cad_shape_extrude(
    cad_shape profile,
    cad_vec3 delta,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(delta.x) || !std::isfinite(delta.y) ||
        !std::isfinite(delta.z) ||
        (delta.x * delta.x + delta.y * delta.y + delta.z * delta.z) <= 1e-30) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "extrusion vector must be finite and non-zero");
    }
    return make_extruded_shape(profile, gp_Vec(delta.x, delta.y, delta.z), out_shape);
}

extern "C" CADKIT_API cad_result cad_shape_revolve(
    cad_shape profile,
    cad_vec3 axis_origin,
    cad_vec3 axis_direction,
    double angle,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(axis_origin.x) || !std::isfinite(axis_origin.y) ||
        !std::isfinite(axis_origin.z) || !std::isfinite(axis_direction.x) ||
        !std::isfinite(axis_direction.y) || !std::isfinite(axis_direction.z) ||
        !std::isfinite(angle)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution axis and angle must be finite");
    }
    const auto axis_length_squared = axis_direction.x * axis_direction.x +
        axis_direction.y * axis_direction.y + axis_direction.z * axis_direction.z;
    if (axis_length_squared <= 1e-30) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution axis direction must not be zero");
    }
    if (std::abs(angle) <= 1e-15) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution angle must not be zero");
    }

    try {
        const gp_Ax1 axis(
            gp_Pnt(axis_origin.x, axis_origin.y, axis_origin.z),
            gp_Dir(axis_direction.x, axis_direction.y, axis_direction.z));
        return make_revolved_shape(profile, axis, angle, out_shape);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (...) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "unknown revolution argument failure");
    }
}

extern "C" CADKIT_API cad_result cad_shape_fillet(
    cad_shape shape,
    double radius,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(radius) || radius <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "fillet radius must be finite and positive");
    }
    return make_edge_finish_shape<BRepFilletAPI_MakeFillet>(
        shape, radius, out_shape, "fillet produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_chamfer(
    cad_shape shape,
    double distance,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(distance) || distance <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "chamfer distance must be finite and positive");
    }
    return make_edge_finish_shape<BRepFilletAPI_MakeChamfer>(
        shape, distance, out_shape, "chamfer produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_fillet_edges(
    cad_shape shape,
    const cad_shape_ref* edges,
    std::uint32_t edge_count,
    double radius,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(radius) || radius <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "fillet radius must be finite and positive");
    }
    return make_selected_edge_finish_shape<BRepFilletAPI_MakeFillet>(
        shape,
        edges,
        edge_count,
        radius,
        out_shape,
        "fillet produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_chamfer_edges(
    cad_shape shape,
    const cad_shape_ref* edges,
    std::uint32_t edge_count,
    double distance,
    cad_shape* out_shape) {
    clear_error();
    if (!std::isfinite(distance) || distance <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "chamfer distance must be finite and positive");
    }
    return make_selected_edge_finish_shape<BRepFilletAPI_MakeChamfer>(
        shape,
        edges,
        edge_count,
        distance,
        out_shape,
        "chamfer produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_translate_operation(
    cad_shape shape,
    cad_vec3 delta,
    cad_operation* out_operation) {
    clear_error();
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;
    if (!std::isfinite(delta.x) || !std::isfinite(delta.y) || !std::isfinite(delta.z)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "translation must be finite");
    }

    gp_Trsf transform;
    transform.SetTranslation(gp_Vec(delta.x, delta.y, delta.z));
    return make_transform_operation(shape, transform, out_operation);
}

extern "C" CADKIT_API cad_result cad_shape_rotate_operation(
    cad_shape shape,
    cad_vec3 axis,
    double angle,
    cad_operation* out_operation) {
    clear_error();
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;
    if (!std::isfinite(axis.x) || !std::isfinite(axis.y) || !std::isfinite(axis.z) ||
        !std::isfinite(angle)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "rotation axis and angle must be finite");
    }

    const auto axis_length = std::sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
    if (axis_length <= 1e-15) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "rotation axis must not be zero");
    }

    try {
        const gp_Dir direction(axis.x, axis.y, axis.z);
        gp_Trsf transform;
        transform.SetRotation(gp_Ax1(gp_Pnt(0.0, 0.0, 0.0), direction), angle);
        return make_transform_operation(shape, transform, out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_mirror_operation(
    cad_shape shape,
    cad_vec3 plane_origin,
    cad_vec3 plane_normal,
    cad_operation* out_operation) {
    clear_error();
    if (out_operation == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    }
    *out_operation = 0;
    if (!std::isfinite(plane_origin.x) || !std::isfinite(plane_origin.y) || !std::isfinite(plane_origin.z) ||
        !std::isfinite(plane_normal.x) || !std::isfinite(plane_normal.y) || !std::isfinite(plane_normal.z)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mirror plane must be finite");
    }
    try {
        gp_Trsf transform;
        transform.SetMirror(gp_Ax2(gp_Pnt(plane_origin.x, plane_origin.y, plane_origin.z),
                                   gp_Dir(plane_normal.x, plane_normal.y, plane_normal.z)));
        return make_transform_operation(shape, transform, out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_shape_extrude_operation(
    cad_shape profile,
    cad_vec3 delta,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(delta.x) || !std::isfinite(delta.y) ||
        !std::isfinite(delta.z) ||
        (delta.x * delta.x + delta.y * delta.y + delta.z * delta.z) <= 1e-30) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "extrusion vector must be finite and non-zero");
    }
    return make_extrusion_operation(profile, gp_Vec(delta.x, delta.y, delta.z), out_operation);
}

extern "C" CADKIT_API cad_result cad_sheet_bend_region_operation(
    cad_shape profile, double thickness, double angle, double allowance, double inner_radius,
    cad_operation* out_operation) {
    clear_error();
    if (out_operation == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    *out_operation = 0;
    if (!std::isfinite(thickness) || thickness <= 0 || !std::isfinite(angle) ||
        std::abs(angle) <= 1e-15 || std::abs(angle) >= 2 * std::acos(-1.0) ||
        !std::isfinite(allowance) || allowance <= 0 || !std::isfinite(inner_radius) || inner_radius < 0)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mapped bend needs positive thickness and allowance, nonnegative radius and a nonzero angle below a full turn");
    TopoDS_Shape source;
    const auto copied = copy_shape(profile, source);
    if (copied != CAD_OK) return copied;
    if (source.ShapeType() != TopAbs_FACE)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mapped bend profile must be one planar XY face");
    try {
        const auto face = TopoDS::Face(source);
        const BRepAdaptor_Surface adaptor(face);
        if (adaptor.GetType() != GeomAbs_Plane)
            return fail(CAD_ERROR_INVALID_ARGUMENT, "mapped bend profile must be planar");
        const auto plane = adaptor.Plane();
        if (std::abs(plane.Axis().Direction().Z()) < 1 - 1e-12 || std::abs(plane.Location().Z()) > 1e-8)
            return fail(CAD_ERROR_INVALID_ARGUMENT, "mapped bend profile must lie on global XY");
        const bool up = angle > 0;
        const gp_Ax3 axes(gp_Pnt(0, 0, up ? inner_radius : -thickness - inner_radius),
                          gp_Dir(0, 1, 0), gp_Dir(0, 0, up ? -1 : 1));
        const occ::handle<Geom_CylindricalSurface> surfaces[2] = {
            new Geom_CylindricalSurface(axes, inner_radius),
            new Geom_CylindricalSurface(axes, inner_radius + thickness)};
        std::vector<TopoDS_Wire> wires[2];
        OperationData data;
        BRepBuilderAPI_Sewing sewing(1e-7);
        const auto outer = BRepTools::OuterWire(face);
        std::vector<TopoDS_Wire> source_wires{outer};
        for (TopExp_Explorer explorer(face, TopAbs_WIRE); explorer.More(); explorer.Next())
            if (!explorer.Current().IsSame(outer)) source_wires.push_back(TopoDS::Wire(explorer.Current()));
        if (inner_radius == 0 && source_wires.size() != 1)
            return fail(CAD_ERROR_INVALID_ARGUMENT, "collapsed-axis radial regions must be decomposed into hole-free sectors");
        for (const auto& wire : source_wires) {
            BRepBuilderAPI_MakeWire builders[2];
            for (BRepTools_WireExplorer explorer(wire, face); explorer.More(); explorer.Next()) {
                const auto edge = explorer.Current();
                double first = 0, last = 0;
                auto curve = BRep_Tool::CurveOnSurface(edge, face, first, last);
                if (curve.IsNull()) return fail(CAD_ERROR_OPERATION_FAILED, "profile boundary has no planar pcurve");
                auto mapped = Geom2dConvert::CurveToBSplineCurve(new Geom2d_TrimmedCurve(curve, first, last));
                for (int pole = 1; pole <= mapped->NbPoles(); ++pole) {
                    const auto uv = mapped->Pole(pole);
                    const auto point = ElSLib::Value(uv.X(), uv.Y(), plane);
                    mapped->SetPole(pole, gp_Pnt2d(-angle * point.X() / allowance, point.Y()));
                }
                TopoDS_Edge radial_edges[2];
                for (int skin = inner_radius == 0 ? 1 : 0; skin < 2; ++skin) {
                    radial_edges[skin] = BRepBuilderAPI_MakeEdge(mapped, surfaces[skin]).Edge();
                    if (!BRepLib::BuildCurves3d(radial_edges[skin], 1e-8))
                        return fail(CAD_ERROR_OPERATION_FAILED, "mapped boundary 3D curve could not meet tolerance");
                    auto oriented = radial_edges[skin]; oriented.Orientation(edge.Orientation());
                    builders[skin].Add(oriented);
                }
                TopoDS_Face side;
                if (inner_radius > 0) side = BRepFill::Face(radial_edges[0], radial_edges[1]);
                else {
                    // A ruled surface reaches the axis directly. Its constant-y cap is a
                    // valid degenerate surface edge, rather than a zero-radius cylinder.
                    double curve_first = 0, curve_last = 0;
                    auto outer_curve = BRep_Tool::Curve(radial_edges[1], curve_first, curve_last);
                    auto spline = GeomConvert::CurveToBSplineCurve(new Geom_TrimmedCurve(outer_curve, curve_first, curve_last));
                    NCollection_Array2<gp_Pnt> poles(1, spline->NbPoles(), 1, 2);
                    NCollection_Array2<double> weights(1, spline->NbPoles(), 1, 2);
                    for (int pole = 1; pole <= spline->NbPoles(); ++pole) {
                        const auto point = spline->Pole(pole);
                        poles(pole, 1) = gp_Pnt(0, point.Y(), axes.Location().Z());
                        poles(pole, 2) = point;
                        weights(pole, 1) = weights(pole, 2) = spline->Weight(pole);
                    }
                    NCollection_Array1<double> radial_knots(1, 2); radial_knots(1) = 0; radial_knots(2) = 1;
                    NCollection_Array1<int> radial_mults(1, 2); radial_mults(1) = radial_mults(2) = 2;
                    occ::handle<Geom_BSplineSurface> ruled = new Geom_BSplineSurface(
                        poles, weights, spline->Knots(), radial_knots, spline->Multiplicities(), radial_mults, spline->Degree(), 1);
                    side = BRepBuilderAPI_MakeFace(ruled, spline->FirstParameter(), spline->LastParameter(), 0, 1, 1e-8).Face();
                }
                sewing.Add(side); data.generated.push_back({edge, side});
            }
            for (int skin = inner_radius == 0 ? 1 : 0; skin < 2; ++skin) {
                auto mapped_wire = builders[skin].Wire();
                if (up) mapped_wire.Reverse();
                wires[skin].push_back(mapped_wire);
            }
        }
        for (int skin = inner_radius == 0 ? 1 : 0; skin < 2; ++skin) {
            BRepBuilderAPI_MakeFace builder(surfaces[skin], wires[skin][0], true);
            for (std::size_t hole = 1; hole < wires[skin].size(); ++hole) builder.Add(wires[skin][hole]);
            auto skin_face = builder.Face();
            if (skin == 0) skin_face.Reverse();
            sewing.Add(skin_face); data.generated.push_back({face, skin_face});
        }
        sewing.Perform();
        const auto sewed = sewing.SewedShape();
        if (sewed.ShapeType() != TopAbs_SHELL)
            return fail(CAD_ERROR_OPERATION_FAILED, "mapped bend did not sew into one shell");
        ShapeFix_Shell fixer(TopoDS::Shell(sewed));
        fixer.FixFaceOrientation(TopoDS::Shell(sewed));
        auto solid = BRepBuilderAPI_MakeSolid(fixer.Shell()).Solid();
        if (!BRepLib::OrientClosedSolid(solid) || !BRepCheck_Analyzer(solid).IsValid())
            return fail(CAD_ERROR_OPERATION_FAILED, "mapped bend produced invalid solid topology");
        data.result = solid;
        for (auto& relation : data.generated)
            if (sewing.IsModifiedSubShape(relation.target)) relation.target = sewing.ModifiedSubShape(relation.target);
        return insert_operation(std::move(data), out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown mapped bend exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_revolve_operation(
    cad_shape profile,
    cad_vec3 axis_origin,
    cad_vec3 axis_direction,
    double angle,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(axis_origin.x) || !std::isfinite(axis_origin.y) ||
        !std::isfinite(axis_origin.z) || !std::isfinite(axis_direction.x) ||
        !std::isfinite(axis_direction.y) || !std::isfinite(axis_direction.z) ||
        !std::isfinite(angle)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution axis and angle must be finite");
    }
    const auto axis_length_squared = axis_direction.x * axis_direction.x +
        axis_direction.y * axis_direction.y + axis_direction.z * axis_direction.z;
    if (axis_length_squared <= 1e-30) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution axis direction must not be zero");
    }
    if (std::abs(angle) <= 1e-15) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "revolution angle must not be zero");
    }

    try {
        const gp_Ax1 axis(
            gp_Pnt(axis_origin.x, axis_origin.y, axis_origin.z),
            gp_Dir(axis_direction.x, axis_direction.y, axis_direction.z));
        return make_revolution_operation(profile, axis, angle, out_operation);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, error);
    } catch (...) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "unknown revolution argument failure");
    }
}

extern "C" CADKIT_API cad_result cad_shape_fillet_operation(
    cad_shape shape,
    double radius,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(radius) || radius <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "fillet radius must be finite and positive");
    }
    return make_edge_finish_operation<BRepFilletAPI_MakeFillet>(
        shape, radius, out_operation, "fillet produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_chamfer_operation(
    cad_shape shape,
    double distance,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(distance) || distance <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "chamfer distance must be finite and positive");
    }
    return make_edge_finish_operation<BRepFilletAPI_MakeChamfer>(
        shape, distance, out_operation, "chamfer produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_fillet_edges_operation(
    cad_shape shape,
    const cad_shape_ref* edges,
    std::uint32_t edge_count,
    double radius,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(radius) || radius <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "fillet radius must be finite and positive");
    }
    return make_selected_edge_finish_operation<BRepFilletAPI_MakeFillet>(
        shape,
        edges,
        edge_count,
        radius,
        out_operation,
        "fillet produced no shape");
}

extern "C" CADKIT_API cad_result cad_shape_chamfer_edges_operation(
    cad_shape shape,
    const cad_shape_ref* edges,
    std::uint32_t edge_count,
    double distance,
    cad_operation* out_operation) {
    clear_error();
    if (!std::isfinite(distance) || distance <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "chamfer distance must be finite and positive");
    }
    return make_selected_edge_finish_operation<BRepFilletAPI_MakeChamfer>(
        shape,
        edges,
        edge_count,
        distance,
        out_operation,
        "chamfer produced no shape");
}

extern "C" CADKIT_API cad_result cad_fuse(
    cad_shape first,
    cad_shape second,
    cad_shape* out_shape) {
    clear_error();
    return make_boolean_shape<BRepAlgoAPI_Fuse>(first, second, out_shape);
}

extern "C" CADKIT_API cad_result cad_cut(
    cad_shape first,
    cad_shape second,
    cad_shape* out_shape) {
    clear_error();
    return make_boolean_shape<BRepAlgoAPI_Cut>(first, second, out_shape);
}

extern "C" CADKIT_API cad_result cad_cut_many(
    cad_shape first,
    const cad_shape_ref* tools,
    uint32_t tool_count,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (tools == nullptr || tool_count == 0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "cut needs at least one tool");
    }
    // Unnamed when the base and every tool are (see ShapeEntry::unnamed): no history, no naming.
    bool unnamed = all_unnamed({first});
    for (uint32_t index = 0; index < tool_count && unnamed; ++index) unnamed = all_unnamed({tools[index].shape});
    std::vector<naming::NamedShape> inputs(1 + static_cast<std::size_t>(tool_count));
    const auto base_result = copy_named_shape(first, inputs[0], !unnamed);
    if (base_result != CAD_OK) {
        return base_result;
    }
    for (uint32_t index = 0; index < tool_count; ++index) {
        const auto tool_result = copy_named_shape(tools[index].shape, inputs[1 + index], !unnamed);
        if (tool_result != CAD_OK) {
            return tool_result;
        }
    }
    try {
        BRepAlgoAPI_Cut operation;
        NCollection_List<TopoDS_Shape> arguments;
        arguments.Append(inputs[0].shape);
        NCollection_List<TopoDS_Shape> tool_list;
        for (std::size_t index = 1; index < inputs.size(); ++index) tool_list.Append(inputs[index].shape);
        operation.SetArguments(arguments);
        operation.SetTools(tool_list);
        operation.SetNonDestructive(true);
        operation.SetToFillHistory(!unnamed);
        operation.SetRunParallel(true);
        operation.Build();
        if (!operation.IsDone() || operation.HasErrors()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT boolean operation failed");
        }
        if (!BRepCheck_Analyzer(operation.Shape()).IsValid()) {
            const auto message = "OCCT boolean produced invalid topology" + boolean_warning_summary(operation);
            return fail(CAD_ERROR_OPERATION_FAILED, message.c_str());
        }
        auto result = operation.Shape();
        if (unnamed) return insert_shape(std::move(result), out_shape, naming::unnamed_marker());
        naming::AlgorithmHistory<BRepAlgoAPI_Cut> history(operation);
        auto names = naming::propagate(inputs, &history, result);
        return insert_shape(std::move(result), out_shape, std::move(names));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_fuse_many(
    cad_shape first,
    const cad_shape_ref* tools,
    uint32_t tool_count,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (tools == nullptr || tool_count == 0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "fuse needs at least one other shape");
    }
    // Unnamed when every shape is (see ShapeEntry::unnamed): no history, no naming.
    bool unnamed = all_unnamed({first});
    for (uint32_t index = 0; index < tool_count && unnamed; ++index) unnamed = all_unnamed({tools[index].shape});
    std::vector<naming::NamedShape> inputs(1 + static_cast<std::size_t>(tool_count));
    const auto base_result = copy_named_shape(first, inputs[0], !unnamed);
    if (base_result != CAD_OK) {
        return base_result;
    }
    for (uint32_t index = 0; index < tool_count; ++index) {
        const auto tool_result = copy_named_shape(tools[index].shape, inputs[1 + index], !unnamed);
        if (tool_result != CAD_OK) {
            return tool_result;
        }
    }
    try {
        BRepAlgoAPI_Fuse operation;
        NCollection_List<TopoDS_Shape> arguments;
        arguments.Append(inputs[0].shape);
        NCollection_List<TopoDS_Shape> tool_list;
        for (std::size_t index = 1; index < inputs.size(); ++index) tool_list.Append(inputs[index].shape);
        operation.SetArguments(arguments);
        operation.SetTools(tool_list);
        operation.SetNonDestructive(true);
        operation.SetToFillHistory(!unnamed);
        // Serial: a general fuse holds every argument's interference data at once, and OCCT's parallel mode multiplies that
        // (a 13-solid hob of 18,000 B-spline faces: 18 s and 8.1 GB parallel, 35 s and 5.0 GB serial; the editor's 5-solid
        // hob took the same time either way, 2.1 GB serial against 2.8 GB).
        operation.SetRunParallel(false);
        operation.Build();
        if (!operation.IsDone() || operation.HasErrors()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT boolean operation failed");
        }
        if (!BRepCheck_Analyzer(operation.Shape()).IsValid()) {
            const auto message = "OCCT boolean produced invalid topology" + boolean_warning_summary(operation);
            return fail(CAD_ERROR_OPERATION_FAILED, message.c_str());
        }
        auto result = operation.Shape();
        if (unnamed) return insert_shape(std::move(result), out_shape, naming::unnamed_marker());
        naming::AlgorithmHistory<BRepAlgoAPI_Fuse> history(operation);
        auto names = naming::propagate(inputs, &history, result);
        return insert_shape(std::move(result), out_shape, std::move(names));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_common(
    cad_shape first,
    cad_shape second,
    cad_shape* out_shape) {
    clear_error();
    return make_boolean_shape<BRepAlgoAPI_Common>(first, second, out_shape);
}

extern "C" CADKIT_API cad_result cad_fuse_operation(
    cad_shape first,
    cad_shape second,
    cad_operation* out_operation) {
    clear_error();
    return make_boolean_operation<BRepAlgoAPI_Fuse>(first, second, out_operation);
}

extern "C" CADKIT_API cad_result cad_cut_operation(
    cad_shape first,
    cad_shape second,
    cad_operation* out_operation) {
    clear_error();
    return make_boolean_operation<BRepAlgoAPI_Cut>(first, second, out_operation);
}

extern "C" CADKIT_API cad_result cad_common_operation(
    cad_shape first,
    cad_shape second,
    cad_operation* out_operation) {
    clear_error();
    return make_boolean_operation<BRepAlgoAPI_Common>(first, second, out_operation);
}

extern "C" CADKIT_API cad_result cad_shape_refine_operation(cad_shape handle, cad_operation* output) {
    clear_error();
    if (!output) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_operation must not be null");
    *output = 0;
    naming::NamedShape source;
    const auto copied = copy_named_shape(handle, source);
    if (copied != CAD_OK) return copied;
    try {
        if (!BRepCheck_Analyzer(source.shape).IsValid())
            return fail(CAD_ERROR_INVALID_ARGUMENT, "refinement requires valid input; it is not shape repair");
        ShapeUpgrade_UnifySameDomain unify(source.shape, true, true, false);
        unify.SetSafeInputMode(true);
        unify.AllowInternalEdges(false);
        unify.Build();
        OperationData data;
        data.result = unify.Shape();
        if (data.result.IsNull() || !BRepCheck_Analyzer(data.result).IsValid())
            return fail(CAD_ERROR_OPERATION_FAILED, "refinement produced invalid topology");
        const auto count_solids = [](const TopoDS_Shape& shape) {
            naming::ShapeIndex solids; TopExp::MapShapes(shape, TopAbs_SOLID, solids);
            return solids.Extent();
        };
        if (count_solids(source.shape) != count_solids(data.result))
            return fail(CAD_ERROR_OPERATION_FAILED, "refinement changed the solid count");
        const auto near = [](double a, double b) {
            return std::isfinite(a) && std::isfinite(b) &&
                std::abs(a-b) <= 1e-6 + 1e-9 * std::max(std::abs(a), std::abs(b));
        };
        Bnd_Box before, after;
        BRepBndLib::AddOptimal(source.shape, before, false, false);
        BRepBndLib::AddOptimal(data.result, after, false, false);
        if (before.IsVoid() != after.IsVoid()) return fail(CAD_ERROR_OPERATION_FAILED, "refinement changed empty bounds");
        if (!before.IsVoid()) {
            double a[6], b[6]; before.Get(a[0],a[1],a[2],a[3],a[4],a[5]); after.Get(b[0],b[1],b[2],b[3],b[4],b[5]);
            for (int i=0;i<6;++i) if (!near(a[i],b[i])) return fail(CAD_ERROR_OPERATION_FAILED, "refinement changed shape bounds");
        }
        GProp_GProps area_before, area_after, volume_before, volume_after;
        BRepGProp::SurfaceProperties(source.shape, area_before, 1e-10); BRepGProp::SurfaceProperties(data.result, area_after, 1e-10);
        BRepGProp::VolumeProperties(source.shape, volume_before, 1e-10); BRepGProp::VolumeProperties(data.result, volume_after, 1e-10);
        if (!near(area_before.Mass(),area_after.Mass()) || !near(volume_before.Mass(),volume_after.Mass()))
            return fail(CAD_ERROR_OPERATION_FAILED, "refinement changed shape area or volume");
        // Adapt BRepTools_History's IsRemoved to the common algorithm-history API.
        struct History {
            Handle(BRepTools_History) history;
            const NCollection_List<TopoDS_Shape>& Generated(const TopoDS_Shape& s) {return history->Generated(s);}
            const NCollection_List<TopoDS_Shape>& Modified(const TopoDS_Shape& s) {return history->Modified(s);}
            bool IsDeleted(const TopoDS_Shape& s) {return history->IsRemoved(s);}
        } history{unify.History()};
        if (history.history.IsNull()) return fail(CAD_ERROR_OPERATION_FAILED, "refinement lost topology history");
        naming::AlgorithmHistory<History> naming_history(history);
        data.result_names = naming::propagate({source}, &naming_history, data.result);
        const auto collected = collect_operation_history(history, source.shape, nullptr, data);
        if (collected != CAD_OK) return collected;
        return insert_operation(std::move(data), output);
    } catch (const Standard_Failure& error) {return fail_occt(CAD_ERROR_OPERATION_FAILED, error);}
      catch (const std::bad_alloc& error) {return fail(CAD_ERROR_OUT_OF_MEMORY, error);}
      catch (const std::exception& error) {return fail(CAD_ERROR_OPERATION_FAILED, error);}
      catch (...) {return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception during refinement");}
}

extern "C" CADKIT_API cad_result cad_shape_bounds(
    cad_shape shape,
    cad_bounds* out_bounds) {
    clear_error();
    if (out_bounds == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_bounds must not be null");
    }

    std::lock_guard lock(g_shapes_mutex);
    auto* entry = lookup_locked(shape);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "shape handle is invalid or stale");
    }

    try {
        Bnd_Box bounds;
        BRepBndLib::AddOptimal(*entry->shape, bounds, true, false);
        if (bounds.IsVoid()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "shape has no bounds");
        }

        double xmin = 0.0;
        double ymin = 0.0;
        double zmin = 0.0;
        double xmax = 0.0;
        double ymax = 0.0;
        double zmax = 0.0;
        bounds.Get(xmin, ymin, zmin, xmax, ymax, zmax);
        out_bounds->min = {xmin, ymin, zmin};
        out_bounds->max = {xmax, ymax, zmax};
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_area(
    cad_shape shape,
    double* out_area) {
    clear_error();
    return measure_shape(shape, out_area, [](const TopoDS_Shape& source, GProp_GProps& properties) {
        BRepGProp::SurfaceProperties(source, properties);
    });
}

extern "C" CADKIT_API cad_result cad_shape_volume(
    cad_shape shape,
    double* out_volume) {
    clear_error();
    return measure_shape(shape, out_volume, [](const TopoDS_Shape& source, GProp_GProps& properties) {
        BRepGProp::VolumeProperties(source, properties);
    });
}

extern "C" CADKIT_API cad_result cad_shape_volume_with_tolerance(
    cad_shape shape, double relative_tolerance, double* out_volume) {
    clear_error();
    if (!std::isfinite(relative_tolerance) || relative_tolerance < 1e-12 || relative_tolerance > 1e-3)
        return fail(CAD_ERROR_INVALID_ARGUMENT, "adaptive volume tolerance must be between 1e-12 and 1e-3");
    return measure_shape(shape, out_volume, [relative_tolerance](const TopoDS_Shape& source, GProp_GProps& properties) {
        BRepGProp::VolumeProperties(source, properties, relative_tolerance);
    });
}

extern "C" CADKIT_API cad_result cad_shape_mass_properties(
    cad_shape shape,
    cad_mass_properties* out_properties) {
    clear_error();
    if (out_properties == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_properties must not be null");
    }
    *out_properties = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        GProp_GProps volume_properties;
        GProp_GProps surface_properties;
        BRepGProp::VolumeProperties(source, volume_properties);
        BRepGProp::SurfaceProperties(source, surface_properties);
        const auto volume = volume_properties.Mass();
        const auto area = surface_properties.Mass();
        const auto center = volume_properties.CentreOfMass();
        if (!std::isfinite(volume) || !std::isfinite(area) ||
            !std::isfinite(center.X()) || !std::isfinite(center.Y()) || !std::isfinite(center.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "mass properties are not finite");
        }
        if (volume <= 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "mass properties require a shape with positive volume");
        }
        out_properties->volume = volume;
        out_properties->surface_area = area;
        out_properties->center_of_mass = {center.X(), center.Y(), center.Z()};
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_physical_properties(
    cad_shape shape,
    cad_physical_properties* out_properties) {
    clear_error();
    if (out_properties == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_properties must not be null");
    }
    *out_properties = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        GProp_GProps volume_properties;
        GProp_GProps surface_properties;
        BRepGProp::VolumeProperties(source, volume_properties);
        BRepGProp::SurfaceProperties(source, surface_properties);
        const auto volume = volume_properties.Mass();
        const auto area = surface_properties.Mass();
        const auto center = volume_properties.CentreOfMass();
        const auto matrix = volume_properties.MatrixOfInertia();
        if (!std::isfinite(volume) || !std::isfinite(area) ||
            !std::isfinite(center.X()) || !std::isfinite(center.Y()) || !std::isfinite(center.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "physical properties are not finite");
        }
        if (volume <= 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "physical properties require a shape with positive volume");
        }
        for (int row = 1; row <= 3; ++row) {
            for (int column = 1; column <= 3; ++column) {
                if (!std::isfinite(matrix.Value(row, column))) {
                    return fail(CAD_ERROR_OPERATION_FAILED, "inertia tensor is not finite");
                }
            }
        }
        out_properties->volume = volume;
        out_properties->surface_area = area;
        out_properties->center_of_mass = {center.X(), center.Y(), center.Z()};
        out_properties->inertia = {matrix.Value(1, 1), matrix.Value(1, 2), matrix.Value(1, 3),
            matrix.Value(2, 2), matrix.Value(2, 3), matrix.Value(3, 3)};
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_kind_get(
    cad_shape shape,
    cad_shape_kind* out_kind) {
    clear_error();
    if (out_kind == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_kind must not be null");
    }
    *out_kind = CAD_SHAPE_UNKNOWN;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    *out_kind = shape_kind_from_occt(source.ShapeType());
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_shape_subshape_count(
    cad_shape shape,
    cad_shape_kind kind,
    std::uint32_t* out_count) {
    clear_error();
    if (out_count == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    }
    *out_count = 0;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        std::vector<TopoDS_Shape> subshapes;
        const auto collect_result = collect_subshapes(source, kind, subshapes);
        if (collect_result != CAD_OK) {
            return collect_result;
        }
        if (subshapes.size() > std::numeric_limits<std::uint32_t>::max()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "subshape count exceeds 32-bit range");
        }
        *out_count = static_cast<std::uint32_t>(subshapes.size());
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_subshape_at(
    cad_shape shape,
    cad_shape_kind kind,
    std::uint32_t index,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    naming::NamedShape source;
    const auto copy_result = copy_named_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        std::vector<TopoDS_Shape> subshapes;
        const auto collect_result = collect_subshapes(source.shape, kind, subshapes);
        if (collect_result != CAD_OK) {
            return collect_result;
        }
        if (index >= subshapes.size()) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape index is out of range");
        }
        auto names = naming::restrict_to(source.shape, *source.names, subshapes[index]);
        return insert_shape(subshapes[index], out_shape, std::move(names));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_subshapes(
    cad_shape shape,
    cad_shape_kind kind,
    cad_shape* output,
    std::uint32_t capacity) {
    clear_error();

    naming::NamedShape source;
    const auto copy_result = copy_named_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        std::vector<TopoDS_Shape> subshapes;
        const auto collect_result = collect_subshapes(source.shape, kind, subshapes);
        if (collect_result != CAD_OK) {
            return collect_result;
        }
        if (subshapes.size() > std::numeric_limits<std::uint32_t>::max()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "subshape count exceeds 32-bit range");
        }
        if (capacity < subshapes.size()) {
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "subshape output buffer is too small");
        }
        if (!subshapes.empty() && output == nullptr) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "subshape output buffer must not be null");
        }

        std::uint32_t inserted = 0;
        for (const auto& subshape : subshapes) {
            const auto insert_result = insert_shape(subshape, &output[inserted],
                naming::restrict_to(source.shape, *source.names, subshape));
            if (insert_result != CAD_OK) {
                std::lock_guard lock(g_shapes_mutex);
                while (inserted > 0) {
                    --inserted;
                    release_shape_locked(output[inserted]);
                }
                return insert_result;
            }
            ++inserted;
        }
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_ancestor_count(cad_shape shape, cad_shape sub,
    cad_shape_kind kind, std::uint32_t* out_count) {
    clear_error();
    if (out_count == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    *out_count = 0;
    naming::NamedShape source;
    auto result = copy_named_shape(shape, source);
    if (result != CAD_OK) return result;
    TopoDS_Shape member;
    result = copy_shape(sub, member);
    if (result != CAD_OK) return result;
    try {
        std::vector<TopoDS_Shape> ancestors;
        result = collect_ancestors(source.shape, member, kind, ancestors);
        if (result != CAD_OK) return result;
        if (ancestors.size() > std::numeric_limits<std::uint32_t>::max())
            return fail(CAD_ERROR_OPERATION_FAILED, "ancestor count exceeds 32-bit range");
        for (std::size_t index = 0; index < ancestors.size(); ++index) ++*out_count;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_ancestor_at(cad_shape shape, cad_shape sub,
    cad_shape_kind kind, std::uint32_t index, cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    *out_shape = 0;
    naming::NamedShape source;
    auto result = copy_named_shape(shape, source);
    if (result != CAD_OK) return result;
    TopoDS_Shape member;
    result = copy_shape(sub, member);
    if (result != CAD_OK) return result;
    try {
        std::vector<TopoDS_Shape> ancestors;
        result = collect_ancestors(source.shape, member, kind, ancestors);
        if (result != CAD_OK) return result;
        if (index >= ancestors.size()) return fail(CAD_ERROR_INVALID_ARGUMENT, "ancestor index is out of range");
        return insert_shape(ancestors[index], out_shape,
            naming::restrict_to(source.shape, *source.names, ancestors[index]));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_ancestors(cad_shape shape, cad_shape sub,
    cad_shape_kind kind, cad_shape* output, std::uint32_t capacity) {
    clear_error();
    naming::NamedShape source;
    auto result = copy_named_shape(shape, source);
    if (result != CAD_OK) return result;
    TopoDS_Shape member;
    result = copy_shape(sub, member);
    if (result != CAD_OK) return result;
    try {
        std::vector<TopoDS_Shape> ancestors;
        result = collect_ancestors(source.shape, member, kind, ancestors);
        if (result != CAD_OK) return result;
        if (capacity < ancestors.size()) return fail(CAD_ERROR_BUFFER_TOO_SMALL, "ancestor output buffer is too small");
        if (!ancestors.empty() && output == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "ancestor output buffer must not be null");
        std::vector<cad_shape> inserted;
        inserted.reserve(ancestors.size());
        try {
            std::uint32_t index = 0;
            for (const auto& ancestor : ancestors) {
                cad_shape handle = 0;
                result = insert_shape(ancestor, &handle, naming::restrict_to(source.shape, *source.names, ancestor));
                if (result != CAD_OK) break;
                inserted.push_back(handle);
                output[index++] = handle;
            }
        } catch (...) {
            std::lock_guard lock(g_shapes_mutex);
            for (const auto handle : inserted) release_shape_locked(handle);
            throw;
        }
        if (result != CAD_OK) {
            std::lock_guard lock(g_shapes_mutex);
            for (const auto handle : inserted) release_shape_locked(handle);
        }
        return result;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_is_same(
    cad_shape first,
    cad_shape second,
    std::uint8_t* out_same) {
    clear_error();
    if (out_same == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_same must not be null");
    }
    *out_same = 0;

    TopoDS_Shape first_shape;
    const auto first_result = copy_shape(first, first_shape);
    if (first_result != CAD_OK) {
        return first_result;
    }
    TopoDS_Shape second_shape;
    const auto second_result = copy_shape(second, second_shape);
    if (second_result != CAD_OK) {
        return second_result;
    }
    *out_same = first_shape.IsSame(second_shape) ? 1u : 0u;
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_shape_distance(
    cad_shape first,
    cad_shape second,
    double* out_distance) {
    clear_error();
    if (out_distance == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_distance must not be null");
    }
    *out_distance = 0.0;

    TopoDS_Shape first_shape;
    const auto first_result = copy_shape(first, first_shape);
    if (first_result != CAD_OK) {
        return first_result;
    }
    TopoDS_Shape second_shape;
    const auto second_result = copy_shape(second, second_shape);
    if (second_result != CAD_OK) {
        return second_result;
    }
    try {
        BRepExtrema_DistShapeShape distance(first_shape, second_shape);
        if (!distance.IsDone() || distance.NbSolution() == 0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT could not measure the distance between the shapes");
        }
        const double value = distance.Value();
        if (!std::isfinite(value) || value < 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT distance is not finite");
        }
        *out_distance = value;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_shape_distance_witness(
    cad_shape first, cad_shape second, uint32_t solution_index,
    cad_distance_witness* out_witness) {
    clear_error();
    if (out_witness == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_witness must not be null");
    }
    *out_witness = {};
    TopoDS_Shape a, b;
    const auto first_result = copy_shape(first, a);
    if (first_result != CAD_OK) return first_result;
    const auto second_result = copy_shape(second, b);
    if (second_result != CAD_OK) return second_result;
    try {
        BRepExtrema_DistShapeShape query(a, b);
        if (!query.IsDone() || query.NbSolution() == 0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT could not locate a distance witness");
        }
        const double value = query.Value();
        if (!std::isfinite(value) || value < 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "OCCT distance is not finite");
        }
        out_witness->distance = value;
        if (value == 0.0) {
            if (solution_index != 0) return fail(CAD_ERROR_INVALID_ARGUMENT, "Distance witness index out of range");
            return CAD_OK;
        }
        const auto count = static_cast<uint32_t>(query.NbSolution());
        if (solution_index >= count) return fail(CAD_ERROR_INVALID_ARGUMENT, "Distance witness index out of range");
        const auto p = query.PointOnShape1(static_cast<int>(solution_index) + 1);
        const auto q = query.PointOnShape2(static_cast<int>(solution_index) + 1);
        out_witness->first = {p.X(), p.Y(), p.Z()};
        out_witness->second = {q.X(), q.Y(), q.Z()};
        out_witness->count = count;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    }
}

extern "C" CADKIT_API cad_result cad_face_surface_kind(
    cad_shape face,
    cad_surface_kind* out_kind) {
    clear_error();
    if (out_kind == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_kind must not be null");
    }
    *out_kind = CAD_SURFACE_UNKNOWN;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(face, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_FACE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a face");
    }

    try {
        TopLoc_Location location;
        const auto surface = BRep_Tool::Surface(TopoDS::Face(source), location);
        *out_kind = surface_kind_from_occt(surface);
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_face_center(
    cad_shape face,
    cad_vec3* out_center) {
    clear_error();
    if (out_center == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_center must not be null");
    }
    *out_center = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(face, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_FACE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a face");
    }

    try {
        GProp_GProps properties;
        BRepGProp::SurfaceProperties(source, properties);
        const auto center = properties.CentreOfMass();
        if (!std::isfinite(center.X()) || !std::isfinite(center.Y()) ||
            !std::isfinite(center.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face center is not finite");
        }
        *out_center = {center.X(), center.Y(), center.Z()};
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_face_area(
    cad_shape face,
    double* out_area) {
    clear_error();
    if (out_area == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_area must not be null");
    }
    *out_area = 0.0;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(face, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_FACE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a face");
    }

    try {
        GProp_GProps properties;
        BRepGProp::SurfaceProperties(source, properties);
        const auto area = properties.Mass();
        if (!std::isfinite(area) || area < 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face area is not finite");
        }
        *out_area = area;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_face_normal(
    cad_shape face,
    cad_vec3* out_normal) {
    clear_error();
    if (out_normal == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_normal must not be null");
    }
    *out_normal = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(face, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_FACE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a face");
    }

    try {
        const auto topo_face = TopoDS::Face(source);
        TopLoc_Location location;
        const auto surface = BRep_Tool::Surface(topo_face, location);
        if (surface.IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face has no surface");
        }

        double u_min = 0.0;
        double u_max = 0.0;
        double v_min = 0.0;
        double v_max = 0.0;
        BRepTools::UVBounds(topo_face, u_min, u_max, v_min, v_max);
        if (!std::isfinite(u_min) || !std::isfinite(u_max) ||
            !std::isfinite(v_min) || !std::isfinite(v_max)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face parameter bounds are not finite");
        }

        gp_Pnt point;
        gp_Vec derivative_u;
        gp_Vec derivative_v;
        surface->D1(
            u_min + (u_max - u_min) * 0.5,
            v_min + (v_max - v_min) * 0.5,
            point,
            derivative_u,
            derivative_v);
        derivative_u.Transform(location.Transformation());
        derivative_v.Transform(location.Transformation());
        auto normal = derivative_u.Crossed(derivative_v);
        if (normal.SquareMagnitude() <= 1e-30) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face normal is degenerate");
        }
        normal.Normalize();
        if (source.Orientation() == TopAbs_REVERSED) {
            normal.Reverse();
        }
        if (!std::isfinite(normal.X()) || !std::isfinite(normal.Y()) ||
            !std::isfinite(normal.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face normal is not finite");
        }
        *out_normal = {normal.X(), normal.Y(), normal.Z()};
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_edge_curve_kind(
    cad_shape edge,
    cad_curve_kind* out_kind) {
    clear_error();
    if (out_kind == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_kind must not be null");
    }
    *out_kind = CAD_CURVE_UNKNOWN;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(edge, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_EDGE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be an edge");
    }

    try {
        const BRepAdaptor_Curve curve(TopoDS::Edge(source));
        *out_kind = curve_kind_from_occt(curve.GetType());
        if ((curve.GetType() == GeomAbs_BSplineCurve && linear_two_pole_curve(curve.BSpline()))
            || (curve.GetType() == GeomAbs_BezierCurve && linear_two_pole_curve(curve.Bezier()))) {
            *out_kind = CAD_CURVE_LINE;
        }
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_edge_length(
    cad_shape edge,
    double* out_length) {
    clear_error();
    if (out_length == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_length must not be null");
    }
    *out_length = 0.0;

    TopoDS_Shape source;
    const auto copy_result = copy_shape(edge, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_EDGE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be an edge");
    }

    try {
        GProp_GProps properties;
        BRepGProp::LinearProperties(source, properties);
        const auto length = properties.Mass();
        if (!std::isfinite(length) || length < 0.0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge length is not finite");
        }
        *out_length = length;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

namespace {

cad_axis axis_from_occt(const gp_Ax3& position, double radius) {
    const auto& origin = position.Location();
    const auto& direction = position.Direction();
    const auto& reference = position.XDirection();
    return {{origin.X(), origin.Y(), origin.Z()},
        {direction.X(), direction.Y(), direction.Z()},
        {reference.X(), reference.Y(), reference.Z()}, radius};
}

cad_axis axis_from_occt(const gp_Ax2& position, double radius) {
    return axis_from_occt(gp_Ax3(position), radius);
}

bool axis_is_finite(const cad_axis& axis) {
    return std::isfinite(axis.origin.x) && std::isfinite(axis.origin.y) &&
        std::isfinite(axis.origin.z) && std::isfinite(axis.direction.x) &&
        std::isfinite(axis.direction.y) && std::isfinite(axis.direction.z) &&
        std::isfinite(axis.reference.x) && std::isfinite(axis.reference.y) &&
        std::isfinite(axis.reference.z) && std::isfinite(axis.radius);
}

}  // namespace

extern "C" CADKIT_API cad_result cad_face_axis(
    cad_shape face,
    cad_axis* out_axis) {
    clear_error();
    if (out_axis == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_axis must not be null");
    }
    *out_axis = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(face, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_FACE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a face");
    }

    try {
        const BRepAdaptor_Surface surface(TopoDS::Face(source));
        cad_axis axis {};
        switch (surface.GetType()) {
        case GeomAbs_Plane:
            axis = axis_from_occt(surface.Plane().Position(), 0.0);
            break;
        case GeomAbs_Cylinder: {
            const auto cylinder = surface.Cylinder();
            axis = axis_from_occt(cylinder.Position(), cylinder.Radius());
            break;
        }
        case GeomAbs_Cone: {
            const auto cone = surface.Cone();
            axis = axis_from_occt(cone.Position(), cone.RefRadius());
            break;
        }
        case GeomAbs_Sphere: {
            const auto sphere = surface.Sphere();
            axis = axis_from_occt(sphere.Position(), sphere.Radius());
            break;
        }
        case GeomAbs_Torus: {
            const auto torus = surface.Torus();
            axis = axis_from_occt(torus.Position(), torus.MajorRadius());
            break;
        }
        case GeomAbs_SurfaceOfRevolution: {
            const auto revolution = surface.AxeOfRevolution();
            axis = axis_from_occt(gp_Ax2(revolution.Location(), revolution.Direction()), 0.0);
            break;
        }
        default:
            return fail(CAD_ERROR_INVALID_ARGUMENT, "face has no axis");
        }
        if (!axis_is_finite(axis)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "face axis is not finite");
        }
        *out_axis = axis;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_edge_axis(
    cad_shape edge,
    cad_axis* out_axis) {
    clear_error();
    if (out_axis == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_axis must not be null");
    }
    *out_axis = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(edge, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_EDGE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be an edge");
    }

    try {
        const BRepAdaptor_Curve curve(TopoDS::Edge(source));
        cad_axis axis {};
        switch (curve.GetType()) {
        case GeomAbs_Circle: {
            const auto circle = curve.Circle();
            axis = axis_from_occt(circle.Position(), circle.Radius());
            break;
        }
        case GeomAbs_Ellipse: {
            const auto ellipse = curve.Ellipse();
            axis = axis_from_occt(ellipse.Position(), ellipse.MajorRadius());
            break;
        }
        default:
            return fail(CAD_ERROR_INVALID_ARGUMENT, "edge is not circular");
        }
        if (!axis_is_finite(axis)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge axis is not finite");
        }
        *out_axis = axis;
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_edge_tangent_at(
    cad_shape edge,
    double parameter,
    cad_vec3* out_tangent) {
    clear_error();
    if (out_tangent == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_tangent must not be null");
    }
    *out_tangent = {};
    if (!std::isfinite(parameter) || parameter < 0.0 || parameter > 1.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "edge parameter must be finite and in [0, 1]");
    }

    TopoDS_Shape source;
    const auto copy_result = copy_shape(edge, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_EDGE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be an edge");
    }

    try {
        const BRepAdaptor_Curve curve(TopoDS::Edge(source));
        const auto first = curve.FirstParameter();
        const auto last = curve.LastParameter();
        if (!std::isfinite(first) || !std::isfinite(last) || last < first) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge parameter range is invalid");
        }

        const auto value = first + (last - first) * parameter;
        gp_Pnt point;
        gp_Vec tangent;
        curve.D1(value, point, tangent);
        if (tangent.SquareMagnitude() <= 1e-30) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge tangent is degenerate");
        }
        tangent.Normalize();
        if (source.Orientation() == TopAbs_REVERSED) {
            tangent.Reverse();
        }
        if (!std::isfinite(tangent.X()) || !std::isfinite(tangent.Y()) ||
            !std::isfinite(tangent.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge tangent is not finite");
        }
        *out_tangent = {tangent.X(), tangent.Y(), tangent.Z()};
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_edge_position_at(
    cad_shape edge,
    double parameter,
    cad_vec3* out_position) {
    clear_error();
    if (out_position == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_position must not be null");
    }
    *out_position = {};
    if (!std::isfinite(parameter) || parameter < 0.0 || parameter > 1.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "edge parameter must be finite and in [0, 1]");
    }

    TopoDS_Shape source;
    const auto copy_result = copy_shape(edge, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_EDGE) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be an edge");
    }

    try {
        const BRepAdaptor_Curve curve(TopoDS::Edge(source));
        const auto first = curve.FirstParameter();
        const auto last = curve.LastParameter();
        if (!std::isfinite(first) || !std::isfinite(last) || last < first) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge parameter range is invalid");
        }
        const auto value = first + (last - first) * parameter;
        gp_Pnt point;
        curve.D0(value, point);
        if (!std::isfinite(point.X()) || !std::isfinite(point.Y()) ||
            !std::isfinite(point.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "edge position is not finite");
        }
        *out_position = {point.X(), point.Y(), point.Z()};
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_vertex_position(
    cad_shape vertex,
    cad_vec3* out_position) {
    clear_error();
    if (out_position == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_position must not be null");
    }
    *out_position = {};

    TopoDS_Shape source;
    const auto copy_result = copy_shape(vertex, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    if (source.ShapeType() != TopAbs_VERTEX) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape must be a vertex");
    }

    try {
        const auto point = BRep_Tool::Pnt(TopoDS::Vertex(source));
        if (!std::isfinite(point.X()) || !std::isfinite(point.Y()) ||
            !std::isfinite(point.Z())) {
            return fail(CAD_ERROR_OPERATION_FAILED, "vertex position is not finite");
        }
        *out_position = {point.X(), point.Y(), point.Z()};
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_operation_result_shape(
    cad_operation operation,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    TopoDS_Shape result;
    naming::ElementMapPtr names;
    const auto copy_result = copy_operation_result(operation, result, &names);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    return insert_shape(std::move(result), out_shape, std::move(names));
}

extern "C" CADKIT_API cad_result cad_operation_history_count(
    cad_operation operation,
    cad_history_relation relation,
    std::uint32_t* out_count) {
    clear_error();
    if (out_count == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_count must not be null");
    }
    *out_count = 0;

    std::lock_guard lock(g_operations_mutex);
    auto* entry = lookup_operation_locked(operation);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "operation handle is invalid or stale");
    }
    const auto* relations = history_relations(*entry->operation, relation);
    if (relations == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "history relation is invalid");
    }
    if (relations->size() > std::numeric_limits<std::uint32_t>::max()) {
        return fail(CAD_ERROR_OPERATION_FAILED, "history count exceeds 32-bit range");
    }
    *out_count = static_cast<std::uint32_t>(relations->size());
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_operation_history_source_at(
    cad_operation operation,
    cad_history_relation relation,
    std::uint32_t index,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    TopoDS_Shape source;
    const auto copy_result = copy_operation_history_shape(
        operation,
        relation,
        index,
        false,
        source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    return insert_shape(std::move(source), out_shape);
}

extern "C" CADKIT_API cad_result cad_operation_history_target_at(
    cad_operation operation,
    cad_history_relation relation,
    std::uint32_t index,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;

    TopoDS_Shape target;
    const auto copy_result = copy_operation_history_shape(
        operation,
        relation,
        index,
        true,
        target);
    if (copy_result != CAD_OK) {
        return copy_result;
    }
    return insert_shape(std::move(target), out_shape);
}

extern "C" CADKIT_API cad_result cad_shape_tessellate(
    cad_shape shape,
    const cad_mesh_options* options,
    cad_mesh* out_mesh) {
    clear_error();
    if (out_mesh == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_mesh must not be null");
    }
    *out_mesh = 0;

    const cad_mesh_options default_options{0.1, 0.5};
    const auto& effective_options = options == nullptr ? default_options : *options;
    if (!std::isfinite(effective_options.linear_deflection) ||
        !std::isfinite(effective_options.angular_deflection) ||
        effective_options.linear_deflection <= 0.0 ||
        effective_options.angular_deflection <= 0.0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mesh options must be finite and positive");
    }

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        MeshData mesh;
        const auto build_result = build_mesh(source, effective_options, mesh);
        if (build_result != CAD_OK) {
            return build_result;
        }
        return insert_mesh(std::move(mesh), out_mesh);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_mesh_vertex_count(
    cad_mesh mesh,
    std::uint32_t* out_count) {
    clear_error();
    return mesh_value_count(mesh, out_count, [](const MeshData& value) -> const auto& {
        return value.vertices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_index_count(
    cad_mesh mesh,
    std::uint32_t* out_count) {
    clear_error();
    return mesh_value_count(mesh, out_count, [](const MeshData& value) -> const auto& {
        return value.indices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_face_range_count(
    cad_mesh mesh,
    std::uint32_t* out_count) {
    clear_error();
    return mesh_value_count(mesh, out_count, [](const MeshData& value) -> const auto& {
        return value.face_ranges;
    });
}

extern "C" CADKIT_API cad_result cad_resource_counts_get(cad_resource_counts* out_counts) {
    clear_error();
    if (out_counts == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_counts must not be null");
    }
    *out_counts = {};
    {
        std::lock_guard lock(g_shapes_mutex);
        out_counts->shape_count = static_cast<std::uint32_t>(std::count_if(
            g_shapes.begin(), g_shapes.end(), [](const ShapeEntry& entry) {
                return entry.shape.has_value();
            }));
    }
    {
        std::lock_guard lock(g_meshes_mutex);
        out_counts->mesh_count = static_cast<std::uint32_t>(std::count_if(
            g_meshes.begin(), g_meshes.end(), [](const MeshEntry& entry) {
                return entry.mesh.has_value();
            }));
    }
    {
        std::lock_guard lock(g_operations_mutex);
        out_counts->operation_count = static_cast<std::uint32_t>(std::count_if(
            g_operations.begin(), g_operations.end(), [](const OperationEntry& entry) {
                return entry.operation.has_value();
            }));
    }
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_mesh_face_range_at(
    cad_mesh mesh,
    std::uint32_t index,
    cad_mesh_face_range* out_range) {
    clear_error();
    if (out_range == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_range must not be null");
    }
    *out_range = {};

    std::lock_guard lock(g_meshes_mutex);
    auto* entry = lookup_mesh_locked(mesh);
    if (entry == nullptr) {
        return fail(CAD_ERROR_INVALID_HANDLE, "mesh handle is invalid or stale");
    }
    if (index >= entry->mesh->face_ranges.size()) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "mesh face range index is out of range");
    }
    *out_range = entry->mesh->face_ranges[index];
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_mesh_copy_face_ranges(
    cad_mesh mesh,
    cad_mesh_face_range* output,
    std::uint32_t capacity) {
    clear_error();
    return copy_mesh_values(mesh, output, capacity, [](const MeshData& value) -> const auto& {
        return value.face_ranges;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_vertices(
    cad_mesh mesh,
    cad_vec3* output,
    std::uint32_t capacity) {
    clear_error();
    return copy_mesh_values(mesh, output, capacity, [](const MeshData& value) -> const auto& {
        return value.vertices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_normals(
    cad_mesh mesh,
    cad_vec3* output,
    std::uint32_t capacity) {
    clear_error();
    return copy_mesh_values(mesh, output, capacity, [](const MeshData& value) -> const auto& {
        return value.normals;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_indices(
    cad_mesh mesh,
    std::uint32_t* output,
    std::uint32_t capacity) {
    clear_error();
    return copy_mesh_values(mesh, output, capacity, [](const MeshData& value) -> const auto& {
        return value.indices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_vertices_bytes(
    cad_mesh mesh,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    return copy_mesh_bytes<cad_vec3>(mesh, output, byte_capacity, [](const MeshData& value) -> const auto& {
        return value.vertices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_normals_bytes(
    cad_mesh mesh,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    return copy_mesh_bytes<cad_vec3>(mesh, output, byte_capacity, [](const MeshData& value) -> const auto& {
        return value.normals;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_indices_bytes(
    cad_mesh mesh,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    return copy_mesh_bytes<std::uint32_t>(mesh, output, byte_capacity, [](const MeshData& value) -> const auto& {
        return value.indices;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_edge_segments_bytes(
    cad_mesh mesh,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    return copy_mesh_bytes<cad_vec3>(mesh, output, byte_capacity, [](const MeshData& value) -> const auto& {
        return value.edge_segment_endpoints;
    });
}

extern "C" CADKIT_API cad_result cad_mesh_copy_edge_ids_bytes(
    cad_mesh mesh,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    return copy_mesh_bytes<std::uint32_t>(mesh, output, byte_capacity, [](const MeshData& value) -> const auto& {
        return value.edge_segment_ids;
    });
}

extern "C" CADKIT_API void cad_shape_destroy(cad_shape shape) {
    clear_error();
    std::lock_guard lock(g_shapes_mutex);
    release_shape_locked(shape);
}

extern "C" CADKIT_API void cad_mesh_destroy(cad_mesh mesh) {
    clear_error();
    std::lock_guard lock(g_meshes_mutex);
    auto* entry = lookup_mesh_locked(mesh);
    if (entry == nullptr) {
        return;
    }

    const auto slot = static_cast<std::uint16_t>(mesh & kSlotMask);
    entry->mesh.reset();
    if (advance_generation(entry->generation)) {
        g_free_mesh_slots.push_back(slot);
    }
}

extern "C" CADKIT_API void cad_operation_destroy(cad_operation operation) {
    clear_error();
    std::lock_guard lock(g_operations_mutex);
    release_operation_locked(operation);
}

extern "C" CADKIT_API const char* cad_occt_version(void) {
    return OCC_VERSION_STRING_EXT;
}

extern "C" CADKIT_API const char* cad_last_error(void) {
    return g_last_error.c_str();
}


namespace {
struct ModelingFailure { cad_result code; std::string message; };
void require_model(bool condition, const char* message) {
    if (!condition) throw ModelingFailure{CAD_ERROR_INVALID_ARGUMENT, message};
}
TopoDS_Shape model_shape(cad_shape handle) {
    TopoDS_Shape shape;
    auto result = copy_shape(handle, shape);
    if (result != CAD_OK) throw ModelingFailure{result, g_last_error};
    return shape;
}
// Whether the shape behind `handle` is known to be valid; `mark_valid` records a check that passed.
bool shape_known_valid(cad_shape handle) {
    std::lock_guard lock(g_shapes_mutex);
    auto* entry = lookup_locked(handle);
    return entry != nullptr && entry->valid;
}

void mark_shape_valid(cad_shape handle) {
    std::lock_guard lock(g_shapes_mutex);
    if (auto* entry = lookup_locked(handle)) entry->valid = true;
}

naming::NamedShape model_named(cad_shape handle, bool need_names = true) {
    naming::NamedShape shape;
    auto result = copy_named_shape(handle, shape, need_names);
    if (result != CAD_OK) throw ModelingFailure{result, g_last_error};
    return shape;
}
gp_Pnt model_point(cad_vec3 p) {
    require_model(std::isfinite(p.x) && std::isfinite(p.y) && std::isfinite(p.z),
                  "coordinates must be finite");
    return gp_Pnt(p.x, p.y, p.z);
}
gp_Dir model_direction(cad_vec3 p) {
    auto point = model_point(p);
    require_model(point.SquareDistance(gp_Pnt(0, 0, 0)) > 1e-24, "direction must be nonzero");
    return gp_Dir(p.x, p.y, p.z);
}
TopoDS_Wire model_wire(cad_shape handle) {
    auto shape = model_shape(handle);
    require_model(shape.ShapeType() == TopAbs_WIRE, "expected a wire");
    return TopoDS::Wire(shape);
}
template<class F> cad_result model_guard(F action) {
    clear_error();
    try { return action(); }
    catch (const ModelingFailure& error) { return fail(error.code, error.message.c_str()); }
    catch (const Standard_Failure& error) { return fail_occt(CAD_ERROR_OPERATION_FAILED, error); }
    catch (const std::bad_alloc& error) { return fail(CAD_ERROR_OUT_OF_MEMORY, error); }
    catch (const std::exception& error) { return fail(CAD_ERROR_OPERATION_FAILED, error); }
    catch (...) { return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception"); }
}
// `names`, when given, is set by `action` (null: weak index names).
template<class F> cad_result model_output(cad_shape* output, F action, naming::ElementMapPtr* names = nullptr) {
    if (output) *output = 0;
    return model_guard([&]() {
        require_model(output != nullptr, "out_shape must not be null");
        TopoDS_Shape shape = action();
        if (shape.IsNull() || !BRepCheck_Analyzer(shape).IsValid())
            return fail(CAD_ERROR_OPERATION_FAILED, "modeling operation produced invalid topology");
        return insert_shape(shape, output, names ? *names : nullptr);
    });
}
}

namespace {
template<class F> cad_result model_record(cad_shape* output, cad_operation* history, F action,
                                          naming::ElementMapPtr* names = nullptr, bool already_valid = false) {
    if (output) *output = 0;
    if (history) *history = 0;
    return model_guard([&]() {
        require_model(output != nullptr || history != nullptr, "result output must not be null");
        OperationData data;
        auto shape = action(history ? &data : nullptr);
        if (shape.IsNull() || (!already_valid && !BRepCheck_Analyzer(shape).IsValid()))
            return fail(CAD_ERROR_OPERATION_FAILED, "modeling operation produced invalid topology");
        if (history) {
            data.result = shape;
            data.result_names = names ? *names : nullptr;
            return insert_operation(std::move(data), history);
        }
        return insert_shape(shape, output, names ? *names : nullptr, true);
    });
}
}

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
        // Subtraction handles either winding and validates hole containment.
        TopoDS_Shape result = face.Shape();
        for (uint32_t i = 0; i < count; ++i) {
            auto hole = model_wire(holes[i].shape);
            require_model(hole.Closed(), "hole wire must be closed");
            for (TopExp_Explorer explorer(result, TopAbs_WIRE); explorer.More(); explorer.Next()) {
                BRepExtrema_DistShapeShape distance(hole, explorer.Current());
                require_model(distance.IsDone() && distance.Value() > 1e-7,
                              "holes must not touch each other or the outer boundary");
            }
            BRepBuilderAPI_MakeFace hole_face(hole, true);
            require_model(hole_face.IsDone(), "hole must be planar");
            // Measure the uncovered hole itself, rather than subtracting two
            // large outer areas (which loses precision for small holes).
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

// ---- Planar regions, for slicing ---------------------------------------------------------------

namespace {
TopoDS_Compound planar_compound(const std::vector<TopoDS_Face>& faces) {
    TopoDS_Compound compound;
    BRep_Builder builder;
    builder.MakeCompound(compound);
    for (const auto& face : faces) builder.Add(compound, face);
    return compound;
}

// OCCT booleans treat a face as one side of a thin sheet: two faces on the same plane that look opposite
// ways have nothing in common. A region's faces all look along the plane normal's dominant axis, upwards.
TopoDS_Face looking_up(const TopoDS_Face& face) {
    BRepAdaptor_Surface surface(face);
    if (surface.GetType() != GeomAbs_Plane) return face;
    gp_Dir normal = surface.Plane().Axis().Direction();
    if (face.Orientation() == TopAbs_REVERSED) normal.Reverse();
    const double x = normal.X(), y = normal.Y(), z = normal.Z();
    const double dominant = std::abs(z) >= std::abs(x) && std::abs(z) >= std::abs(y) ? z : (std::abs(y) >= std::abs(x) ? y : x);
    return dominant < 0.0 ? TopoDS::Face(face.Reversed()) : face;
}

std::vector<TopoDS_Face> planar_faces(const TopoDS_Shape& shape) {
    std::vector<TopoDS_Face> faces;
    for (TopExp_Explorer explorer(shape, TopAbs_FACE); explorer.More(); explorer.Next())
        faces.push_back(looking_up(TopoDS::Face(explorer.Current())));
    return faces;
}

gp_Pln plane_of(const TopoDS_Face& face) {
    BRepAdaptor_Surface surface(face);
    require_model(surface.GetType() == GeomAbs_Plane, "slicing regions must be planar");
    return surface.Plane();
}

// Faces from closed wires in one plane: nesting decides which are islands (even depth) and which are holes.
std::vector<TopoDS_Face> faces_from_wires(const std::vector<TopoDS_Wire>& source, const gp_Pln& plane) {
    const auto count = source.size();
    // Every wire counter-clockwise about the plane's normal, so each bounds its inside: offsets keep the winding they
    // were given, and a section of a solid turned over winds the other way.
    std::vector<TopoDS_Wire> wires(source);
    std::vector<TopoDS_Face> bounded(count);
    std::vector<double> areas(count);
    std::vector<gp_Pnt> probes(count);
    for (std::size_t i = 0; i < count; ++i) {
        BRepBuilderAPI_MakeFace maker(plane, wires[i], true);
        require_model(maker.IsDone(), "an offset wire does not bound a face");
        bounded[i] = maker.Face();
        GProp_GProps properties;
        BRepGProp::SurfaceProperties(bounded[i], properties);
        if (properties.Mass() < 0.0) {
            wires[i] = TopoDS::Wire(wires[i].Reversed());
            BRepBuilderAPI_MakeFace turned(plane, wires[i], true);
            require_model(turned.IsDone(), "an offset wire does not bound a face");
            bounded[i] = turned.Face();
        }
        areas[i] = std::abs(properties.Mass());
        TopExp_Explorer vertex(wires[i], TopAbs_VERTEX);
        require_model(vertex.More(), "an offset wire has no vertices");
        probes[i] = BRep_Tool::Pnt(TopoDS::Vertex(vertex.Current()));
    }
    std::vector<int> depth(count, 0), parent(count, -1);
    for (std::size_t i = 0; i < count; ++i) {
        for (std::size_t j = 0; j < count; ++j) {
            if (i == j || areas[j] <= areas[i]) continue;
            BRepClass_FaceClassifier classifier(bounded[j], probes[i], 1e-7);
            if (classifier.State() != TopAbs_IN) continue;
            depth[i] += 1;
            if (parent[i] < 0 || areas[j] < areas[static_cast<std::size_t>(parent[i])]) parent[i] = static_cast<int>(j);
        }
    }
    std::vector<TopoDS_Face> result;
    for (std::size_t i = 0; i < count; ++i) {
        if (depth[i] % 2 != 0) continue;
        BRepBuilderAPI_MakeFace maker(plane, wires[i], true);
        for (std::size_t k = 0; k < count; ++k)
            if (depth[k] % 2 != 0 && parent[k] == static_cast<int>(i)) maker.Add(TopoDS::Wire(wires[k].Reversed()));
        // The wires are wound already (outer counter-clockwise, holes clockwise); ShapeFix's own orientation check
        // turns a correctly wound outer wire inside out when it alone bounds the face, so it is left off.
        ShapeFix_Face fixer(maker.Face());
        fixer.FixOrientationMode() = 0;
        fixer.Perform();
        result.push_back(looking_up(fixer.Face()));
    }
    return result;
}

// An empty region is a compound without faces, which the usual validity check of a result does not accept.
template<class F> cad_result planar_output(cad_shape* output, F action) {
    if (output) *output = 0;
    return model_guard([&]() {
        require_model(output != nullptr, "out_faces must not be null");
        return insert_shape(action(), output, nullptr);
    });
}

// Faces a, b (regions in one plane): 0 cut, 1 common, 2 fuse.
TopoDS_Shape planar_boolean_shapes(const TopoDS_Shape& first, const TopoDS_Shape& second, int operation) {
    const auto a = planar_compound(planar_faces(first)), b = planar_compound(planar_faces(second));
    TopoDS_Shape result;
    // Sections of one prism are the same region made twice, equal to within the tolerance of the shapes
    // they were cut from, so the boolean is told to take that tolerance for coincidence.
    auto run = [&](auto& op) {
        NCollection_List<TopoDS_Shape> arguments, tools;
        arguments.Append(a);
        tools.Append(b);
        op.SetArguments(arguments);
        op.SetTools(tools);
        op.SetFuzzyValue(1e-6);
        op.SetNonDestructive(true);
        op.Build();
        require_model(op.IsDone() && !op.HasErrors(), "planar boolean failed");
        return op.Shape();
    };
    if (operation == 0) { BRepAlgoAPI_Cut op; result = run(op); }
    else if (operation == 1) { BRepAlgoAPI_Common op; result = run(op); }
    else { BRepAlgoAPI_Fuse op; result = run(op); }
    auto faces = planar_faces(result);
    if (faces.empty()) return planar_compound(faces);
    ShapeUpgrade_UnifySameDomain unify(planar_compound(faces), true, true, false);
    unify.Build();
    return planar_compound(planar_faces(unify.Shape()));
}

TopoDS_Shape planar_boolean(cad_shape first, cad_shape second, int operation) {
    return planar_boolean_shapes(model_shape(first), model_shape(second), operation);
}

// One face with a single wire offset on its own. MakeOffset works from the medial axis of everything it is
// given, which crashes OCCT when two SEPARATE loops are concentric circles or arcs (eccentricity below about
// 1e-7, inward offsets, both joins): MAT2d_MiniPath::MinimumL1L2 skips the Extrema_ExtCC2d results when
// IsParallel(). https://github.com/Open-Cascade-SAS/OCCT/issues/1606. A face with a single wire never reaches
// that code, and rectangular frames do not crash, so a face is never offset with its holes: see `offset_face`.
// A region shrunk past its own width collapses, and OCCT says so by failing or by giving nothing: that is an empty
// result. A region grown cannot collapse, so there a failure is OCCT's, and it is reported rather than dropping a
// skirt, or a hole that the part's inset grows, without a word.
// Faces that may overlap fused into one region, pairwise, a tree deep rather than a chain long.
std::vector<TopoDS_Face> planar_union(const std::vector<TopoDS_Face>& faces) {
    if (faces.size() < 2) return faces;
    std::vector<TopoDS_Shape> level;
    for (const auto& face : faces) level.push_back(planar_compound({face}));
    while (level.size() > 1) {
        std::vector<TopoDS_Shape> next;
        for (std::size_t i = 0; i + 1 < level.size(); i += 2) next.push_back(planar_boolean_shapes(level[i], level[i + 1], 2));
        if (level.size() % 2 == 1) next.push_back(level.back());
        level = next;
    }
    return planar_faces(level[0]);
}

// The boundary of `face` swept by a disc of `radius`: a band along each line, an annular sector along each arc and a
// disc at each vertex, fused. A region grown by the radius is the region and this; shrunk, the region less this.
std::vector<TopoDS_Face> boundary_sweep(const TopoDS_Face& face, const gp_Pln& plane, double radius) {
    const gp_Dir up(0.0, 0.0, 1.0);
    std::vector<TopoDS_Face> pieces;
    auto bounded = [&](const TopoDS_Wire& wire) {
        BRepBuilderAPI_MakeFace maker(plane, wire, true);
        require_model(maker.IsDone(), "a swept boundary piece does not bound a face");
        pieces.push_back(looking_up(maker.Face()));
    };
    auto disc = [&](const gp_Pnt& centre, double r) {
        return BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(gp_Circ(gp_Ax2(centre, up), r)).Edge()).Wire();
    };
    auto band = [&](const gp_Pnt& a, const gp_Pnt& b) {
        const gp_Vec along(a, b);
        if (along.Magnitude() < 1e-12) return;
        const gp_Vec side = gp_Vec(up).Crossed(along).Normalized() * radius;
        BRepBuilderAPI_MakePolygon polygon(a.Translated(side), b.Translated(side), b.Translated(-side), a.Translated(-side), true);
        bounded(polygon.Wire());
        bounded(disc(a, radius));
    };
    auto arc = [&](const gp_Pnt& centre, double r, double start, double sweep) {
        const gp_Ax2 axes(centre, up, gp_Dir(1.0, 0.0, 0.0));
        const double low = std::min(start, start + sweep), high = std::max(start, start + sweep), inner = r - radius;
        const gp_Circ outer(axes, r + radius);
        if (high - low >= 2.0 * M_PI - 1e-12) {
            bounded(disc(centre, r + radius));
            if (inner > 1e-9) {
                // The full annulus: the outer disc less the inner one, taken apart again below.
                auto ring = planar_boolean_shapes(planar_compound({pieces.back()}),
                    planar_compound({looking_up(BRepBuilderAPI_MakeFace(plane, disc(centre, inner), true).Face())}), 0);
                pieces.pop_back();
                for (const auto& f : planar_faces(ring)) pieces.push_back(f);
            }
            return;
        }
        BRepBuilderAPI_MakeWire wire;
        const auto outerEdge = BRepBuilderAPI_MakeEdge(outer, low, high).Edge();
        const gp_Pnt outerLow = ElCLib::Value(low, outer), outerHigh = ElCLib::Value(high, outer);
        if (inner > 1e-9) {
            const gp_Circ in(axes, inner);
            const gp_Pnt innerLow = ElCLib::Value(low, in), innerHigh = ElCLib::Value(high, in);
            wire.Add(outerEdge);
            wire.Add(BRepBuilderAPI_MakeEdge(outerHigh, innerHigh).Edge());
            wire.Add(BRepBuilderAPI_MakeEdge(in, low, high).Edge());
            wire.Add(BRepBuilderAPI_MakeEdge(innerLow, outerLow).Edge());
        } else {
            wire.Add(BRepBuilderAPI_MakeEdge(centre, outerLow).Edge());
            wire.Add(outerEdge);
            wire.Add(BRepBuilderAPI_MakeEdge(outerHigh, centre).Edge());
        }
        require_model(wire.IsDone(), "an arc's swept sector could not be built");
        bounded(wire.Wire());
    };
    for (TopExp_Explorer edges(face, TopAbs_EDGE); edges.More(); edges.Next()) {
        const auto edge = TopoDS::Edge(edges.Current());
        BRepAdaptor_Curve curve(edge);
        const double first = curve.FirstParameter(), last = curve.LastParameter();
        if (curve.GetType() == GeomAbs_Line) {
            band(curve.Value(first), curve.Value(last));
        } else if (curve.GetType() == GeomAbs_Circle) {
            const gp_Circ circle = curve.Circle();
            const gp_Pnt centre = circle.Location(), begin = curve.Value(first);
            const double sweep = (last - first) * (circle.Axis().Direction().Z() > 0.0 ? 1.0 : -1.0);
            arc(centre, circle.Radius(), std::atan2(begin.Y() - centre.Y(), begin.X() - centre.X()), sweep);
            bounded(disc(begin, radius));
            bounded(disc(curve.Value(last), radius));
        } else {
            GCPnts_QuasiUniformDeflection sampler(curve, 1e-4);
            require_model(sampler.IsDone(), "a boundary curve could not be sampled");
            for (int i = 2; i <= sampler.NbPoints(); ++i) band(sampler.Value(i - 1), sampler.Value(i));
            bounded(disc(sampler.Value(sampler.NbPoints()), radius));
        }
    }
    return planar_union(pieces);
}

std::vector<TopoDS_Face> offset_simple(const TopoDS_Face& face, const gp_Pln& plane, double signed_distance) {
    const bool growing = signed_distance > 0.0;
    std::vector<TopoDS_Wire> wires;
    bool done = false;
    try {
        BRepOffsetAPI_MakeOffset offset(face, GeomAbs_Arc);
        offset.Perform(signed_distance);
        done = offset.IsDone() && !offset.Shape().IsNull();
        if (done)
            for (TopExp_Explorer explorer(offset.Shape(), TopAbs_WIRE); explorer.More(); explorer.Next())
                wires.push_back(TopoDS::Wire(explorer.Current()));
    } catch (const Standard_Failure&) {
        done = false;
    }
    if (done && (!wires.empty() || !growing)) return wires.empty() ? std::vector<TopoDS_Face>{} : faces_from_wires(wires, plane);
    // MakeOffset fails on some boundaries (short edges, notches closing at the offset); the swept boundary does not,
    // and tells a collapse (nothing left) from a failure.
    const auto sweep = boundary_sweep(face, plane, std::abs(signed_distance));
    return planar_faces(planar_boolean_shapes(planar_compound({face}), planar_compound(sweep), growing ? 2 : 0));
}

// `wire` with every circular edge about -Z rebuilt as the same arc about +Z. OCCT's planar offset (8.0.1) offsets
// arcs of a circle whose axis points down the wrong way, growing a region it is asked to shrink; sections of solids
// built along -Z have such circles.
TopoDS_Wire upward_arcs(const TopoDS_Wire& wire, const TopoDS_Face& face) {
    bool downward = false;
    for (TopExp_Explorer edges(wire, TopAbs_EDGE); edges.More(); edges.Next()) {
        BRepAdaptor_Curve curve(TopoDS::Edge(edges.Current()));
        if (curve.GetType() == GeomAbs_Circle && curve.Circle().Axis().Direction().Z() < 0.0) downward = true;
    }
    if (!downward) return wire;
    BRepBuilderAPI_MakeWire maker;
    for (BRepTools_WireExplorer explorer(wire, face); explorer.More(); explorer.Next()) {
        const auto edge = explorer.Current();
        BRepAdaptor_Curve curve(edge);
        if (curve.GetType() != GeomAbs_Circle || curve.Circle().Axis().Direction().Z() >= 0.0) {
            maker.Add(edge);
            continue;
        }
        const gp_Circ circle = curve.Circle();
        const bool reversed = edge.Orientation() == TopAbs_REVERSED;
        const double first = curve.FirstParameter(), last = curve.LastParameter();
        const gp_Pnt begin = curve.Value(reversed ? last : first), centre = circle.Location();
        // About -Z the parameter runs clockwise seen from above: forward edges turn clockwise, reversed ones not.
        const double sweep = reversed ? last - first : first - last;
        const double start = std::atan2(begin.Y() - centre.Y(), begin.X() - centre.X());
        const gp_Circ up(gp_Ax2(centre, gp_Dir(0.0, 0.0, 1.0), gp_Dir(1.0, 0.0, 0.0)), circle.Radius());
        if (sweep > 0.0) maker.Add(BRepBuilderAPI_MakeEdge(up, start, start + sweep).Edge());
        else maker.Add(TopoDS::Edge(BRepBuilderAPI_MakeEdge(up, start + sweep, start).Edge().Reversed()));
    }
    require_model(maker.IsDone(), "a boundary with downward arcs could not be rebuilt");
    return maker.Wire();
}

// A face grown by `distance` (negative shrinks). Its outer boundary and each hole are offset separately, the
// outer region one way and every hole region the other, and the holes are cut out of the outer result.
std::vector<TopoDS_Face> offset_face(const TopoDS_Face& face, double distance) {
    // Offsets are built on the plane the face looks along: a region's faces look up (`looking_up`), but a section of a
    // solid turned over lies on a surface whose own normal points down, and faces built on that would look down too.
    const auto surface = plane_of(face);
    gp_Dir normal = surface.Axis().Direction();
    if (face.Orientation() == TopAbs_REVERSED) normal.Reverse();
    const gp_Pln plane(surface.Location(), normal);
    const auto outer = BRepTools::OuterWire(face);
    auto region = [&](const TopoDS_Wire& boundary) {
        const auto wire = upward_arcs(boundary, face);
        BRepBuilderAPI_MakeFace maker(plane, wire, true);
        require_model(maker.IsDone(), "a boundary does not bound a face");
        return looking_up(maker.Face());
    };
    auto grown = planar_faces(planar_compound(offset_simple(region(outer), plane, distance)));
    if (grown.empty()) return {};
    std::vector<TopoDS_Face> holes;
    for (TopExp_Explorer wires(face, TopAbs_WIRE); wires.More(); wires.Next()) {
        const auto wire = TopoDS::Wire(wires.Current());
        if (wire.IsSame(outer)) continue;
        for (const auto& piece : offset_simple(region(wire), plane, -distance)) holes.push_back(piece);
    }
    if (holes.empty()) return grown;
    return planar_faces(planar_boolean_shapes(planar_compound(grown), planar_compound(holes), 0));
}
}  // namespace

extern "C" CADKIT_API cad_result cad_shape_section(cad_shape solid, cad_vec3 origin, cad_vec3 normal, cad_shape* output) {
    return planar_output(output, [&]() -> TopoDS_Shape {
        auto source = model_shape(solid);
        gp_Pln plane(model_point(origin), model_direction(normal));
        Bnd_Box box;
        BRepBndLib::Add(source, box);
        require_model(!box.IsVoid(), "cannot section an empty shape");
        // The cutter spans the shape's bounds as seen in the plane.
        double low_u = 1e300, high_u = -1e300, low_v = 1e300, high_v = -1e300;
        const gp_Pnt lower = box.CornerMin(), upper = box.CornerMax();
        for (int corner = 0; corner < 8; ++corner) {
            const gp_Pnt point((corner & 1) ? upper.X() : lower.X(), (corner & 2) ? upper.Y() : lower.Y(), (corner & 4) ? upper.Z() : lower.Z());
            const gp_Vec offset(plane.Location(), point);
            const double u = offset.Dot(gp_Vec(plane.Position().XDirection())), v = offset.Dot(gp_Vec(plane.Position().YDirection()));
            low_u = std::min(low_u, u); high_u = std::max(high_u, u);
            low_v = std::min(low_v, v); high_v = std::max(high_v, v);
        }
        const double margin = 1.0;
        BRepBuilderAPI_MakeFace cutter(plane, low_u - margin, high_u + margin, low_v - margin, high_v + margin);
        require_model(cutter.IsDone(), "section plane could not be built");
        BRepAlgoAPI_Common common(source, cutter.Face());
        require_model(common.IsDone(), "section failed");
        return planar_compound(planar_faces(common.Shape()));
    });
}

extern "C" CADKIT_API cad_result cad_planar_offset(cad_shape faces, double distance, cad_shape* output) {
    return planar_output(output, [&]() -> TopoDS_Shape {
        require_model(std::isfinite(distance), "offset must be finite");
        auto source = planar_faces(model_shape(faces));
        std::vector<TopoDS_Face> result;
        for (const auto& face : source) {
            if (std::abs(distance) < 1e-9) { result.push_back(face); continue; }
            for (const auto& produced : offset_face(face, distance)) result.push_back(produced);
        }
        // Faces grown apart can meet: one region again, since booleans take no overlapping faces in an operand.
        if (distance > 0.0) result = planar_union(result);
        return planar_compound(result);
    });
}

extern "C" CADKIT_API cad_result cad_planar_cut(cad_shape first, cad_shape second, cad_shape* output) {
    return planar_output(output, [&]() { return planar_boolean(first, second, 0); });
}
extern "C" CADKIT_API cad_result cad_planar_common(cad_shape first, cad_shape second, cad_shape* output) {
    return planar_output(output, [&]() { return planar_boolean(first, second, 1); });
}
extern "C" CADKIT_API cad_result cad_planar_fuse(cad_shape first, cad_shape second, cad_shape* output) {
    return planar_output(output, [&]() { return planar_boolean(first, second, 2); });
}

extern "C" CADKIT_API cad_result cad_planar_copy_boundary_bytes(
    cad_shape faces, double chord_tolerance, std::uint8_t* output, std::uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(byte_capacity != nullptr, "byte_capacity must not be null");
        require_model(std::isfinite(chord_tolerance) && chord_tolerance > 0.0, "chord tolerance must be positive");
        auto source = planar_faces(model_shape(faces));
        std::vector<double> records;
        double face_index = 0.0;
        for (const auto& face : source) {
            const auto plane = plane_of(face);
            require_model(std::abs(std::abs(plane.Axis().Direction().Z()) - 1.0) < 1e-9, "boundaries are read from horizontal planes");
            const auto outer = BRepTools::OuterWire(face);
            double wire_index = 0.0;
            for (TopExp_Explorer wires(face, TopAbs_WIRE); wires.More(); wires.Next()) {
                const auto wire = TopoDS::Wire(wires.Current());
                const double is_outer = wire.IsSame(outer) ? 1.0 : 0.0;
                auto line = [&](const gp_Pnt& a, const gp_Pnt& b) {
                    records.insert(records.end(), {face_index, wire_index, is_outer, 0.0, a.X(), a.Y(), a.Z(), b.X(), b.Y(), 0.0, 0.0, 0.0, 0.0, 0.0});
                };
                for (BRepTools_WireExplorer explorer(wire, face); explorer.More(); explorer.Next()) {
                    const auto edge = explorer.Current();
                    BRepAdaptor_Curve curve(edge);
                    const bool reversed = edge.Orientation() == TopAbs_REVERSED;
                    const double first = curve.FirstParameter(), last = curve.LastParameter();
                    const gp_Pnt begin = curve.Value(reversed ? last : first), finish = curve.Value(reversed ? first : last);
                    if (curve.GetType() == GeomAbs_Line) {
                        line(begin, finish);
                    } else if (curve.GetType() == GeomAbs_Circle) {
                        const gp_Circ circle = curve.Circle();
                        const gp_Pnt centre = circle.Location();
                        double sweep = (last - first) * (circle.Axis().Direction().Z() > 0.0 ? 1.0 : -1.0);
                        if (reversed) sweep = -sweep;
                        const double start = std::atan2(begin.Y() - centre.Y(), begin.X() - centre.X());
                        records.insert(records.end(), {face_index, wire_index, is_outer, 1.0, begin.X(), begin.Y(), begin.Z(),
                            finish.X(), finish.Y(), centre.X(), centre.Y(), circle.Radius(), start, sweep});
                    } else {
                        GCPnts_QuasiUniformDeflection sampler(curve, chord_tolerance);
                        require_model(sampler.IsDone(), "a boundary curve could not be sampled");
                        std::vector<gp_Pnt> points;
                        for (int i = 1; i <= sampler.NbPoints(); ++i) points.push_back(sampler.Value(i));
                        if (reversed) std::reverse(points.begin(), points.end());
                        for (std::size_t i = 1; i < points.size(); ++i) line(points[i - 1], points[i]);
                    }
                }
                wire_index += 1.0;
            }
            face_index += 1.0;
        }
        require_model(records.size() <= std::numeric_limits<std::uint32_t>::max() / sizeof(double), "boundary exceeds 32-bit range");
        const auto required = static_cast<std::uint32_t>(records.size() * sizeof(double));
        const auto capacity = *byte_capacity;
        *byte_capacity = required;
        if (capacity < required || (required != 0 && output == nullptr))
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "boundary output buffer is too small");
        if (required != 0) std::memcpy(output, records.data(), required);
        return CAD_OK;
    });
}

namespace {
bool element_kind(cad_shape_kind kind, naming::ElementKind& out_kind) {
    switch (kind) {
    case CAD_SHAPE_FACE: out_kind = naming::ElementKind::Face; return true;
    case CAD_SHAPE_EDGE: out_kind = naming::ElementKind::Edge; return true;
    case CAD_SHAPE_VERTEX: out_kind = naming::ElementKind::Vertex; return true;
    case CAD_SHAPE_SOLID: out_kind = naming::ElementKind::Solid; return true;
    default: return false;
    }
}
std::vector<std::string> split_lines(const std::string& text) {
    std::vector<std::string> lines;
    std::string current;
    for (char c : text) {
        if (c == '\n') { lines.push_back(current); current.clear(); }
        else current += c;
    }
    lines.push_back(current);
    return lines;
}
}  // namespace

extern "C" CADKIT_API cad_result cad_naming_scheme_version(uint32_t* out_version) {
    clear_error();
    if (out_version == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_version must not be null");
    *out_version = naming::kSchemeVersion;
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_shape_copy_element_names_bytes(
    cad_shape shape, cad_shape_kind kind, uint8_t* output, uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(byte_capacity != nullptr, "byte_capacity must not be null");
        naming::ElementKind element;
        require_model(element_kind(kind, element), "names exist for faces, edges, vertices and solids");
        auto named = model_named(shape);
        const auto text = naming::joined_names(named.shape, *named.names, element);
        require_model(text.size() <= std::numeric_limits<uint32_t>::max(), "names exceed 32-bit range");
        const auto required = static_cast<uint32_t>(text.size());
        const auto capacity = *byte_capacity;
        *byte_capacity = required;
        if (capacity < required || (required != 0 && output == nullptr))
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "name output buffer is too small");
        if (required != 0) std::memcpy(output, text.data(), required);
        return CAD_OK;
    });
}

extern "C" CADKIT_API cad_result cad_shape_seed_names(
    cad_shape shape, cad_shape_kind kind, const char* names, cad_shape* out_shape) {
    if (out_shape) *out_shape = 0;
    return model_guard([&]() {
        require_model(out_shape != nullptr && names != nullptr, "names and out_shape must not be null");
        naming::ElementKind element;
        require_model(element_kind(kind, element), "names exist for faces, edges, vertices and solids");
        auto named = model_named(shape);
        auto seeds = split_lines(names);
        naming::ShapeIndex index;
        TopExp::MapShapes(named.shape, kind == CAD_SHAPE_FACE ? TopAbs_FACE : kind == CAD_SHAPE_EDGE ? TopAbs_EDGE
            : kind == CAD_SHAPE_SOLID ? TopAbs_SOLID : TopAbs_VERTEX, index);
        require_model(seeds.size() == static_cast<std::size_t>(index.Extent()) || (index.Extent() == 0 && seeds.size() == 1 && seeds[0].empty()),
                      "seed names must give one line per subshape");
        if (index.Extent() == 0) seeds.clear();
        auto seeded = naming::seed(named.shape, *named.names, element, seeds);
        return insert_shape(named.shape, out_shape, std::move(seeded));
    });
}

extern "C" CADKIT_API cad_result cad_shape_stamp_names(
    cad_shape shape, const char* tag, const cad_shape_ref* inputs, uint32_t input_count, cad_shape* out_shape) {
    if (out_shape) *out_shape = 0;
    return model_guard([&]() {
        require_model(out_shape != nullptr && tag != nullptr && tag[0] != 0, "a tag and out_shape are required");
        require_model(input_count == 0 || inputs != nullptr, "inputs array is null");
        auto named = model_named(shape);
        std::vector<naming::NamedShape> sources;
        for (uint32_t i = 0; i < input_count; ++i) sources.push_back(model_named(inputs[i].shape));
        auto stamped = naming::stamp(named.shape, *named.names, tag, sources);
        return insert_shape(named.shape, out_shape, std::move(stamped));
    });
}

extern "C" CADKIT_API cad_result cad_element_name_match_bytes(
    const char* reference, const char* candidates, uint8_t* output, uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(reference != nullptr && candidates != nullptr && byte_capacity != nullptr,
                      "reference, candidates and byte_capacity must not be null");
        // One 16-byte record per candidate: uint32 grade, uint32 reserved, double overlap.
        std::vector<uint8_t> records;
        if (candidates[0] != 0) {
            for (const auto& candidate : split_lines(candidates)) {
                const auto match = naming::match_name(reference, candidate);
                const uint32_t grade = static_cast<uint32_t>(match.grade), reserved = 0;
                uint8_t record[16];
                std::memcpy(record, &grade, 4);
                std::memcpy(record + 4, &reserved, 4);
                std::memcpy(record + 8, &match.overlap, 8);
                records.insert(records.end(), record, record + 16);
            }
        }
        const auto required = static_cast<uint32_t>(records.size());
        const auto capacity = *byte_capacity;
        *byte_capacity = required;
        if (capacity < required || (required != 0 && output == nullptr))
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "match output buffer is too small");
        if (required != 0) std::memcpy(output, records.data(), required);
        return CAD_OK;
    });
}

extern "C" CADKIT_API cad_result cad_element_name_tag_bytes(const char* name, uint8_t* output, uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(name != nullptr && byte_capacity != nullptr, "name and byte_capacity must not be null");
        const auto tag = naming::creator_tag(name);
        const auto required = static_cast<uint32_t>(tag.size());
        const auto capacity = *byte_capacity;
        *byte_capacity = required;
        if (capacity < required || (required != 0 && output == nullptr))
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "tag output buffer is too small");
        if (required != 0) std::memcpy(output, tag.data(), required);
        return CAD_OK;
    });
}

namespace {
cad_result copy_text(const std::string& text, uint8_t* output, uint32_t* byte_capacity) {
    require_model(text.size() <= std::numeric_limits<uint32_t>::max(), "text exceeds 32-bit range");
    const auto required = static_cast<uint32_t>(text.size());
    const auto capacity = *byte_capacity;
    *byte_capacity = required;
    if (capacity < required || (required != 0 && output == nullptr))
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "text output buffer is too small");
    if (required != 0) std::memcpy(output, text.data(), required);
    return CAD_OK;
}
}  // namespace

extern "C" CADKIT_API cad_result cad_shape_copy_element_aliases_bytes(
    cad_shape shape, cad_shape_kind kind, uint8_t* output, uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(byte_capacity != nullptr, "byte_capacity must not be null");
        naming::ElementKind element;
        require_model(element_kind(kind, element), "names exist for faces, edges, vertices and solids");
        auto named = model_named(shape);
        std::string text;
        const auto& aliases = named.names->aliases(element);
        for (std::size_t index = 0; index < aliases.size(); ++index)
            for (const auto& alias : aliases[index]) text += std::to_string(index) + "\t" + alias + "\n";
        return copy_text(text, output, byte_capacity);
    });
}

extern "C" CADKIT_API cad_result cad_element_name_label_bytes(const char* name, uint8_t* output, uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(name != nullptr && byte_capacity != nullptr, "name and byte_capacity must not be null");
        return copy_text(naming::label(name), output, byte_capacity);
    });
}
