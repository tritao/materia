import hobber.HobberSkeleton;
import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.PosedParts.PartBox;

/** P3 envelope study, not an alternate installed machine. Both side directions
 * retain the purchased drive and a rigidly rotated cradle. The negative-X side
 * needs a 10 mm interface plate. Unqualified joint compliance can only lower
 * its reported mode upper bounds. No claim of a released beside mounting. */
class HobberMotorStudy {
  static function requirePose(poses:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>,
      id:String):materia.assembly.AssemblyRecord.AssemblyFrame {
    final pose = poses.get(id);
    if (pose == null) throw 'missing pose for $id';
    return pose;
  }
  static function r(x:Float, n:Int = 2):Float return Math.fround(x * Math.pow(10, n)) / Math.pow(10, n);
  static function gap(a:PartBox, b:PartBox):Float {
    final x = Math.max(0, Math.max(a.minX - b.maxX, b.minX - a.maxX));
    final y = Math.max(0, Math.max(a.minY - b.maxY, b.minY - a.maxY));
    final z = Math.max(0, Math.max(a.minZ - b.maxZ, b.minZ - a.maxZ));
    return Math.sqrt(x * x + y * y + z * z);
  }
  public static function run(machine:FlexsplineHobber):Array<String> {
    final members = machine.components();
    final poses = machine.solvedPoses();
    final def = machine.definition();
    final turning = Map<String, Bool>();
    turning.set("swivel/output", true);
    var changed = true;
    while (changed) {
      changed = false;
      for (j in def.joints) {
        if (turning.exists(j.parent) && !turning.exists(j.child)) {
          turning.set(j.child, true);
          changed = true;
        }
      }
    }
    final group = [
      "motorCradle",
      "spindle/motor",
      "spindle/motorShaft",
      "spindle/motorEncoder",
      "spindle/motorPulley",
      "spindle/belt"
    ];
    var expanded = true;
    while (expanded) {
      expanded = false;
      for (j in def.joints) {
        if (group.contains(j.parent) && !group.contains(j.child)) {
          group.push(j.child);
          expanded = true;
        }
      }
    }
    final dynamics = HobberFrameChecks.spindleDrive(machine);
    final back = F.inverse(HobberSkeleton.reference().workFrame());
    final face = F.compose(back, requirePose(poses, "swivel/output"));
    final lines =
      ["P3: one installed top layout; beside layouts below are geometric studies. Adapter and joint stiffness assumptions are explicit."];
    final model = materia.cad.modeling.AssemblyModel("mm");
    machine.addTo(model, "");
    // Independent study snapshot extends linear limits by the design overtravel.
    // The installed machine definition and its operational limits stay intact.
    final studyDefinition = model.definition("motor-layout-study");
    for (i in 0...studyDefinition.joints.length) {
      final j = studyDefinition.joints[i];
      var nextLower:Null<Float> = j.limits.lower;
      var nextUpper:Null<Float> = j.limits.upper;
      var updated = false;
      if (j.id == "X") {
        nextLower = HobberSkeleton.reference().xMin - 5;
        nextUpper = 115;
        updated = true;
      }
      if (j.id == "Y") {
        nextLower = -15;
        nextUpper = 15;
        updated = true;
      }
      if (j.id == "Z") {
        nextLower = -15;
        nextUpper = 195;
        updated = true;
      }
      if (updated) {
        final limits = j.limits;
        studyDefinition.joints[i] = {
          id: j.id,
          type: j.type,
          role: j.role,
          parent: j.parent,
          parentConnector: j.parentConnector,
          child: j.child,
          childConnector: j.childConnector,
          axis: j.axis,
          limits: {
            lower: nextLower,
            upper: nextUpper,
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
    final state = materia.cad.modeling.AssemblyState(studyDefinition);
    final cache = PosedParts();
    final zc = HobberSkeleton.reference().nativeHobCentreZ;
    final adapter = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(-58, -48, 150, 239, zc - 36,
      zc + 36));
    final adapterMass = adapter.volume() * 1e-9 * 7850;
    final targets = [
      "bed/casting",
      "column/casting",
      "Xbridge",
      "Zplate",
      "Ymodule/carriage",
      "Ymodule/base",
      "Ymodule/railLeft",
      "Ymodule/railRight",
      "Ymodule/base",
      "Ymodule/base",
      "Ymodule/carriage",
      "ZdriveFixedBar",
      "ZdriveFloatingBar"
    ];
    final lower = HobberSkeleton.reference().xMin;
    for (side in [0, -1, 1]) {
      final c = side == 0 ? 1.0 : 0.0;
      final s = side * 1.0;
      final rotate = F.fromRotationMatrix(0, 0, 0, [c, -s, 0, s, c, 0, 0, 0, 1]);
      final around = F.compose(requirePose(poses, "spindle/housing"),
        F.compose(rotate, F.inverse(requirePose(poses, "spindle/housing"))));
      var mass = 0.0;
      var mx = 0.0;
      var my = 0.0;
      var mz = 0.0;
      for (m in members) {
        if (turning.exists(m.id)) {
          final p = group.contains(m.id) ? F.compose(around, requirePose(poses, m.id)) : requirePose(poses, m.id);
          final props = m.component.massProperties();
          final at = F.transformPoint(F.compose(back, p), props.centreOfMass.x, props.centreOfMass.y,
            props.centreOfMass.z);
          mass += props.mass;
          mx += props.mass * at.x;
          my += props.mass * at.y;
          mz += props.mass * at.z;
        }
      }
      // Assumed solid interface blank. Finish cuts, remounting hardware and
      // access remain unqualified; this is a nominal study mass estimate.
      if (side != 0) {
        final centre = F.transformPoint(F.compose(back, requirePose(poses, "spindle/housing")), 0, 0, 0);
        mass += adapterMass;
        mx += adapterMass * (centre.x + (side < 0 ? 53 : -53));
        my += adapterMass * 194.5;
        mz += adapterMass * HobberSkeleton.reference().nativeHobCentreZ;
      }
      final x = mx / mass - face.x;
      final y = my / mass - face.y;
      final z = mz / mass - face.z;
      var torque = 0.0;
      for (angle in -15...16) {
        torque = Math.max(torque,
          mass * 9.80665 * Math.abs(y * Math.cos(angle * Math.PI / 180) - z * Math.sin(angle * Math.PI / 180)) / 1000);
      }
      final tool = F.transformPoint(F.compose(back, requirePose(poses, "hob")), 0, 0, 0);
      final tilt = -mass * 9.80665 * x / 1000 + 100 * (face.x - tool.x) / 1000;
      var minimum = 1e9;
      var nearest = "";
      var overlap = 0.0;
      var witness = "";
      var sampled = 0;
      for (xx in [lower - 5, 115.0]) {
        for (yy in [-15.0, 15.0]) {
          for (zz in [-15.0, 195.0]) {
            for (aa in [-15.0, 0.0, 15.0])
              {
              state.setJoint("X", xx);
              state.setJoint(FlexsplineHobber.Y, yy);
              state.setJoint("Z", zz);
              state.setJoint(FlexsplineHobber.A, aa * Math.PI / 180);
              state.forwardKinematics();
              sampled++;
              final spindlePose = state.worldPose("spindle/housing");
              final rotation = F.compose(spindlePose, F.compose(rotate, F.inverse(spindlePose)));
              for (id in group) {
                final part = members.filter(m -> m.id == id)[0].component;
                final p = F.compose(rotation, state.worldPose(id));
                final box = cache.box(part, p);
                for (other in targets) {
                  final target = members.filter(m -> m.id == other)[0].component;
                  final q = state.worldPose(other);
                  final ob = cache.box(target, q);
                  if (gap(box, ob) > minimum + 1e-8) continue;
                  final a = cache.posed(part, p);
                  final b = cache.posed(target, q);
                  final d = a.distance(b);
                  if (d < minimum) {
                    minimum = d;
                    nearest = id + "/" + other;
                    witness = 'X$xx Y$yy Z$zz A$aa';
                  }
                  if (d < 1e-7) {
                    final shared = a.intersect(b);
                    overlap = Math.max(overlap, shared.volume());
                    shared.close();
                  }
                  a.close();
                  b.close();
                }
              }
            }
          }
        }
      }
      final modes = [for (m in dynamics.modes) m.name + " " + r(m.f, 0) + " Hz"];
      final loadedModes = [for (m in dynamics.modes) m.name + " "
        + r(m.f * Math.sqrt(dynamics.modalMass / (dynamics.modalMass + adapterMass / 3)), 0) + " Hz"];
      lines.push((if (side == 0) "Top installed" else if (side < 0) "Beside inward (+work X)"
        else "Beside outward (-work X)")
        + ': head ${r(mass)} kg, COM relative output face (${r(x, 1)}, ${r(y, 1)}, ${r(z, 1)}) mm; A gravity torque ${r(torque)} N m, eRob tilt incl 100 N cut ${r(tilt)} N m; '
        + 'modes ${modes.join(", ")}${side == 0 ? " (existing analytic model)" : " (rigid-interface upper bounds under the same-cradle model; extra joint unqualified); if one third of adapter mass participates: " + loadedModes.join(", ")}; '
        + 'minimum ${r(minimum, 3)} mm, ${r(overlap, 3)} mm3 maximum sampled overlap, $nearest at $witness, $sampled states; '
        + (side == 0 ? "one existing cradle interface"
        : 'one assumed 10x72x89 steel interface blank ${r(adapterMass, 3)} kg, two interfaces instead of one; additional hardware awaits joint design.'));
    }
    adapter.close();
    cache.close();
    lines.push("Decision: retain the installed top layout. Beside adds mass and an unqualified interface; the outward position increases eRob tilt, while the inward position must also clear the existing head structure. It is not better on every required measure. The geometric study excludes remounting hardware and adapter collisions; no candidate release is claimed.");
    return lines;
  }
}
