#pragma once

#include "feature_graph_common.hpp"
#include "naming.hpp"

#include <TopoDS_Shape.hxx>

#include <vector>

namespace cadkit {

// Evaluated B-Rep output, RAII-owned inside C++ until explicitly inserted into
// the handle table. Intermediate op shapes never leave the executor.
struct FeatureGraphOutput {
    TopoDS_Shape shape;
    cadkit_naming::ElementMapPtr names;
    cad_bounds bounds = {{0.0, 0.0, 0.0}, {0.0, 0.0, 0.0}};
    bool has_bounds = false;
    std::vector<cadkit_naming::NamedShape> exported;
};

// Abstract B-Rep backend executor interface for flat POD FeatureGraph batches.
class FeatureGraphExecutor {
public:
    virtual ~FeatureGraphExecutor() = default;
    virtual const char* backend_name() const = 0;
    virtual FeatureGraphStatus execute(const FeatureGraphRequest& request, FeatureGraphOutput& out) const = 0;
};

// Production OCCT B-Rep FeatureGraph batch executor.
// Keeps every intermediate TopoDS_Shape on the C++ stack/vector (RAII) so zero
// intermediate native handles are allocated or leaked across FFI.
class OcctFeatureGraphExecutor final : public FeatureGraphExecutor {
public:
    const char* backend_name() const override { return "occt"; }
    FeatureGraphStatus execute(const FeatureGraphRequest& request, FeatureGraphOutput& out) const override;
};

} // namespace cadkit
