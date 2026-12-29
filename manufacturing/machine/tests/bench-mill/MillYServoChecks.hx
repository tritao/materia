import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.MachineComponent;
import materia.machine.milling.MillXYStage;
import materia.machine.milling.MillXYStageIntegrity;
import materia.machine.milling.MillXYStageLayout;
import materia.machine.milling.MillingComponents;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.SupportedScrewDrive;
import materia.project.SceneArtifact;

/** Selected Y drive in the real mill frame and XY stage, including the existing X return drive. */
class MillYServoChecks {
  public static function preview():std.bytes.Bytes return MillProject.small();

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function checkDetailedBlockSection():Void {
    final block = LinearRailBlock.metric(BenchMill.RAIL,
      LinearRailBlock.SUPPLIER).geometry();
    final raw = LinearRail.measuredSection("HGR15R",
      200);
    final rail = raw.translated(Vector(0, 0, -100));
    raw.close();
    var common = block.intersect(rail);
    final clearance = common.volume();
    common.close();
    check(clearance < 1e-5, "Detailed carriage clears the undrilled continuous running profile");
    final misplaced = block.translated(Vector(0, -1, 0));
    common = misplaced.intersect(rail);
    final penetration = common.volume();
    common.close();
    misplaced.close();
    rail.close();
    block.close();
    check(penetration > 1, "Running-profile check detects a 1 mm seating error");
  }
  public static function main():Void {
    checkDetailedBlockSection();
    if (std.process.Environment.arguments().contains("--preview-only")) {
      final bytes = preview();
      final decoded = SceneArtifact.decode(bytes);
      var found = false;
      for (part in decoded.parts) {
        if (part.id == "xyStage/screwY") {
          if (part.threads == null || part.threads.length != 1) throw "Y screw lost cosmetic thread metadata";
          final thread = part.threads[0];
          if (Math.abs(thread.origin[2] - 51) > 1e-5
            || thread.length <= 0) {
            throw "Thread texture includes a machined end";
          }
          found = true;
        }
      }
      if (!found) throw "Missing selected Y screw";
      var detailed = 0;
      for (part in decoded.parts) {
        for (axis in ["X",
          "Y"]) {
          for (i in 0...4) {
            if (part.id == 'xyStage/block$axis$i') detailed++;
          }
        }
      }
      if (detailed != 8) throw "Mill preview lost detailed carriage blocks";
      final root = std.process.Environment.variable("MATERIA_ROOT");
      std.fs.Files.write(root + "/manufacturing/machine/tests/bench-mill/build/y-servo/mill-y-servo.mtrg",
        bytes).unwrap();
      println("Selected mill preview and cosmetic screw thread passed");
      return;
    }

    final reference = BenchMill(false, false);
    final f = MillFramePreview.layout(reference);
    final guide = LinearRailBlock.metric(BenchMill.RAIL,
      LinearRailBlock.SUPPLIER);
    final z = MillFramePreview.zLayout(reference,
      f,
      guide);
    final l = MillXYStageLayout(f,
      z.spindleY, BenchMill.RAIL, guide, SupportedScrewDrive.m60dBk12());
    final frame = BenchMillFrame.create(f,
      z,
      l);
    final stage = MillXYStage(l);
    stage.validate();
    final cache = PosedParts();
    final rows:Array<{pair:String, intersectionMm3:Float}> = [];
    final poses:Map<String, AssemblyFrame> = stage.solvedPoses();
    final framePoses:Map<String, AssemblyFrame> = frame.solvedPoses();
    function requirePose(map:Map<String, AssemblyFrame>, id:String):AssemblyFrame {
      final value = map.get(id);
      if (value == null) throw 'Missing pose $id';
      return value;
    }
    function overlap(a:MachineComponent, pa:AssemblyFrame, b:MachineComponent, pb:AssemblyFrame, label:String):Void {
      final v = cache.overlap(a, pa, b, pb);
      rows.push({pair: label, intersectionMm3: v});
      check(v < 1e-5, label + ": " + v + " mm3");
    }
    for (axis in ["X", "Y"]) {
      for (i in 0...4) {
        for (j in i + 1...4) {
          final a = 'block$axis$i';
          final b = 'block$axis$j';
          overlap(stage.component(a),
            requirePose(poses, a),
            stage.component(b),
            requirePose(poses, b),
            'Detailed $a/$b');
        }
      }
    }
    final drive = [
      "motorMountY",
      "motorY",
      "motorShaftY",
      "screwY",
      "couplingY",
      "floatingBearingY",
      "fixedPedestalY",
      "floatingPedestalY"
    ];
    for (id in drive) {
      for (other in frame.components()) {
        overlap(stage.component(id),
          requirePose(poses, id),
          other.component,
          requirePose(framePoses, other.id),
          id + "/frame/" + other.id);
      }
    }
    for (pair in [
      ["motorMountY", "motorY"],
      ["motorMountY", "screwY"],
      ["motorMountY", "couplingY"],
      ["motorMountY", "fixedPedestalY"],
      ["floatingBearingY", "screwY"],
      ["floatingBearingY", "floatingPedestalY"],
      ["couplingY", "screwY"],
      ["couplingY", "motorShaftY"]
    ]) {
      overlap(stage.component(pair[0]),
        requirePose(poses, pair[0]),
        stage.component(pair[1]),
        requirePose(poses, pair[1]),
        pair[0] + "/" + pair[1]);
    }
    println("Selected Y drive/frame and installed interfaces passed");
    // Straight key approaches, with the rear hatch removed for motor access.
    // Nominal receiving threads are intentional engagement, not clearance failures.
    final access:Array<{id:String, part:Part}> = [];
    for (station in [24.0, 40]) {
      access.push({
        id: "coupling key " + station,
        part: materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(2.5, l.yScrewZ + 12.6,
          l.yScrewZ + 42.6, 0,
          l.yMotorFace - station))
      });
    }
    for (m in stage.components()) {
      if (m.id.startsWith("mountYBolt") || m.id.startsWith("bearingBoltYfloating")
        || m.id.startsWith("seatYAnchor")) {
        final p = requirePose(poses, m.id);
        access.push({
          id: m.id,
          part: materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(3.0, p.z + 6.1, p.z + 36.1, p.x,
            p.y))
        });
      }
    }
    final mounting = l.yMotor.mounting();
    if (mounting == null) throw "Missing Y motor mounting flange";
    final flangeThickness = mounting.flangeThickness;
    for (hole in mounting.holes) {
      access.push({
        id: "motor key " + hole.x + "/" + hole.y,
        part: materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(Vector(hole.x,
          l.yMotorFace + flangeThickness + 5.1, l.yScrewZ + hole.y), Vector.Y(), 2.5, 0, 30))
      });
    }
    for (tool in access) {
      final toolBox = PosedParts.boxOf(tool.part);
      for (m in frame.components()) {
        final fp = requirePose(framePoses, m.id);
        if (PosedParts.apart(toolBox, cache.box(m.component, fp))) continue;
        final fixed = cache.posed(m.component, fp);
        final common = tool.part.intersect(fixed);
        final v = common.volume();
        common.close();
        fixed.close();
        rows.push({pair: "access " + tool.id + "/frame/" + m.id, intersectionMm3: v});
        check(v < 1e-5, "Access blocked " + tool.id + "/" + m.id + ": " + v);
      }
      // Each approach must also clear adjacent installed drive members.
      for (id in ["motorMountY", "motorY", "floatingBearingY"]) {
        final dp = requirePose(poses, id);
        if (PosedParts.apart(toolBox, cache.box(stage.component(id), dp))) continue;
        final fixed = cache.posed(stage.component(id), dp);
        final common = tool.part.intersect(fixed);
        final v = common.volume();
        common.close();
        fixed.close();
        check(v < 1e-5, "Access blocked " + tool.id + "/" + id + ": " + v);
      }
      tool.part.close();
    }
    println("Thirty mm fastener key approaches passed");
    final model = AssemblyModel("mm");
    stage.addTo(model, "");
    final state = AssemblyState(model.definition("mill-y-servo"));
    for (travel in [-l.yHalfTravel, 0, l.yHalfTravel]) {
      state.setJoint("y", travel);
      state.forwardKinematics();
      for (m in stage.components()) {
        if (!MillXYStageIntegrity.yFixed(m.id)) {
          for (id in drive) {
            if (id != "screwY"
              || m.id != "nutY") {
              overlap(m.component,
                state.worldPose(m.id),
                stage.component(id),
                state.worldPose(id),
                'Y=$travel ${m.id}/$id');
            }
          }
        }
      }
      check(Math.abs(state.joint("screwY-turn") + travel * 2 * Math.PI / 5) < 1e-6, "Signed 5 mm lead preserved");
      check(Math.abs(state.worldPose("motorY").y - l.yMotorFace) < 1e-6, "Motor remains fixed");
      check(Math.abs(state.worldPose("saddle").y - (l.centreY - travel)) < 1e-6, "Configured Y travel preserved");
    }
    cache.close();
    println("Sampled drive motion passed; running full-stroke audit");
    MillXYStageIntegrity.check(stage, frame).throwIfErrors();
    final service = materia.machine.assembly.AssemblyIntegrity.service(MillFramePreview.concept(reference, frame));
    for (item in service.errors()) println("service: " + item.code + " " + item.message);
    service.require();
    println("Full-stroke XY/XYZ and motor extraction passed");
    final restored = MachineAssembly.decode(stage.encode(), MillingComponents.registry());
    restored.validate();
    check(restored.components().filter(m -> m.id == "motorY")[0].component.designation == l.yMotor.designation,
      "Selected motor survives save");
    final root = std.process.Environment.variable("MATERIA_ROOT");
    final dir = root + "/manufacturing/machine/tests/bench-mill/build/y-servo";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "nominal CAD integration; not strength or preload qualification",
        clearances: rows,
        motor: l.yMotor.designation,
        travelMm: 2 * l.yHalfTravel,
        railLengthMm: f.yRailLength,
        baseDepthMm: f.baseDepth,
        frontY: f.front,
        fullStrokeAudit: "passed conservative XY/XYZ sweep and motor extraction",
        toolApproachMm: 30,
        yOvertravelMm: l.yOvertravel,
        bayRoofZ: l.yBayTop,
        shaftPassageMm: [22, 22],
        yCompliance: "unspecified; kinematic lead only",
        motorFaceY: l.yMotorFace,
        screwLengthMm: l.yDriveScrew.totalLength,
        clipState: "nominal DIN471 installed envelope; raw supplier clip retained separately",
        pending: [
          "supplier coupling SKU",
          "effective motor thread engagement",
          "joint loads and preload",
          "retaining ring elasticity and exact installed form"
        ]
      }),
      "  ")).unwrap();
    std.fs.Files.writeText(dir + "/xy-stage.assembly.json", stage.encode()).unwrap();
    std.fs.Files.write(dir + "/mill-y-servo.mtrg", preview()).unwrap();
    println("Selected mill Y servo geometry, travel and persistence checks passed");
  }
}
