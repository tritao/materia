import materia.machine.assembly.AssemblyIntegrity;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
class MillFramedCoverChecks {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw "Framed cover: " + message;
  }
  /** Validate the declared host thread and foot bearing material in the actual drilled CAD, not just the face records. */
  static function mountMaterial(mill:MachineAssembly):Void {
    final derived = mill.derivedFasteners();
    if (derived == null) throw "Missing mounting joints";
    final poses = mill.solvedPoses();
    final parts = Map<String, materia.machine.component.MachineComponent>();
    for (m in mill.components()) parts.set(m.id, m.component);
    final cache = PosedParts();
    for (joint in derived.joints) {
      final screw = materia.machine.standard.SocketHeadCapScrew.catalog().get(joint.size);
      final host = parts.get(joint.receivingMember);
      final clamped = parts.get(joint.clampedMember);
      final hostPose = poses.get(joint.receivingMember);
      if (screw == null || host == null || clamped == null || hostPose == null)
        throw 'Missing fastener joint data for ${joint.id}';
      final face = host.fasteningFaces().filter(f -> f.id == joint.receivingFace)[0];
      final world = materia.assembly.AssemblyFrames.compose(hostPose, face.frame);
      for (hole in joint.hostHoles) {
        for (zone in ["thread wall", "grip", "head bearing"]) {
          final thread = zone == "thread wall";
          final from = thread ? 0.01 : -joint.grip + 0.01;
          final to = if (thread) joint.threadDepth - 0.01 else if (zone == "grip") -0.01 else -joint.grip + 0.2;
          final inner = thread ? joint.tapDrill / 2 + 0.1 : screw.clearanceMedium / 2 + 0.05;
          final outer = thread ? joint.tapDrill / 2 + 3 : screw.headDiameter / 2;
          final tool =
            materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.cutAll(b.cylinderZ(outer, from,
            to, hole.x, hole.y), [b.cylinderZ(inner, from - 1, to + 1, hole.x, hole.y)]), world));
          final expected = tool.shape.volume();
          final id = thread ? joint.receivingMember : joint.clampedMember;
          final member = parts.get(id);
          final pose = poses.get(id);
          if (member == null || pose == null) throw 'Missing posed member $id';
          final body = cache.posed(member, pose);
          final actual = PosedParts.commonVolume(body,
            PosedParts.boxOf(body),
            tool,
            PosedParts.boxOf(tool));
          body.close();
          tool.close();
          check(Math.abs(expected - actual) < 0.01,
            '${joint.id}: $zone has $actual of $expected mm3 of required stock');
        }
      }
    }
    cache.close();
  }

  /** Persistence must preserve the actual drilled stock, not merely the displayed mesh. */
  static function roundTrip(mill:MachineAssembly):Void {
    final registry = materia.machine.milling.MillingComponents.registry();
    materia.machine.enclosure.cover.CoverComponents.register(registry);
    materia.machine.control.ControlComponents.register(registry);
    materia.machine.fluid.pneumatic.PneumaticComponents.register(registry);
    final restored = MachineAssembly.decode(mill.encode(), registry);
    final byId = Map<String, materia.machine.component.MachineComponent>();
    for (row in restored.components()) byId.set(row.id, row.component);
    var checked = 0;
    for (row in mill.components()) {
      if (row.id.startsWith("xyStage/cover")
        && ((row.component is materia.machine.enclosure.cover.WayCoverMount)
        || (row.component is materia.machine.milling.MillCoverOutrigger))) {
        final other = byId.get(row.id);
        if (other == null) throw "Saved assembly omitted " + row.id;
        check(row.component.bom.fingerprint == other.bom.fingerprint, "saved mount retains its BOM revision");
        check(materia.project.CanonicalJson.write(row.component.machinedCuts())
          == materia.project.CanonicalJson.write(other.machinedCuts()),
          "saved mount retains its drilling table");
        final a = row.component.geometry();
        final b = other.geometry();
        final added = a.subtract(b);
        final removed = b.subtract(a);
        final difference = added.volume() + removed.volume();
        a.close();
        b.close();
        added.close();
        removed.close();
        check(difference < 0.01, row.id + " rebuilt stock differs by " + difference + " mm3");
        checked++;
      }
    }
    check(checked == 6, "both walls and all four outriggers survive persistence");
    println("Framed cover persistence: six drilled mounts round-trip within 0.01 mm3");
  }

  public static function main():Void {
    final reference = BenchMill(false, false);
    final frame = MillProject.smallFrame();
    final stage = materia.machine.milling.MillXYStage(frame.xyAxis ?? throw Exception("Missing xy axis"));
    final mill = MillFramePreview.assemble(reference, frame, stage);
    check(stage.saddle.machinedCuts().length == 0 && stage.table.machinedCuts().length == 0,
      "a concept does not drill its caller's reusable stage");
    final repeated = MillFramePreview.assemble(reference, frame, stage);
    check(repeated.derivedFasteners() != null, "the same stage builds another independently fastened concept");
    for (requirement in stage.designRequirements()) {
      if (requirement is ServiceRemoval(_, _, _, off, _)) {
        for (member in off) {
          check(!member.startsWith("cover"),
            "cover preparation stays in the owned stage snapshot");
        }
      }
    }
    final d:materia.machine.assembly.JointFasteners.FastenerDerivation = mill.derivedFasteners()
      ?? throw Exception("Missing derived fasteners");
    check(d.joints.length == 12 && d.count() == 24 && d.dowelCount() == 0,
      "two framed X covers derive twelve joints and 24 screws");
    roundTrip(mill);
    // Check new procurement independently; the complete framed BOM has existing source-seat metadata conflicts.
    final purchased = materia.machine.component.Bom();
    for (entry in mill.components()) {
      if (entry.id.startsWith("xyStage/cover")
        || entry.id.startsWith("frame/base/coverFront")) {
        purchased.addComponent(entry.component);
      }
    }
    for (line in d.lines()) purchased.add(line.item, line.quantity);
    var cuts = 0;
    for (_ => holes in d.machining) cuts += holes.length;
    check(cuts == 48, "the joints cut every new clearance and tapped seat");
    final bom = purchased.lines();
    var coverCount = 0;
    for (line in bom) {
      if (line.partNumber.startsWith("WAYCOVER-")) coverCount += line.quantity;
    }
    final saved = mill.describe();
    final wipers = [for (extra in saved.machine.bomExtras) if (extra.item.partNumber.startsWith("WIPER-")) extra];
    check(coverCount == 2, "two complete covers are purchased");
    check(wipers.length == 1 && wipers[0].quantity * wipers[0].item.quantity == 24,
      "two end wipers on each of twelve guide blocks");
    println('FRAMED HARDWARE ${d.joints.length} joints, ${d.count()} screws, ${d.dowelCount()} dowels');
    for (j in d.joints)
      println('JOINT ${j.id}: ${j.count} ${j.size}x${j.length}, grip ${j.grip}, engagement ${j.engagement}');
    final fit = AssemblyIntegrity.fasteners(mill);
    for (e in fit.errors()) println('FIT ${e.code}: ${e.message}');
    println('FRAMED FASTENER FINDINGS ${fit.errors().length}');
    mountMaterial(mill);
    final entries = mill.components();
    final added = entries.filter(m -> m.id.startsWith("xyStage/cover"));
    final cache = PosedParts();
    final model = materia.cad.modeling.AssemblyModel("mm");
    mill.addTo(model, "");
    final state = materia.cad.modeling.AssemblyState(model.definition("framed-cover-fit"));
    final seen = Map<String, Bool>();
    for (entry in entries) {
      if (entry.id.startsWith("xyStage/cover") && entry.id.endsWith("-fixed")) {
        final section = cast(entry.component, materia.machine.enclosure.cover.WayCoverSection);
        final plan = section.plan;
        final id = entry.id.substr(0, entry.id.length - 6);
        final yAxis = id.contains("YFront");
        final axis = yAxis ? "xyStage/y" : "xyStage/x";
        final half = yAxis ? 80.0 : 125.0;
        final near = id.endsWith("Right") ? -half : half;
        check(plan.compressed <= plan.space, "folded cover fits its allocated space");
        for (at in [{value: near, length: plan.space}, {value: -near, length: plan.extended}]) {
          state.setJoint(axis, at.value);
          state.forwardKinematics();
          final fixed = state.worldPose(id + "-fixed");
          final moving = state.worldPose(id + "-moving");
          final span = Math.sqrt(Math.pow(fixed.x - moving.x, 2) + Math.pow(fixed.y - moving.y,
            2) + Math.pow(fixed.z - moving.z,
            2));
          check(Math.abs(span - at.length) < 0.01, id + " reaches its end stop: " + span + " versus " + at.length);
        }
        state.setJoint(axis, 0);
        println(id + ": folded " + plan.compressed + " in " + plan.space + ", extends " + plan.extended + " mm");
      }
    }
    final findings:Array<{a:String,
      b:String, volume:Float, x:Float, y:Float, z:Float}> = [];
    var pairs = 0;
    final start = std.time.Clock.unixTime();
    for (x in [-125.0, 0, 125]) {
      for (y in [-80.0, 0, 80]) {
        for (z in [-250.0, -125, 0]) {
          state.setJoint("xyStage/x", x);
          state.setJoint("xyStage/y", y);
          state.setJoint("zAxis/z", z);
          state.forwardKinematics();
          for (a in added) {
            for (b in entries) {
              if (a.id != b.id && !(b.id.startsWith("xyStage/cover") && a.id > b.id)) {
                final volume = cache.overlap(a.component, state.worldPose(a.id), b.component, state.worldPose(b.id));
                pairs++;
                final key = a.id + "|" + b.id;
                if (volume > 0.01 && !seen.exists(key)) {
                  seen.set(key, true);
                  findings.push({a: a.id, b: b.id, volume: volume, x: x, y: y, z: z});
                }
              }
            }
          }
        }
      }
    }
    cache.close();
    println("FRAMEDCOVERFIT " + materia.project.CanonicalJson.write({
      seconds: std.time.Clock.unixTime() - start,
      states: 27,
      pairs: pairs,
      findings: findings
    }));
    if (fit.errors().length > 0 || findings.length > 0) throw "Framed cover candidate does not fit";
  }
}
