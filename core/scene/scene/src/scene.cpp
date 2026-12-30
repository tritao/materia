#include "nativekit_scene.h"

#include "scene_internal.hpp"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <memory>
#include <span>
#include <type_traits>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace nkscene {
namespace {

std::atomic<std::uint64_t> next_scene_id{1};

bool transform_equal(const LocalTransform &lhs, const LocalTransform &rhs) noexcept {
    return lhs.matrix == rhs.matrix;
}

LocalTransform multiply(const LocalTransform &lhs, const LocalTransform &rhs) noexcept {
    LocalTransform result{};
    for (std::size_t column = 0; column < 4; ++column) {
        for (std::size_t row = 0; row < 4; ++row) {
            result.matrix[column * 4 + row] = lhs.matrix[row] * rhs.matrix[column * 4] +
                                              lhs.matrix[4 + row] * rhs.matrix[column * 4 + 1] +
                                              lhs.matrix[8 + row] * rhs.matrix[column * 4 + 2] +
                                              lhs.matrix[12 + row] * rhs.matrix[column * 4 + 3];
        }
    }
    return result;
}

std::array<float, 3> transform_point(const LocalTransform &transform,
                                     const std::array<float, 3> &point) noexcept {
    return {transform.matrix[0] * point[0] + transform.matrix[4] * point[1] +
                transform.matrix[8] * point[2] + transform.matrix[12],
            transform.matrix[1] * point[0] + transform.matrix[5] * point[1] +
                transform.matrix[9] * point[2] + transform.matrix[13],
            transform.matrix[2] * point[0] + transform.matrix[6] * point[1] +
                transform.matrix[10] * point[2] + transform.matrix[14]};
}

Bounds transformed_bounds(const Bounds &local, const LocalTransform &transform) noexcept {
    Bounds result;
    result.valid = local.valid;
    if (!local.valid)
        return result;
    result.minimum.fill(std::numeric_limits<float>::infinity());
    result.maximum.fill(-std::numeric_limits<float>::infinity());
    for (int x = 0; x < 2; ++x) {
        for (int y = 0; y < 2; ++y) {
            for (int z = 0; z < 2; ++z) {
                const std::array<float, 3> point{x ? local.maximum[0] : local.minimum[0],
                                                 y ? local.maximum[1] : local.minimum[1],
                                                 z ? local.maximum[2] : local.minimum[2]};
                const auto transformed = transform_point(transform, point);
                for (int axis = 0; axis < 3; ++axis) {
                    result.minimum[axis] = std::min(result.minimum[axis], transformed[axis]);
                    result.maximum[axis] = std::max(result.maximum[axis], transformed[axis]);
                }
            }
        }
    }
    return result;
}

template <class Resource> struct ResourceCollector {
    std::vector<Resource> &resources;

    template <class Id> void operator()(Id, const Resource &resource) const {
        resources.push_back(resource);
    }
};

template <class Resource> struct ResourceIdLess {
    bool operator()(const Resource &lhs, const Resource &rhs) const {
        return lhs.id.value < rhs.id.value;
    }
};

template <class Store, class Resource>
void append_resources(const Store &store, std::vector<Resource> &resources) {
    store.for_each(ResourceCollector<Resource>{resources});
    std::sort(resources.begin(), resources.end(), ResourceIdLess<Resource>{});
}

} // namespace

void Scene::recompute_world_transforms(ChangeSet &changes, const TransactionOverlay &overlay) {
    struct PendingNode {
        NodeId id;
        NodeHandle handle;
    };
    const auto handle_for = [&](NodeId id) {
        const auto found = overlay.indices.find(id);
        return found == overlay.indices.end() ? nodes.resolve(id)
                                              : overlay.entries[found->second].handle;
    };
    std::unordered_map<NodeId, NodeHandle> dirty;
    std::vector<PendingNode> pending;
    for (const auto &change : changes.changes) {
        if (has_domain(change.domains, ChangeDomain::Destroyed)) {
            continue;
        }
        if (has_domain(change.domains, ChangeDomain::Created) ||
            has_domain(change.domains, ChangeDomain::Transform) ||
            has_domain(change.domains, ChangeDomain::Hierarchy) ||
            has_domain(change.domains, ChangeDomain::Geometry)) {
            const auto handle = handle_for(change.node);
            if (handle.valid())
                pending.push_back({change.node, handle});
        }
    }
    while (!pending.empty()) {
        const auto current = pending.back();
        pending.pop_back();
        if (!dirty.emplace(current.id, current.handle).second)
            continue;
        hierarchy.for_each_child(current.handle, [&](NodeId child, NodeHandle handle) {
            pending.push_back({child, handle});
        });
    }

    std::vector<PendingNode> roots;
    roots.reserve(dirty.size());
    for (const auto &[id, handle] : dirty) {
        const auto parent = hierarchy.parent_handle(handle);
        const auto parent_id = nodes.id(parent);
        if (!parent.valid() || !dirty.contains(parent_id))
            roots.push_back({id, handle});
    }
    std::vector<PendingNode> stack;
    for (const auto root : roots) {
        stack.push_back(root);
        while (!stack.empty()) {
            const auto current = stack.back();
            stack.pop_back();
            const auto *local = local_transforms.find(current.handle);
            if (!local)
                continue;
            LocalTransform world = *local;
            const auto parent = hierarchy.parent_handle(current.handle);
            if (parent.valid()) {
                if (const auto *parent_world = world_transforms_.find(parent))
                    world = multiply(parent_world->transform, *local);
            }
            world_transforms_.insert_or_assign(current.handle,
                                               WorldTransform{world, revisions.scene + 1});
            ++changes.stats.dirty_world_transforms;
            changes.world_transform_nodes.push_back(current.id);
            if (const auto *geometry = geometry_refs.find(current.handle)) {
                const auto *resource = geometries.find(geometry->id);
                if (resource && resource->bounds.valid) {
                    bounds.insert_or_assign(current.handle,
                                            transformed_bounds(resource->bounds, world));
                    ++changes.stats.dirty_bounds;
                } else {
                    bounds.erase(current.handle);
                }
            } else {
                bounds.erase(current.handle);
            }
            hierarchy.for_each_child(current.handle,
                                     [&](NodeId child, NodeHandle handle) {
                                         if (dirty.contains(child))
                                             stack.push_back({child, handle});
                                     });
        }
    }
}

Scene::Scene()
    : hierarchy(nodes),
      scene_id_(next_scene_id.fetch_add(1, std::memory_order_relaxed)) {
    publish_state(nullptr, {});
}

GeometryId Scene::create_geometry() {
    const auto id = reserve_geometry_id();
    geometries.create(id);
    publish_state(nullptr, {});
    return id;
}

MaterialId Scene::create_material() {
    const auto id = reserve_material_id();
    materials.create(id);
    publish_state(nullptr, {});
    return id;
}

void Scene::destroy_geometry(GeometryId id) noexcept {
    if (geometries.destroy(id))
        publish();
}

void Scene::destroy_material(MaterialId id) noexcept {
    if (materials.destroy(id))
        publish_state(nullptr, {});
}

void Scene::refresh_geometry_bounds(
    ChangeSet &changes, std::unordered_map<NodeId, std::size_t> &change_indices) {
    const auto published = published_.load(std::memory_order_acquire);
    std::vector<GeometryId> changed_geometries;
    geometries.changes_since(published ? published->geometry_store_revision : 0,
                             changed_geometries);
    if (changed_geometries.empty())
        return;

    const std::unordered_set<GeometryId> changed(changed_geometries.begin(),
                                                  changed_geometries.end());
    nodes.for_each([&](NodeId id, NodeHandle handle) {
        const auto *reference = geometry_refs.find(handle);
        if (!reference || !changed.contains(reference->id))
            return;

        Bounds next;
        const auto *resource = geometries.find(reference->id);
        const auto *world = world_transforms_.find(handle);
        if (resource && resource->bounds.valid && world)
            next = transformed_bounds(resource->bounds, world->transform);

        const auto *current = bounds.find(handle);
        const bool same = current && current->valid == next.valid &&
            (!next.valid || (current->minimum == next.minimum && current->maximum == next.maximum));
        if (same)
            return;
        if (next.valid)
            bounds.insert_or_assign(handle, next);
        else
            bounds.erase(handle);
        changes.stats.dirty_bounds++;
        record_change(changes, change_indices, id, ChangeDomain::Bounds);
    });
    changes.stats.changed_nodes = changes.changes.size();
    changes.stats.changed_resources = changed_geometries.size();
}

void Scene::publish() {
    ChangeSet changes;
    std::unordered_map<NodeId, std::size_t> change_indices;
    refresh_geometry_bounds(changes, change_indices);
    if (changes.changes.empty()) {
        publish_state(nullptr, {});
        return;
    }

    bool bounds_changed = false;
    for (const auto &change : changes.changes)
        bounds_changed = bounds_changed || has_domain(change.domains, ChangeDomain::Bounds);
    if (bounds_changed)
        ++revisions.bounds;
    changes.scene_revision = revisions.scene;
    changes.revisions = revisions;
    publish_state(&changes, {});
}

void Scene::publish_state(const ChangeSet *changes,
                          std::span<const std::uint32_t> destroyed_slots) const {
    const auto previous = published_.load(std::memory_order_acquire);
    auto state = std::make_shared<PublishedSceneState>();
    state->scene_id = scene_id_;
    state->revisions = revisions;
    state->entity_names = entity_names;
    state->geometry_store_revision = geometries.revision();
    state->material_store_revision = materials.revision();
    state->image_store_revision = images.revision();
    state->texture_store_revision = textures.revision();
    state->sampler_store_revision = samplers.revision();
    const bool geometry_resources_changed =
        !previous || previous->geometry_store_revision != geometries.revision();
    const bool material_store_changed =
        !previous || previous->material_store_revision != materials.revision();
    const bool texture_resources_changed =
        !previous || previous->image_store_revision != images.revision() ||
        previous->texture_store_revision != textures.revision() ||
        previous->sampler_store_revision != samplers.revision();
    const bool material_resources_changed = material_store_changed || texture_resources_changed;
    state->geometry_resources_revision = state->geometry_store_revision;
    state->material_resources_revision = state->material_store_revision +
                                         state->image_store_revision +
                                         state->texture_store_revision +
                                         state->sampler_store_revision;
    if (!previous || geometry_resources_changed || material_resources_changed) {
        auto resource_delta = std::make_shared<PublishedResourceDelta>();
        resource_delta->geometry_revision = state->geometry_resources_revision;
        resource_delta->material_revision = state->material_resources_revision;
        resource_delta->geometry_base_revision =
            previous ? previous->geometry_resources_revision : 0;
        resource_delta->material_base_revision =
            previous ? previous->material_resources_revision : 0;
        resource_delta->previous = previous ? previous->resource_delta : nullptr;
        geometries.changes_since(previous ? previous->geometry_store_revision : 0,
                                 resource_delta->geometries);
        materials.changes_since(previous ? previous->material_store_revision : 0,
                                resource_delta->materials);
        if (texture_resources_changed)
            materials.for_each([&](MaterialId id, const MaterialResource &) {
                resource_delta->materials.push_back(id);
            });
        const auto compact_ids = []<class Id>(std::vector<Id> &ids) {
            std::sort(ids.begin(), ids.end(),
                      [](Id lhs, Id rhs) { return lhs.value < rhs.value; });
            ids.erase(std::unique(ids.begin(), ids.end()), ids.end());
            std::vector<Id> compacted(ids.begin(), ids.end());
            ids.swap(compacted);
        };
        compact_ids(resource_delta->geometries);
        compact_ids(resource_delta->materials);

        const auto delta_ids = resource_delta->geometries.size() +
                               resource_delta->materials.size();
        const auto previous_delta = previous ? previous->resource_delta : nullptr;
        const auto previous_entries = previous_delta ? previous_delta->retained_entries : 0;
        const auto previous_ids = previous_delta ? previous_delta->retained_ids : 0;
        if (delta_ids > published_resource_delta_max_ids) {
            // A single unusually large update is cheaper to apply as a full rebuild.
            std::vector<GeometryId>().swap(resource_delta->geometries);
            std::vector<MaterialId>().swap(resource_delta->materials);
            resource_delta->geometry_complete =
                state->geometry_resources_revision == resource_delta->geometry_base_revision;
            resource_delta->material_complete =
                state->material_resources_revision == resource_delta->material_base_revision;
            resource_delta->previous.reset();
            resource_delta->retained_ids = 0;
        } else if (previous_entries >= published_resource_delta_max_entries ||
                   previous_ids > published_resource_delta_max_ids - delta_ids) {
            // Preserve this publication for a reader at the exact base revisions,
            // while making older readers use the renderer's full-rebuild fallback.
            resource_delta->previous.reset();
            resource_delta->retained_ids = delta_ids;
        } else {
            resource_delta->retained_entries = previous_entries + 1;
            resource_delta->retained_ids = previous_ids + delta_ids;
        }
        state->resource_delta = std::move(resource_delta);
    } else {
        state->resource_delta = previous->resource_delta;
    }
    geometries.discard_mutations_through(state->geometry_store_revision);
    materials.discard_mutations_through(state->material_store_revision);
    const auto collect = []<class Store, class Resource>(const Store &store) {
        auto resources = std::make_shared<std::vector<Resource>>();
        resources->reserve(store.size());
        append_resources(store, *resources);
        return resources;
    };
    if (previous && !geometry_resources_changed) {
        state->geometries = previous->geometries;
    } else
        state->geometries =
            collect.template operator()<GeometryStore, GeometryResource>(geometries);
    if (previous && !material_store_changed)
        state->materials = previous->materials;
    else
        state->materials = collect.template operator()<MaterialStore, MaterialResource>(materials);
    if (previous && !texture_resources_changed) {
        state->images = previous->images;
        state->textures = previous->textures;
        state->samplers = previous->samplers;
    } else {
        state->images = collect.template operator()<ImageStore, ImageResource>(images);
        state->textures = collect.template operator()<TextureStore, TextureResource>(textures);
        state->samplers = collect.template operator()<SamplerStore, SamplerResource>(samplers);
    }
    // Camera and light stores have no aggregate revision yet; publish their current values.
    state->cameras = collect.template operator()<CameraStore, CameraResource>(cameras);
    state->lights = collect.template operator()<LightStore, LightResource>(lights);

    auto node_state = previous && previous->nodes
                                ? std::make_shared<PublishedNodeState>(*previous->nodes)
                                : std::make_shared<PublishedNodeState>();
    node_state->slot_count = nodes.slot_count();
    const auto page_count =
        (node_state->slot_count + published_node_page_capacity - 1) /
        published_node_page_capacity;
    node_state->pages.resize(page_count);

    std::unordered_set<std::uint32_t> changed_slots;
    std::unordered_map<std::uint32_t, NodeHandle> active_handles;
    std::unordered_map<NodeId, NodeHandle> changed_handles;
    const auto direct_lookup_work = changes ? changes->changes.size() +
                                                  changes->world_transform_nodes.size() +
                                                  changes->effective_state_nodes.size()
                                            : nodes.size();
    const bool collect_direct_lookup = direct_lookup_work <= published_direct_lookup_limit;
    const auto add_changed_handle = [&](NodeId id) {
        if (!collect_direct_lookup)
            return;
        const auto handle = nodes.resolve(id);
        if (handle.valid())
            changed_handles[id] = handle;
    };
    const auto add_active = [&](NodeId id) {
        const auto handle = nodes.resolve(id);
        if (handle.valid()) {
            changed_slots.insert(handle.slot);
            active_handles[handle.slot] = handle;
            add_changed_handle(id);
        }
    };
    const auto add_changed_chain = [&](NodeId id) {
        for (auto current = id; current.valid();) {
            add_changed_handle(current);
            current = hierarchy.parent(current);
        }
    };
    if (!previous) {
        nodes.for_each([&](NodeId, NodeHandle handle) {
            changed_slots.insert(handle.slot);
            active_handles[handle.slot] = handle;
        });
    } else if (changes) {
        for (const auto &change : changes->changes) {
            add_active(change.node);
            if (collect_direct_lookup)
                add_changed_chain(change.node);
        }
        for (const auto id : changes->world_transform_nodes) {
            add_active(id);
            if (collect_direct_lookup)
                add_changed_chain(id);
        }
        for (const auto id : changes->effective_state_nodes) {
            add_active(id);
            if (collect_direct_lookup)
                add_changed_chain(id);
        }
        for (const auto slot : destroyed_slots)
            changed_slots.insert(slot);
    }

    const auto make_node = [&](NodeId id, NodeHandle handle) {
        SceneNode node;
        node.node = id;
        if (const auto *source = source_entities.find(handle))
            node.source = source->id;
        if (const auto *name = names_.find(handle))
            node.name = *name;
        node.parent = hierarchy.parent(id);
        if (const auto *local = local_transforms.find(handle))
            node.local_transform = *local;
        if (const auto *world = world_transforms_.find(handle))
            node.world_transform = *world;
        if (const auto *geometry = geometry_refs.find(handle))
            node.geometry = geometry->id;
        if (const auto *material = material_refs.find(handle))
            node.material = material->id;
        if (const auto *camera = camera_refs_.find(handle))
            node.camera = camera->id;
        if (const auto *light = light_refs_.find(handle))
            node.light = light->id;
        if (const auto *visibility = visibilities_.find(handle))
            node.visible = visibility->visible;
        if (const auto *bound = bounds.find(handle))
            node.bounds = *bound;
        return node;
    };

    std::unordered_map<std::size_t, std::shared_ptr<PublishedNodePage>> updated_pages;
    updated_pages.reserve(std::min(changed_slots.size(), page_count));
    for (const auto slot : changed_slots) {
        const auto page_index = slot / published_node_page_capacity;
        const auto offset = slot % published_node_page_capacity;
        auto page = updated_pages.find(page_index);
        if (page == updated_pages.end()) {
            auto copy = std::make_shared<PublishedNodePage>();
            if (node_state->pages[page_index])
                *copy = *node_state->pages[page_index];
            node_state->pages[page_index] = copy;
            page = updated_pages.emplace(page_index, std::move(copy)).first;
        }
        const auto active = active_handles.find(slot);
        if (active == active_handles.end())
            page->second->values[offset] = {};
        else
            page->second->values[offset] = make_node(nodes.id(active->second), active->second);
    }
    if (!changed_slots.empty())
        node_state->lookup.store({}, std::memory_order_release);
    if (!changed_slots.empty())
        node_state->materialized.store({}, std::memory_order_release);
    if (!changed_slots.empty()) {
        if (changed_handles.size() <= published_direct_lookup_limit) {
            node_state->changed_handles =
                std::make_shared<const std::unordered_map<NodeId, NodeHandle>>(
                    std::move(changed_handles));
        } else {
            node_state->changed_handles.reset();
        }
    }
    // Resolve only the sparse light components against the final pages.
    // Component order can change on deletion. Preserve nodes() order so
    // choosing the first N lights stays deterministic.
    state->light_nodes.reserve(light_refs_.size());
    light_refs_.for_each([&](NodeHandle handle, const LightRef &) {
        const auto &page = node_state->pages[handle.slot / published_node_page_capacity];
        state->light_nodes.push_back(&page->values[handle.slot % published_node_page_capacity]);
    });
    std::sort(state->light_nodes.begin(), state->light_nodes.end(),
              [](const SceneNode *a, const SceneNode *b) { return a->node.value < b->node.value; });
    state->nodes = std::move(node_state);
    std::shared_ptr<const PublishedSceneState> published = std::move(state);
    published_.store(std::move(published), std::memory_order_release);
}

SceneSnapshot Scene::snapshot() const {
    return SceneSnapshot(published_.load(std::memory_order_acquire));
}

nkscene_result Scene::validate(const Transaction &transaction,
                               TransactionOverlay &overlay) const noexcept {
    overlay.indices.clear();
    overlay.entries.clear();
    overlay.indices.reserve(transaction.mutations().size() * 2);
    overlay.entries.reserve(transaction.mutations().size() * 2);

    // Stable IDs are the public transaction ABI. Resolve each one at the
    // transaction boundary and keep the rest of validation slot-oriented.
    const auto ensure_entry = [&](NodeId id) -> std::size_t {
        const auto found = overlay.indices.find(id);
        if (found != overlay.indices.end())
            return found->second;

        TransactionOverlay::Entry entry;
        entry.id = id;
        entry.handle = nodes.resolve(id);
        entry.live = entry.handle.valid();
        if (entry.live)
            entry.parent = nodes.id(hierarchy.parent_handle(entry.handle));
        const auto index = overlay.entries.size();
        overlay.entries.push_back(entry);
        overlay.indices.emplace(id, index);
        return index;
    };

    for (const auto &mutation : transaction.mutations()) {
        nkscene_result result = NKS_OK;
        std::visit(
            [&](const auto &value) {
                using T = std::decay_t<decltype(value)>;
                if constexpr (std::is_same_v<T, CreateNode>) {
                    if (!value.node.valid()) {
                        result = NKS_ERROR_INVALID_ARGUMENT;
                        return;
                    }
                    const auto index = ensure_entry(value.node);
                    auto &entry = overlay.entries[index];
                    // A destroyed node cannot be recreated in the same
                    // transaction; this preserves the original ID semantics.
                    if (entry.live || entry.handle.valid() || entry.created) {
                        result = NKS_ERROR_INVALID_ARGUMENT;
                        return;
                    }
                    entry.live = true;
                    entry.created = true;
                    entry.parent = invalid_node;
                } else if constexpr (std::is_same_v<T, DestroyNode>) {
                    if (!value.node.valid()) {
                        result = NKS_ERROR_STALE_ID;
                        return;
                    }
                    auto &entry = overlay.entries[ensure_entry(value.node)];
                    if (!entry.live)
                        result = NKS_ERROR_STALE_ID;
                    else
                        entry.live = false;
                } else if constexpr (std::is_same_v<T, SetParent>) {
                    if (!value.node.valid()) {
                        result = NKS_ERROR_STALE_ID;
                        return;
                    }
                    const auto target_index = ensure_entry(value.node);
                    const auto parent_index =
                        value.parent.valid() ? ensure_entry(value.parent) : std::size_t{};
                    auto &target = overlay.entries[target_index];
                    const bool valid_parent =
                        !value.parent.valid() || overlay.entries[parent_index].live;
                    if (!target.live || !valid_parent) {
                        result = NKS_ERROR_STALE_ID;
                    } else if (value.node == value.parent) {
                        result = NKS_ERROR_HIERARCHY_CYCLE;
                    } else {
                        target.parent = value.parent;
                    }
                } else if constexpr (std::is_same_v<T, SetTransform> ||
                                     std::is_same_v<T, SetGeometry> ||
                                     std::is_same_v<T, SetMaterial> ||
                                     std::is_same_v<T, SetCamera> || std::is_same_v<T, SetLight> ||
                                     std::is_same_v<T, SetVisibility> ||
                                     std::is_same_v<T, SetSourceEntity>) {
                    if (!value.node.valid() ||
                        !overlay.entries[ensure_entry(value.node)].live)
                        result = NKS_ERROR_STALE_ID;
                } else if constexpr (std::is_same_v<T, SetName>) {
                    if (!value.node.valid() ||
                        !overlay.entries[ensure_entry(value.node)].live)
                        result = NKS_ERROR_STALE_ID;
                } else if constexpr (std::is_same_v<T, SetEntityName>) {
                    if (!value.entity.valid())
                        result = NKS_ERROR_STALE_ID;
                }
            },
            mutation);
        if (result != NKS_OK)
            return result;
    }

    // A live child may not be left attached to an node destroyed by the
    // same transaction. Newly-created links are checked by the parent walk
    // below; existing links can be inspected directly through their handles.
    for (std::size_t index = 0; index < overlay.entries.size(); ++index) {
        const auto entry_id = overlay.entries[index].id;
        const auto entry_handle = overlay.entries[index].handle;
        if (overlay.entries[index].live || !entry_handle.valid())
            continue;
        bool invalid_attachment = false;
        hierarchy.for_each_child(entry_handle, [&](NodeId child, NodeHandle) {
            const auto child_index = ensure_entry(child);
            const auto &child_entry = overlay.entries[child_index];
            if (child_entry.live && child_entry.parent == entry_id)
                invalid_attachment = true;
        });
        if (invalid_attachment)
            return NKS_ERROR_INVALID_ARGUMENT;
    }

    // Walk the final parent overlay. This validates both pre-existing links
    // and links between nodes created earlier in this transaction.
    for (std::size_t start_index = 0; start_index < overlay.entries.size(); ++start_index) {
        const auto &start = overlay.entries[start_index];
        if (!start.live)
            continue;
        std::unordered_set<NodeId> visited;
        for (auto current = start.id; current.valid();) {
            const auto current_index = ensure_entry(current);
            const auto &entry = overlay.entries[current_index];
            if (!entry.live)
                return NKS_ERROR_STALE_ID;
            if (!visited.insert(current).second)
                return NKS_ERROR_HIERARCHY_CYCLE;
            current = entry.parent;
        }
    }
    return NKS_OK;
}

void Scene::record_change(ChangeSet &changes,
                          std::unordered_map<NodeId, std::size_t> &indices, NodeId id,
                          ChangeDomain domain) {
    const auto found = indices.find(id);
    if (found == indices.end()) {
        indices.emplace(id, changes.changes.size());
        changes.changes.push_back({id, domain});
    } else {
        changes.changes[found->second].domains |= domain;
    }
}

nkscene_result Scene::commit(const Transaction &transaction, ChangeSet &changes) {
    if (!transaction.active() || transaction.scene().get() != this)
        return NKS_ERROR_INVALID_STATE;
    TransactionOverlay overlay;
    const auto validation = validate(transaction, overlay);
    if (validation != NKS_OK)
        return validation;

    changes = {};
    bool name_changed = false;
    std::unordered_map<NodeId, std::size_t> change_indices;
    change_indices.reserve(transaction.mutations().size());
    std::vector<std::uint32_t> destroyed_slots;
    const auto entry_for = [&](NodeId id) -> TransactionOverlay::Entry & {
        return overlay.entries[overlay.indices.at(id)];
    };
    for (const auto &mutation : transaction.mutations()) {
        std::visit(
            [&](const auto &value) {
                using T = std::decay_t<decltype(value)>;
                if constexpr (std::is_same_v<T, CreateNode>) {
                    const auto handle = nodes.create(value.node);
                    auto &entry = entry_for(value.node);
                    entry.handle = handle;
                    entry.live = true;
                    hierarchy.add(handle);
                    local_transforms.insert_or_assign(handle, LocalTransform{});
                    visibilities_.insert_or_assign(handle, Visibility{});
                    record_change(changes, change_indices, value.node, ChangeDomain::Created);
                } else if constexpr (std::is_same_v<T, DestroyNode>) {
                    const auto handle = entry_for(value.node).handle;
                    destroyed_slots.push_back(handle.slot);
                    source_entities.erase(handle);
                    parent_components.erase(handle);
                    local_transforms.erase(handle);
                    world_transforms_.erase(handle);
                    geometry_refs.erase(handle);
                    material_refs.erase(handle);
                    camera_refs_.erase(handle);
                    light_refs_.erase(handle);
                    visibilities_.erase(handle);
                    names_.erase(handle);
                    bounds.erase(handle);
                    hierarchy.remove(handle);
                    nodes.destroy(handle);
                    record_change(changes, change_indices, value.node,
                                  ChangeDomain::Destroyed);
                } else if constexpr (std::is_same_v<T, SetParent>) {
                    auto &target = entry_for(value.node);
                    const auto target_handle = target.handle;
                    const auto previous = nodes.id(hierarchy.parent_handle(target_handle));
                    if (previous != value.parent) {
                        const auto parent_handle = value.parent.valid()
                                                       ? entry_for(value.parent).handle
                                                       : NodeHandle{};
                        hierarchy.reparent(target_handle, parent_handle);
                        parent_components.insert_or_assign(target_handle, Parent{value.parent});
                        record_change(changes, change_indices, value.node,
                                      ChangeDomain::Hierarchy);
                    }
                } else if constexpr (std::is_same_v<T, SetTransform>) {
                    const auto handle = entry_for(value.node).handle;
                    auto *previous = local_transforms.find(handle);
                    if (!previous || !transform_equal(*previous, value.transform)) {
                        local_transforms.insert_or_assign(handle, value.transform);
                        record_change(changes, change_indices, value.node,
                                      ChangeDomain::Transform);
                    }
                } else if constexpr (std::is_same_v<T, SetGeometry>) {
                    const auto handle = entry_for(value.node).handle;
                    const auto *previous = geometry_refs.find(handle);
                    if (!previous || previous->id != value.geometry) {
                        geometry_refs.insert_or_assign(handle, GeometryRef{value.geometry});
                        record_change(changes, change_indices, value.node,
                                      ChangeDomain::Geometry);
                    }
                } else if constexpr (std::is_same_v<T, SetMaterial>) {
                    const auto handle = entry_for(value.node).handle;
                    const auto *previous = material_refs.find(handle);
                    if (!previous || previous->id != value.material) {
                        material_refs.insert_or_assign(handle, MaterialRef{value.material});
                        record_change(changes, change_indices, value.node,
                                      ChangeDomain::Material);
                    }
                } else if constexpr (std::is_same_v<T, SetCamera>) {
                    const auto handle = nodes.resolve(value.node);
                    const auto *previous = camera_refs_.find(handle);
                    if (value.camera.valid()) {
                        if (!previous || previous->id != value.camera) {
                            camera_refs_.insert_or_assign(handle, CameraRef{value.camera});
                            record_change(changes, change_indices, value.node,
                                          ChangeDomain::Camera);
                        }
                    } else if (previous) {
                        camera_refs_.erase(handle);
                        record_change(changes, change_indices, value.node,
                                      ChangeDomain::Camera);
                    }
                } else if constexpr (std::is_same_v<T, SetLight>) {
                    const auto handle = nodes.resolve(value.node);
                    const auto *previous = light_refs_.find(handle);
                    if (value.light.valid()) {
                        if (!previous || previous->id != value.light) {
                            light_refs_.insert_or_assign(handle, LightRef{value.light});
                            record_change(changes, change_indices, value.node,
                                          ChangeDomain::Light);
                        }
                    } else if (previous) {
                        light_refs_.erase(handle);
                        record_change(changes, change_indices, value.node,
                                      ChangeDomain::Light);
                    }
                } else if constexpr (std::is_same_v<T, SetVisibility>) {
                    const auto handle = entry_for(value.node).handle;
                    const auto *previous = visibilities_.find(handle);
                    if (!previous || previous->visible != value.visible) {
                        visibilities_.insert_or_assign(handle, Visibility{value.visible});
                        record_change(changes, change_indices, value.node,
                                      ChangeDomain::Visibility);
                    }
                } else if constexpr (std::is_same_v<T, SetSourceEntity>) {
                    const auto handle = entry_for(value.node).handle;
                    const auto *previous = source_entities.find(handle);
                    if (value.source.valid()) {
                        if (!previous || previous->id != value.source) {
                            source_entities.insert_or_assign(handle, SourceEntity{value.source});
                            record_change(changes, change_indices, value.node,
                                          ChangeDomain::Source);
                        }
                    } else if (previous) {
                        source_entities.erase(handle);
                        record_change(changes, change_indices, value.node,
                                      ChangeDomain::Source);
                    }
                } else if constexpr (std::is_same_v<T, SetName>) {
                    const auto handle = nodes.resolve(value.node);
                    const auto *previous = names_.find(handle);
                    if (value.name.empty()) {
                        if (previous) {
                            names_.erase(handle);
                            name_changed = true;
                            record_change(changes, change_indices, value.node,
                                          ChangeDomain::Name);
                        }
                    } else if (!previous || *previous != value.name) {
                        names_.insert_or_assign(handle, value.name);
                        name_changed = true;
                        record_change(changes, change_indices, value.node,
                                      ChangeDomain::Name);
                    }
                } else if constexpr (std::is_same_v<T, SetEntityName>) {
                    const auto previous = entity_names.find(value.entity);
                    bool changed = false;
                    if (value.name.empty()) {
                        if (previous != entity_names.end()) {
                            entity_names.erase(previous);
                            changed = true;
                        }
                    } else if (previous == entity_names.end() || previous->second != value.name) {
                        entity_names.insert_or_assign(value.entity, value.name);
                        changed = true;
                    }
                    if (changed) {
                        name_changed = true;
                        nodes.for_each([&](NodeId node, NodeHandle handle) {
                            const auto *source = source_entities.find(handle);
                            if (source && source->id == value.entity)
                                record_change(changes, change_indices, node,
                                              ChangeDomain::Name);
                        });
                    }
                }
            },
            mutation);
    }
    recompute_world_transforms(changes, overlay);
    refresh_geometry_bounds(changes, change_indices);
    changes.stats.changed_nodes = changes.changes.size();
    std::unordered_set<NodeId> effective_state_seen;
    const auto mark_effective = [&](NodeId node) {
        if (effective_state_seen.insert(node).second)
            changes.effective_state_nodes.push_back(node);
    };
    const auto mark_effective_subtree = [&](NodeId root) {
        struct PendingNode {
            NodeId id;
            NodeHandle handle;
        };
        const auto found = overlay.indices.find(root);
        const auto root_handle = found == overlay.indices.end()
                                     ? nodes.resolve(root)
                                     : overlay.entries[found->second].handle;
        std::vector<PendingNode> pending{{root, root_handle}};
        while (!pending.empty()) {
            const auto current = pending.back();
            pending.pop_back();
            if (effective_state_seen.contains(current.id))
                continue;
            mark_effective(current.id);
            hierarchy.for_each_child(current.handle,
                                     [&](NodeId child, NodeHandle handle) {
                                         pending.push_back({child, handle});
                                     });
        }
    };
    for (const auto &change : changes.changes) {
        if (has_domain(change.domains, ChangeDomain::Visibility) ||
            has_domain(change.domains, ChangeDomain::Hierarchy))
            mark_effective_subtree(change.node);
        else if (has_domain(change.domains, ChangeDomain::Material) ||
                 has_domain(change.domains, ChangeDomain::Source))
            mark_effective(change.node);
    }
    if (!changes.changes.empty() || name_changed) {
        auto &revision = revisions;
        ++revision.scene;
        bool hierarchy_changed = false;
        bool transform_changed = false;
        bool geometry_changed = false;
        bool material_changed = false;
        bool visibility_changed = false;
        bool bounds_changed = false;
        bool source_changed = false;
        bool names_changed = name_changed;
        bool camera_changed = false;
        bool light_changed = false;
        for (const auto &change : changes.changes) {
            hierarchy_changed = hierarchy_changed ||
                                has_domain(change.domains, ChangeDomain::Created) ||
                                has_domain(change.domains, ChangeDomain::Destroyed) ||
                                has_domain(change.domains, ChangeDomain::Hierarchy);
            transform_changed =
                transform_changed || has_domain(change.domains, ChangeDomain::Transform);
            geometry_changed =
                geometry_changed || has_domain(change.domains, ChangeDomain::Geometry);
            material_changed =
                material_changed || has_domain(change.domains, ChangeDomain::Material);
            visibility_changed =
                visibility_changed || has_domain(change.domains, ChangeDomain::Visibility);
            bounds_changed = bounds_changed || has_domain(change.domains, ChangeDomain::Bounds);
            source_changed = source_changed || has_domain(change.domains, ChangeDomain::Source);
            names_changed = names_changed || has_domain(change.domains, ChangeDomain::Name);
            camera_changed = camera_changed || has_domain(change.domains, ChangeDomain::Camera);
            light_changed = light_changed || has_domain(change.domains, ChangeDomain::Light);
        }
        if (hierarchy_changed)
            ++revision.hierarchy;
        if (transform_changed)
            ++revision.transform;
        if (geometry_changed)
            ++revision.geometry;
        if (material_changed)
            ++revision.material;
        if (visibility_changed)
            ++revision.visibility;
        if (bounds_changed)
            ++revision.bounds;
        if (source_changed)
            ++revision.source;
        if (names_changed)
            ++revision.name;
        if (camera_changed)
            ++revision.camera;
        if (light_changed)
            ++revision.light;
    }
    changes.scene_revision = revisions.scene;
    changes.revisions = revisions;
    publish_state(&changes, destroyed_slots);
    return NKS_OK;
}


} // namespace nkscene
