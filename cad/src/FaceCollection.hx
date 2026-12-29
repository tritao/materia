package materia.cad;

/** Lazy indexed faces; no native face handles are allocated until at(). */
class FaceCollection {

  public function new(private final owner:Shape) {}

  public function count():Int {
    return owner.subshapeCount(CadKit.ShapeKind.Face);
  }

  public function at(index:Int):Face {
    return Face(owner.subshape(CadKit.ShapeKind.Face, index), index);
  }

  public function first(predicate:(Face) -> Bool):Null<Face> {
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

  public function query():FaceQuery {
    return FaceQuery.from(owner);
  }

  public function all():Array<Face> {
    return query().all();
  }

  public function unique():Face {
    return query().unique();
  }

}
