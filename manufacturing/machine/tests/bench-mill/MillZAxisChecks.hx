import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.milling.MillBeltSpindle;
import materia.machine.milling.MillCapacityLayout;
import materia.machine.milling.MillPanel;
import materia.machine.milling.MillScrewDrive;
import materia.machine.milling.MillSpindleIntegrity;
import materia.machine.milling.MillXYStageLayout;
import materia.machine.milling.MillZAxis;
import materia.machine.milling.MillZAxisIntegrity;
import materia.machine.milling.MillZAxisLayout;
import materia.machine.milling.MillZBearingPlate;
import materia.machine.milling.MillZCarriage;
import materia.machine.milling.MillZMotorStand;
import materia.machine.milling.MillingComponents;
import materia.machine.testing.AxisBuilderChecks;

/** Exact CAD of conservative swept envelopes proves clearance over the entire
 * translation interval; sampled kinematics additionally checks the actual joint.
 */
class MillZAxisChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) < 1e-6, '$label ($a vs $b)');
  static function pose(poses:Map<String, AssemblyFrame>, id:String):AssemblyFrame {
    final value = poses.get(id);
    if (value == null) throw 'Missing pose $id';
    return value;
  }
  static function rejects(action:() -> Void, label:String):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    check(rejected, label);
  }
  static function noOverlap(a:Part, b:Part, label:String):Void {
    final common = a.intersect(b);
    final volume = common.volume();
    common.close();
    check(volume < 1e-5, '$label: overlap $volume mm3');
  }
  public static function main():Void {
    rejects(() -> materia.machine.structural.CastInsert.recipeType().create(),
      "Metadata instance does not default a required cast-insert role");
    AxisBuilderChecks.run();
    println("Shared axis builder regressions passed");
    final reference = BenchMill(false, false);
    final f = MillFramePreview.layout(reference);
    final l = MillFramePreview.zLayout(reference, f);
    final frame = BenchMillFrame.create(f,
      l,
      MillXYStageLayout(f, l.spindleY, BenchMill.RAIL));
    final axis = MillZAxis(l);
    axis.validate();
    frame.validate();
    rejects(() -> MillZAxisLayout(f,
      l.headBottom,
      l.headHeight,
      l.spindleY,
      l.lower,
      {profile: l.profile, crossDriveZ: l.crossDriveZ, carriageWidth: 1}),
      "reject carriage narrower than guide footprint");
    rejects(() -> MillZAxisLayout(f,
      l.headBottom,
      l.headHeight,
      l.spindleY,
      l.lower,
      {profile: l.profile, crossDriveZ: l.crossDriveZ, headBoltLength: 12}),
      "reject insufficient head bolt engagement");
    rejects(() -> MillZAxisLayout(f,
      l.headBottom,
      l.headHeight,
      l.spindleY,
      l.lower,
      {profile: l.profile, crossDriveZ: l.crossDriveZ, overtravelLimit: Math.NaN}),
      "reject nonfinite Z overtravel");
    near(axis.axisOvertravel("z"), l.overtravel, "all four blocks determine guide overtravel");
    final poses:Map<String, AssemblyFrame> = axis.solvedPoses();
    near(pose(poses, "screw").x, 0, "screw centred between rails");
    near(pose(poses, "motor").x, 0, "motor centred on screw");
    near(pose(poses, "motor").y, l.screwY, "coaxial motor");
    check(l.motor.designation == "ELM2H-0750LA80E", "Z installs the braked Leadshine catalog motor");
    final mountCache = PosedParts();
    for (member in axis.components()) {
      if (member.id == "motorMount" || member.id.startsWith("motorBolt")
        || member.id.startsWith("motorNut")) {
        near(mountCache.overlap(l.motor, pose(poses, "motor"), member.component, pose(poses, member.id)),
          0,
          "Catalog Z pilot, flange and fasteners clear: " + member.id);
      }
    }
    for (member in axis.components()) {
      if (member.id == "coupling" || member.id == "screw"
        || member.id.startsWith("brake-")) {
        near(mountCache.overlap(member.component,
          pose(poses, member.id),
          l.fixed,
          pose(poses, "motorMount")),
          0,
          "Z drive internals clear purchased housing: " + member.id);
      }
    }
    near(mountCache.overlap(l.screw, pose(poses, "screw"), l.floating, pose(poses, "floatingBearing")),
      0,
      "BF15 bearing and installed retaining ring clear machined shaft");
    mountCache.close();
    check(2 * l.blockSpan >= 140, "Z guide blocks have a useful vertical moment arm");
    check(l.carriageThickness >= 20, "broad carriage retains head attachment depth");
    check(axis.head.parameterNumber("rootExtension") > 0, "head has a deep braced root");
    final posed = PosedParts();
    defer posed.close();
    final headWorld = posed.posed(axis.head, pose(poses, "head"));
    for (member in axis.components()) {
      if (member.id.startsWith("headBolt")) {
        final boltPose = pose(poses, member.id);
        final bolt = posed.posed(member.component, boltPose);
        noOverlap(headWorld, bolt, "head bolt clears flange bore and counterbore");
        bolt.close();
        final access =
          materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(materia.cad.modeling.Vector(boltPose.x,
          0, boltPose.z), materia.cad.modeling.Vector.Y(), 5.5, l.headBack - axis.head.parameterNumber("reach") - 20,
          l.headBack - 12));
        noOverlap(headWorld, access, "outboard head bolts admit a straight tool approach");
        access.close();
      }
    }
    headWorld.close();
    for (member in axis.components()) {
      final shape = member.component.geometry();
      check(shape.valid() && shape.solidCount() >= 1, 'valid connected ${member.id}');
      shape.close();
    }
    final crossShaft =
      materia.machine.component.PartRecordings.evaluate(b -> b.cylinderAlong(materia.cad.modeling.Vector(0, 0,
      f.railPlane + l.block.spec.blockHeight), materia.cad.modeling.Vector.Y(), 8, f.columnFront - 30, l.screwY + 40));
    for (id in ["floatingMount", "floatingBearing", "screw"]) {
      final fixed = posed.posed(axis.component(id), pose(poses, id));
      noOverlap(crossShaft, fixed, "raised Y shaft clears lower Z hardware: " + id);
      fixed.close();
    }
    final unboredPlate = MillZBearingPlate(axis.component("floatingMount").values().setNumber("crossShaftZ", 0));
    final blockedCrossing = posed.posed(unboredPlate, pose(poses, "floatingMount"));
    final interference = crossShaft.intersect(blockedCrossing);
    check(interference.volume() > 1, "cross-axis negative control detects missing support-plate bore");
    interference.close();
    blockedCrossing.close();
    crossShaft.close();
    final registry = MillingComponents.registry();
    final restored:MachineAssembly = MachineAssembly.decode(axis.encode(), registry);
    restored.validate();
    check(restored.components().length == axis.components().length, "axis recipe roundtrip");
    final restoredModel = AssemblyModel("mm");
    restored.addTo(restoredModel, "");
    final restoredState = AssemblyState(restoredModel.definition("restored-z"));
    restoredState.setJoint("z", l.lower);
    restoredState.forwardKinematics();
    near(restoredState.worldPose("head").z, l.headBottom + l.lower, "restored axis retains real Z motion");
    rejects(() -> MillZAxisLayout(f, l.headBottom, l.headHeight, l.spindleY, -800), "reject excessive Z travel");
    rejects(() -> MillZMotorStand(materia.machine.component.ComponentValues().setNumber("height", 8)),
      "reject absent motor stand legs");
    rejects(() -> MillZCarriage(materia.machine.component.ComponentValues().setNumber("width", 100)),
      "reject unsupported rail span");
    final model = AssemblyModel("mm");
    axis.addTo(model, "");
    final state = AssemblyState(model.definition("central-z"));
    for (step in 0...51) {
      final q = l.lower * step / 50;
      state.setJoint("z", q);
      state.forwardKinematics();
      final moving = state.worldPose("head");
      final stationary = state.worldPose("motor");
      near(moving.z, l.headBottom + q, "head follows Z");
      near(stationary.z, l.motorFace, "Z motor remains stationary");
      final nut = state.worldPose("nut");
      near(nut.x, 0, "nut remains centred");
      near(nut.y, l.screwY, "nut remains coaxial");
      near(nut.z, l.headCentre + l.nut.bodyLength / 2 + q, "nut follows carriage");
      near(state.joint("screw-turn"),
        l.nut.rotationFor(-q),
        "signed screw rotation follows handedness and axis direction");
    }
    final fullAudit = MillZAxisIntegrity.check(axis, frame);
    fullAudit.throwIfErrors();
    check(!fullAudit.hasErrors(), "continuous CAD full-stroke audit");
    final blocked = MillZAxisIntegrity.check(axis, BenchMillFrame.create(f));
    check(blocked.hasErrors(), "audit rejects a column without the central channel");
    check(blocked.items.any(item -> item.code == "mill-z.full-stroke-collision"),
      "negative control detects an actual swept-volume collision");
    for (id in ["motorMount", "floatingBearing"]) {
      final foot = F.compose(pose(poses, id), axis.component(id).connector("base").frame);
      near(foot.y, f.columnFront, "supplier base meets backing plate");
    }
    near(pose(poses, "motorMount").z, pose(poses, "motor").z, "motor seats on integrated housing");
    check(l.screw.thread.screwDiameter == 20, "Z has a matched SFU2005 race");
    check(!axis.components().filter(m -> m.id == "motorStand"
      || m.id == "couplingGuard" || m.id == "fixedBearing").iterator().hasNext(),
      "integrated housing replaces custom stack");
    for (pair in [
      ["carriage", "blockLeftLower"],
      ["carriage", "blockLeftUpper"],
      ["carriage", "blockRightLower"],
      ["carriage", "blockRightUpper"],
      ["motor", "motorMount"],
      ["motorMount", "fixedMount"],
      ["floatingBearing", "floatingMount"],
      ["nut", "carriage"],
      ["head", "carriage"]
    ]) {
      final a = posed.posed(axis.components().filter(member -> member.id == pair[0])[0].component,
        pose(poses, pair[0]));
      final b = posed.posed(axis.components().filter(member -> member.id == pair[1])[0].component,
        pose(poses, pair[1]));
      near(a.distance(b), 0, 'physical support contact ${pair[0]}/${pair[1]}');
      noOverlap(a, b, 'no interference at support ${pair[0]}/${pair[1]}');
      a.close();
      b.close();
    }
    final study = MillFramePreview.concept(reference, frame);
    final studyModel = AssemblyModel("mm");
    study.addTo(studyModel, "");
    final studyState = AssemblyState(studyModel.definition("mill-z-integrated"));
    final integratedPoses:Map<String, AssemblyFrame> = study.solvedPoses();
    for (pair in [
      ["zAxis/head", "spindle/motorCarrier"],
      ["spindle/motorCarrier", "spindle/motor"],
      ["spindle/spindle", "spindle/reactionFrame"],
      ["spindle/reactionFrame", "spindle/cylinder"]
    ]) {
      final a = posed.posed(study.components().filter(member -> member.id == pair[0])[0].component,
        pose(integratedPoses, pair[0]));
      final b = posed.posed(study.components().filter(member -> member.id == pair[1])[0].component,
        pose(integratedPoses, pair[1]));
      near(a.distance(b), 0, 'spindle motor support ${pair[0]}/${pair[1]}');
      noOverlap(a, b, "spindle motor support interference");
      a.close();
      b.close();
    }
    final payloadAudit = MillSpindleIntegrity.checkPayload(study, l);
    payloadAudit.throwIfErrors();
    check(!payloadAudit.hasErrors(), "spindle package clears itself and fixed structure");
    final obstruction = MachineAssembly();
    final obstructed = MachineAssembly();
    obstruction.addComponent("releaseObstruction",
      MillPanel(20, 20, 20),
      F.translation(0, l.spindleY, (l.headBottom + l.headHeight + 80) + 20));
    obstruction.addComponent("releaseCylinder",
      MillPanel(20, 20, 20),
      F.translation(0, l.spindleY, (l.headBottom + l.headHeight + 80) + 20));
    obstructed.include("spindle", obstruction);
    check(MillSpindleIntegrity.checkPayload(obstructed, l).hasErrors(),
      "release-space check rejects an obstructed actuator allocation");
    final upperTool = studyState.worldPose("spindle/tool").z;
    studyState.setJoint("zAxis/z", l.lower);
    studyState.forwardKinematics();
    near(studyState.worldPose("spindle/tool").z - upperTool, l.lower, "spindle payload follows real Z joint");
    near(studyState.worldPose("xyStage/table").z,
      pose(study.solvedPoses(), "xyStage/table").z,
      "Z motion leaves XY table stationary");
    // DT1: drive and spindle selections are layout inputs; defaults reproduce the installed parts.
    final compact = MillCapacityLayout();
    final compactZ = compact.zLayout();
    check(MillZCarriage.nutModel(compactZ.nut) == "SFU2005"
      && cast(compactZ.drive, MillScrewDrive).drive.endProfile == "BK15",
      "default Z drive is the SFU2005 / BK15 set");
    check((compactZ.spindle is MillBeltSpindle), "default spindle package is the belt-driven BT30");
    near(compact.headBottom - compact.gaugeZ,
      compact.spindle.seat(), "head sits the package seat above the gauge line");
    final explicit = MillCapacityLayout(400,
      300,
      380,
      {spindle: MillBeltSpindle(), fixtureHeight: 100, noseMin: 150});
    near(explicit.zLayout().screwTop, compactZ.screwTop, "explicit default inputs give the same Z datums");
    final turret = MillCapacityLayout(400, 300, 380, {toolChangeHeight: 120});
    final turretZ = turret.zLayout();
    near(turretZ.lower, -500, "tool-change height extends the Z stroke above the working range");
    near(turret.gaugeZ, compact.gaugeZ, "tool-change height leaves the working gauge range unchanged");
    check(turret.frame.zRailLength >= compact.frame.zRailLength + 120, "Z rails extend over the tool-change height");
    final turretAxis = MillZAxis(turretZ);
    check(turretAxis.components().length > 0, "Z axis builds with the tool-change reserve");
    println('Central Z axis: $assertions assertions passed');
  }
}
