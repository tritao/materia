import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.milling.MillBeltSpindle;
import materia.machine.milling.MillDrawbarLayout;
import materia.machine.milling.MillPanel;
import materia.machine.milling.MillPowerDrawbarPart;
import materia.machine.milling.MillSpindleDrivePart;
import materia.machine.milling.MillSpindleIntegrity;
import materia.machine.milling.MillSpindleMotorLayout;
import materia.machine.milling.MillXYStageLayout;
import materia.machine.milling.MillingComponents;

/** Spindle packaging, release inspection motion and persistence regressions. */
class MillSpindleChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) < 1e-6, '$label ($a vs $b)');
  public static function main():Void {
    final reference = BenchMill(false, false);
    final f = MillFramePreview.layout(reference);
    final l = MillFramePreview.zLayout(reference,
      f);
    final frame = BenchMillFrame.create(f, l, MillXYStageLayout(f, l.spindleY, BenchMill.RAIL));
    final assembly = MillFramePreview.concept(reference, frame);
    assembly.validate();
    MillSpindleIntegrity.checkPayload(assembly, l).throwIfErrors();
    check(true, "actual payload and full XYZ stroke are clear");
    MillSpindleIntegrity.checkMotorRemoval(assembly, l.spindle.motorRemoval()).throwIfErrors();
    check(true, "motor withdraws upward 50 mm at nominal tension after drive disassembly");
    final zero:Map<String, AssemblyFrame> = assembly.solvedPoses();
    final motorPose = zero.get("spindle/motor");
    if (motorPose == null) throw "Missing solved pose for spindle/motor";
    final cylinderMember = assembly.components().filter(m -> m.id == "spindle/cylinder")[0];
    final compact = cylinderMember.component.geometry();
    final cb = PosedParts.boxOf(compact);
    near(cb.maxX - cb.minX, MillDrawbarLayout.WIDTH, "compact cylinder width");
    near(cb.maxZ - cb.minZ, MillDrawbarLayout.HEIGHT, "compact cylinder height");
    for (role in ["piston", "pistonRod"]) {
      final part = MillPowerDrawbarPart(materia.machine.component.ComponentValues().setToken("role", role)).geometry();
      for (stroke in [MillDrawbarLayout.RELEASE_STROKE, MillDrawbarLayout.STUDY_STROKE]) {
        final shifted = part.translated(materia.cad.modeling.Vector(0, 0, -stroke));
        final common = compact.intersect(shifted);
        near(common.volume(), 0, 'compact $role clears cylinder at $stroke mm stroke');
        common.close();
        shifted.close();
      }
      part.close();
    }
    final capProbe = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(5, cb.maxZ - 6, cb.maxZ - 2));
    final capCommon = compact.intersect(capProbe);
    check(capCommon.volume() > 1, "upper pressure cap is closed above piston");
    capCommon.close();
    capProbe.close();
    compact.close();
    near(MillDrawbarLayout.theoreticalPushForce(6), Math.PI * 1600 * 0.6, "80 mm piston force at 6 bar");
    check(MillDrawbarLayout.theoreticalPushForce(MillDrawbarLayout.PRESSURE_BAR) * MillDrawbarLayout.FORCE_ALLOWANCE
      > MillDrawbarLayout.REFERENCE_RELEASE_FORCE,
      "provisional derated force exceeds reference unclamping force");
    check(MillDrawbarLayout.PISTON_BOTTOM - MillDrawbarLayout.STUDY_STROKE
      > MillDrawbarLayout.CYLINDER_BOTTOM + MillDrawbarLayout.CAP,
      "piston retains lower-cap clearance through full study stroke");
    check(MillDrawbarLayout.PISTON_BOTTOM + MillDrawbarLayout.PISTON_THICKNESS
      < MillDrawbarLayout.CYLINDER_BOTTOM + MillDrawbarLayout.HEIGHT - MillDrawbarLayout.CAP,
      "retracted piston clears upper cap");
    near(motorPose.x, 0, "spindle motor lies on machine centerline");
    final installedDrive = MillSpindleDrivePart.installed(l.headHeight);
    near(motorPose.y - l.spindleY, installedDrive.centres(), "selected motor sits behind release assembly");
    for (candidate in [assembly, MachineAssembly.decode(assembly.encode(), MillingComponents.registry())]) {
      final model = AssemblyModel("mm");
      candidate.addTo(model, "");
      final state = AssemblyState(model.definition("bt30-package"));
      state.setJoint("spindle/rotor-turn", 1.25);
      state.forwardKinematics();
      near(state.joint("spindle/motor-turn"),
        1.25 / installedDrive.speedRatio(),
        "motor follows selected belt ratio after recipe rebuild");
      state.setJoint("spindle/rotor-turn", 0);
      state.forwardKinematics();
      final rod = state.worldPose("spindle/pistonRod").z;
      final drawbar = state.worldPose("spindle/drawbar").z;
      state.setJoint("spindle/drawbar-release", 4.5);
      state.setJoint("spindle/pistonRod-release", 6.5);
      state.forwardKinematics();
      near(state.worldPose("spindle/drawbar").z, drawbar - 4.5, "drawbar release inspection stroke");
      near(state.worldPose("spindle/pistonRod").z, rod - 6.5, "rod takes up gap then releases");
      near(state.worldPose("spindle/drawbar").z + 285,
        state.worldPose("spindle/pistonRod").z + 287,
        "release rod contacts drawbar after gap take-up");
      near(state.worldPose("spindle/gripper").z, drawbar - 4.5, "gripper follows drawbar release");
      final motionCache = PosedParts();
      for (movingId in ["spindle/piston", "spindle/pistonRod"]) {
        final movingMember = candidate.components().filter(m -> m.id == movingId)[0];
        final movingPart = motionCache.posed(movingMember.component, state.worldPose(movingId));
        for (fixedId in ["spindle/cylinder", "spindle/reactionFrame", "spindle/rotor"]) {
          final fixedMember = candidate.components().filter(m -> m.id == fixedId)[0];
          final fixedPart = motionCache.posed(fixedMember.component, state.worldPose(fixedId));
          final common = movingPart.intersect(fixedPart);
          near(common.volume(), 0, 'release stroke clears $movingId/$fixedId');
          common.close();
          fixedPart.close();
        }
        movingPart.close();
      }
      motionCache.close();
      final zeroTool = state.worldPose("spindle/tool").z;
      state.setJoint("zAxis/z", l.lower);
      state.forwardKinematics();
      near(state.worldPose("spindle/tool").z, zeroTool + l.lower, "complete spindle follows Z");
      near(state.worldPose("spindle/tool").z,
        (MillXYStageLayout(f, l.spindleY, BenchMill.RAIL)).tableTop,
        "lower Z stop preserves original tool-tip/table datum");
    }
    for (adjustment in [-MillSpindleMotorLayout.ADJUSTMENT, MillSpindleMotorLayout.ADJUSTMENT]) {
      final packageStudy = MillFramePreview.concept(reference, frame, MillBeltSpindle(adjustment));
      MillSpindleIntegrity.checkPayload(packageStudy, l).throwIfErrors();
      check(true, "belt adjustment endpoint clears its carrier and guard");
    }
    final cache = PosedParts();
    final poses:Map<String, AssemblyFrame> = assembly.solvedPoses();
    for (pair in [
      ["zAxis/head", "spindle/motorCarrier"],
      ["spindle/motorCarrier", "spindle/motor"],
      ["spindle/piston", "spindle/pistonRod"],
      ["zAxis/head", "spindle/spindle"],
      ["spindle/spindle", "spindle/reactionFrame"],
      ["spindle/reactionFrame", "spindle/cylinder"],
      ["spindle/beltGuard", "spindle/motorCarrier"]
    ]) {
      final members = assembly.components();
      final a = members.filter(m -> m.id == pair[0])[0];
      final b = members.filter(m -> m.id == pair[1])[0];
      final poseA = poses.get(a.id);
      final poseB = poses.get(b.id);
      if (poseA == null || poseB == null) throw 'Missing solved pose for ${pair[0]}/${pair[1]}';
      final first = cache.posed(a.component, poseA);
      final second = cache.posed(b.component, poseB);
      near(first.distance(second), 0, 'physical support ${pair[0]}/${pair[1]}');
      first.close();
      second.close();
    }
    final carrierMember = assembly.components().filter(m -> m.id == "spindle/motorCarrier")[0];
    final carrierPose = poses.get(carrierMember.id);
    if (carrierPose == null) throw 'Missing solved pose for ${carrierMember.id}';
    final carrier = cache.posed(carrierMember.component, carrierPose);
    for (x in [-MillSpindleMotorLayout.FOOT_BOLT_X, MillSpindleMotorLayout.FOOT_BOLT_X]) {
      for (y in [
        MillSpindleMotorLayout.FOOT_BOLT_FRONT,
        MillSpindleMotorLayout.FOOT_BOLT_REAR
      ]) {
        final tool = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(3,
          l.headBottom + l.headHeight + 13, l.headBottom + l.headHeight + 110, x, l.spindleY + y));
        final common = carrier.intersect(tool);
        near(common.volume(), 0, "carrier anchor has vertical Allen-key access");
        common.close();
        tool.close();
      }
    }
    for (member in assembly.components()) {
      if (member.id.startsWith("spindle/cylinderBolt")) {
        final boltPose = poses.get(member.id);
        if (boltPose == null) throw 'Missing solved pose for ${member.id}';
        final bolt = cache.posed(member.component, boltPose);
        check(bolt.distance(carrier) >= 3, "compact cylinder bolt clears motor carrier by at least 3 mm");
        bolt.close();
      }
    }
    carrier.close();
    cache.close();
    for (m in assembly.components()) {
      if (m.id.startsWith("spindle/")) {
        final p = m.component.geometry();
        check(p.valid(), 'valid spindle solid ${m.id}');
        check(p.solidCount() == (m.id == "spindle/springs" ? 16 : 1), 'connected spindle part ${m.id}');
        p.close();
      }
    }
    final probe = MachineAssembly();
    final fixed = MachineAssembly();
    final blocked = MachineAssembly();
    probe.addComponent("probe",
      MillPanel(20, 20, 20),
      materia.assembly.AssemblyFrames.translation(0, l.spindleY, l.headBottom + l.headHeight + 150));
    fixed.addComponent("obstruction",
      MillPanel(20, 20, 20),
      materia.assembly.AssemblyFrames.translation(0, l.spindleY, l.headBottom + l.headHeight - 50));
    blocked.include("spindle", probe);
    blocked.include("frame", fixed);
    check(MillSpindleIntegrity.checkPayload(blocked, l).hasErrors(),
      "continuous spindle sweep detects obstruction away from zero pose");
    println('BT30 spindle package: $assertions assertions passed');
  }
}
