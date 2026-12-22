#include "nativekit_scene.h"

#include "scene_internal.hpp"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <mutex>
#include <span>
#include <utility>
#include <vector>

namespace nkscene {

RuntimeRegistry &registry() {
    static RuntimeRegistry value;
    return value;
}

namespace {


std::shared_ptr<Scene> resolve_scene(nkscene_scene handle) {
    return registry().scenes.get(unpack_handle(handle));
}

std::shared_ptr<Transaction> resolve_transaction(nkscene_transaction handle) {
    return registry().transactions.get(unpack_handle(handle));
}

nkscene_result require_transaction(nkscene_transaction handle,
                                   std::shared_ptr<Transaction> &transaction) {
    transaction = resolve_transaction(handle);
    if (!transaction)
        return NKS_ERROR_INVALID_HANDLE;
    if (!transaction->active())
        return NKS_ERROR_INVALID_STATE;
    return NKS_OK;
}

LocalTransform from_public_transform(const nkscene_transform &transform) {
    LocalTransform result;
    std::copy(std::begin(transform.matrix), std::end(transform.matrix), result.matrix.begin());
    return result;
}

nkscene_result commit_transaction(nkscene_transaction transaction_handle,
                                  nkscene_change_set *out_changes) {
    if (out_changes)
        *out_changes = 0;
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<Transaction> transaction;
    const auto result = require_transaction(transaction_handle, transaction);
    if (result != NKS_OK)
        return result;

    ChangeSet changes;
    const auto commit_result = transaction->scene()->commit(*transaction, changes);
    if (commit_result != NKS_OK)
        return commit_result;

    if (out_changes) {
        auto change_set = std::make_shared<ChangeSet>(std::move(changes));
        const auto handle = state.change_sets.create(std::move(change_set));
        *out_changes = pack_handle(handle);
    }
    transaction->close();
    state.transactions.remove(unpack_handle(transaction_handle));
    return NKS_OK;
}

} // namespace


NKS_API std::shared_ptr<const SceneSnapshot>
resolve_snapshot_handle(nkscene_snapshot snapshot) noexcept {
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    return state.snapshots.get(unpack_handle(snapshot));
}

NKS_API std::shared_ptr<const ChangeSet>
resolve_change_set_handle(nkscene_change_set changes) noexcept {
    auto &state = registry();
    std::lock_guard lock(state.mutex);
    return state.change_sets.get(unpack_handle(changes));
}


} // namespace nkscene

extern "C" {

nkscene_result NKS_CALL nkscene_scene_create(nkscene_scene *out_scene) {
    if (!out_scene)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto scene = std::make_shared<nkscene::Scene>();
    const auto handle = state.scenes.create(std::move(scene));
    *out_scene = nkscene::pack_handle(handle);
    return NKS_OK;
}

void NKS_CALL nkscene_scene_destroy(nkscene_scene scene) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto scene_handle = nkscene::unpack_handle(scene);
    auto owner = state.scenes.get(scene_handle);
    if (!owner)
        return;
    std::vector<nkscene::RuntimeHandle> transactions;
    state.transactions.for_each([&](nkscene::RuntimeHandle handle,
                                    const std::shared_ptr<nkscene::Transaction> &transaction) {
        if (transaction->scene() == owner)
            transactions.push_back(handle);
    });
    for (const auto handle : transactions)
        state.transactions.remove(handle);
    state.scenes.remove(scene_handle);
}

nkscene_result NKS_CALL nkscene_transaction_begin(nkscene_scene scene,
                                                  nkscene_transaction *out_transaction) {
    if (!out_transaction)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    auto transaction = std::make_shared<nkscene::Transaction>(std::move(owner));
    const auto handle = state.transactions.create(std::move(transaction));
    *out_transaction = nkscene::pack_handle(handle);
    return NKS_OK;
}

void NKS_CALL nkscene_transaction_cancel(nkscene_transaction transaction) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    state.transactions.remove(nkscene::unpack_handle(transaction));
}

nkscene_result NKS_CALL nkscene_transaction_commit(nkscene_transaction transaction_handle) {
    return nkscene::commit_transaction(transaction_handle, nullptr);
}

nkscene_result NKS_CALL nkscene_transaction_commit_with_changes(
    nkscene_transaction transaction_handle, nkscene_change_set *out_changes) {
    if (!out_changes)
        return NKS_ERROR_INVALID_ARGUMENT;
    return nkscene::commit_transaction(transaction_handle, out_changes);
}

nkscene_result NKS_CALL nkscene_tx_create_node(nkscene_transaction handle,
                                                     nkscene_node_id *out_node) {
    if (!out_node)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    const auto id = transaction->scene()->reserve_node_id();
    transaction->add_create(id);
    out_node->value = id.value;
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_destroy_node(nkscene_transaction handle,
                                                      nkscene_node_id node) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    transaction->add_destroy({node.value});
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_set_parent(nkscene_transaction handle,
                                              nkscene_node_id node,
                                              nkscene_node_id parent) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    transaction->add_parent({node.value}, {parent.value});
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_set_transform(nkscene_transaction handle,
                                                 nkscene_node_id node,
                                                 const nkscene_transform *transform) {
    if (!transform)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    transaction->add_transform({node.value}, nkscene::from_public_transform(*transform));
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_set_transforms(nkscene_transaction handle,
                                                  const nkscene_transform_update *updates,
                                                  uint32_t update_count) {
    if (update_count != 0 && !updates)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    std::vector<nkscene::TransformUpdate> converted;
    converted.reserve(update_count);
    for (uint32_t index = 0; index < update_count; ++index) {
        converted.push_back({{updates[index].node.value},
                             nkscene::from_public_transform(updates[index].transform)});
    }
    transaction->add_transforms(std::span<const nkscene::TransformUpdate>{converted});
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_set_geometry(nkscene_transaction handle,
                                                nkscene_node_id node,
                                                nkscene_geometry_id geometry) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    transaction->add_geometry({node.value}, {geometry.value});
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_set_material(nkscene_transaction handle,
                                                nkscene_node_id node,
                                                nkscene_material_id material) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    transaction->add_material({node.value}, {material.value});
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_set_camera(nkscene_transaction handle,
                                              nkscene_node_id node,
                                              nkscene_camera_id camera) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    transaction->add_camera({node.value}, {camera.value});
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_set_light(nkscene_transaction handle,
                                             nkscene_node_id node,
                                             nkscene_light_id light) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    transaction->add_light({node.value}, {light.value});
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_set_visibility(nkscene_transaction handle,
                                                  nkscene_node_id node,
                                                  uint32_t visible) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    transaction->add_visibility({node.value}, visible != 0);
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_set_source_entity(nkscene_transaction handle,
                                                     nkscene_node_id node,
                                                     nkscene_entity_id source) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    transaction->add_source_entity({node.value}, {source.value});
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_set_name(nkscene_transaction handle,
                                            nkscene_node_id node, const char *name) {
    if (!name)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    transaction->add_name({node.value}, name);
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_tx_set_entity_name(nkscene_transaction handle,
                                                   nkscene_entity_id entity, const char *name) {
    if (!entity.value || !name)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    std::shared_ptr<nkscene::Transaction> transaction;
    const auto result = nkscene::require_transaction(handle, transaction);
    if (result != NKS_OK)
        return result;
    transaction->add_entity_name({entity.value}, name);
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_scene_snapshot(nkscene_scene scene,
                                               nkscene_snapshot *out_snapshot) {
    if (!out_snapshot)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_snapshot = 0;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    auto owner = state.scenes.get(nkscene::unpack_handle(scene));
    if (!owner)
        return NKS_ERROR_INVALID_HANDLE;
    auto snapshot = std::make_shared<nkscene::SceneSnapshot>(owner->snapshot());
    const auto handle = state.snapshots.create(std::move(snapshot));
    *out_snapshot = nkscene::pack_handle(handle);
    return NKS_OK;
}

void NKS_CALL nkscene_snapshot_destroy(nkscene_snapshot snapshot) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    state.snapshots.remove(nkscene::unpack_handle(snapshot));
}

nkscene_result NKS_CALL nkscene_snapshot_get_revision(nkscene_snapshot snapshot,
                                                      uint64_t *out_revision) {
    if (!out_revision)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    *out_revision = value->revision();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_snapshot_get_node_count(nkscene_snapshot snapshot,
                                                              uint64_t *out_count) {
    if (!out_count)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    *out_count = value->nodes().size();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_snapshot_get_node(
    nkscene_snapshot snapshot, uint64_t index, nkscene_snapshot_node *out_node) {
    if (!out_node)
        return NKS_ERROR_INVALID_ARGUMENT;
    if (out_node->struct_size < sizeof(nkscene_snapshot_node))
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    const auto nodes = value->nodes();
    if (index >= nodes.size())
        return NKS_ERROR_INVALID_ARGUMENT;
    nkscene::copy_snapshot_node(nodes[static_cast<std::size_t>(index)],
                                      *out_node);
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_snapshot_find_node(
    nkscene_snapshot snapshot, nkscene_node_id node,
    nkscene_snapshot_node *out_node) {
    if (!out_node || out_node->struct_size < sizeof(nkscene_snapshot_node))
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    const auto *found = value->find_node({node.value});
    if (!found)
        return NKS_ERROR_STALE_ID;
    nkscene::copy_snapshot_node(*found, *out_node);
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_snapshot_get_node_page(
    nkscene_snapshot snapshot, uint64_t start_index, nkscene_snapshot_node_page *out_page) {
    if (!out_page || out_page->struct_size < sizeof(nkscene_snapshot_node_page))
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    const auto nodes = value->nodes();
    out_page->start_index = start_index;
    if (start_index >= nodes.size()) {
        out_page->count = 0;
        return NKS_OK;
    }
    const auto remaining = nodes.size() - static_cast<std::size_t>(start_index);
    const auto count =
        std::min<std::size_t>(remaining, NKS_SCENE_SNAPSHOT_NODE_PAGE_CAPACITY);
    out_page->count = static_cast<uint32_t>(count);
    for (std::size_t index = 0; index < count; ++index)
        nkscene::copy_snapshot_node(
            nodes[static_cast<std::size_t>(start_index) + index],
            out_page->nodes[index]);
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_snapshot_get_child_node_count(nkscene_snapshot snapshot,
                                                                    nkscene_node_id parent,
                                                                    uint64_t *out_count) {
    if (!out_count)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    *out_count = value->children({parent.value}).size();
    return NKS_OK;
}

nkscene_result NKS_CALL
nkscene_snapshot_get_child_node(nkscene_snapshot snapshot, nkscene_node_id parent,
                                      uint64_t index, nkscene_node_id *out_node) {
    if (!out_node)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    const auto children = value->children({parent.value});
    if (index >= children.size())
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_node = {children[static_cast<std::size_t>(index)].value};
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_snapshot_get_source_node_count(nkscene_snapshot snapshot,
                                                                     nkscene_entity_id source,
                                                                     uint64_t *out_count) {
    if (!out_count)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    *out_count = value->nodes_for_source({source.value}).size();
    return NKS_OK;
}

nkscene_result NKS_CALL
nkscene_snapshot_get_source_node(nkscene_snapshot snapshot, nkscene_entity_id source,
                                       uint64_t index, nkscene_node_id *out_node) {
    if (!out_node)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    const auto nodes = value->nodes_for_source({source.value});
    if (index >= nodes.size())
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_node = {nodes[static_cast<std::size_t>(index)].value};
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_snapshot_get_name(nkscene_snapshot snapshot,
                                                  nkscene_node_id node,
                                                  const char **out_name) {
    if (!out_name)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_name = nullptr;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    const auto *info = value->find({node.value});
    if (!info)
        return NKS_ERROR_STALE_ID;
    *out_name = info->name.c_str();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_snapshot_get_entity_name(nkscene_snapshot snapshot,
                                                         nkscene_entity_id entity,
                                                         const char **out_name) {
    if (!out_name || !entity.value)
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_name = nullptr;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    const auto name = value->entity_name({entity.value});
    *out_name = name.empty() ? "" : name.data();
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_snapshot_get_geometry_node_count(nkscene_snapshot snapshot,
                                                                       nkscene_geometry_id geometry,
                                                                       uint64_t *out_count) {
    if (!out_count)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    *out_count = value->nodes_for_geometry({geometry.value}).size();
    return NKS_OK;
}

nkscene_result NKS_CALL
nkscene_snapshot_get_geometry_node(nkscene_snapshot snapshot, nkscene_geometry_id geometry,
                                         uint64_t index, nkscene_node_id *out_node) {
    if (!out_node)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    const auto nodes = value->nodes_for_geometry({geometry.value});
    if (index >= nodes.size())
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_node = {nodes[static_cast<std::size_t>(index)].value};
    return NKS_OK;
}

nkscene_result NKS_CALL nkscene_snapshot_get_material_node_count(nkscene_snapshot snapshot,
                                                                       nkscene_material_id material,
                                                                       uint64_t *out_count) {
    if (!out_count)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    *out_count = value->nodes_for_material({material.value}).size();
    return NKS_OK;
}

nkscene_result NKS_CALL
nkscene_snapshot_get_material_node(nkscene_snapshot snapshot, nkscene_material_id material,
                                         uint64_t index, nkscene_node_id *out_node) {
    if (!out_node)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.snapshots.get(nkscene::unpack_handle(snapshot));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    const auto nodes = value->nodes_for_material({material.value});
    if (index >= nodes.size())
        return NKS_ERROR_INVALID_ARGUMENT;
    *out_node = {nodes[static_cast<std::size_t>(index)].value};
    return NKS_OK;
}

void NKS_CALL nkscene_change_set_destroy(nkscene_change_set changes) {
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    state.change_sets.remove(nkscene::unpack_handle(changes));
}

nkscene_result NKS_CALL nkscene_change_set_get_revision(nkscene_change_set changes,
                                                        uint64_t *out_revision) {
    if (!out_revision)
        return NKS_ERROR_INVALID_ARGUMENT;
    auto &state = nkscene::registry();
    std::lock_guard lock(state.mutex);
    const auto value = state.change_sets.get(nkscene::unpack_handle(changes));
    if (!value)
        return NKS_ERROR_INVALID_HANDLE;
    *out_revision = value->scene_revision;
    return NKS_OK;
}


} // extern "C"
