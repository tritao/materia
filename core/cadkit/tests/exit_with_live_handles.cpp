// Regression test: exiting with live OCCT shapes, meshes, sketches, and
// feature-graph batches must not crash during static-destruction teardown.
#include "cadkit.h"

#include <cassert>
#include <cstdint>

int main() {
    // 1. Live OCCT box shape + tessellated mesh.
    cad_shape box = 0;
    assert(cad_box(20.0, 15.0, 10.0, &box) == CAD_OK && box != 0);

    cad_mesh_options mesh_opts{};
    mesh_opts.linear_deflection = 0.2;
    mesh_opts.angular_deflection = 0.5;
    cad_mesh mesh = 0;
    assert(cad_shape_tessellate(box, &mesh_opts, &mesh) == CAD_OK && mesh != 0);

    // 2. Live 2D sketch handle.
    const cad_sketch_curve circle{CAD_SKETCH_CIRCLE, 0, 0.0, 0.0, 5.0, 0.0, 0.0, 0.0, 0.0};
    cad_sketch sketch = 0;
    assert(cad_sketch_create(&circle, 1, 0.0, &sketch) == CAD_OK && sketch != 0);

    // 3. Live feature-graph batch handle.
    cad_feature_op op{};
    op.opcode = CAD_FEATURE_OP_BOX;
    op.target = CAD_FEATURE_OP_NO_INPUT;
    op.tool = CAD_FEATURE_OP_NO_INPUT;
    op.a = {0.0, 0.0, 0.0};
    op.b = {10.0, 10.0, 5.0};
    cad_feature_batch batch = 0;
    assert(cad_feature_graph_execute_batch(&op, 1, "box", 0, 0, nullptr, 0, &batch) == CAD_OK && batch != 0);

    // Intentionally leave `box`, `mesh`, `sketch`, and `batch` alive at process exit.
    return 0;
}
