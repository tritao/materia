package cadkit;

import cadkit.VertexQuery;

/** Lazy indexed vertices; no native vertex handles are allocated until at(). */
class VertexCollection {
  private final owner:Shape;

  public function new(owner:Shape) {
    this.owner = owner;
  }

  public function count():Int {
    return owner.subshapeCount(CadKit.ShapeKind.Vertex);
  }

  public function at(index:Int):Vertex {
    return new Vertex(owner.subshape(CadKit.ShapeKind.Vertex, index));
  }

  public function first(predicate:Vertex->Bool):Null<Vertex> {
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

  public function query():VertexQuery {
    return VertexQuery.from(owner);
  }

  public function all():Array<Vertex> {
    return query().all();
  }

  public function unique():Vertex {
    return query().unique();
  }

}
