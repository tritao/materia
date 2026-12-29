// FeatureGraph ops that edit the faces of an existing solid, imported or not.
#pragma once

#include "cadkit_internal.hpp"
#include "feature_graph_executor.hpp"

#include <BRepFilletAPI_MakeFillet.hxx>
#include <TopoDS_Edge.hxx>

#include <cstdint>
#include <vector>

namespace cadkit_internal::feature_graph_ops {

cadkit::FeatureGraphStatus run_delete_face_op(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    const naming::NamedShape& source,
    bool unnamed,
    naming::NamedShape& out_result);

cadkit::FeatureGraphStatus run_offset_face_op(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    const naming::NamedShape& source,
    bool unnamed,
    naming::NamedShape& out_result);

cadkit::FeatureGraphStatus run_full_round_op(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const cad_feature_op& op,
    const naming::NamedShape& source,
    bool unnamed,
    naming::NamedShape& out_result);

// Gives the tangent chains `fillet` holds the radii of `law`, (u, radius) by length from the end with the smaller x,
// then y, then z.
cadkit::FeatureGraphStatus apply_radius_law(
    std::uint32_t op_index,
    const cad_feature_op& op,
    const std::vector<cad_vec2>& law,
    BRepFilletAPI_MakeFillet& fillet);

} // namespace cadkit_internal::feature_graph_ops
