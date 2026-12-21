package processkit;

import processkit.skill.WeldPlan.WeldSegment;
import processkit.skill.WeldPlan;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** A finite joint's ends need an interior observed section. Centre the wire
 * half a projected contact radius inside each run end, retaining contact
 * coverage of the authored boundary and the original CAD root prior. */
class WeldContactPath {
  static function inset(segment:WeldSegment, atStart:Bool, diameter:Float):Float {
    var tangent = segment.stop.translation().sub(segment.start.translation()).normalized();
    var wire = (atStart ? segment.start : segment.stop).rotation().rotate(new Vec3(0, 0, 1));
    var along = wire.dot(tangent);
    var radius = diameter / 2 * Math.sqrt(Math.max(0.0, 1 - along * along));
    if (radius < 1e-6) throw "Tracked wire has no transverse contact footprint at the joint end";
    return radius / 2;
  }

  public static function interiorEnds(plan:WeldPlan, wireDiameterMeters:Float):WeldPlan {
    if (plan == null || !Math.isFinite(wireDiameterMeters) || wireDiameterMeters <= 0)
      throw "Tracked contact path needs its CAD wire diameter";
    var first = inset(plan.segments[0], true, wireDiameterMeters);
    var last = inset(plan.segments[plan.segments.length - 1], false, wireDiameterMeters);
    var segments:Array<WeldSegment> = [];
    for (index in 0...plan.segments.length) {
      var segment = plan.segments[index],
        a = index == 0 ? first : 0.0,
        b = index == plan.segments.length - 1 ? last : 0.0;
      if (segment.length() - a - b <= 1e-6) throw "Joint is too short for the tracked wire contact footprint";
      var direction = segment.stop.translation().sub(segment.start.translation()).normalized();
      segments.push(new WeldSegment(Transform3.from(segment.start.translation().add(direction.scale(a)),
        segment.start.rotation()),
        Transform3.from(segment.stop.translation().sub(direction.scale(b)), segment.stop.rotation()), segment.name,
        segment.open, segment.joint));
    }
    return new WeldPlan(segments, plan.parameters, plan.weaveStart + first, plan.weaveTotal);
  }
}
