import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyIntegrity;
import materia.machine.design.DesignRequirement;

/**
 * The chip protection of the bench mill (`new BenchMill(false, false)`): a box cover on both ends of each axis, every one from the
 * catalogue. For each: its folded length fits the space at the near stop, it reaches the far stop, the fixed and moving flanges stand that far apart
 * when the axis is posed there, and the integrity run (every combination of the three axes at their ends and middles) finds nothing on it; the flange
 * screws are derived and fit; the Y covers' gutters drain to bores that exist in the base; the BOM has the covers and the wipers.
 */
class MillWayCoverChecks {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw 'Mill way covers: $message';
  }

  static function r(value:Float):Float return value.roundTo(1);

  /** The axis each cover rides, and the unit vector along the cover from its fixed flange. */
  static var covers:Array<{id:String, axis:String}> = [
    {id: "coverYFront", axis: "y"}, {id: "coverYRear", axis: "y"}, {
      id: "coverXLeft",
      axis: "x"
    }, {
      id: "coverXRight",
      axis: "x"
    },
    {id: "coverZTop", axis: "z"}, {id: "coverZBottom", axis: "z"}
  ];

  static function mentions(text:String, members:Array<String>):Bool {
    for (id in members) {
      if (text.contains(id)) return true;
    }
    return false;
  }

  static function pose(mill:BenchMill, axis:String, value:Float, member:String):AssemblyFrame {
    final model = AssemblyModel("mm");
    mill.addTo(model, "");
    final state = AssemblyState(model.definition("mill-covers"));
    state.setJoint(axis, value);
    state.forwardKinematics();
    return state.worldPose(member);
  }

  /** Validate the declared host thread and foot bearing material in the actual drilled CAD, not just the face records. */
  static function mountMaterial(mill:BenchMill, mounts:Array<String>):Void {
    final derived = mill.derivedFasteners();
    if (derived == null) throw "Missing mounting joints";
    final poses = mill.solvedPoses();
    final parts = Map<String, materia.machine.component.MachineComponent>();
    for (m in mill.components()) parts.set(m.id, m.component);
    final cache = materia.machine.assembly.PosedParts();
    defer cache.close();
    for (joint in derived.joints) {
      if (mounts.contains(joint.clampedMember)) {
        final host = parts.get(joint.receivingMember);
        final clamped = parts.get(joint.clampedMember);
        final hostPose = poses.get(joint.receivingMember);
        if (host == null || clamped == null || hostPose == null) throw 'Missing fastener joint data for ${joint.id}';
        final face = host.fasteningFaces().filter(f -> f.id == joint.receivingFace)[0];
        final world = materia.assembly.AssemblyFrames.compose(hostPose, face.frame);
        for (hole in joint.hostHoles) {
          for (zone in ["thread wall", "grip", "head bearing"]) {
            final thread = zone == "thread wall";
            final from = thread ? 0.01 : -joint.grip + 0.01;
            final to = if (thread) joint.threadDepth - 0.01 else if (zone == "grip") -0.01 else -joint.grip + 0.2;
            final inner = thread ? joint.tapDrill / 2 + 0.1 : 2.8;
            final outer = thread ? joint.tapDrill / 2 + 3 : 4.25;
            final tool =
              materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.cutAll(b.cylinderZ(outer, from,
              to, hole.x, hole.y), [b.cylinderZ(inner, from - 1, to + 1, hole.x, hole.y)]), world));
            final expected = tool.shape.volume();
            final id = thread ? joint.receivingMember : joint.clampedMember;
            final member = parts.get(id);
            final pose = poses.get(id);
            if (member == null || pose == null) throw 'Missing posed member $id';
            final body = cache.posed(member, pose);
            final actual = materia.machine.assembly.PosedParts.commonVolume(body,
              materia.machine.assembly.PosedParts.boxOf(body),
              tool,
              materia.machine.assembly.PosedParts.boxOf(tool));
            body.close();
            tool.close();
            check(Math.abs(expected - actual) < 0.01,
              '${joint.id}: $zone has $actual of $expected mm3 of required stock');
          }
        }
      }
    }
  }

  public static function main():Void {
    final mill = BenchMill(false, false);
    var members:Array<String> = [];
    for (entry in covers) {
      final cover = mill.coverOf(entry.id);
      final plan = cover.plan;
      println('${entry.id}: ${plan.row.id}, ${plan.folds} folds, folds to ${r(plan.compressed)} mm in ${r(plan.space)}, reaches ${r(plan.extended)} mm, '
        + '${plan.levels} skins, flanges ${r(2 * plan.plateHalf())} x ${r(plan.outerHeight())} mm');
      check(plan.compressed <= plan.space + 1e-9,
        '${entry.id} folds to ${plan.compressed} mm but only ${plan.space} mm is free at the near stop');
      check(Math.abs(plan.extended - plan.space - plan.stroke) < 1e-9, '${entry.id} must reach the far stop');
      // Posed at the near stop and the far stop, the flanges stand the space and the extended length apart.
      final spec = [for (s in mill.specs) if (s.id == entry.axis) s][0];
      final near = cover.foldedAt;
      final far = near == spec.lower ? spec.upper : spec.lower;
      final apart = (value:Float) -> {
        final a = pose(mill, entry.axis, value, cover.fixedMember);
        final b = pose(mill, entry.axis, value, cover.movingMember);
        return Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y) + (a.z - b.z) * (a.z - b.z));
      };
      check(Math.abs(apart(near) - plan.space) < 0.01,
        '${entry.id}: at the near stop the flanges are ${r(apart(near))} mm apart, the plan says ${r(plan.space)}');
      check(Math.abs(apart(far) - plan.extended) < 0.01,
        '${entry.id}: at the far stop the flanges are ${r(apart(far))} mm apart, the plan says ${r(plan.extended)}');
      members = members.concat(cover.members());
      members.push("wall" + entry.id.removePrefix("cover"));
      members.push("carrier" + entry.id.removePrefix("cover"));
    }
    // Every combination of the three axes at their ends and middles: the covers pass each other and the head at every one of them.
    final states = Array<Map<String, Float>>();
    for (x in [0.0, 125, 250]) {
      for (y in [0.0, 75, 150]) {
        for (z in [-250.0, -125, 0]) {
          states.push([
            "x" => x,
            "y" => y,
            "z" => z
          ]);
        }
      }
    }
    final started = std.time.Clock.unixTime();
    final report = AssemblyIntegrity.check(mill, {sweepStates: states});
    final related = [for (item in report.errors()) if (mentions(item.message, members)) item];
    println('integrity: ${report.errors().length} findings in ${report.statesChecked} states, ${related.length} on the covers, ${Math.round(std.time.Clock.unixTime() - started)} s');
    for (item in related) println("  " + item.code + ": " + item.message);
    check(related.length == 0,
      "the covers are clear of the whole mill in every state: " + [for (item in related) item.message].join("; "));
    // Freeze the measured covered design's full finding set, including volumes and distances. The default has one design;
    // a second, uncovered machine must not survive just to supply a regression comparison.
    final baseline =
      materia.cad.parametric.DocumentCodec
      .parseJsonObject(std.fs.Files.readText("cover-integrity-baseline.json").unwrap());
    final findings = baseline.array("findings");
    final baselineStates = baseline.int("statesChecked");
    if (findings == null || baselineStates == null)
      throw "cover-integrity-baseline.json needs a findings list and a whole statesChecked";
    final expected = [for (finding in findings) {
      final text = finding.asText();
      if (text == null) throw "cover-integrity-baseline.json findings must be text";
      text;
    }];
    final actual = [for (item in report.errors()) item.code + " " + item.message];
    actual.sort((a, b) -> std.Comparison.compare(a, b));
    final added = [for (finding in actual) if (!expected.contains(finding)) finding];
    final missing = [for (finding in expected) if (!actual.contains(finding)) finding];
    check(report.statesChecked == baselineStates, "the regression baseline checks every requested state");
    check(actual.length == expected.length && added.length == 0 && missing.length == 0,
      "integrity findings changed; added: " + added.join("; ") + "; missing: " + missing.join("; "));
    println('integrity baseline: ${expected.length} exact findings unchanged');
    // The flange screws are derived (the mill's constructor throws without them) and fit: the covers go on after everything they surround.
    final derived = mill.derivedFasteners();
    if (derived == null) throw "The mill derived no fasteners";
    final screws = AssemblyIntegrity.fasteners(mill, {fittedBefore: mill.coverInstallationOrder()});
    final screwFindings = [for (item in screws.errors()) if (mentions(item.message, members)) item];
    for (item in screwFindings) println("  " + item.code + ": " + item.message);
    check(screwFindings.length == 0,
      "the cover flange screws fit: " + [for (item in screwFindings) item.message].join("; "));
    final flangeJoints =
      [for (joint in derived.joints) if (joint.clampedMember.startsWith("cover")) joint].length;
    check(flangeJoints == 2 * covers.length,
      'each cover has a fixed and a moving flange bolted on, found $flangeJoints flange joints');
    final mounts =
      [for (entry in mill.components()) if ((entry.component is materia.machine.enclosure.cover.WayCoverMount))
      entry.id];
    check(mounts.length == 8, "six fixed end walls and two moving head carriers");
    var mountJoints = 0;
    for (id in mounts) {
      final joints = [for (joint in derived.joints) if (joint.clampedMember == id) joint];
      var count = 0;
      var pins = 0;
      for (joint in joints) count += joint.count;
      for (joint in derived.dowels) {
        if (joint.memberA == id || joint.memberB == id) pins += joint.count;
      }
      check(count == 2 && pins == 2,
        '$id needs two derived clamping screws and two locating dowels, found $count and $pins');
      mountJoints += joints.length;
    }
    check(mountJoints == 9 && derived.dowelCount() == 16,
      "the side-mounted right end wall has two joints; all eight mounts are located");
    mountMaterial(mill, mounts);
    // The drains: declared on the base's gutters and found by the integrity run (a missing bore would be a finding).
    var declared = 0;
    for (requirement in mill.designRequirements()) {
      if (requirement is GuardedChannel(_, channel, _, drain)) {
        declared++;
        check(channel == "base" && drain.length == 2, "the Y covers' gutters have a drain each side");
      }
    }
    check(declared == 1, "one guarded channel is declared");
    // The BOM: a cover is one line (the whole cover is one purchase) and the wipers another.
    final lines = mill.billOfMaterials().lines();
    final coverLines = [for (line in lines) if (line.partNumber.startsWith("WAYCOVER-")
      && !line.partNumber.endsWith("-M")) line];
    var coverQuantity = 0;
    for (line in coverLines) coverQuantity += line.quantity;
    check(coverQuantity == covers.length, 'six covers are bought, the BOM has $coverQuantity');
    final wipers = [for (line in lines) if (line.partNumber.startsWith("WIPER-")) line];
    check(wipers.length == 1 && wipers[0].quantity == 24, "24 block end wipers on the twelve guide blocks");
    println("mill way covers: six covers fit, reach, sweep clear, bolt on and drain; BOM has the covers and 24 wipers");
  }
}
