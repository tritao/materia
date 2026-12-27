import cadkit.modeling.Vector;
import hobber.HobberChipCover;
import hobber.HobberSkeleton;
import machinekit.assembly.PosedParts;
import materia.assembly.AssemblyFrames as F;

/** Actual-solid ingress samples complement the strict collision sweep. Includes
 * the carriage above the skirt aperture, so its running gap is not waived. */
class HobberChipGuardChecks {
  public static function run(machine:FlexsplineHobber):Array<String> {
    var model = new cadkit.modeling.AssemblyModel("mm");
    machine.addTo(model, "");
    var definition = model.definition("chip-coverage");
    for (i in 0...definition.joints.length) {
      var j = definition.joints[i];
      if (j.id == "X") {
        var limits = j.limits;
        definition.joints[i] = {
          id: j.id,
          type: j.type,
          role: j.role,
          parent: j.parent,
          parentConnector: j.parentConnector,
          child: j.child,
          childConnector: j.childConnector,
          axis: j.axis,
          limits: {
            lower: 20,
            upper: 115,
            velocity: limits.velocity,
            effort: limits.effort,
            overtravel: limits.overtravel,
            acceleration: limits.acceleration,
            jerk: limits.jerk,
            rackingTolerance: limits.rackingTolerance,
            assumptions: limits.assumptions,
            detents: limits.detents,
            rest: limits.rest
          },
          defaultValue: j.defaultValue,
          closureTolerance: j.closureTolerance,
          driven: j.driven,
          includePath: j.includePath,
          passive: j.passive,
          stop: j.stop,
          biasForce: j.biasForce
        };
      }
    }
    var state = new cadkit.modeling.AssemblyState(definition), cache = new PosedParts();
    var members = machine.components(), back = F.inverse(HobberSkeleton.reference().workFrame()), count = 0;
    var ids = [for (r in HobberChipCover.installations(HobberSkeleton.reference())) r.id]
      .concat([for (p in HobberChipCover.plugs(HobberSkeleton.reference())) p.id]).concat([
        "Xbridge",
        "XnutBlock"
      ]);
    for (x in [20.0, 45.0, 110.0, 115.0]) {
      state.setJoint("X", x);
      state.forwardKinematics();
      var shields = [for (m in members) if (ids.contains(m.id)) cache.posed(m.component,
        F.compose(back, state.worldPose(m.id)))];
      for (y in [-40.0, -20.0, 0.0, 20.0, 40.0]) {
        for (station in 0...45) {
          var xx = 180.0 + station * 10,
            ray = machinekit.component.PartRecordings.evaluate(b -> b.cylinderZ(0.1, 214, 282, xx, y)),
            hit = false;
          for (p in shields) {
            var common = p.intersect(ray);
            if (common.volume() > 1e-5) hit = true;
            common.close();
            if (hit) break;
          }
          ray.close();
          count++;
          if (!hit) throw 'Unshielded X channel at X$x: ($xx,$y)';
        }
      }
      for (p in shields) p.close();
    }
    var zguards = [for (m in members) if ([for (c in machine.zBellows) for (id in c.members()) id].contains(m.id))
      cache.posed(m.component, F.compose(back, state.worldPose(m.id)))];
    for (y in [-155.0, -145.0, -135.0, 73.0, 81.0, 89.0, 135.0, 145.0, 155.0]) {
      for (k in 0...22) {
        // Z guards travel with X: translate the ray by the same X displacement.
        var ray = machinekit.component.PartRecordings
          .evaluate(b -> b.cylinderAlong(new Vector(120 + 115, y, 320 + k * 20), Vector.X(), 0.1, 0, 26)),
          hit = false;
        for (p in zguards) {
          var common = p.intersect(ray);
          if (common.volume() > 1e-5) hit = true;
          common.close();
        }
        ray.close();
        count++;
        if (!hit) throw 'Unshielded Z channel at Y$y Z${320+k*20}';
      }
    }
    for (p in zguards) p.close();
    cache.close();
    return HobberChipCover.coverage(HobberSkeleton.reference())
      .concat(['Chip protection: $count actual-solid ingress samples passed; four closed tool ports.']);
  }
}
