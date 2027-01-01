package materia.machine.assembly;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyIntegrity.LeaderMove;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.transmission.Rack;
import materia.machine.motion.transmission.SpurGear;

/** The moving analyses of one integrity check: the sampled joint sweep and the consistency of each drive. */
internal class AssemblyIntegrityMotion {
  /** Leader step for the drive consistency check, in the leader's units (mm or rad). */
  static inline final DRIVE_STEP:Float = 0.01;
  /** A drive's material points may part by this share of their travel (the test is first order). */
  static inline final DRIVE_SLIP:Float = 0.01;

  public function new(final geometry:AssemblyIntegrityGeometry) {}

  /** Poses each sampled joint state from `rest` and checks the bodies that moved against each other. */
  public function checkSweep(posed:PosedParts, state:AssemblyState, states:Array<Map<String, Float>>,
      rest:Map<String, Float>, restPoses:Map<String, AssemblyFrame>):Void {
    final reported = Map<String, Bool>();
    for (sample in states) {
      for (id => value in rest) state.setJoint(id, value);
      for (id => value in sample) state.setJoint(id, value);
      state.forwardKinematics();
      final moved = movedBodies(state, restPoses);
      final posedNow = geometry.poseAll(posed, state);
      try geometry.checkInterference(posedNow.parts,
        posedNow.boxes, {moved: moved, sample: sample, reported: reported}) catch (error:Exception) {
        AssemblyIntegrityGeometry.closeAll(posedNow.parts);
        throw error;
      }
      AssemblyIntegrityGeometry.closeAll(posedNow.parts);
    }
  }

  /** Each body's world pose against its rest pose: the bodies that moved. */
  function movedBodies(state:AssemblyState, restPoses:Map<String, AssemblyFrame>):Map<String, AssemblyFrame> {
    final moved = Map<String, AssemblyFrame>();
    for (id in geometry.ids) {
      final body = AssemblyIntegrityGeometry.need(geometry.bodyOf, id);
      if (body != id) continue;
      final now = state.worldPose(id);
      final before = AssemblyIntegrityGeometry.need(restPoses, id);
      moved.set(id, AssemblyFrames.compose(now, AssemblyFrames.inverse(before)));
    }
    return moved;
  }

  // ---- drive consistency -------------------------------------------------------------------------------------------

  public function checkDrives(state:AssemblyState, rest:Map<String, Float>):Void {
    if (geometry.definition.couplings == null) return;
    final bySource = Map<String, AssemblyJointCoupling>();
    for (coupling in geometry.definition.couplings) bySource.set(coupling.id, coupling);
    final drivenBy = Map<String, String>();
    for (coupling in geometry.definition.couplings) drivenBy.set(coupling.target, coupling.source);
    final limitsOf = Map<String, AssemblyJointLimits>();
    for (joint in geometry.definition.joints) limitsOf.set(joint.id, joint.limits);
    for (record in geometry.flat.transmissions) {
      final coupling = bySource.get(record.coupling);
      if (coupling == null) continue;
      var leader = coupling.source;
      for (_ in 0...geometry.definition.joints.length) {
        final up = drivenBy.get(leader);
        if (up == null) break;
        leader = up;
      }
      final at = rest.get(leader);
      if (at == null) continue;
      final limits = limitsOf.get(leader);
      final upper = limits?.upper;
      final step = upper != null && at + DRIVE_STEP > upper ? -DRIVE_STEP : DRIVE_STEP;
      final leaderMove = {id: leader, from: at, step: step};
      switch record.source {
        case RackAndPinion(pinion, rack):
          if (rack != null) checkRack(state, rest, leaderMove, record.coupling, pinion, rack);
        case GearMesh(driver, driven):
          checkGears(state, rest, leaderMove, record.coupling, driver, driven);
        case LeadScrew(screw, nut):
          checkScrew(state, rest, leaderMove, record.coupling, screw, nut);
        case _:
      }
    }
  }

  /** World poses of `members` at rest and with the leader moved by its step. */
  function stepped(state:AssemblyState, rest:Map<String, Float>, leader:LeaderMove, members:Array<String>):{
    before:Array<AssemblyFrame>,
    after:Array<AssemblyFrame>
  } {
    for (id => value in rest) state.setJoint(id, value);
    state.forwardKinematics();
    final before = [for (id in members) state.worldPose(id)];
    state.setJoint(leader.id, leader.from + leader.step);
    state.forwardKinematics();
    final after = [for (id in members) state.worldPose(id)];
    for (id => value in rest) state.setJoint(id, value);
    state.forwardKinematics();
    return {before: before, after: after};
  }

  /**
   * Where the material point at world `point` (at rest) of each of two members is after the step: how far apart the two
   * copies end up, against how far the members moved. A pitch point is at rest on a fixed rack to first order, so the
   * scale is the larger of the point's travel and each member's own origin's travel, which is first order in the step.
   */
  static function slip(point:{x:Float, y:Float, z:Float},
      poses:{before:Array<AssemblyFrame>, after:Array<AssemblyFrame>}):{
        apart:Float,
        travel:Float
      } {
    final moved = [for (index in 0...2) {
      final local = AssemblyFrames.transformPoint(AssemblyFrames.inverse(poses.before[index]), point.x, point.y,
        point.z);
      AssemblyFrames.transformPoint(poses.after[index], local.x, local.y, local.z);
    }];
    var travel = Math.max(distance(moved[0], point), distance(moved[1], point));
    for (index in 0...2) {
      final before = poses.before[index], after = poses.after[index];
      travel = Math.max(travel,
        distance({x: before.x, y: before.y, z: before.z}, {x: after.x, y: after.y, z: after.z}));
    }
    return {apart: distance(moved[0], moved[1]), travel: travel};
  }

  static function distance(a:{x:Float,
    y:Float, z:Float}, b:{x:Float, y:Float, z:Float}):Float return Math.sqrt((a.x
    - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y) + (a.z - b.z) * (a.z - b.z));

  function gear(id:String):Null<SpurGear> return geometry.flat.member(id) as? SpurGear;

  function checkRack(state:AssemblyState,
      rest:Map<String, Float>,
      leader:LeaderMove,
      coupling:String,
      pinion:String,
      rack:String):Void {
    final wheel = geometry.flat.member(pinion);
    final bar = geometry.flat.member(rack);
    if ((!(wheel is SpurGear) && !(wheel is materia.machine.motion.transmission.HelicalPinion))
      || (!(bar is Rack) && !(bar is materia.machine.motion.transmission.HelicalRack)
      && !(bar is materia.machine.motion.transmission.GearRack)
      && !(bar is materia.machine.motion.transmission.GearRackRun))) {
      return;
    }
    final radius = materia.machine.motion.transmission.RackGeometry.pinion(wheel).diameter / 2;
    final poses = stepped(state, rest, leader, [pinion, rack]);
    final wheelPose = poses.before[0];
    final rackPose = poses.before[1];
    final centre = AssemblyFrames.transformPoint(wheelPose, 0, 0, 0);
    final axis = AssemblyFrames.transformVector(wheelPose, 0, 0, 1);
    final up = AssemblyFrames.transformVector(rackPose, 0, 1, 0);
    final across = AssemblyFrames.transformVector(rackPose,
      1,
      0,
      0);
    // The pitch line is the rack's local y = 0; its teeth point along local +Y, its face runs along local +X.
    final height = (centre.x - rackPose.x) * up.x + (centre.y - rackPose.y) * up.y + (centre.z - rackPose.z) * up.z;
    if (Math.abs(height - radius) > geometry.contactTolerance
      || Math.abs(Math.abs(axis.x * across.x + axis.y * across.y + axis.z * across.z) - 1) > 1e-6) {
      geometry.diagnostics.error("integrity.drive.mesh",
        coupling,
        '$pinion does not stand on $rack\'s pitch line: its centre is ${AssemblyIntegrityGeometry.round(height)} mm '
        + 'above it, its pitch radius ${AssemblyIntegrityGeometry.round(radius)} mm');
    }
    final contact = {x: centre.x - radius * up.x, y: centre.y - radius * up.y, z: centre.z - radius * up.z};
    reportSlip(coupling, '$pinion on $rack', slip(contact, poses));
  }

  function checkGears(state:AssemblyState,
      rest:Map<String, Float>,
      leader:LeaderMove,
      coupling:String,
      driver:String,
      driven:String):Void {
    final a = gear(driver);
    final b = gear(driven);
    if (a == null || b == null) return;
    final poses = stepped(state, rest, leader, [driver, driven]);
    final ca = AssemblyFrames.transformPoint(poses.before[0], 0, 0, 0);
    final cb = AssemblyFrames.transformPoint(poses.before[1],
      0,
      0,
      0);
    final axis = AssemblyFrames.transformVector(poses.before[0], 0, 0, 1);
    var dx = cb.x - ca.x;
    var dy = cb.y - ca.y;
    var dz = cb.z - ca.z;
    final along = dx * axis.x + dy * axis.y + dz * axis.z;
    dx -= along * axis.x;
    dy -= along * axis.y;
    dz -= along * axis.z;
    final centres = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (Math.abs(centres - (a.pitchDiameter + b.pitchDiameter) / 2) > geometry.contactTolerance) {
      geometry.diagnostics.error("integrity.drive.mesh",
        coupling,
        '$driver and $driven stand ${AssemblyIntegrityGeometry.round(centres)} mm apart, their pitch radii sum to '
        + '${AssemblyIntegrityGeometry.round((a.pitchDiameter + b.pitchDiameter) / 2)} mm');
    }
    final r = a.pitchDiameter / 2 / centres;
    reportSlip(coupling, '$driver and $driven', slip({x: ca.x + r * dx, y: ca.y + r * dy, z: ca.z + r * dz}, poses));
  }

  function reportSlip(coupling:String, what:String, result:{apart:Float, travel:Float}):Void {
    if (!(result.travel > 0)) {
      geometry.diagnostics.error("integrity.drive.still", coupling,
        'Moving the leader of $coupling does not move $what');
      return;
    }
    if (result.apart > DRIVE_SLIP * result.travel) {
      geometry.diagnostics.error("integrity.drive.slip",
        coupling,
        'The coupling $coupling disagrees with its parts: $what part by '
        + '${AssemblyIntegrityGeometry.round(result.apart / result.travel * 100)} % of their travel at the pitch point (a wrong sense or ratio)');
    }
  }

  function checkScrew(state:AssemblyState,
      rest:Map<String, Float>,
      leader:LeaderMove,
      coupling:String,
      screw:String,
      nut:String):Void {
    final member = geometry.flat.member(screw);
    if (!(member is LeadScrew)) return;
    final thread = member.thread;
    final poses = stepped(state, rest, leader, [screw, nut]);
    // The nut in the screw's frame before and after: it must turn about the screw's +Z and travel along it as the
    // thread says.
    final before = AssemblyFrames.compose(AssemblyFrames.inverse(poses.before[0]), poses.before[1]);
    final after = AssemblyFrames.compose(AssemblyFrames.inverse(poses.after[0]), poses.after[1]);
    if (Math.sqrt(before.x * before.x + before.y * before.y) > geometry.contactTolerance) {
      geometry.diagnostics.error("integrity.drive.mesh",
        coupling,
        '$nut is ${AssemblyIntegrityGeometry.round(Math.sqrt(before.x * before.x + before.y * before.y))} mm off $screw\'s axis');
    }
    final turn = AssemblyFrames.compose(after, AssemblyFrames.inverse(before));
    // The nut's turn relative to the screw, about the screw's +Z.
    var nutTurn = 2 * Math.atan2(turn.qz, turn.qw);
    if (nutTurn > Math.PI) nutTurn -= 2 * Math.PI;
    if (nutTurn < -Math.PI) nutTurn += 2 * Math.PI;
    final travel = after.z - before.z;
    // A screw turning by θ against its nut moves the nut by signedLead·θ/2π along +Z; the nut turning by -θ is the same.
    final expected = -thread.signedLead() * nutTurn / (2 * Math.PI);
    final scale = Math.max(Math.abs(travel), Math.abs(expected));
    if (!(scale > 0)) {
      geometry.diagnostics.error("integrity.drive.still",
        coupling,
        'Moving the leader of $coupling neither turns $screw nor moves $nut');
      return;
    }
    if (Math.abs(travel - expected) > DRIVE_SLIP * scale) {
      geometry.diagnostics.error("integrity.drive.slip",
        coupling,
        'The coupling $coupling disagrees with $screw\'s thread: $nut travels ${AssemblyIntegrityGeometry.round(travel)} mm '
        + 'for a turn that should move it ${AssemblyIntegrityGeometry.round(expected)} mm (a wrong sense or lead)');
    }
  }
}
