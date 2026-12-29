package materia.framing;

import materia.bim.core.Building;
import materia.bim.core.PadFooting.ConcreteBox;

/** Direct concrete supports for orthogonal wall tracks. Coordinates are in
    building space. The rectangular courses may share internal boundaries. */
struct FoundationSupport {
  public final id:String;
  public final level:String;
  public final mode:String;
  public final top:Float;
  public final bottom:Float;
  public final boxes:Array<ConcreteBox>;
  public final key:String;

  public static function from(building:Building):Null<FoundationSupport> {
    final strip = building.foundation;
    final raft = building.raft;
    if (strip != null && strip.pours.length == 0 && strip.boxes.length > 0) {
      return FoundationSupport(strip.id, strip.spec.level, "strip", strip.top, strip.bottom, strip.boxes,
        strip.key());
    }
    if (raft != null && raft.polygon == null && raft.parts.length > 0)
      return FoundationSupport(raft.id, raft.spec.level, "raft", raft.top, raft.bottom, raft.parts, raft.key());
    return null;
  }

  /** Subtract the union of the concrete courses from the required clearance
      prism. A seam between courses is not an exposed concrete edge. */
  public function covers(x:Float, y:Float):Bool {
    final m = BaseAnchor.edge;
    var missing = [ConcreteBox(x - m, y - m, top - BaseAnchor.minimumDepth, x + m, y + m, top)];
    for (box in boxes) {
      if (box.path != null || box.east <= x - m || box.west >= x + m || box.north <= y - m
        || box.south >= y + m) {
        continue;
      }
      final next:Array<ConcreteBox>= [];
      for (piece in missing) piece.subtract(box, next);
      if (next.length == 0) return true;
      missing = next;
    }
    return false;
  }
}
