package materia.cad;

/** Lazy indexed edges; no native edge handles are allocated until at(). */
class EdgeCollection {

  public function new(private final owner:Shape) {}

  public function count():Int {
    return owner.subshapeCount(CadKit.ShapeKind.Edge);
  }

  public function at(index:Int):Edge {
    return Edge(owner.subshape(CadKit.ShapeKind.Edge, index));
  }

  public function first(predicate:(Edge) -> Bool):Null<Edge> {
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
