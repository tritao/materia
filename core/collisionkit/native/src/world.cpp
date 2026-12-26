#include "world.hpp"

#include "collisionkit.h"

#include <coal/hfield.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <stdexcept>
#include <limits>

namespace ck {

namespace {

coal::Transform3s transform_of(const double *pose) {
    return coal::Transform3s(coal::Quatf(pose[6], pose[3], pose[4], pose[5]),
                             coal::Vec3s(pose[0], pose[1], pose[2]));
}

/** A lower bound on the distance between two objects from their world boxes (zero when they overlap). */
double box_gap(const coal::CollisionObject &a, const coal::CollisionObject &b) {
    const coal::AABB &x = a.getAABB(), &y = b.getAABB();
    return x.overlap(y) ? 0.0 : x.distance(y);
}

} // namespace

PointConvex::PointConvex(std::shared_ptr<std::vector<coal::Vec3s>> points) : coal::ConvexBase() {
    reset(std::move(points));
}

void PointConvex::reset(std::shared_ptr<std::vector<coal::Vec3s>> points) {
    const unsigned int count = static_cast<unsigned int>(points->size());
    set(std::move(points), count);
    computeLocalAABB();
}

World::QueryStorage World::query_storage() const {
    QueryStorage result;
    result.pairs = pairs_.size();
    for (const auto &pair : pairs_) {
        result.collisions += bool(pair.collide);
        result.distances += bool(pair.distance);
    }
    return result;
}

uint32_t World::add_body(int32_t group) {
    bodies_.emplace_back();
    bodies_.back().group = group;
    pairs_dirty_ = true;
    return uint32_t(bodies_.size() - 1);
}

int32_t World::max_group() const {
    int32_t most = 0;
    for (const Body &body : bodies_) most = std::max(most, body.group);
    return most;
}

void World::set_body_static(uint32_t body, bool fixed) {
    bodies_[body].fixed = fixed;
    pairs_dirty_ = true;
}

void World::set_body_pose(uint32_t body, const double *pose) {
    Body &target = bodies_[body];
    if (std::equal(pose, pose + 7, target.pose)) return;
    std::copy(pose, pose + 7, target.pose);
    for (uint32_t id : target.objects) this->pose(objects_.at(id));
}

uint32_t World::add(int32_t body, const double *offset, std::shared_ptr<coal::CollisionGeometry> geometry,
                    bool height_field) {
    const uint32_t id = next_id_++;
    Object &object = objects_[id];
    object.body = body;
    std::copy(offset, offset + 7, object.offset);
    object.height_field = height_field;
    object.object = std::make_unique<coal::CollisionObject>(std::move(geometry));
    if (body >= 0) bodies_[size_t(body)].objects.push_back(id);
    pose(object);
    pairs_dirty_ = true;
    return id;
}

bool World::is_height_field(uint32_t id) const {
    auto found = objects_.find(id);
    return found != objects_.end() && found->second.height_field;
}

bool World::inflatable(uint32_t id) const {
    auto found = objects_.find(id);
    return found != objects_.end() && !found->second.height_field &&
           found->second.object->collisionGeometryPtr()->getObjectType() == coal::OT_GEOM;
}

void World::set_inflation(uint32_t id, double radius) {
    Object &object = objects_.at(id);
    auto *shape = static_cast<coal::ShapeBase *>(object.object->collisionGeometry().get());
    shape->setSweptSphereRadius(radius);
    shape->computeLocalAABB();
    object.object->computeAABB();
    pairs_dirty_ = true;
}

bool World::set_heights(uint32_t id, const double *values, uint32_t count) {
    Object &object = objects_.at(id);
    auto *field = static_cast<coal::HeightField<coal::OBBRSS> *>(object.object->collisionGeometry().get());
    const auto rows = field->getHeights().rows(), cols = field->getHeights().cols();
    if (int64_t(count) != int64_t(rows) * cols) return false;
    for (uint32_t i = 0; i < count; ++i)
        if (!(values[i] >= field->getMinHeight())) return false;
    coal::MatrixXs heights(rows, cols);
    for (Eigen::Index r = 0; r < rows; ++r)
        for (Eigen::Index c = 0; c < cols; ++c) heights(r, c) = values[r * cols + c];
    field->updateHeights(heights);
    field->computeLocalAABB();
    object.object->computeAABB();
    if (!tree_dirty_) { moved_.insert(object.object.get()); inflated_moved_.insert(object.object.get()); }
    return true;
}

void World::attach(uint32_t id, int32_t body, const double *offset) {
    Object &object = objects_.at(id);
    if (object.body >= 0) {
        auto &list = bodies_[size_t(object.body)].objects;
        list.erase(std::remove(list.begin(), list.end(), id), list.end());
    }
    object.body = body;
    if (body >= 0) bodies_[size_t(body)].objects.push_back(id);
    std::copy(offset, offset + 7, object.offset);
    pose(object);
    for (auto it = reference_.begin(); it != reference_.end();)
        it = it->first == id || it->second == id ? reference_.erase(it) : std::next(it);
    pairs_dirty_ = true;
}

void World::remove(uint32_t id) {
    const int32_t body = objects_.at(id).body;
    if (body >= 0) {
        auto &list = bodies_[size_t(body)].objects;
        list.erase(std::remove(list.begin(), list.end(), id), list.end());
    }
    objects_.erase(id);
    object_margins_dirty_ = true;
    for (auto it = object_rules_.begin(); it != object_rules_.end();)
        it = it->first.first == id || it->first.second == id ? object_rules_.erase(it) : std::next(it);
    for (auto it = object_margins_.begin(); it != object_margins_.end();)
        it = it->first.first == id || it->first.second == id ? object_margins_.erase(it) : std::next(it);
    for (auto it = reference_.begin(); it != reference_.end();)
        it = it->first == id || it->second == id ? reference_.erase(it) : std::next(it);
    pairs_dirty_ = true;
}

void World::set_body_rule(int32_t a, int32_t b, int32_t rule, int32_t reason) {
    if (rule == CK_RULE_DEFAULT) body_rules_.erase(body_key(a, b));
    else body_rules_[body_key(a, b)] = Rule{rule, reason};
    pairs_dirty_ = true;
}

void World::set_object_rule(uint32_t a, uint32_t b, int32_t rule, int32_t reason) {
    if (rule == CK_RULE_DEFAULT) object_rules_.erase(key(a, b));
    else object_rules_[key(a, b)] = Rule{rule, reason};
    pairs_dirty_ = true;
}

int32_t World::declared_status(const Key &pair) const {
    auto rule = object_rules_.find(pair);
    if (rule != object_rules_.end()) return rule->second.rule == CK_RULE_ALLOW ? rule->second.reason : CK_PAIR_CHECKED;
    const int32_t a = objects_.at(pair.first).body, b = objects_.at(pair.second).body;
    if (a != b) {
        auto body_rule = body_rules_.find(body_key(a, b));
        if (body_rule != body_rules_.end())
            return body_rule->second.rule == CK_RULE_ALLOW ? body_rule->second.reason : CK_PAIR_CHECKED;
    }
    if (is_static(a) && is_static(b)) return CK_PAIR_STATIC;
    if (a == b) return CK_PAIR_RIGID;
    if (reference_.count(pair)) return CK_PAIR_OVERLAPS_AT_REFERENCE;
    return CK_PAIR_CHECKED;
}

int32_t World::status(uint32_t a, uint32_t b) const {
    const Key pair = key(a, b);
    const int32_t declared = declared_status(pair);
    if (declared != CK_PAIR_CHECKED) return declared;
    return supported(objects_.at(pair.first), objects_.at(pair.second)) ? CK_PAIR_CHECKED : CK_PAIR_UNSUPPORTED;
}

bool World::supported(const Object &first, const Object &second) {
    const coal::CollisionGeometry *a = first.object->collisionGeometryPtr();
    const coal::CollisionGeometry *b = second.object->collisionGeometryPtr();
    // The same dispatch matrices and ordering as coal's query constructors,
    // without allocating a GJK solver just to ask whether a pair is supported.
    static const coal::CollisionFunctionMatrix collisions;
    static const coal::DistanceFunctionMatrix distances;
    const bool swap = a->getObjectType() == coal::OT_GEOM &&
                      (b->getObjectType() == coal::OT_BVH || b->getObjectType() == coal::OT_HFIELD);
    const auto x = swap ? b->getNodeType() : a->getNodeType();
    const auto y = swap ? a->getNodeType() : b->getNodeType();
    return distances.distance_matrix[x][y] &&
           (first.height_field || second.height_field || collisions.collision_matrix[x][y]);
}

void World::pose(Object &object) {
    if (object.body < 0) object.object->setTransform(transform_of(object.offset));
    else
        object.object->setTransform(transform_of(bodies_[size_t(object.body)].pose) * transform_of(object.offset));
    object.object->computeAABB();
    if (!tree_dirty_) { moved_.insert(object.object.get()); inflated_moved_.insert(object.object.get()); }
}

bool World::make_pair(uint32_t a, uint32_t b, Pair &pair) {
    const Key ordered = key(a, b);
    const Object &first = objects_.at(ordered.first), &second = objects_.at(ordered.second);
    pair.a = ordered.first;
    pair.b = ordered.second;
    pair.body_a = first.body;
    pair.body_b = second.body;
    const auto object_rule = object_rules_.find(ordered);
    const auto body_rule = body_rules_.find(body_key(first.body, second.body));
    pair.touch = object_rule != object_rules_.end() ? object_rule->second.rule == CK_RULE_TOUCH :
                 body_rule != body_rules_.end() && body_rule->second.rule == CK_RULE_TOUCH;
    pair.first = first.object.get();
    pair.second = second.object.get();
    pair.field = first.height_field ? 1 : second.height_field ? 2 : 0;
    if (!supported(first, second)) return false;
    // Eligibility is checked above, but query solvers are heavyweight. Broadphase
    // often rejects almost every pair, so retain only the lightweight pair record
    // until a collision or distance is actually requested.
    return true;
}

void World::rebuild_pairs() {
    if (!pairs_dirty_) return;
    recent_blocker_ = size_t(-1);
    pairs_.clear();
    unsupported_ = false;
    for (auto first = objects_.begin(); first != objects_.end(); ++first) {
        for (auto second = std::next(first); second != objects_.end(); ++second) {
            if (declared_status(Key(first->first, second->first)) != CK_PAIR_CHECKED) continue;
            Pair pair;
            if (!make_pair(first->first, second->first, pair)) {
                unsupported_ = true;
                continue;
            }
            pairs_.push_back(std::move(pair));
        }
    }
    pairs_dirty_ = false;
    tree_dirty_ = true;
}

namespace {

bool bounded(const coal::CollisionObject *object) {
    const auto kind = object->collisionGeometryPtr()->getNodeType();
    if (kind == coal::GEOM_PLANE || kind == coal::GEOM_HALFSPACE) return false;
    const auto &box = object->getAABB();
    return box.min_.allFinite() && box.max_.allFinite();
}

/** Keeps the search radius fixed: collect every nearby pair, not just the
 * first or the closest one visited by the tree. The caller restores id order. */
struct CandidateCallback : coal::DistanceCallBackBase {
    const std::unordered_map<const coal::CollisionObject *, uint32_t> &ids;
    const std::unordered_map<uint64_t, size_t> &indices;
    const double radius;
    std::vector<size_t> &result;
    CandidateCallback(const decltype(ids) ids, const decltype(indices) indices,
                      double radius, std::vector<size_t> &result)
        : ids(ids), indices(indices), radius(radius), result(result) {}
    bool distance(coal::CollisionObject *a, coal::CollisionObject *b, coal::CoalScalar &distance) override {
        // Coal prunes with strict <. One ULP includes boundary contact at zero
        // and at an exact margin, as the pair loop does.
        distance = std::nextafter(radius, std::numeric_limits<double>::infinity());
        auto first = ids.at(a), second = ids.at(b);
        if (first > second) std::swap(first, second);
        auto pair = indices.find((uint64_t(first) << 32) | second);
        if (pair != indices.end() && box_gap(*a, *b) <= radius) result.push_back(pair->second);
        return false;
    }
};

template<class Predicate>
struct AnyViolationCallback : coal::DistanceCallBackBase {
    Predicate &test;
    const double radius;
    bool found = false;
    AnyViolationCallback(Predicate &test, double radius) : test(test), radius(radius) {}
    bool distance(coal::CollisionObject *a, coal::CollisionObject *b, coal::CoalScalar &distance) override {
        distance = std::nextafter(radius, std::numeric_limits<double>::infinity());
        return found = test(a,b);
    }
};

} // namespace

void World::rebuild_tree() {
    if (!tree_dirty_) return;
    moving_tree_ = std::make_unique<coal::DynamicAABBTreeCollisionManager>();
    fixed_tree_ = std::make_unique<coal::DynamicAABBTreeCollisionManager>();
    inflated_moving_tree_.reset(); inflated_fixed_tree_.reset();
    inflated_objects_.clear(); inflated_ids_.clear(); inflated_padding_.clear(); inflated_moved_.clear();
    object_ids_.clear(); pair_indices_.clear(); unbounded_pairs_.clear();
    checked_fixed_pairs_.clear();
    for (auto &entry : objects_) {
        auto *object = entry.second.object.get();
        object_ids_.emplace(object, entry.first);
        if (!bounded(object)) continue;
        auto &tree = is_static(entry.second.body) ? fixed_tree_ : moving_tree_;
        tree->registerObject(object);
    }
    for (size_t i = 0; i < pairs_.size(); ++i) {
        const auto &pair = pairs_[i];
        if (!bounded(pair.first) || !bounded(pair.second)) unbounded_pairs_.push_back(i);
        else {
            pair_indices_.emplace(pair_index_key(pair.a,pair.b),i);
            if (is_static(pair.body_a) && is_static(pair.body_b)) checked_fixed_pairs_.push_back(i);
        }
    }
    moving_tree_->setup(); fixed_tree_->setup();
    moved_.clear(); tree_dirty_ = false;
}

void World::update_tree() {
    rebuild_tree();
    if (!moved_.empty()) {
        std::vector<coal::CollisionObject *> moving, fixed;
        for (auto *object : moved_) {
            if (!bounded(object)) continue;
            const auto id = object_ids_.at(object);
            (is_static(objects_.at(id).body) ? fixed : moving).push_back(object);
        }
        if (!moving.empty()) moving_tree_->update(moving);
        if (!fixed.empty()) fixed_tree_->update(fixed);
        moved_.clear();
    }
}

void World::update_inflated_tree(const double *inflation) {
    const bool create = !inflated_moving_tree_;
    std::set<uint32_t> changed;
    if (create) {
        inflated_moving_tree_ = std::make_unique<coal::DynamicAABBTreeCollisionManager>();
        inflated_fixed_tree_ = std::make_unique<coal::DynamicAABBTreeCollisionManager>();
        inflated_padding_.assign(bodies_.size(), 0.0);
        for (const auto &entry : objects_) changed.insert(entry.first);
    } else {
        for (auto *object : inflated_moved_) changed.insert(object_ids_.at(object));
        for (size_t body = 0; body < bodies_.size(); ++body)
            if (inflated_padding_[body] != inflation[body])
                changed.insert(bodies_[body].objects.begin(), bodies_[body].objects.end());
    }
    std::vector<coal::CollisionObject *> moving, fixed;
    for (uint32_t id : changed) {
        const auto &source = objects_.at(id);
        if (!bounded(source.object.get())) continue;
        auto box = source.object->getAABB();
        const double padding = source.body < 0 ? 0.0 : inflation[source.body];
        if (padding > 0.0) for (int k = 0; k < 3; ++k) {
            // Round outward: a boundary pair must survive both subtraction
            // and coal's strict distance pruning, including very small bounds.
            box.min_[k] = std::nextafter(box.min_[k] - padding, -INFINITY);
            box.max_[k] = std::nextafter(box.max_[k] + padding, INFINITY);
        }
        if (create) {
            auto proxy = std::make_unique<coal::CollisionObject>(source.object->collisionGeometry(), false);
            proxy->getAABB() = box;
            inflated_ids_.emplace(proxy.get(), id);
            auto &tree = is_static(source.body) ? inflated_fixed_tree_ : inflated_moving_tree_;
            tree->registerObject(proxy.get());
            inflated_objects_.emplace(id, std::move(proxy));
        } else {
            auto *proxy = inflated_objects_.at(id).get();
            if (proxy->getAABB() == box) continue;
            proxy->getAABB() = box;
            (is_static(source.body) ? fixed : moving).push_back(proxy);
        }
    }
    if (create) {
        inflated_moving_tree_->setup(); inflated_fixed_tree_->setup();
    } else {
        // coal's update keeps a leaf whose box contains the new one. Bounds shrink as a planner halves an edge, so
        // the first, widest boxes would stay and every later query would test nearly every pair: reinsert the leaves.
        const auto reinsert = [](coal::DynamicAABBTreeCollisionManager &tree,
                                 const std::vector<coal::CollisionObject *> &proxies) {
            if (proxies.empty()) return;
            for (auto *proxy : proxies) {
                tree.unregisterObject(proxy);
                tree.registerObject(proxy);
            }
            tree.setup();
        };
        reinsert(*inflated_moving_tree_, moving);
        reinsert(*inflated_fixed_tree_, fixed);
    }
    inflated_moved_.clear();
    std::copy(inflation, inflation + bodies_.size(), inflated_padding_.begin());
}

World::Candidates World::candidates(double radius) {
    radius = std::max(radius, 0.0);
    Candidates result(pairs_.size());
    // Keep the original pair loop without allocation on small scenes and
    // unbounded searches. Dirty poses remain pending for the next tree query.
    if (!use_tree() || !std::isfinite(radius)) return result;
    result.filtered = true;
    update_tree();
    result.indices = unbounded_pairs_;
    CandidateCallback callback(object_ids_,pair_indices_,radius,result.indices);
    moving_tree_->distance(&callback);
    moving_tree_->distance(fixed_tree_.get(),&callback);
    // Explicit Check rules may override the ordinary static-static exclusion.
    for (size_t index : checked_fixed_pairs_) {
        const auto &pair = pairs_[index];
        if (box_gap(*pair.first, *pair.second) <= radius) result.indices.push_back(index);
    }
    std::sort(result.indices.begin(),result.indices.end());
    result.indices.erase(std::unique(result.indices.begin(),result.indices.end()),result.indices.end());
    return result;
}

coal::ComputeDistance &World::distance_query(Pair &pair) {
    if (!pair.distance)
        pair.distance = std::make_unique<coal::ComputeDistance>(pair.first->collisionGeometryPtr(),
                                                               pair.second->collisionGeometryPtr());
    return *pair.distance;
}

coal::ComputeCollision &World::collision_query(Pair &pair) {
    if (!pair.collide)
        pair.collide = std::make_unique<coal::ComputeCollision>(pair.first->collisionGeometryPtr(),
                                                                pair.second->collisionGeometryPtr());
    return *pair.collide;
}

bool World::collides(Pair &pair, double margin, coal::CollisionRequest &request) {
    if (pair.touch && margin == 0.0) {
        coal::DistanceRequest distance_request(false, true);
        coal::DistanceResult result;
        // A contact interface may touch. This absolute precision allowance is
        // numerical (one nanometre), not an engineering clearance or compliance.
        return distance_query(pair)(pair.first->getTransform(), pair.second->getTransform(), distance_request, result) < -1e-9;
    }
    // Coal's no-contact convex fast path can miss a sphere wholly inside a
    // point hull, as well as contact made only by a swept-sphere radius.
    // Signed distance accounts for both penetration and geometric inflation.
    const auto convex = [](const coal::CollisionObject *object) {
        return object->collisionGeometryPtr()->getNodeType() == coal::GEOM_CONVEX;
    };
    if (pair.field || convex(pair.first) || convex(pair.second)) {
        coal::DistanceRequest distance_request(false, true);
        coal::DistanceResult result;
        return distance_query(pair)(pair.first->getTransform(), pair.second->getTransform(), distance_request, result) <=
               margin;
    }
    request.security_margin = margin;
    coal::CollisionResult result;
    collision_query(pair)(pair.first->getTransform(), pair.second->getTransform(), request, result);
    return result.isCollision();
}

void World::measure(Pair &pair, PairResult &out) {
    out.a = pair.a;
    out.b = pair.b;
    out.body_a = pair.body_a;
    out.body_b = pair.body_b;
    coal::DistanceRequest request(true, true);
    coal::DistanceResult result;
    out.distance = distance_query(pair)(pair.first->getTransform(), pair.second->getTransform(), request, result);
    for (int k = 0; k < 3; ++k) {
        out.point_a[k] = result.nearest_points[0][k];
        out.point_b[k] = result.nearest_points[1][k];
        out.normal[k] = result.normal[k];
    }
}

uint32_t World::allow_overlapping(const std::vector<int32_t> &bodies) {
    const std::set<int32_t> within(bodies.begin(), bodies.end());
    for (auto it = reference_.begin(); it != reference_.end();)
        it = within.count(objects_.at(it->first).body) && within.count(objects_.at(it->second).body)
                 ? reference_.erase(it)
                 : std::next(it);
    pairs_dirty_ = true;
    rebuild_pairs();
    coal::CollisionRequest request(coal::NO_REQUEST, 1);
    std::vector<Key> overlapping;
    const auto nearby = candidates(0.0);
    for (size_t i = 0; i < nearby.size(); ++i) {
        Pair &pair = pairs_[nearby[i]];
        if (pair.body_a == pair.body_b || !within.count(pair.body_a) || !within.count(pair.body_b)) continue;
        const Key ordered(pair.a, pair.b);
        if (object_rules_.count(ordered) || body_rules_.count(body_key(pair.body_a, pair.body_b))) continue;
        if (!pair.first->getAABB().overlap(pair.second->getAABB())) continue;
        if (collides(pair, 0.0, request)) overlapping.push_back(ordered);
    }
    reference_.insert(overlapping.begin(), overlapping.end());
    pairs_dirty_ = true;
    return uint32_t(overlapping.size());
}

bool World::check(double margin, std::vector<PairResult> &out) {
    out.clear();
    rebuild_pairs();
    if (unsupported_) return false;
    coal::CollisionRequest request(coal::NO_REQUEST, 1);
    const auto nearby = candidates(margin);
    for (size_t i = 0; i < nearby.size(); ++i) {
        Pair &pair = pairs_[nearby[i]];
        const coal::AABB &a = pair.first->getAABB(), &b = pair.second->getAABB();
        if (margin > 0.0 ? a.distance(b) > margin : !a.overlap(b)) continue;
        if (!collides(pair, margin, request)) continue;
        PairResult found;
        found.a = pair.a;
        found.b = pair.b;
        found.body_a = pair.body_a;
        found.body_b = pair.body_b;
        found.required = margin;
        out.push_back(found);
    }
    return true;
}

bool World::distances(double query, std::vector<PairResult> &out) {
    out.clear();
    rebuild_pairs();
    if (unsupported_) return false;
    const auto nearby = candidates(query);
    for (size_t i = 0; i < nearby.size(); ++i) {
        Pair &pair = pairs_[nearby[i]];
        // Boxes never report penetration: a negative query still needs every overlapping pair.
        if (pair.first->getAABB().distance(pair.second->getAABB()) > std::max(query, 0.0)) continue;
        PairResult found;
        measure(pair, found);
        if (found.distance < query) out.push_back(found);
    }
    std::stable_sort(out.begin(), out.end(),
                     [](const PairResult &x, const PairResult &y) { return x.distance < y.distance; });
    return true;
}

bool World::pair_distance(uint32_t a, uint32_t b, PairResult &out) {
    Pair pair;
    if (!make_pair(a, b, pair)) return false;
    measure(pair, out);
    return true;
}

void World::set_object_margins(uint32_t a, uint32_t b, double air, double contact) {
    object_margins_dirty_ = true;
    if (air < 0 && contact < 0) object_margins_.erase(key(a, b));
    else object_margins_[key(a, b)] = {air, contact};
}

double World::required_margin(const Pair &pair, const Margins &classes) const {
    double required = classes.between(group_of(pair.body_a), group_of(pair.body_b));
    auto found = object_margins_.find(key(pair.a, pair.b));
    if (found != object_margins_.end()) {
        double value = classes.contact ? found->second.contact : found->second.air;
        if (value >= 0) required = value;
    }
    return classes.ceiling < 0 ? required : std::min(required, classes.ceiling);
}

double World::query_radius(const Margins &margins, const double *inflation) const {
    double radius = 0.0;
    for (uint32_t g = 0; g < margins.groups; ++g)
        for (uint32_t h = g; h < margins.groups; ++h) radius = std::max(radius,margins.between(g,h));
    if (object_margins_dirty_) {
        maximum_object_margins_ = {0.0, 0.0};
        for (const auto &entry : object_margins_) {
            maximum_object_margins_.air = std::max(maximum_object_margins_.air, entry.second.air);
            maximum_object_margins_.contact = std::max(maximum_object_margins_.contact, entry.second.contact);
        }
        object_margins_dirty_ = false;
    }
    const double override_radius = margins.contact ? maximum_object_margins_.contact : maximum_object_margins_.air;
    radius = std::max(radius, margins.ceiling < 0 ? override_radius : std::min(override_radius, margins.ceiling));
    if (inflation) {
        double most = 0.0;
        for (size_t i = 0; i < bodies_.size(); ++i) most = std::max(most,inflation[i]);
        radius += 2*most;
    }
    return radius;
}

bool World::any_violation(const Margins &margins, const double *inflation, bool &found,
                          const int32_t *rigid_groups, const RelativeInflation *relative) {
    found = false;
    broadphase_tests_ = 0;
    rebuild_pairs();
    if (unsupported_) return false;
    coal::CollisionRequest request(coal::NO_REQUEST, 1);
    auto blocked = [&](size_t index) {
        Pair &pair = pairs_[index];
        double required = required_margin(pair, margins);
        const bool rigid = rigid_groups && pair.body_a >= 0 && pair.body_b >= 0 &&
            rigid_groups[pair.body_a] > 0 && rigid_groups[pair.body_a] == rigid_groups[pair.body_b];
        if (inflation && pair.body_a != pair.body_b && !rigid) {
            double motion = (pair.body_a >= 0 ? inflation[pair.body_a] : 0.0) +
                            (pair.body_b >= 0 ? inflation[pair.body_b] : 0.0);
            if (relative && pair.body_a >= 0 && pair.body_b >= 0) {
                auto entry = relative->indices->find(relative_pair_key(pair.body_a, pair.body_b));
                if (entry != relative->indices->end()) motion = std::min(motion, relative->values[entry->second]);
            }
            required += motion;
        }
        if (box_gap(*pair.first, *pair.second) > required || !collides(pair, required, request)) return false;
        recent_blocker_ = index;
        return true;
    };
    // This is a hint, never a cached answer: current poses, margins and motion
    // bounds are checked again. Pair/topology rebuilds invalidate the index.
    if (recent_blocker_ < pairs_.size() && blocked(recent_blocker_)) { found = true; return true; }
    const double full_radius = query_radius(margins, inflation);
    if (!use_tree() || !std::isfinite(full_radius)) {
        for (size_t i = 0; i < pairs_.size(); ++i) if (blocked(i)) { found = true; break; }
        return true;
    }
    // Body motion bounds belong to the individual object boxes. Using the
    // largest bound as a global search radius makes every small/static object
    // query the swept neighbourhood of the fastest-moving link.
    coal::DynamicAABBTreeCollisionManager *moving, *fixed;
    if (inflation) {
        rebuild_tree();
        update_inflated_tree(inflation);
        moving = inflated_moving_tree_.get(); fixed = inflated_fixed_tree_.get();
    } else {
        update_tree();
        moving = moving_tree_.get(); fixed = fixed_tree_.get();
    }
    const double radius = query_radius(margins, nullptr);
    const auto &ids = inflation ? inflated_ids_ : object_ids_;
    for (size_t index : unbounded_pairs_) if (blocked(index)) { found = true; return true; }
    auto test = [&](coal::CollisionObject *a, coal::CollisionObject *b) {
        ++broadphase_tests_;
        auto pair = pair_indices_.find(pair_index_key(ids.at(a), ids.at(b)));
        return pair != pair_indices_.end() && blocked(pair->second);
    };
    AnyViolationCallback<decltype(test)> callback(test, radius);
    moving->distance(&callback);
    if (!callback.found) moving->distance(fixed, &callback);
    if (!callback.found) for (size_t index : checked_fixed_pairs_) {
        if (blocked(index)) { callback.found = true; break; }
    }
    found = callback.found;
    return true;
}

bool World::violation(const Margins &margins, const double *inflation, bool &found, PairResult &out) {
    found = false;
    rebuild_pairs();
    if (unsupported_) return false;
    coal::CollisionRequest request(coal::NO_REQUEST, 1);
    const auto nearby = candidates(query_radius(margins,inflation));
    for (size_t i = 0; i < nearby.size(); ++i) {
        Pair &pair = pairs_[nearby[i]];
        double required = required_margin(pair, margins);
        if (inflation && pair.body_a != pair.body_b) {
            if (pair.body_a >= 0) required += inflation[pair.body_a];
            if (pair.body_b >= 0) required += inflation[pair.body_b];
        }
        if (box_gap(*pair.first, *pair.second) > required) continue;
        if (!collides(pair, required, request)) continue;
        measure(pair, out);
        out.required = required;
        found = true;
        return true;
    }
    return true;
}

bool World::closest(const Margins &margins, bool &found, PairResult &out) {
    found = false;
    rebuild_pairs();
    if (unsupported_) return false;
    double best = INFINITY;
    Candidates indices(pairs_.size());
    PairResult seed;
    const bool tree = use_tree() && !pairs_.empty();
    if (tree) {
        // The first pair supplies a finite search radius. Every pair that can
        // beat it is retained, then evaluated in precisely the old id order.
        measure(pairs_.front(),seed);
        indices = candidates(seed.distance);
        if (indices.filtered && (indices.indices.empty() || indices.indices.front() != 0))
            indices.indices.insert(indices.indices.begin(),0);
    }
    for (size_t i = 0; i < indices.size(); ++i) {
        const size_t index = indices[i];
        Pair &pair = pairs_[index];
        if (found && box_gap(*pair.first, *pair.second) >= best) continue;
        PairResult candidate;
        if (tree && index == 0) candidate = seed;
        else measure(pair, candidate);
        if (found && !(candidate.distance < best)) continue;
        candidate.required = required_margin(pair, margins);
        out = candidate;
        best = candidate.distance;
        found = true;
    }
    return true;
}

} // namespace ck
