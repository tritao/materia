#pragma once

#include "cadkit_internal.hpp"
#include "feature_graph_executor.hpp"

#include <TopoDS_Shape.hxx>

#include <cstdint>
#include <string>
#include <vector>

namespace cadkit_internal::feature_graph_ops {

bool has_any_solid(const TopoDS_Shape& shape);
bool compute_bounds(const TopoDS_Shape& shape, cad_bounds& out_bounds);

cadkit::FeatureGraphStatus execute_occt_op(
    std::uint32_t op_index,
    const cadkit::FeatureGraphRequest& request,
    const std::vector<std::uint64_t>& loop_offsets,
    const std::string& tag,
    bool unnamed,
    const std::vector<naming::NamedShape>& results,
    std::vector<bool>& consumed,
    naming::NamedShape& out_produced);

} // namespace cadkit_internal::feature_graph_ops
