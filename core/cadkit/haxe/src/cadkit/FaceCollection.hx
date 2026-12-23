package cadkit;

import cadkit.FaceQuery;

/** Lazy indexed faces; no native face handles are allocated until at(). */
class FaceCollection {
  private final owner:Shape;

  public function new(owner:Shape) {
    this.owner = owner;
  }

  public function count():Int {
    return owner.subshapeCount(CadKit.ShapeKind.Face);
  }

  public function at(index:Int):Face {
    return new Face(owner.subshape(CadKit.ShapeKind.Face, index), index);
  }

  public function first(predicate:Face->Bool):Null<Face> {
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
