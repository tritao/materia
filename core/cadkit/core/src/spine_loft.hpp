// The pipe that carries a loft's sections along a spine, for the FeatureGraph op and the modeling API.
#pragma once

#include "cadkit.h"

#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <TopoDS_Wire.hxx>

#include <memory>
#include <vector>

namespace cadkit_internal {

// Carries `sections` along the smooth curve through `points` and closes the ends. Sections in parallel planes stay
// parallel on the way; others turn with the curve. On failure `out_pipe` is null and the
// result says why; otherwise it is null.
const char* build_spine_loft(
    const std::vector<cad_vec3>& points,
    const std::vector<TopoDS_Wire>& sections,
    std::unique_ptr<BRepOffsetAPI_MakePipeShell>& out_pipe);

} // namespace cadkit_internal
