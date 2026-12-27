import machinekit.assembly.AssemblyIntegrity;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PosedParts;
class MillFramedCoverChecks {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw "Framed cover: " + message;
  }
  /** Validate the declared host thread and foot bearing material in the actual drilled CAD, not just the face records. */
  static function mountMaterial(mill:MachineAssembly):Void {
    var derived = mill.derivedFasteners();
    if (derived == null) throw "Missing mounting joints";
    var poses = mill.solvedPoses();
    var parts = new Map<String, machinekit.component.MachineComponent>();
    for (m in mill.components()) parts.set(m.id, m.component);
    var cache = new PosedParts();
    for (joint in derived.joints) {
      var screw = machinekit.standard.SocketHeadCapScrew.catalog().get(joint.size);
      var host = parts.get(joint.receivingMember), clamped = parts.get(joint.clampedMember);
      var hostPose = poses.get(joint.receivingMember);
      if (screw == null || host == null || clamped == null || hostPose == null)
        throw 'Missing fastener joint data for ${joint.id}';
      var face = host.fasteningFaces().filter(f -> f.id == joint.receivingFace)[0];
      var world = materia.assembly.AssemblyFrames.compose(hostPose, face.frame);
      for (hole in joint.hostHoles) {
        for (zone in ["thread wall", "grip", "head bearing"]) {
          var thread = zone == "thread wall", from = thread ? 0.01 : -joint.grip + 0.01;
          var to = thread ? joint.threadDepth - 0.01 : zone == "grip" ? -0.01 : -joint.grip + 0.2;
          var inner = thread ? joint.tapDrill / 2 + 0.1 : screw.clearanceMedium / 2 + 0.05,
            outer = thread ? joint.tapDrill / 2 + 3 : screw.headDiameter / 2;
          var tool = machinekit.component.PartRecordings.evaluate(b -> b.placeFrame(b.cutAll(b.cylinderZ(outer, from,
            to, hole.x, hole.y), [b.cylinderZ(inner, from - 1, to + 1, hole.x, hole.y)]), world));
          var expected = tool.shape.volume();
          var id = thread ? joint.receivingMember : joint.clampedMember;
          var member = parts.get(id), pose = poses.get(id);
          if (member == null || pose == null) throw 'Missing posed member $id';
          var body = cache.posed(member, pose);
          var actual = PosedParts.commonVolume(body,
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
    var registry = machinekit.milling.MillingComponents.registry();
    machinekit.cover.CoverComponents.register(registry);
    machinekit.control.ControlComponents.register(registry);
    machinekit.pneumatic.PneumaticComponents.register(registry);
    var restored = MachineAssembly.decode(mill.encode(), registry),
      byId = new Map<String, machinekit.component.MachineComponent>();
    for (row in restored.components()) byId.set(row.id, row.component);
    var checked = 0;
    for (row in mill.components()) {
      if (row.id.startsWith("xyStage/cover")
        && ((row.component is machinekit.cover.WayCoverMount)
        || (row.component is machinekit.milling.MillCoverOutrigger))) {
        var other = byId.get(row.id);
        if (other == null) throw "Saved assembly omitted " + row.id;
        check(row.component.bom.fingerprint == other.bom.fingerprint, "saved mount retains its BOM revision");
        check(materia.project.CanonicalJson.write(row.component.machinedCuts())
          == materia.project.CanonicalJson.write(other.machinedCuts()),
          "saved mount retains its drilling table");
        var a = row.component.geometry(), b = other.geometry(), added = a.subtract(b), removed = b.subtract(a);
        var difference = added.volume() + removed.volume();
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
    var reference = new BenchMill(false, false), frame = MillProject.smallFrame();
    var stage = new machinekit.milling.MillXYStage(frame.xyAxis ?? throw new Exception("Missing xy axis"));
    var mill = MillFramePreview.assemble(reference, frame, stage);
    check(stage.saddle.machinedCuts().length == 0 && stage.table.machinedCuts().length == 0,
      "a concept does not drill its caller's reusable stage");
    var repeated = MillFramePreview.assemble(reference, frame, stage);
    check(repeated.derivedFasteners() != null, "the same stage builds another independently fastened concept");
    for (requirement in stage.designRequirements()) {
      if (requirement is ServiceRemoval(_, _, _, off, _)) {
        for (member in off) {
          check(!member.startsWith("cover"),
            "cover preparation stays in the owned stage snapshot");
        }
      }
    }
    var d:machinekit.assembly.JointFasteners.FastenerDerivation = mill.derivedFasteners()
      ?? throw new Exception("Missing derived fasteners");
    check(d.joints.length == 12 && d.count() == 24 && d.dowelCount() == 0,
      "two framed X covers derive twelve joints and 24 screws");
    roundTrip(mill);
    // Check new procurement independently; the complete framed BOM has existing source-seat metadata conflicts.
    var purchased = new machinekit.component.Bom();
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
    var bom = purchased.lines(), coverCount = 0;
    for (line in bom) {
      if (line.partNumber.startsWith("WAYCOVER-")) coverCount += line.quantity;
    }
    var saved = mill.describe();
    var wipers = [for (extra in saved.machine.bomExtras) if (extra.item.partNumber.startsWith("WIPER-")) extra];
    check(coverCount == 2, "two complete covers are purchased");
    check(wipers.length == 1 && wipers[0].quantity * wipers[0].item.quantity == 24,
      "two end wipers on each of twelve guide blocks");
    println('FRAMED HARDWARE ${d.joints.length} joints, ${d.count()} screws, ${d.dowelCount()} dowels');
    for (j in d.joints)
      println('JOINT ${j.id}: ${j.count} ${j.size}x${j.length}, grip ${j.grip}, engagement ${j.engagement}');
    var fit = AssemblyIntegrity.fasteners(mill);
    for (e in fit.errors()) println('FIT ${e.code}: ${e.message}');
    println('FRAMED FASTENER FINDINGS ${fit.errors().length}');
    mountMaterial(mill);
    var entries = mill.components(),
      added = entries.filter(m -> m.id.startsWith("xyStage/cover")),
      cache = new PosedParts();
    var model = new cadkit.modeling.AssemblyModel("mm");
    mill.addTo(model, "");
    var state = new cadkit.modeling.AssemblyState(model.definition("framed-cover-fit")), seen = new Map<String, Bool>();
    for (entry in entries) {
      if (entry.id.startsWith("xyStage/cover") && entry.id.endsWith("-fixed")) {
        var section = cast(entry.component, machinekit.cover.WayCoverSection);
        var plan = section.plan, id = entry.id.substr(0, entry.id.length - 6), yAxis = id.contains("YFront");
        var axis = yAxis ? "xyStage/y" : "xyStage/x",
          half = yAxis ? 80.0 : 125.0,
          near = id.endsWith("Right") ? -half : half;
        check(plan.compressed <= plan.space, "folded cover fits its allocated space");
        for (at in [{value: near, length: plan.space}, {value: -near, length: plan.extended}]) {
          state.setJoint(axis, at.value);
          state.forwardKinematics();
          var fixed = state.worldPose(id + "-fixed"), moving = state.worldPose(id + "-moving");
          var span = Math.sqrt(Math.pow(fixed.x - moving.x, 2) + Math.pow(fixed.y - moving.y,
            2) + Math.pow(fixed.z - moving.z,
            2));
          check(Math.abs(span - at.length) < 0.01, id + " reaches its end stop: " + span + " versus " + at.length);
        }
        state.setJoint(axis, 0);
        println(id + ": folded " + plan.compressed + " in " + plan.space + ", extends " + plan.extended + " mm");
      }
    }
    var findings:Array<{a:String,
      b:String, volume:Float, x:Float, y:Float, z:Float}> = [],
      pairs = 0,
      start = std.time.Clock.unixTime();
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
                var volume = cache.overlap(a.component, state.worldPose(a.id), b.component, state.worldPose(b.id));
                pairs++;
                var key = a.id + "|" + b.id;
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
