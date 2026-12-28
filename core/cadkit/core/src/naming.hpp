// Topological names for faces, edges and vertices (plans/TOPOLOGICAL_NAMING.md).
//
// Every shape carries an immutable ElementMap. Faces are named explicitly;
// edges and vertices are derived from their adjacent faces, except boundary
// and wire edges and their vertices, which keep tracked names. Names are
// canonical text: atoms are escaped ([A-Za-z0-9_.+-] kept, other bytes %XX),
// structure uses ( ) { } | , : and the weak markers # ~ @. A `{...}` clause
// tells the pieces of a split element apart and never holds another clause.
#pragma once

#include <NCollection_IndexedMap.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS_Shape.hxx>

#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

namespace cadkit_naming {

// Bumped whenever a rule change would rename an element (TN-D13).
constexpr std::uint32_t kSchemeVersion = 2;

enum class ElementKind { Face, Edge, Vertex, Solid };

using ShapeIndex = NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>;

// `text` as a name atom.
std::string atom(const std::string& text);
// A weak name depends on enumeration or geometric order (TN-D8).
bool is_weak(const std::string& name);

class ElementMap {
public:
    // Indexed like TopExp::MapShapes(shape, kind). Faces are always named;
    // an empty edge or vertex entry means "derive from the faces".
    std::vector<std::string> faces;
    std::vector<std::string> edges;
    std::vector<std::string> vertices;
    // Solids are tracked like faces: `solid` for the one body of a shape,
    // its feature's tag added by stamping, instance tags for copies.
    std::vector<std::string> solids;
    // Other names a merged face or solid also answers to (rule 4).
    std::vector<std::vector<std::string>> face_aliases;
    std::vector<std::vector<std::string>> solid_aliases;

    // The tracked names of `kind` (faces, solids, or edge/vertex overrides).
    std::vector<std::string>& tracked(ElementKind kind);
    // The aliases of faces or solids; edges and vertices have none.
    const std::vector<std::vector<std::string>>& aliases(ElementKind kind) const;

    // The final names of `kind` for `shape` (the shape this map belongs to).
    // Derived names are computed once and cached.
    const std::vector<std::string>& names(const TopoDS_Shape& shape, ElementKind kind) const;

private:
    void derive(const TopoDS_Shape& shape) const;
    mutable std::once_flag derived_once_;
    mutable std::vector<std::string> derived_edges_;
    mutable std::vector<std::string> derived_vertices_;
};

using ElementMapPtr = std::shared_ptr<const ElementMap>;

// A shape and its names, as an operation's input.
struct NamedShape {
    TopoDS_Shape shape;
    ElementMapPtr names;
    // The shape carries no names by design (cad_shape_without_names). `names` may then be null: an operation whose inputs are
    // all unnamed reads none and makes an unnamed result.
    bool unnamed = false;
};

// The names value of an unnamed result: what `propagate` and `carry_rigid` return when every input is unnamed, so an
// operation's result stays unnamed without the operation knowing about it. The shape table stores no names for it.
const ElementMapPtr& unnamed_marker();
bool is_unnamed_marker(const ElementMapPtr& names);

// A mutable copy of `names` (derived names are recomputed for it).
std::shared_ptr<ElementMap> editable_copy(const ElementMap& names);

// Weak index names (`face#k`), for shapes nothing has named yet.
ElementMapPtr index_names(const TopoDS_Shape& shape);

// Faces named by role: each (face, role) pair is matched by IsSame; faces
// without a role get weak index names.
ElementMapPtr role_names(const TopoDS_Shape& shape,
                         const std::vector<std::pair<TopoDS_Shape, std::string>>& roles);

// A box: faces `box.+x` ... `box.-z` from their outward normals.
ElementMapPtr box_names(const TopoDS_Shape& box);

// History of one operation, as the propagation rules read it.
// Elements an operation generated from one source element, each with its role
// (`side`, `fillet`, ...); a generated element is named `role(sources)` (rule 5).
using Generated = std::vector<std::pair<TopoDS_Shape, std::string>>;

class History {
public:
    virtual ~History() = default;
    virtual std::vector<TopoDS_Shape> modified(const TopoDS_Shape& source) = 0;
    virtual bool deleted(const TopoDS_Shape& source) = 0;
    // `slot` is the source's input position, for adapters whose roles depend on it.
    virtual Generated generated(const TopoDS_Shape& source, std::size_t slot) {
        (void)source;
        (void)slot;
        return {};
    }
};

// An adapter written at the operation's call site (TN2's per-operation adapters).
class LambdaHistory final : public History {
public:
    std::function<std::vector<TopoDS_Shape>(const TopoDS_Shape&)> on_modified;
    std::function<bool(const TopoDS_Shape&)> on_deleted;
    std::function<Generated(const TopoDS_Shape&, std::size_t)> on_generated;

    std::vector<TopoDS_Shape> modified(const TopoDS_Shape& source) override {
        return on_modified ? on_modified(source) : std::vector<TopoDS_Shape>{};
    }
    bool deleted(const TopoDS_Shape& source) override { return on_deleted ? on_deleted(source) : false; }
    Generated generated(const TopoDS_Shape& source, std::size_t slot) override {
        return on_generated ? on_generated(source, slot) : Generated{};
    }
};

// The non-null shapes of an OCCT list.
template <typename List>
std::vector<TopoDS_Shape> shapes_of(const List& list) {
    std::vector<TopoDS_Shape> result;
    for (const auto& shape : list) {
        if (!shape.IsNull()) result.push_back(shape);
    }
    return result;
}

// History of an OCCT algorithm with the BRepBuilderAPI_MakeShape interface.
template <typename Algorithm>
class AlgorithmHistory final : public History {
public:
    explicit AlgorithmHistory(Algorithm& algorithm) : algorithm_(algorithm) {}
    std::vector<TopoDS_Shape> modified(const TopoDS_Shape& source) override {
        std::vector<TopoDS_Shape> targets;
        for (const auto& target : algorithm_.Modified(source)) {
            if (!target.IsNull()) targets.push_back(target);
        }
        return targets;
    }
    bool deleted(const TopoDS_Shape& source) override { return algorithm_.IsDeleted(source); }

private:
    Algorithm& algorithm_;
};

// For algorithms without history that may copy edges (wire and face
// building): a source edge missing from the result maps to the one result
// edge on the same underlying curve.
class SharedCurveHistory final : public History {
public:
    explicit SharedCurveHistory(const TopoDS_Shape& result);
    std::vector<TopoDS_Shape> modified(const TopoDS_Shape& source) override;
    bool deleted(const TopoDS_Shape&) override { return false; }

private:
    ShapeIndex result_edges_;
};

// Names of `result`, carried from `inputs` through `history` (rules 1–7:
// unchanged and one-to-one modified elements keep their names; split pieces
// get `parent{faces bounding only this piece}`; merged elements keep the
// smallest name; generated elements get `role(sources)`; collisions between
// inputs get `@slot`; leftovers get weak index names).
ElementMapPtr propagate(const std::vector<NamedShape>& inputs, History* history, const TopoDS_Shape& result);

// The names of `input` carried to `result`, which is the same shape moved by a rigid transformation without copying (its
// elements are the input's, in the same order): every element keeps its name, so the names are copied by index instead of
// being matched element by element through a history. Throws if the element counts differ, which they cannot for such a move.
ElementMapPtr carry_rigid(const NamedShape& input, const TopoDS_Shape& result);

// `names` with the given faces named by role where they only had weak names
// (caps of lofts, which come from no single source element).
ElementMapPtr with_face_roles(const TopoDS_Shape& shape, const ElementMap& names,
                              const std::vector<std::pair<TopoDS_Shape, std::string>>& roles);

// The names of `sub`, a subshape of `parent`; its edges and vertices keep
// the parent's final names as tracked names.
ElementMapPtr restrict_to(const TopoDS_Shape& parent, const ElementMap& names, const TopoDS_Shape& sub);

// `names` with the subshapes of `kind` given the atoms in `seeds` (one per
// subshape; an empty entry keeps the current name).
ElementMapPtr seed(const TopoDS_Shape& shape, const ElementMap& names, ElementKind kind,
                   const std::vector<std::string>& seeds);

// `names` with `tag:` prefixed to every face name and tracked edge or vertex
// name that no input has (TN-D5). Pieces of an input's split element, and
// names that differ from an input's only by ordinal or slot, are not new.
ElementMapPtr stamp(const TopoDS_Shape& shape, const ElementMap& names, const std::string& tag,
                    const std::vector<NamedShape>& inputs);

// How well a stored name matches a candidate (TN-D9, TN-D10). A relative is
// the same name once split suffixes, ordinals and input slots are set aside;
// its overlap is the Jaccard index of the two names' split-suffix items (1
// when neither has any). Values match cad_name_match_grade.
enum class MatchGrade : std::uint32_t { None = 0, Relative = 1, Weak = 2, Exact = 3 };

struct NameMatch {
    MatchGrade grade;
    double overlap;
};

NameMatch match_name(const std::string& reference, const std::string& candidate);

// The tag that created the element (`f7` in `f7:fillet(...)`): the leading
// `tag:` of its name, or "" when it has none.
std::string creator_tag(const std::string& name);

// A name for people: roles in words, tags kept as `tag › ` (`f3 › top`,
// `f7 › fillet of edge between f3 › top and f3 › right`), instance tags as
// copies. Display only: never parse it or store it.
std::string label(const std::string& name);

// The final names of `kind`, newline-separated.
std::string joined_names(const TopoDS_Shape& shape, const ElementMap& names, ElementKind kind);

}  // namespace cadkit_naming
