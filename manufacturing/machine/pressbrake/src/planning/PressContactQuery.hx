package materia.machine.pressbrake.planning;

import materia.cad.sheetmetal.Sheet;
import materia.material.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Analytic refinement prevents rounded bending contact from becoming a false prism collision. */
class PressContactQuery {
  final sections:PressSectionQuery;

  public function new() {
    sections = PressSectionQuery();
  }

  /** Null requests the general error-aware query; false proves no positive material overlap for this pair. */
  public function overlap(sheet:Sheet, pose:PressSheetPose, body:PressCollisionBody, tool:PressToolContact):Null<Bool> {
    switch body.owner {
      case SheetWall(_):
        if (body.error != 0) return null;
        return exactPrisms(body.pieces(), tool);
      case SheetBend(id):
        final material = body.materialBounds();
        for (contact in tool.prisms()) {
          if (PressCollisionBody.apart(material, contact.bounds())) continue;
          final sections = PressBendSection.of(sheet.bend(id),
            pose.evaluation.bend(id),
            pose.placement,
            contact.start,
            contact.end);
          if (sections == null) {
            if (PressBendToolSeparation.clear(pose.evaluation.bend(id), pose.placement, contact)) continue;
            return null;
          }
          for (section in sections) {
            if (this.sections.overlap(section, contact.section)) return true;
          }
        }
        return false;
      case _:
        throw SheetDiagnosis("press.contact-body", "Tool contact refinement requires evaluated sheet material");
    }
  }

  /** Any exact convex material, including a gripper box, against the authored tool sections. */
  public function exactPrisms(prisms:ReadonlyArray<ConvexPrism>, tool:PressToolContact):Bool {
    for (prism in prisms) {
      final bounds = prismBounds(prism);
      for (contact in tool.prisms()) {
        if (PressCollisionBody.apart(bounds, contact.bounds())) continue;
        final section = PressPrismSection.of(prism, contact.start, contact.end);
        if (section != null && sections.overlap(section, contact.section)) return true;
      }
    }
    return false;
  }

  static function prismBounds(prism:ConvexPrism):Array<Float> {
    final b = [
      Math.POSITIVE_INFINITY,
      Math.POSITIVE_INFINITY,
      Math.POSITIVE_INFINITY,
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY
    ];
    for (point in prism.vertices()) {
      b[0] = Math.min(b[0], point.x);
      b[1] = Math.min(b[1], point.y);
      b[2] = Math.min(b[2], point.z);
      b[3] = Math.max(b[3], point.x);
      b[4] = Math.max(b[4], point.y);
      b[5] = Math.max(b[5], point.z);
    }
    return b;
  }
}
