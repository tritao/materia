#pragma once

#include "compound_geometry.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <mutex>

namespace nksim_mujoco::boundary {

inline void local_point(mjtNum out[3], const mjtNum point[3], const mjtNum origin[3], const mjtNum matrix[9]) {
    const mjtNum offset[3] = {point[0]-origin[0], point[1]-origin[1], point[2]-origin[2]};
    for (int i = 0; i < 3; ++i) out[i] = matrix[i]*offset[0]+matrix[i+3]*offset[1]+matrix[i+6]*offset[2];
}

// A negative tolerance requires strict interior. Unsupported shapes never hide a contact.
inline bool contains(const mjModel* m, const mjData* d, int geom, const mjtNum world[3], mjtNum tolerance, const ModelGeometry* geometry = nullptr) {
    mjtNum point[3]; local_point(point, world, d->geom_xpos+3*geom, d->geom_xmat+9*geom);
    const auto* size = m->geom_size+3*geom;
    switch (m->geom_type[geom]) {
    case mjGEOM_BOX:
        for (int i = 0; i < 3; ++i) if (std::abs(point[i]) > size[i]+tolerance) return false;
        return true;
    case mjGEOM_SPHERE:
        return size[0]+tolerance > 0 && mju_norm3(point) <= size[0]+tolerance;
    case mjGEOM_CAPSULE: {
        point[2] -= std::clamp(point[2], -size[1], size[1]);
        return size[0]+tolerance > 0 && mju_norm3(point) <= size[0]+tolerance;
    }
    case mjGEOM_CYLINDER:
        return size[0]+tolerance > 0 && std::hypot(point[0], point[1]) <= size[0]+tolerance &&
            std::abs(point[2]) <= size[1]+tolerance;
    case mjGEOM_MESH: {
        const auto held = geometry ? nullptr : lookup(m);
        if (!geometry) geometry = held.get();
        if (!geometry) return false;
        const auto& mesh = geometry->meshes[m->geom_dataid[geom]];
        if (mesh.planes.empty()) return false;
        for (int i = 0; i < 3; ++i) if (point[i] < mesh.minimum[i]-tolerance || point[i] > mesh.maximum[i]+tolerance) return false;
        for (const auto& plane : mesh.planes) if (mju_dot3(plane.data(),point)-plane[3] > tolerance) return false;
        return true;
    }
    default: return false;
    }
}

// Prove that the source face's relative interior is covered near the witness.
// Active planes of the other piece must admit every source-face direction;
// coincident exterior planes must admit its outward normal too. This excludes
// ghost side normals at a tiled top edge without hiding an exposed bore edge.
// The witness itself must belong to the other piece: no gap is jumped or inflated.
inline bool hidden(const mjModel* m, const mjData* d, int geom, const mjtNum point[3], const mjtNum normal[3], const ModelGeometry* geometry, const Point* face, std::size_t face_count) {
    const int body = m->geom_bodyid[geom];
    // Pair-only geometry can have different explicit partners even when all masks
    // are zero. A narrowphase callback cannot prove those partners equivalent.
    if (m->body_geomnum[body] < 2 || (!m->geom_contype[geom] && !m->geom_conaffinity[geom])) return false;
    const mjtNum tolerance = 1e-12*std::max(mjtNum(1), m->geom_rbound[geom]);
    auto occludes = [&](int other) {
        if (other == geom || !owns(m, other) || m->geom_contype[other] != m->geom_contype[geom] ||
            m->geom_conaffinity[other] != m->geom_conaffinity[geom] ||
            (m->geom_type[other] != mjGEOM_BOX && m->geom_type[other] != mjGEOM_MESH)) return false;
        if (!contains(m,d,other,point,tolerance,geometry)) return false;
        mjtNum local[3], outward[3], zero[3]{};
        local_point(local,point,d->geom_xpos+3*other,d->geom_xmat+9*other);
        local_point(outward,normal,zero,d->geom_xmat+9*other);
        std::array<Point,64> vertices{};
        for (std::size_t i = 0; i < face_count; ++i)
            local_point(vertices[i].data(),face[i].data(),d->geom_xpos+3*other,d->geom_xmat+9*other);
        auto covered_plane = [&](const mjtNum* n, mjtNum offset) {
            const mjtNum distance = mju_dot3(n,local)-offset;
            if (distance > tolerance) return false;
            if (distance < -tolerance) return true; // an open neighborhood already lies inside this plane
            bool enters = false;
            for (std::size_t i = 0; i < face_count; ++i) {
                const mjtNum side = mju_dot3(n,vertices[i].data())-mju_dot3(n,local);
                if (side > tolerance) return false; // part of this face remains exposed near the contact
                enters = enters || side < -tolerance;
            }
            // If both faces are coplanar, only an inward normal is covered.
            // Otherwise the source face's relative interior enters the other piece.
            return enters || mju_dot3(n,outward) <= 0;
        };
        if (m->geom_type[other] == mjGEOM_BOX) {
            for (int axis = 0; axis < 3; ++axis) for (mjtNum sign : {-1.0,1.0}) {
                mjtNum n[3]{}; n[axis] = sign;
                if (!covered_plane(n,m->geom_size[3*other+axis])) return false;
            }
        } else {
            const auto& planes = geometry->meshes[m->geom_dataid[other]].planes;
            if (planes.empty()) return false;
            for (const auto& plane : planes) if (!covered_plane(plane.data(),plane[3])) return false;
        }
        return true;
    };
    // MuJoCo's per-body BVH is expressed in the body's inertial frame. Use it
    // to avoid scanning hundreds of remote fixture pieces for every contact.
    const int first = m->body_bvhadr[body];
    if (first >= 0 && m->body_bvhnum[body] > 0) {
        mjtNum local[3]; local_point(local, point, d->xipos+3*body, d->ximat+9*body);
        std::array<int, 128> stack{}; int pending = 1; stack[0] = 0;
        while (pending) {
            const int node = first+stack[--pending];
            const auto* box = m->bvh_aabb+6*node;
            bool in_box = true;
            for (int i = 0; i < 3; ++i) if (std::abs(local[i]-box[i]) > box[i+3]+tolerance+16*std::numeric_limits<float>::epsilon()*(std::abs(box[i])+box[i+3])) in_box = false;
            if (!in_box) continue;
            const int other = m->bvh_nodeid[node];
            if (other >= 0) {if (occludes(other)) return true; continue;}
            if (pending+2 > static_cast<int>(stack.size())) break;
            for (int i = 0; i < 2; ++i) if (m->bvh_child[2*node+i] >= 0) stack[pending++] = m->bvh_child[2*node+i];
        }
        if (!pending) return false;
    }
    // Also handles a missing or unusually deep BVH without dropping geometry.
    const int start = m->body_geomadr[body];
    for (int i = 0; i < m->body_geomnum[body]; ++i) if (occludes(start+i)) return true;
    return false;
}

// EPA's averaged manifold witness can lie inside a thin prism. Classify the
// corresponding face of the actual convex geometry, rather than probing that
// approximate interior point along a slightly tilted collision normal.
inline bool internal_face(const mjModel* m, const mjData* d, int geom, const mjtNum witness[3], const mjtNum direction[3], const ModelGeometry* geometry = nullptr, bool use_cache = true) {
    const auto held = geometry ? nullptr : lookup(m);
    if (!geometry) geometry = held.get();
    if (!geometry) return false;
    if (m->geom_type[geom] != mjGEOM_MESH && m->geom_type[geom] != mjGEOM_BOX) return false;
    std::array<Point,64> face{}; std::size_t face_count = 0; std::size_t face_index = 0;
    mjtNum point[3], normal[3]{};
    local_point(point, witness, d->geom_xpos+3*geom, d->geom_xmat+9*geom);
    const mjtNum zero[3]{}; mjtNum local_direction[3];
    local_point(local_direction, direction, zero, d->geom_xmat+9*geom);
    mjtNum offset = 0;
    if (m->geom_type[geom] == mjGEOM_BOX) {
        int axis = 0;
        for (int i = 1; i < 3; ++i) if (std::abs(local_direction[i]) > std::abs(local_direction[axis])) axis = i;
        normal[axis] = local_direction[axis] >= 0 ? 1 : -1;
        face_index = 2*axis+(normal[axis] > 0 ? 1 : 0);
        offset = m->geom_size[3*geom+axis];
        for (mjtNum a : {-1.0,1.0}) for (mjtNum b : {-1.0,1.0}) {
            Point vertex{}; vertex[axis] = normal[axis]*offset;
            vertex[(axis+1)%3] = a*m->geom_size[3*geom+(axis+1)%3];
            vertex[(axis+2)%3] = b*m->geom_size[3*geom+(axis+2)%3];
            face[face_count++] = vertex;
        }
    } else {
        const auto& planes = geometry->meshes[m->geom_dataid[geom]].planes;
        if (planes.empty()) return false;
        const Plane* best = &planes[0]; mjtNum score = -2;
        for (const auto& plane : planes) {
            const mjtNum value = mju_dot3(plane.data(),local_direction);
            if (value > score) {score = value; best = &plane;}
        }
        face_index = best-planes.data();
        std::copy_n(best->data(),3,normal); offset = (*best)[3];
        const auto& vertices = geometry->meshes[m->geom_dataid[geom]].faces[best-planes.data()];
        if (vertices.size() < 3 || vertices.size() > face.size()) return false;
        for (const auto& vertex : vertices) face[face_count++] = vertex;
    }
    const mjtNum distance = mju_dot3(normal, point)-offset;
    for (int i = 0; i < 3; ++i) point[i] -= distance*normal[i];
    mjtNum surface[3], outward[3];
    mju_mulMatVec3(surface, d->geom_xmat+9*geom, point); mju_addTo3(surface, d->geom_xpos+3*geom);
    mju_mulMatVec3(outward, d->geom_xmat+9*geom, normal);
    const mjtNum tolerance = 1e-12*std::max(mjtNum(1), m->geom_rbound[geom]);
    if (!contains(m,d,geom,surface,tolerance,geometry) && m->geom_type[geom] == mjGEOM_MESH) {
        // Float-quantized native mesh vertices can put an EPA witness just past
        // an authored face edge. Map it to the nearest point on that face only
        // within the measured vertex error. Coverage still uses the original
        // hulls and strict tolerance, so this does not bridge authored gaps.
        const auto& mesh = geometry->meshes[m->geom_dataid[geom]];
        Point nearest{}; mjtNum best = std::numeric_limits<mjtNum>::infinity();
        for (std::size_t a = 0; a < face_count; ++a) for (std::size_t b = a+1; b < face_count; ++b) {
            mjtNum edge[3], delta[3]; mju_sub3(edge,face[b].data(),face[a].data()); mju_sub3(delta,point,face[a].data());
            const mjtNum length = mju_dot3(edge,edge);
            if (!(length > 0)) continue;
            const mjtNum along = std::clamp(mju_dot3(delta,edge)/length,mjtNum(0),mjtNum(1));
            Point candidate{}; for (int i = 0; i < 3; ++i) candidate[i] = face[a][i]+along*edge[i];
            mju_sub3(delta,point,candidate.data()); const mjtNum distance = mju_norm3(delta);
            if (distance < best) {best = distance; nearest = candidate;}
        }
        const mjtNum roundoff = 64*std::numeric_limits<mjtNum>::epsilon()*std::max(mjtNum(1),m->geom_rbound[geom]);
        if (best > mesh.witness_error+roundoff) return false;
        std::copy_n(nearest.data(),3,point);
        mju_mulMatVec3(surface,d->geom_xmat+9*geom,point); mju_addTo3(surface,d->geom_xpos+3*geom);
    }
    if (use_cache && static_cast<std::size_t>(geom) < geometry->coverage.size() && face_index < geometry->coverage[geom].size())
        return contains(m,d,geom,surface,tolerance,geometry) && cached_coverage(geometry->coverage[geom][face_index],point,tolerance);
    for (std::size_t i = 0; i < face_count; ++i) {
        Point world{}; mju_mulMatVec3(world.data(),d->geom_xmat+9*geom,face[i].data());
        mju_addTo3(world.data(),d->geom_xpos+3*geom); face[i] = world;
    }
    return contains(m, d, geom, surface, tolerance, geometry) && hidden(m, d, geom, surface, outward, geometry,face.data(),face_count);
}

inline std::array<std::array<mjfCollision, mjNGEOMTYPES>, mjNGEOMTYPES> original{};

inline int collide(const mjModel* m, mjData* d, mjPreContact* contacts, int first, int second, mjtNum margin) {
    const int count = original[m->geom_type[first]][m->geom_type[second]](m, d, contacts, first, second, margin);
    if (!owns(m, first) || !owns(m, second)) return count;
    const auto geometry = lookup(m);
    if (!geometry) return count;
    int retained = 0;
    for (int i = 0; i < count; ++i) {
        const auto& contact = contacts[i];
        mjtNum a[3], b[3], opposite[3];
        for (int axis = 0; axis < 3; ++axis) {
            a[axis] = contact.pos[axis]-0.5*contact.dist*contact.normal[axis];
            b[axis] = contact.pos[axis]+0.5*contact.dist*contact.normal[axis];
            opposite[axis] = -contact.normal[axis];
        }
        if (internal_face(m, d, first, a, contact.normal, geometry.get()) || internal_face(m, d, second, b, opposite, geometry.get())) continue;
        contacts[retained++] = contact;
    }
    return retained;
}

inline void install() {
    static std::once_flag once;
    std::call_once(once, [] {
        for (int i = 0; i < mjNGEOMTYPES; ++i) for (int j = 0; j < mjNGEOMTYPES; ++j) {
            original[i][j] = mjCOLLISIONFUNC[i][j];
            if (original[i][j]) mjCOLLISIONFUNC[i][j] = &collide;
        }
    });
}

} // namespace nksim_mujoco::boundary
