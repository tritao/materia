import materia.cad.modeling.AssemblyModel;
import materia.gear.GearSpec;
import materia.gear.Involute;
import materia.machine.assembly.PosedParts;

/** Exact solids, including fixed neighbours and contacts suppressed in the interactive scene. */
class HobberInterferenceChecks {
  public static function run():Void {
    final output = std.process.Environment.variable("HOBBER_INTERFERENCE_EVIDENCE");
    if (output == null) throw "HOBBER_INTERFERENCE_EVIDENCE required";
    final reference = std.process.Environment.arguments().contains("reference");
    final sweep = std.process.Environment.arguments().contains("sweep");
    final machine = reference
      ? FlexsplineHobber() : FlexsplineHobber(GearSpec(1, 40, 4, Involute(20 * Math.PI / 180)),
      4);
    final model = AssemblyModel("mm");
    machine.addTo(model, "");
    final state = model.initialState();
    state.forwardKinematics();
    final members = machine.components();
    final definition = machine.definition();
    final cache = PosedParts();
    final relativeVolumes:Map<String, Float> = [];
    // The cutting zone: the hob, its arbor and outboard support, and the work (cup, mandrel, sleeve, table). `AssemblyIntegrity`
    // (strict, FrameChecks) covers every other pair at rest and over the joint sweep; this check keeps the hob and the work against
    // every part at the CAM pass endpoints and the inspection pose, with the real tooth geometry.
    function inCuttingZone(id:String):Bool return id == "hob" || id.startsWith("outboard")
      || id.startsWith("spindle/arbor") || id == "blank" || id == "mandrel" || id == "mandrelSleeve"
      || id.startsWith("table/");
    final groups:Map<String, String> = [];
    final rigidVolumes:Map<String, Float> = [];
    for (m in members) groups.set(m.id, m.id);
    for (j in definition.joints) {
      if (j.type == materia.assembly.AssemblyDefinition.AssemblyJointType.Fixed) {
        final from = groups.get(j.child);
        final to = groups.get(j.parent);
        if (to == null) throw "Missing group for " + j.parent;
        for (m in members) {
          if (groups.get(m.id) == from) groups.set(m.id, to);
        }
      }
    }
    final overlaps:Array<std.json.JsonValue> = [];
    var checked = 0;
    final began = std.time.Clock.unixTime();
    var completed = 0;
    var unexpected = 0;
    final samples = [{x: machine.travel[0].initial, y: 0.0, z: 0.0, a: 0.0}];
    final setup = FlexsplineHobberPreview.inspectionState(machine);
    samples.push({
      x: setup.joint("X"),
      y: setup.joint(FlexsplineHobber.Y),
      z: setup.joint("Z"),
      a: setup.joint(FlexsplineHobber.A)
    });
    final job = FlexsplineHobberCam.job(machine);
    for (pass in job.passes) {
      for (z in [pass.zStart, pass.zEnd]) {
        samples.push({
          x: pass.centreDistance,
          y: pass.shift,
          z: z,
          a: -machine.hob.design.leadAngle
        });
      }
    }
    if (sweep) {
      for (x in [
        machine.travel[0].lower,
        (machine.travel[0].lower + machine.travel[0].upper) / 2,
        machine.travel[0].upper
      ]) {
        for (y in [
          -10.0,
          0,
          10
        ]) {
          for (z in [
            -10.0,
            90,
            190
          ]) {
            for (a in [
              -Math.PI / 12,
              0.0,
              Math.PI / 12
            ]) {
              samples.push({
                x: x,
                y: y,
                z: z,
                a: a
              });
            }
          }
        }
      }
    }
    function save():Void std.fs.Files.writeText(output + "/overlaps.json",
      materia.project.CanonicalJson.write({
        reference: reference,
        scope: sweep
          ? "cutting zone (hob, arbor, outboard support, cup, mandrel, sleeve, table) against every part: exact CAD common volumes on a 3x3x3x3 travel grid plus initial, CAM inspection and pass endpoints; sampled clearance, not continuous swept-volume proof"
          : "cutting zone (hob, arbor, outboard support, cup, mandrel, sleeve, table) against every part: exact CAD common volume at initial, CAM inspection and pass endpoints",
        samples: samples,
        completed: completed,
        members: members.length,
        checked: checked,
        thresholdMm3: 0.001,
        unexpected: unexpected,
        seconds: std.time.Clock.unixTime() - began,
        overlaps: overlaps
      })).unwrap();
    {
      defer cache.close();
      for (index in 0...samples.length) {
        final s = samples[index];
        state.setJoint("X", s.x);
        state.setJoint(FlexsplineHobber.Y, s.y);
        state.setJoint("Z", s.z);
        state.setJoint(FlexsplineHobber.A, s.a);
        state.forwardKinematics();
        final poses = [for (m in members) state.worldPose(m.id)];
        final boxes = [for (i in 0...members.length) cache.box(members[i].component,
          poses[i])];
        for (a in 0...members.length) {
          for (b in a + 1...members.length) {
            if (!inCuttingZone(members[a].id) && !inCuttingZone(members[b].id)) continue;
            if (PosedParts.apart(boxes[a], boxes[b], 0)) continue;
            final first = members[a];
            final second = members[b];
            checked++;
            final key = first.id + ":" + second.id;
            final rigid = groups.get(first.id) == groups.get(second.id);
            // Identical relative poses reuse the exact solid result; no rounding or tolerance relaxation.
            final relative = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(poses[a]),
              poses[b]);
            final relativeKey = key + ":" + materia.project.CanonicalJson.write(relative);
            final prior = rigid ? rigidVolumes.get(key) : relativeVolumes.get(relativeKey);
            final volume:Float = prior ?? cache.overlap(first.component,
              poses[a], second.component, poses[b]);
            if (prior == null) {
              if (rigid) rigidVolumes.set(key, volume);
              else relativeVolumes.set(relativeKey, volume);
            }
            if (volume > 0.001) {
              final cutting = (first.id == "blank" && second.id == "hob")
                || (first.id == "hob" && second.id == "blank");
              if (!cutting) unexpected++;
              final row = {
                sample: index,
                a: first.id,
                b: second.id,
                volumeMm3: volume,
                cutting: cutting,
                directJoints: [for (j in definition.joints) if ((j.parent == first.id
                  && j.child == second.id) || (j.child == first.id && j.parent == second.id)) j.id]
              };
              overlaps.push(materia.project.CanonicalJson.toJsonValue(row));
              if (!cutting) {
                final sa = cache.posed(first.component,
                  poses[a]);
                final sb = cache.posed(second.component, poses[b]);
                final common = sa.intersect(sb);
                sa.close();
                sb.close();
                final local = PosedParts.moved(common,
                  materia.assembly.AssemblyFrames.inverse(hobber.HobberSkeleton.reference().workFrame()));
                common.close();
                final bb = PosedParts.boxOf(local);
                local.close();
                println("HOBBER_SOLID_OVERLAP " + materia.project.CanonicalJson.write({
                  pair: row,
                  workFrameBoundsMm: bb
                }));
              }
            }
          }
        }
        completed++;
        save();
        println('HOBBER_INTERFERENCE_PROGRESS samples=$completed/${samples.length} unexpected=$unexpected seconds=${std.time.Clock.unixTime()-began}');
        _ = std.io.Stdio.stdout().flush();
      }
      save();
      println('HOBBER_INTERFERENCE_COMPLETE checked=$checked unexpected=$unexpected seconds=${std.time.Clock.unixTime()-began}');
    }
    if (unexpected > 0) throw 'hobber has $unexpected unintended solid intersections';
  }
}
