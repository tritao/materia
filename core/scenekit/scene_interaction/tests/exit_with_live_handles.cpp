// Regression test: exiting with live scene, transaction, change-set, snapshot,
// render plan, render spatial-index, and interaction handles across SceneKit's
// shared libraries must not crash during static-destruction teardown.
#include "nativekit_scene.h"
#include "nativekit_scene_interaction.h"
#include "nativekit_scene_render.h"

#include <cassert>

int main() {
    nkscene_scene scene = 0;
    assert(nkscene_scene_create(&scene) == NKS_OK && scene != 0);

    nkscene_transaction committed_tx = 0;
    assert(nkscene_transaction_begin(scene, &committed_tx) == NKS_OK && committed_tx != 0);
    nkscene_node_id node{};
    assert(nkscene_tx_create_node(committed_tx, &node) == NKS_OK && node.value != 0);
    nkscene_change_set changes = 0;
    assert(nkscene_transaction_commit_with_changes(committed_tx, &changes) == NKS_OK && changes != 0);

    nkscene_transaction open_tx = 0;
    assert(nkscene_transaction_begin(scene, &open_tx) == NKS_OK && open_tx != 0);

    nkscene_snapshot snapshot = 0;
    assert(nkscene_scene_snapshot(scene, &snapshot) == NKS_OK && snapshot != 0);

    nkscene_render_plan plan = 0;
    assert(nkscene_render_plan_compile(snapshot, nullptr, &plan) == NKS_OK && plan != 0);

    nkscene_render_spatial_index index = 0;
    assert(nkscene_render_spatial_index_create(snapshot, &index) == NKS_OK && index != 0);

    nkscene_interaction interaction = 0;
    assert(nkscene_interaction_create(&interaction) == NKS_OK && interaction != 0);
    assert(nkscene_interaction_select(interaction, node, NKS_INTERACTION_SELECTION_REPLACE) == NKS_OK);

    // Intentionally leave all handles alive at process exit.
    return 0;
}
