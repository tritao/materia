package materia.machine.component;

import materia.cad.parametric.HoleSpec;
import materia.cad.parametric.HoleSpec.HoleKind;
import materia.cad.parametric.HoleSpec.HoleKinds;
import materia.machine.component.ManufacturingRoute.RouteHole;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Between a hole table row (`RouteHole`) and the hole record a recording cuts (`HoleSpec`), in a part's frame. */
class RouteHoles {
  /**
   * `hole` as a hole record, `transform` taking the frame the row is given in to the part's own. The row's mouth and direction
   * become the hole's face frame (its x axis is any direction across the hole: a round hole does not depend on it).
   */
  public static function spec(hole:RouteHole, transform:AssemblyFrame):HoleSpec {
    final p = F.transformPoint(transform, hole.position[0], hole.position[1], hole.position[2]);
    final d = F.transformVector(transform, hole.direction[0], hole.direction[1], hole.direction[2]);
    final helper = Math.abs(d.z) < 0.9 ? {x: 0.0, y: 0.0, z: 1.0} : {x: 1.0, y: 0.0, z: 0.0};
    final dot = helper.x * d.x + helper.y * d.y + helper.z * d.z;
    final across = {x: helper.x - dot * d.x, y: helper.y - dot * d.y, z: helper.z - dot * d.z};
    if (hole.slotLength != null
      && hole.slotLength > 0) {
      throw 'Hole ${hole.id} is a slot, which a hole record does not describe yet';
    }
    final tapped = hole.kind == "tapped";
    return {
      frame: BoltedFace.frameOf(p, d, across),
      x: 0,
      y: 0,
      diameter: hole.diameter,
      depth: hole.depth,
      kind: kindOf(hole),
      fit: hole.fit,
      nominal: tapped ? null : hole.nominal,
      name: hole.id
    };
  }

  /** A table row's kind as a hole record's: a tapped row's thread from the screw catalogue, a clearance row's screw. */
  public static function kindOf(hole:RouteHole):HoleKind {
    return switch hole.kind {
      case "tapped":
        if (hole.thread == null) throw 'Tapped hole ${hole.id} names no thread';
        MountingHoles.tappedKind(hole.thread);
      case "clearance": Clearance({screw: hole.thread});
      case "dowel": Dowel;
      case "bore": Bore;
      case other: throw 'Hole ${hole.id} is a $other hole, which a hole record does not describe';
    }
  }

  /** The table row for `spec` (its own frame), named `id`. */
  public static function route(spec:HoleSpec, id:String):RouteHole {
    final p = F.transformPoint(spec.frame, spec.x, spec.y, 0);
    final d = F.transformVector(spec.frame, 0, 0, 1);
    final thread = HoleKinds.thread(spec.kind);
    final nominal = thread != null ? thread.spec.majorDiameter : spec.nominal ?? spec.diameter;
    return {
      id: id,
      kind: spec.kind == null ? "clearance" : HoleKinds.name(spec.kind),
      thread: HoleKinds.designation(spec.kind),
      diameter: spec.diameter,
      nominal: nominal,
      fit: spec.fit,
      depth: spec.depth,
      position: [p.x, p.y, p.z],
      direction: [d.x, d.y, d.z]
    };
  }
}
