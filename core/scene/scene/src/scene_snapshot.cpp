#include "nativekit_scene.h"

#include "scene_internal.hpp"

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <memory>
#include <span>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace nkscene {

namespace {

std::shared_ptr<const PublishedSceneState> empty_published_state() {
    auto state = std::make_shared<PublishedSceneState>();
    state->nodes = std::make_shared<PublishedNodeState>();
    state->geometries = std::make_shared<std::vector<GeometryResource>>();
    state->materials = std::make_shared<std::vector<MaterialResource>>();
    state->images = std::make_shared<std::vector<ImageResource>>();
    state->textures = std::make_shared<std::vector<TextureResource>>();
    state->samplers = std::make_shared<std::vector<SamplerResource>>();
    state->cameras = std::make_shared<std::vector<CameraResource>>();
    state->lights = std::make_shared<std::vector<LightResource>>();
    return state;
}

} // namespace

SceneSnapshot::SceneSnapshot() : state_(empty_published_state()) {}

SceneSnapshot::SceneSnapshot(std::shared_ptr<const PublishedSceneState> state)
    : state_(std::move(state)) {}

const SnapshotMaterialization &SceneSnapshot::materialized() const {
    auto &published_nodes = *state_->nodes;
    auto cached = published_nodes.materialized.load(std::memory_order_acquire);
    if (!cached) {
        auto next = std::make_shared<SnapshotMaterialization>();
        for (const auto &page : published_nodes.pages) {
            for (const auto &node : page->values) {
                if (node.node.valid())
                    next->nodes.push_back(node);
            }
        }
        std::sort(next->nodes.begin(), next->nodes.end(),
                  [](const SceneNode &lhs, const SceneNode &rhs) {
                      return lhs.node.value < rhs.node.value;
                  });
        next->children_by_parent.reserve(next->nodes.size());
        next->nodes_by_source.reserve(next->nodes.size());
        next->nodes_by_geometry.reserve(next->nodes.size());
        next->nodes_by_material.reserve(next->nodes.size());
        for (const auto &node : next->nodes) {
            if (node.parent.valid())
                next->children_by_parent[node.parent].push_back(node.node);
            next->nodes_by_source[node.source].push_back(node.node);
            if (node.geometry.valid())
                next->nodes_by_geometry[node.geometry].push_back(node.node);
            if (node.material.valid())
                next->nodes_by_material[node.material].push_back(node.node);
        }
        std::shared_ptr<const SnapshotMaterialization> candidate = std::move(next);
        published_nodes.materialized.compare_exchange_strong(
            cached, std::move(candidate),
            std::memory_order_release, std::memory_order_acquire);
        cached = published_nodes.materialized.load(std::memory_order_acquire);
    }
    return *cached;
}

std::uint64_t SceneSnapshot::scene_id() const noexcept {
    return state_->scene_id;
}

std::uint64_t SceneSnapshot::revision() const noexcept {
    return state_->revisions.scene;
}

const RevisionCounters &SceneSnapshot::revisions() const noexcept {
    return state_->revisions;
}

std::span<const SceneNode> SceneSnapshot::nodes() const noexcept {
    return materialized().nodes;
}

std::span<const NodeId> SceneSnapshot::children(NodeId parent) const noexcept {
    const auto &value = materialized();
    const auto found = value.children_by_parent.find(parent);
    return found == value.children_by_parent.end() ? std::span<const NodeId>{}
                                                   : std::span<const NodeId>{found->second};
}

std::span<const NodeId>
SceneSnapshot::nodes_for_source(EntityId source) const noexcept {
    const auto &value = materialized();
    const auto found = value.nodes_by_source.find(source);
    return found == value.nodes_by_source.end()
               ? std::span<const NodeId>{}
               : std::span<const NodeId>{found->second};
}

std::span<const NodeId>
SceneSnapshot::nodes_for_geometry(GeometryId geometry) const noexcept {
    const auto &value = materialized();
    const auto found = value.nodes_by_geometry.find(geometry);
    return found == value.nodes_by_geometry.end()
               ? std::span<const NodeId>{}
               : std::span<const NodeId>{found->second};
}

std::span<const NodeId>
SceneSnapshot::nodes_for_material(MaterialId material) const noexcept {
    const auto &value = materialized();
    const auto found = value.nodes_by_material.find(material);
    return found == value.nodes_by_material.end()
               ? std::span<const NodeId>{}
               : std::span<const NodeId>{found->second};
}

const SceneNode *SceneSnapshot::find_node(NodeId id) const noexcept {
    const auto &published_nodes = *state_->nodes;
    if (published_nodes.changed_handles) {
        const auto changed = published_nodes.changed_handles->find(id);
        if (changed != published_nodes.changed_handles->end()) {
            const auto handle = changed->second;
            const auto page_index = handle.slot / published_node_page_capacity;
            if (page_index >= published_nodes.pages.size() ||
                !published_nodes.pages[page_index])
                return nullptr;
            const auto &node = published_nodes.pages[page_index]
                                         ->values[handle.slot % published_node_page_capacity];
            return node.node == id ? &node : nullptr;
        }
    }
    auto cached = published_nodes.lookup.load(std::memory_order_acquire);
    if (!cached) {
        auto next =
            std::make_shared<std::unordered_map<NodeId, const SceneNode *>>();
        next->reserve(published_nodes.slot_count);
        for (const auto &page : published_nodes.pages) {
            for (const auto &node : page->values)
                if (node.node.valid())
                    next->emplace(node.node, &node);
        }
        std::shared_ptr<const std::unordered_map<NodeId, const SceneNode *>>
            candidate = std::move(next);
        published_nodes.lookup.compare_exchange_strong(
            cached, std::move(candidate), std::memory_order_release,
            std::memory_order_acquire);
        cached = published_nodes.lookup.load(std::memory_order_acquire);
    }
    const auto found = cached->find(id);
    return found == cached->end() ? nullptr : found->second;
}

std::string_view SceneSnapshot::name(NodeId id) const noexcept {
    const auto *node = find(id);
    return node ? std::string_view{node->name} : std::string_view{};
}

std::string_view SceneSnapshot::entity_name(EntityId id) const noexcept {
    const auto found = state_->entity_names.find(id);
    if (found == state_->entity_names.end())
        return {};
    return found->second;
}

std::span<const GeometryResource> SceneSnapshot::geometries() const noexcept {
    return *state_->geometries;
}

std::span<const MaterialResource> SceneSnapshot::materials() const noexcept {
    return *state_->materials;
}

std::uint64_t SceneSnapshot::geometry_resources_revision() const noexcept {
    return state_->geometry_resources_revision;
}

std::uint64_t SceneSnapshot::material_resources_revision() const noexcept {
    return state_->material_resources_revision;
}

bool SceneSnapshot::resource_changes_since(std::uint64_t geometry_revision,
                                           std::uint64_t material_revision,
                                           ResourceChanges &changes) const {
    changes = {};
    const auto current_geometry_revision = geometry_resources_revision();
    const auto current_material_revision = material_resources_revision();
    if (geometry_revision > current_geometry_revision ||
        material_revision > current_material_revision)
        return false;

    std::unordered_set<GeometryId> geometry_ids;
    std::unordered_set<MaterialId> material_ids;
    bool geometry_reached = geometry_revision == current_geometry_revision;
    bool material_reached = material_revision == current_material_revision;
    for (auto delta = state_->resource_delta; delta && (!geometry_reached || !material_reached);
         delta = delta->previous) {
        if (!geometry_reached) {
            if (delta->geometry_revision > geometry_revision)
                for (const auto id : delta->geometries)
                    if (geometry_ids.insert(id).second)
                        changes.geometries.push_back(id);
            if (delta->geometry_revision <= geometry_revision)
                geometry_reached = true;
        }
        if (!material_reached) {
            if (delta->material_revision > material_revision)
                for (const auto id : delta->materials)
                    if (material_ids.insert(id).second)
                        changes.materials.push_back(id);
            if (delta->material_revision <= material_revision)
                material_reached = true;
        }
        if (!delta->previous) {
            if (!geometry_reached)
                geometry_reached = geometry_revision >= delta->geometry_base_revision &&
                                   (delta->geometry_complete ||
                                    geometry_revision >= delta->geometry_revision);
            if (!material_reached)
                material_reached = material_revision >= delta->material_base_revision &&
                                   (delta->material_complete ||
                                    material_revision >= delta->material_revision);
        }
    }
    return geometry_reached && material_reached;
}

const GeometryResource *SceneSnapshot::find_geometry(GeometryId id) const noexcept {
    const auto &resources = *state_->geometries;
    const auto found = std::lower_bound(resources.begin(), resources.end(), id,
                                        [](const GeometryResource &resource, GeometryId value) {
                                            return resource.id.value < value.value;
                                        });
    return found == resources.end() || found->id != id ? nullptr : &*found;
}

const MaterialResource *SceneSnapshot::find_material(MaterialId id) const noexcept {
    const auto &resources = *state_->materials;
    const auto found = std::lower_bound(resources.begin(), resources.end(), id,
                                        [](const MaterialResource &resource, MaterialId value) {
                                            return resource.id.value < value.value;
                                        });
    return found == resources.end() || found->id != id ? nullptr : &*found;
}

std::span<const ImageResource> SceneSnapshot::images() const noexcept {
    return *state_->images;
}

std::span<const TextureResource> SceneSnapshot::textures() const noexcept {
    return *state_->textures;
}

std::span<const SamplerResource> SceneSnapshot::samplers() const noexcept {
    return *state_->samplers;
}

std::span<const CameraResource> SceneSnapshot::cameras() const noexcept {
    return *state_->cameras;
}

std::span<const SceneNode *const> SceneSnapshot::light_nodes() const noexcept {
    return state_->light_nodes;
}

std::span<const LightResource> SceneSnapshot::lights() const noexcept {
    return *state_->lights;
}

const ImageResource *SceneSnapshot::find_image(ImageId id) const noexcept {
    const auto &resources = *state_->images;
    const auto found = std::lower_bound(resources.begin(), resources.end(), id,
                                        [](const ImageResource &resource, ImageId value) {
                                            return resource.id.value < value.value;
                                        });
    return found == resources.end() || found->id != id ? nullptr : &*found;
}

const TextureResource *SceneSnapshot::find_texture(TextureId id) const noexcept {
    const auto &resources = *state_->textures;
    const auto found = std::lower_bound(resources.begin(), resources.end(), id,
                                        [](const TextureResource &resource, TextureId value) {
                                            return resource.id.value < value.value;
                                        });
    return found == resources.end() || found->id != id ? nullptr : &*found;
}

const SamplerResource *SceneSnapshot::find_sampler(SamplerId id) const noexcept {
    const auto &resources = *state_->samplers;
    const auto found = std::lower_bound(resources.begin(), resources.end(), id,
                                        [](const SamplerResource &resource, SamplerId value) {
                                            return resource.id.value < value.value;
                                        });
    return found == resources.end() || found->id != id ? nullptr : &*found;
}

const CameraResource *SceneSnapshot::find_camera(CameraId id) const noexcept {
    const auto &resources = *state_->cameras;
    const auto found = std::lower_bound(resources.begin(), resources.end(), id,
                                        [](const CameraResource &resource, CameraId value) {
                                            return resource.id.value < value.value;
                                        });
    return found == resources.end() || found->id != id ? nullptr : &*found;
}

const LightResource *SceneSnapshot::find_light(LightId id) const noexcept {
    const auto &resources = *state_->lights;
    const auto found = std::lower_bound(resources.begin(), resources.end(), id,
                                        [](const LightResource &resource, LightId value) {
                                            return resource.id.value < value.value;
                                        });
    return found == resources.end() || found->id != id ? nullptr : &*found;
}


void copy_snapshot_node(const SceneNode &source,
                              nkscene_snapshot_node &target) noexcept {
    target.node.value = source.node.value;
    target.source.value = source.source.value;
    target.parent.value = source.parent.value;
    std::copy(source.local_transform.matrix.begin(), source.local_transform.matrix.end(),
              std::begin(target.local_transform.matrix));
    std::copy(source.world_transform.transform.matrix.begin(),
              source.world_transform.transform.matrix.end(),
              std::begin(target.world_transform.matrix));
    target.world_transform_revision = source.world_transform.revision;
    target.geometry.value = source.geometry.value;
    target.material.value = source.material.value;
    target.camera.value = source.camera.value;
    target.light.value = source.light.value;
    target.visible = source.visible ? 1u : 0u;
    std::copy(source.bounds.minimum.begin(), source.bounds.minimum.end(),
              std::begin(target.bounds.minimum));
    std::copy(source.bounds.maximum.begin(), source.bounds.maximum.end(),
              std::begin(target.bounds.maximum));
    target.bounds.valid = source.bounds.valid ? 1u : 0u;
}

} // namespace nkscene
