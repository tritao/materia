#pragma once

#include "stock.hpp"

#include <string>

namespace stockkit {

/**
 * Fills a dexel grid from a closed, outward-oriented triangle mesh. Each ray
 * is tested against each triangle's projection with exact orientation
 * predicates and a tie rule under which, of two triangles sharing an edge or
 * vertex, exactly one claims a ray through it; material is where the
 * winding number along the ray is positive. Grids along X and Y cast the
 * mesh with its coordinates permuted so that the ray runs along the third.
 */
bool cast_mesh(DexelGrid &grid, const double *positions, uint32_t position_count,
    const uint32_t *indices, uint32_t index_count, std::string &error);

/** Conservative interior certificate for a closed segment on one ray.
 * Projection ownership uses exact orientation predicates. Plane depths use
 * outward-rounded interval arithmetic; slivers/uncertain crossings refuse
 * instead of borrowing cast_mesh's approximate-height fallback. */
bool certify_mesh_segment(const double *positions, const uint32_t *indices, uint32_t index_count,
    uint32_t axis, const double point[3], double low, double high);

} // namespace stockkit
