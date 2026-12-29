package materia.cad;

/** Lazy indexed vertices; no native vertex handles are allocated until at(). */
class VertexCollection {

  public function new(private final owner:Shape) {}

  public function count():Int {
    return owner.subshapeCount(CadKit.ShapeKind.Vertex);
  }

  public function at(index:Int):Vertex {
    return Vertex(owner.subshape(CadKit.ShapeKind.Vertex, index));
  }

  public function first(predicate:(Vertex) -> Bool):Null<Vertex> {
    for (index in 0...count()) {
      final value = at(index);
      var found = false;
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
