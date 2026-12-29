package materia.process;

import materia.process.skill.WeldPlan.WeldSegment;
import materia.process.skill.WeldPlan;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** A finite joint's ends need an interior observed section. Centre the wire
 * half a projected contact radius inside each run end, retaining contact
 * coverage of the authored boundary and the original CAD root prior. */
class WeldContactPath {
  static function inset(segment:WeldSegment, atStart:Bool, diameter:Float):Float {
    final tangent = segment.stop.translation().sub(segment.start.translation()).normalized();
    final wire = (atStart ? segment.start : segment.stop).rotation().rotate(Vec3(0, 0, 1));
    final along = wire.dot(tangent);
    final radius = diameter / 2 * Math.sqrt(Math.max(0.0, 1 - along * along));
    if (radius < 1e-6) throw "Tracked wire has no transverse contact footprint at the joint end";
    return radius / 2;
  }

  public static function interiorEnds(plan:WeldPlan, wireDiameterMeters:Float):WeldPlan {
    if (plan == null || !Math.isFinite(wireDiameterMeters) || wireDiameterMeters <= 0)
      throw "Tracked contact path needs its CAD wire diameter";
    final first = inset(plan.segments[0], true, wireDiameterMeters);
    final last = inset(plan.segments[plan.segments.length - 1], false, wireDiameterMeters);
    final segments:Array<WeldSegment> = [];
    for (index in 0...plan.segments.length) {
      final segment = plan.segments[index];
      final a = index == 0 ? first : 0.0;
      final b = index == plan.segments.length - 1 ? last : 0.0;
      if (segment.length() - a - b <= 1e-6) throw "Joint is too short for the tracked wire contact footprint";
      final direction = segment.stop.translation().sub(segment.start.translation()).normalized();
      segments.push(WeldSegment(Transform3.from(segment.start.translation().add(direction.scale(a)),
        segment.start.rotation()),
        Transform3.from(segment.stop.translation().sub(direction.scale(b)), segment.stop.rotation()), segment.name,
        segment.open, segment.joint));
    }
    return WeldPlan(segments, plan.parameters, plan.weaveStart + first, plan.weaveTotal);
  }
}
