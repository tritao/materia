import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.PosedParts;

/** Same-body mount conflicts must be checked as well as moving-body conflicts.
 * Thread fits require geometry, engagement and native clearance outside the
 * declared thread envelope. Travel/tolerance acceptance is a separate check. */
class RackMountClearanceChecks {
  public static function atZero(machine:materia.machine.gantry.Gantry, bed:Float):Void {
    final members = machine.components();
    final rows:Array<std.json.JsonValue> = [];
    final threads:Array<RackMountInterfaces.ThreadFit> = [];
    var tested = 0;
    final gaps:Array<std.json.JsonValue> = [];
    final contacts:Map<String, Bool> = [];
    function allow(a:String, b:String):Void {
      contacts.set(a + "|" + b, true);
      contacts.set(b + "|" + a, true);
    }
    final definition = machine.definition();
    for (j in definition.joints) {
      if (j.role == AssemblyJointRole.Tree
        && j.type == AssemblyJointType.Fixed) {
        allow(j.parent,
          j.child);
      }
    }
    for (relation in machine.describe().machine.transmissions) {
      switch relation.source {
        case RackAndPinion(pinion, rack):
          if (rack != null) allow(pinion, rack);
        case _:
          // Tooth engagement has its own periodic native check.
      }
    }
    for (mount in machine.rackMounts) {
      final racks =
        [for (j in definition.joints) if (j.parent == mount.attachment
        && (machine.component(j.child) is materia.machine.motion.transmission.GearRackRun)) j.child];
      if (racks.length != 1) throw "Rack contact graph lost its installed element";
      for (edge in mount.contacts) {
        allow(edge.first == "$rack" ? racks[0] : edge.first,
          edge.second == "$rack" ? racks[0] : edge.second);
      }
    }
    final focused = [for (m in members) if (m.id.startsWith("rackMount") || m.id.startsWith("pinion")
      || m.id.startsWith("switchY") || m.id.startsWith("switchTriggerY")) m.id];
    final chosen:Map<String, Bool> = [];
    for (id in focused) chosen.set(id, true);
    PosedParts.scope(cache -> {
      final poses = [for (m in members) machine.zeroPose(m.id)];
      final boxes = [for (i in 0...members.length) cache.box(members[i].component, poses[i])];
      function sectionOverlap(run:materia.machine.motion.transmission.GearRackRun,
          pose:materia.assembly.AssemblyRecord.AssemblyFrame,
          other:materia.machine.component.MachineComponent,
          otherPose:materia.assembly.AssemblyRecord.AssemblyFrame):Float {
        final single =
          materia.machine.motion
          .transmission.GearRackRun(materia.machine.component.ComponentValues().setToken("designation",
          run.section.spec.designation).setNumber("finishPinDiameter",
          run.finishPinDiameter));
        var total = 0.0;
        for (section in 0...run.count) {
          final at = F.compose(pose, F.translation(0, 0, section * run.section.spec.lengthMm));
          if (!PosedParts.apart(cache.box(single, at), cache.box(other, otherPose))) {
            total += cache.overlap(single,
              at,
              other,
              otherPose);
          }
        }
        return total;
      }
      println("Rack mount bounds prepared: " + members.length);
      _ = std.io.Stdio.stdout().flush();
      for (i in 0...members.length) {
        for (j in i + 1...members.length) {
          final a = members[i], b = members[j];
          if (!chosen.exists(a.id) && !chosen.exists(b.id)) continue;
          final pa = poses[i], pb = poses[j];
          if (PosedParts.apart(boxes[i], boxes[j], 1.5)) continue;
          var fit = RackMountInterfaces.threadFit(machine, a.id, b.id);
          if (fit == null) fit = RackMountInterfaces.threadFit(machine, b.id, a.id);
          if (fit != null) {
            RackMountInterfaces.validateThreadSolid(machine, cache, fit);
            threads.push(fit);
            continue;
          }
          // Whole-run booleans otherwise revisit thousands of remote tooth faces.
          // The rack is a non-overlapping compound of these exact source sections.
          final volume = if (a.component is materia.machine.motion.transmission.GearRackRun) sectionOverlap(a.component,
            pa,
            b.component,
            pb) else if (b.component is materia.machine.motion.transmission.GearRackRun) sectionOverlap(b.component,
            pb,
            a.component,
            pa) else cache.overlap(a.component,
            pa,
            b.component,
            pb);
          tested++;
          if (volume > 0.001) {
            rows.push(materia.project.CanonicalJson.toJsonValue({
              first: a.id,
              second: b.id,
              intersectionMm3: volume
            }));
          }
          if (volume <= 0.001 && !contacts.exists(a.id + "|" + b.id) && !RackMountInterfaces.sameFitAssembly(machine,
            a.id,
            b.id) && !RackMountInterfaces.clearanceBore(machine,
            a.id,
            b.id) && !RackMountInterfaces.clearanceBore(machine,
            b.id,
            a.id)) {
            final first = cache.posed(a.component,
              pa),
              second = cache.posed(b.component, pb),
              distance = first.distance(second);
            first.close();
            second.close();
            if (!Math.isFinite(distance) || distance < 0) throw "Native fixed clearance distance failed";
            if (distance < 1.5 - 1e-6) {
              gaps.push(materia.project.CanonicalJson.toJsonValue({
                first: a.id,
                second: b.id,
                distanceMm: distance,
                requiredMm: 1.5
              }));
            }
          }
        }
      }
    });
    std.fs.Files.writeText('build/router-mount-implementation/clearance-zero-' + bed.toInt() + '.json',
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        bedMm: bed,
        tested: tested,
        qualifiedThreads: threads,
        toleranceFailures: gaps,
        status: (rows.length == 0
          && gaps.length == 0) ? "zero-pose solids and independent-part gaps pass; travel separate" : "FAIL",
        intersections: rows
      }),
      "  ")).unwrap();
    println('Rack mount zero-pose diagnostic '
      + bed + ': ' + tested + ' native pairs, ' + rows.length + ' intersections');
    _ = std.io.Stdio.stdout().flush();
    if (rows.length > 0 || gaps.length > 0) throw "Fixed mount solid/tolerance clearance failed; see zero-pose report";
  }
}
