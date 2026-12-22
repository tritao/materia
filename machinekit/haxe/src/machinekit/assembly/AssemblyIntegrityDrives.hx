package machinekit.assembly;

import cadkit.modeling.AssemblyState;
import machinekit.assembly.AssemblyIntegrity.LeaderMove;
import machinekit.motion.LeadScrew;
import machinekit.transmission.Rack;
import machinekit.transmission.SpurGear;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Transmission coupling consistency checks (racks, gears, lead screws) for `AssemblyIntegrity`. */
@:allow(machinekit.assembly.AssemblyIntegrity)
class AssemblyIntegrityDrives {
  static inline var DRIVE_STEP:Float = 0.01;
  static inline var DRIVE_SLIP:Float = 0.01;

  static function checkDrives(c:AssemblyIntegrity, state:AssemblyState, rest:Map<String, Float>):Void {
    if (c.definition.couplings == null) return;
    var bySource = new Map<String, AssemblyJointCoupling>();
    for (coupling in c.definition.couplings) bySource.set(coupling.id, coupling);
    var drivenBy = new Map<String, String>();
    for (coupling in c.definition.couplings) drivenBy.set(coupling.target, coupling.source);
    var limitsOf = new Map<String, AssemblyJointLimits>();
    for (joint in c.definition.joints) limitsOf.set(joint.id, joint.limits);
    for (record in c.flat.transmissions) {
      var coupling = bySource.get(record.coupling);
      if (coupling == null) continue;
      var leader = coupling.source;
      for (_ in 0...c.definition.joints.length) {
        var up = drivenBy.get(leader);
        if (up == null) break;
        leader = up;
      }
      var at = rest.get(leader);
      if (at == null) continue;
      var limits = limitsOf.get(leader);
      var upper = limits == null ? null : limits.upper;
      var step = upper != null && at + DRIVE_STEP > upper ? -DRIVE_STEP : DRIVE_STEP;
      var leaderMove = {id: leader, from: at, step: step};
      switch record.source {
        case RackAndPinion(pinion, rack):
          if (rack != null) checkRack(c, state, rest, leaderMove, record.coupling, pinion, rack);
        case GearMesh(driver, driven):
          checkGears(c, state, rest, leaderMove, record.coupling, driver, driven);
        case LeadScrew(screw, nut):
          checkScrew(c, state, rest, leaderMove, record.coupling, screw, nut);
        case _:
      }
    }
  }

  static function stepped(state:AssemblyState, rest:Map<String, Float>, leader:LeaderMove, members:Array<String>):{
    before:Array<AssemblyFrame>,
    after:Array<AssemblyFrame>
  } {
    for (id => value in rest) state.setJoint(id, value);
    state.forwardKinematics();
    var before = [for (id in members) state.worldPose(id)];
    state.setJoint(leader.id, leader.from + leader.step);
    state.forwardKinematics();
    var after = [for (id in members) state.worldPose(id)];
    for (id => value in rest) state.setJoint(id, value);
    state.forwardKinematics();
    return {before: before, after: after};
  }

  static function slip(point:{x:Float, y:Float, z:Float},
      poses:{before:Array<AssemblyFrame>, after:Array<AssemblyFrame>}):{
        apart:Float,
        travel:Float
      } {
    var moved = [for (index in 0...2) {
      var local = AssemblyFrames.transformPoint(AssemblyFrames.inverse(poses.before[index]), point.x, point.y, point.z);
      AssemblyFrames.transformPoint(poses.after[index], local.x, local.y, local.z);
    }];
    var travel = Math.max(distance(moved[0], point), distance(moved[1], point));
    for (index in 0...2) {
      var before = poses.before[index], after = poses.after[index];
      travel = Math.max(travel,
        distance({x: before.x, y: before.y, z: before.z}, {x: after.x, y: after.y, z: after.z}));
    }
    return {apart: distance(moved[0], moved[1]), travel: travel};
  }

  static function distance(a:{x:Float,
    y:Float, z:Float}, b:{x:Float, y:Float, z:Float}):Float return Math.sqrt((a.x
    - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y) + (a.z - b.z) * (a.z - b.z));

  static function gear(c:AssemblyIntegrity, id:String):Null<SpurGear> {
    var member = c.flat.member(id);
    return (member is SpurGear) ? cast member : null;
  }

  static function checkRack(c:AssemblyIntegrity,
      state:AssemblyState,
      rest:Map<String, Float>,
      leader:LeaderMove,
      coupling:String,
      pinion:String,
      rack:String):Void {
    var wheel = c.flat.member(pinion), bar = c.flat.member(rack);
    if ((!(wheel is SpurGear) && !(wheel is machinekit.transmission.HelicalPinion))
      || (!(bar is Rack) && !(bar is machinekit.transmission.HelicalRack) && !(bar is machinekit.transmission.GearRack)
      && !(bar is machinekit.transmission.GearRackRun))) return;
    var radius = machinekit.transmission.RackGeometry.pinion(wheel).diameter / 2;
    var poses = stepped(state, rest, leader, [pinion, rack]);
    var wheelPose = poses.before[0], rackPose = poses.before[1];
    var centre = AssemblyFrames.transformPoint(wheelPose, 0, 0, 0);
    var axis = AssemblyFrames.transformVector(wheelPose, 0, 0, 1);
    var up = AssemblyFrames.transformVector(rackPose, 0, 1, 0),
      across = AssemblyFrames.transformVector(rackPose,
        1,
        0,
        0);
    // The pitch line is the rack's local y = 0; its teeth point along local +Y, its face runs along local +X.
    var height = (centre.x - rackPose.x) * up.x + (centre.y - rackPose.y) * up.y + (centre.z - rackPose.z) * up.z;
    if (Math.abs(height - radius) > c.contactTolerance
      || Math.abs(Math.abs(axis.x * across.x + axis.y * across.y + axis.z * across.z) - 1) > 1e-6)
      c.diagnostics.error("integrity.drive.mesh",
        coupling,
        '$pinion does not stand on $rack\'s pitch line: its centre is ${AssemblyIntegrity.round(height)} mm '
        + 'above it, its pitch radius ${AssemblyIntegrity.round(radius)} mm');
    var contact = {x: centre.x - radius * up.x, y: centre.y - radius * up.y, z: centre.z - radius * up.z};
    reportSlip(c, coupling, '$pinion on $rack', slip(contact, poses));
  }

  static function checkGears(c:AssemblyIntegrity,
      state:AssemblyState,
      rest:Map<String, Float>,
      leader:LeaderMove,
      coupling:String,
      driver:String,
      driven:String):Void {
    var a = gear(c, driver), b = gear(c, driven);
    if (a == null || b == null) return;
    var poses = stepped(state, rest, leader, [driver, driven]);
    var ca = AssemblyFrames.transformPoint(poses.before[0], 0, 0, 0),
      cb = AssemblyFrames.transformPoint(poses.before[1],
        0,
        0,
        0);
    var axis = AssemblyFrames.transformVector(poses.before[0], 0, 0, 1);
    var dx = cb.x - ca.x, dy = cb.y - ca.y, dz = cb.z - ca.z;
    var along = dx * axis.x + dy * axis.y + dz * axis.z;
    dx -= along * axis.x;
    dy -= along * axis.y;
    dz -= along * axis.z;
    var centres = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (Math.abs(centres - (a.pitchDiameter + b.pitchDiameter) / 2) > c.contactTolerance)
      c.diagnostics.error("integrity.drive.mesh",
        coupling,
        '$driver and $driven stand ${AssemblyIntegrity.round(centres)} mm apart, their pitch radii sum to '
        + '${AssemblyIntegrity.round((a.pitchDiameter + b.pitchDiameter) / 2)} mm');
    var r = a.pitchDiameter / 2 / centres;
    reportSlip(c, coupling, '$driver and $driven', slip({x: ca.x + r * dx, y: ca.y + r * dy, z: ca.z + r * dz}, poses));
  }

  static function reportSlip(c:AssemblyIntegrity, coupling:String, what:String,
      result:{apart:Float, travel:Float}):Void {
    if (!(result.travel > 0)) {
      c.diagnostics.error("integrity.drive.still", coupling, 'Moving the leader of $coupling does not move $what');
      return;
    }
    if (result.apart > DRIVE_SLIP * result.travel) c.diagnostics.error("integrity.drive.slip",
      coupling,
      'The coupling $coupling disagrees with its parts: $what part by '
      + '${AssemblyIntegrity.round(result.apart / result.travel * 100)} % of their travel at the pitch point (a wrong sense or ratio)');
  }

  static function checkScrew(c:AssemblyIntegrity,
      state:AssemblyState,
      rest:Map<String, Float>,
      leader:LeaderMove,
      coupling:String,
      screw:String,
      nut:String):Void {
    var member = c.flat.member(screw);
    if (!(member is LeadScrew)) return;
    var thread = (cast member:LeadScrew).thread;
    var poses = stepped(state, rest, leader, [screw, nut]);
    // The nut in the screw's frame before and after: it must turn about the screw's +Z and travel along it as the
    // thread says.
    var before = AssemblyFrames.compose(AssemblyFrames.inverse(poses.before[0]), poses.before[1]);
    var after = AssemblyFrames.compose(AssemblyFrames.inverse(poses.after[0]), poses.after[1]);
    if (Math.sqrt(before.x * before.x + before.y * before.y) > c.contactTolerance)
      c.diagnostics.error("integrity.drive.mesh",
        coupling,
        '$nut is ${AssemblyIntegrity.round(Math.sqrt(before.x * before.x + before.y * before.y))} mm off $screw\'s axis');
    var turn = AssemblyFrames.compose(after, AssemblyFrames.inverse(before));
    // The nut's turn relative to the screw, about the screw's +Z.
    var nutTurn = 2 * Math.atan2(turn.qz, turn.qw);
    if (nutTurn > Math.PI) nutTurn -= 2 * Math.PI;
    if (nutTurn < -Math.PI) nutTurn += 2 * Math.PI;
    var travel = after.z - before.z;
    // A screw turning by θ against its nut moves the nut by signedLead·θ/2π along +Z; the nut turning by -θ is the same.
    var expected = -thread.signedLead() * nutTurn / (2 * Math.PI);
    var scale = Math.max(Math.abs(travel), Math.abs(expected));
    if (!(scale > 0)) {
      c.diagnostics.error("integrity.drive.still",
        coupling,
        'Moving the leader of $coupling neither turns $screw nor moves $nut');
      return;
    }
    if (Math.abs(travel - expected) > DRIVE_SLIP * scale) c.diagnostics.error("integrity.drive.slip",
      coupling,
      'The coupling $coupling disagrees with $screw\'s thread: $nut travels ${AssemblyIntegrity.round(travel)} mm '
      + 'for a turn that should move it ${AssemblyIntegrity.round(expected)} mm (a wrong sense or lead)');
  }
}
