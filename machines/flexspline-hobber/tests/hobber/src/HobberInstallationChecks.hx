import materia.assembly.AssemblyFrames as F;
import materia.gear.GearSpec;
import materia.gear.Involute;
import materia.machine.motion.SpindleBearing;
import materia.stock.hobbing.HobbingAxes;

/** Nominal installation checks, separate from fits, tool retention and cutting accuracy. */
class HobberInstallationChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) < 1e-8, '$label: $a vs $b');
  static function scene(path:String):Void {
    final data = materia.project.SceneArtifact.decode(std.fs.Files.read(path).unwrap());
    final definition = data.assemblyDefinition;
    final record = data.assemblyState;
    if (definition == null || record == null) throw "installed scene needs assembly topology and state";
    final actual =
      materia.cad.modeling.AssemblyState.fromModel(materia.cad.modeling.CompiledAssembly.takeOwnership(definition),
      record);
    actual.forwardKinematics();
    final machine = FlexsplineHobber();
    final expected = FlexsplineHobberPreview.inspectionState(machine);
    check(definition.occurrences.length == machine.components().length, "complete machine occurrences exported");
    check(definition.actuators != null && definition.actuators.length == 6, "six installed drives exported");
    for (member in machine.components()) {
      final a = actual.worldPose(member.id);
      final b = expected.worldPose(member.id);
      near(a.x, b.x, "exported " + member.id + " X");
      near(a.y, b.y, "exported " + member.id + " Y");
      near(a.z, b.z, "exported " + member.id + " Z");
      for (i in 0...3) {
        final u = F.transformVector(a, i == 0 ? 1 : 0, i == 1 ? 1 : 0, i == 2 ? 1 : 0);
        final v = F.transformVector(b,
          i == 0 ? 1 : 0,
          i == 1 ? 1 : 0,
          i == 2 ? 1 : 0);
        near(u.x, v.x, "exported axis X");
        near(u.y, v.y, "exported axis Y");
        near(u.z, v.z, "exported axis Z");
      }
    }
    final parts = data.parts.filter(p -> p.id == "hob");
    check(parts.length == 1, "one hob geometry definition");
    final tool = parts[0];
    check(tool.indexCount > 10000, "scene contains detailed teeth rather than the blank");
    var maxRadius = 0.0;
    var minZ = Math.POSITIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    for (i in 0...tool.vertexCount) {
      final x = tool.vertices.getDouble(i * 24);
      final y = tool.vertices.getDouble(i * 24 + 8);
      final z = tool.vertices.getDouble(i * 24 + 16);
      final r = Math.sqrt(x * x + y * y);
      check(Math.isFinite(r) && Math.isFinite(z), "finite installed tool mesh");
      check(r <= machine.hob.design.outsideDiameter / 2 + 1e-6
        && z >= -1e-6 && z <= machine.hob.parameterNumber("height") + 1e-6,
        "detailed tool lies inside audited outer envelope");
      maxRadius = Math.max(maxRadius, r);
      minZ = Math.min(minZ, z);
      maxZ = Math.max(maxZ, z);
    }
    near(minZ, 0, "installed tool near end");
    near(maxZ, machine.hob.parameterNumber("height"), "installed tool far end");
    final report = {
      assertions: assertions,
      occurrences: definition.occurrences.length,
      hobTriangles: (tool.indexCount / 3).toInt(),
      hobMaxRadiusMm: maxRadius,
      hobMinZMm: minZ,
      hobMaxZMm: maxZ,
      swivelRadians: actual.joint(FlexsplineHobber.A),
      faceHeightMm: actual.joint("Z"),
      scope: "exported reference setup and detailed mesh enclosed by audited conservative cylinder"
    };
    final output = std.process.Environment.variable("HOBBER_INSTALLATION_EVIDENCE");
    if (output != null) {
      std.fs.Files.writeText(output + "/scene.json",
        materia.project.CanonicalJson.write(report)).unwrap();
    }
    println("HOBBER_INSTALLED_SCENE_PASS " + materia.project.CanonicalJson.write(report));
  }
  public static function run():Void {
    final input = std.process.Environment.arguments().indexOf("scene");
    if (input >= 0) {
      scene(std.process.Environment.arguments()[input + 1]);
      return;
    }

    final rows:Array<std.json.JsonValue> = [];
    for (reference in [false, true]) {
      final machine = reference
        ? FlexsplineHobber() : FlexsplineHobber(GearSpec(1, 40, 4, Involute(20 * Math.PI / 180)),
        4);
      final state = FlexsplineHobberPreview.inspectionState(machine);
      final arbor = machine.spindle.arbor;
      final hob = machine.hob;
      near(hob.parameterNumber("bore"), arbor.parameterNumber("outside"), "nominal bore/arbor diameter");
      near(hob.parameterNumber("height"), arbor.parameterNumber("hobSeatLength"), "tool spans designed seat length");
      final seatStart = arbor.parameterNumber("hobCentreOffset") - arbor.parameterNumber("hobSeatLength") / 2;
      final seatEnd = seatStart + arbor.parameterNumber("hobSeatLength");
      final inverseArbor = F.inverse(state.worldPose("spindle/arbor"));
      final outboard = F.compose(inverseArbor, state.worldPose("outboard"));
      final spindle = F.compose(inverseArbor, state.worldPose("spindle/housing"));
      final housing = machine.components().filter(m -> m.id == "spindle/housing")[0].component;
      final housingEnd = F.transformPoint(spindle, 0, 0, housing.parameterNumber("height"));
      final nearGap = seatStart - housingEnd.z;
      final farGap = outboard.z - seatEnd;
      check(nearGap > 0.1 && farGap > 0.1, "both hob end faces clear spindle and outboard housings");
      function mounts():Void {
        final tool = F.compose(F.inverse(state.worldPose("spindle/arbor")), state.worldPose("hob"));
        near(tool.x, 0, "tool/arbor coaxial X");
        near(tool.y, 0, "tool/arbor coaxial Y");
        near(tool.z, seatStart, "tool begins at seat datum");
        final axis = F.transformVector(tool, 0, 0, 1);
        near(axis.x, 0, "tool axis X");
        near(axis.y, 0, "tool axis Y");
        near(axis.z, 1, "tool axis Z");
        near(tool.z + hob.parameterNumber("height"), seatEnd, "tool ends at seat datum");
        for (id in ["outboardBearingFront", "outboardBearingRear"]) {
          final bearing = cast(machine.components().filter(m -> m.id == id)[0].component, SpindleBearing);
          final support = F.compose(F.inverse(state.worldPose("spindle/arbor")), state.worldPose(id));
          near(support.x, 0, "support bearing coaxial X");
          near(support.y, 0, "support bearing coaxial Y");
          final supportAxis = F.transformVector(support, 0, 0, 1);
          near(Math.abs(supportAxis.z), 1, "DB support bearing axis");
          near(bearing.row.bore, arbor.parameterNumber("supportDiameter"), "support journal nominal bore fit");
          final end = support.z + supportAxis.z * bearing.row.width;
          check(Math.min(support.z, end)
            >= arbor.parameterNumber("height") - arbor.parameterNumber("supportLength") - 1e-8
            && Math.max(support.z, end) <= arbor.parameterNumber("height") + 1e-8,
            "bearing width lands on support journal");
        }
      }
      mounts();
      final actual = machine.hobToWork(state);
      final expected = HobbingAxes(state.joint("X"),
        state.joint(FlexsplineHobber.Y),
        state.joint("Z"),
        state.joint(FlexsplineHobber.A),
        0,
        state.joint(FlexsplineHobber.C)).poseValues();
      near(actual.x, expected[9], "CAM/setup tool-work X");
      near(actual.y, expected[10], "CAM/setup tool-work Y");
      near(actual.z, expected[11], "CAM/setup tool-work Z");
      for (i in 0...3) {
        final axis = F.transformVector(actual, i == 0 ? 1 : 0, i == 1 ? 1 : 0, i == 2 ? 1 : 0);
        near(axis.x, expected[i], "CAM/setup rotation X");
        near(axis.y, expected[3 + i], "CAM/setup rotation Y");
        near(axis.z, expected[6 + i], "CAM/setup rotation Z");
      }
      var touches = 0;
      var minR = Math.POSITIVE_INFINITY;
      var minZ = Math.POSITIVE_INFINITY;
      var maxZ = Math.NEGATIVE_INFINITY;
      final turns = Math.ceil(hob.parameterNumber("height") / (2 * hob.design.lead)) + 2;
      for (g in 0...hob.design.gashes) {
        for (turn in -turns...turns + 1) {
          for (p in hob.design.rakeFaceRegion(g,
            0, turn)) {
            if (Math.abs(p.z) > hob.parameterNumber("height") / 2) continue;
            final q = F.transformPoint(actual, p.x, p.y, p.z);
            final r = Math.sqrt(q.x * q.x + q.y * q.y);
            if (q.z >= 0 && q.z <= machine.spec.faceWidth) {
              minR = Math.min(minR, r);
            }
            if (r >= machine.spec.rootRadius()
              && r <= machine.spec.tipRadius() && q.z >= 0 && q.z <= machine.spec.faceWidth) {
              touches++;
              minZ = Math.min(minZ, q.z);
              maxZ = Math.max(maxZ, q.z);
            }
          }
        }
      }
      check(touches > 0 && minR < machine.spec.tipRadius(),
        "generating rake edges reach toothed rim at inspection setup");
      final tilt = state.joint(FlexsplineHobber.A);
      final phase = state.joint(FlexsplineHobber.C);
      var poses = 0;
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
              for (b in [
                0.0,
                0.73,
                Math.PI
              ]) {
                state.setJoint("X", x);
                state.setJoint(FlexsplineHobber.Y, y);
                state.setJoint("Z", z);
                state.setJoint(FlexsplineHobber.A, a);
                state.setJoint(FlexsplineHobber.B, b);
                state.forwardKinematics();
                mounts();
                poses++;
              }
            }
          }
        }
      }
      rows.push(materia.project.CanonicalJson.toJsonValue({
        reference: reference,
        poses: poses,
        toolSeatStartMm: seatStart,
        toolSeatEndMm: seatEnd,
        boreMm: hob.parameterNumber("bore"),
        nominalDiametralClearanceMm: 0,
        spindleHousingAxialGapMm: nearGap,
        outboardHousingAxialGapMm: farGap,
        setupTiltRadians: tilt,
        tablePhaseRadians: phase,
        rakePointsOnToothedRim: touches,
        engagedBandMinZMm: minZ,
        engagedBandMaxZMm: maxZ,
        axialRetention: "OPEN: datum seating only; no physical stop, spacer or retainer modeled",
        manufacturingFits: "OPEN: no bore/shaft fit tolerances specified"
      }));
    }
    final report = {
      scope: "nominal datums, coaxiality and toothed-rim reach; retention and manufacturing fits remain open",
      assertions: assertions,
      configurations: rows
    };
    final output = std.process.Environment.variable("HOBBER_INSTALLATION_EVIDENCE");
    if (output != null) {
      std.fs.Files.writeText(output + "/installation.json",
        materia.project.CanonicalJson.write(report)).unwrap();
    }
    println("HOBBER_INSTALLATION_PASS " + materia.project.CanonicalJson.write(report));
  }
}
