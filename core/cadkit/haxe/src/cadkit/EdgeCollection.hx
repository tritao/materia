package cadkit;

import cadkit.EdgeQuery;

/** Lazy indexed edges; no native edge handles are allocated until at(). */
class EdgeCollection {
  private final owner:Shape;

  public function new(owner:Shape) {
    this.owner = owner;
  }

  public function count():Int {
    return owner.subshapeCount(CadKit.ShapeKind.Edge);
  }

  public function at(index:Int):Edge {
    return new Edge(owner.subshape(CadKit.ShapeKind.Edge, index));
  }

  public function first(predicate:Edge->Bool):Null<Edge> {
    for (index in 0...count()) {
      var value = at(index), found = false;
      defer {
        if (!found) value.close();
      }
      found = predicate(value);
      if (found) return value;
    }
    return null;
  }

  public function query():EdgeQuery {
    return EdgeQuery.from(owner);
  }

  public function all():Array<Edge> {
    return query().all();
  }

  public function unique():Edge {
    return query().unique();
  }

}
