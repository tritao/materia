package materia.cad.sheetmetal;

import materia.cad.sheetmetal.FlatDomain.FlatOwner;

/** One mapped material patch retains its graph owner for design findings. */
class FlatDomain {
  public function new(public final owner:FlatOwner, public final outline:WallOutline) {}
  public function identity():String {
    return switch (owner) {
      case Wall(id):
        "wall:" + id;
      case Bend(id):
        "bend:" + id;
    };
  }
}

/** Transient graph ownership, without native-name parsing or contour indices. */
enum FlatOwner {
  Wall(id:Int);
  Bend(id:Int);
}
