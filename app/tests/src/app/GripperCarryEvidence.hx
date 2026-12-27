package app;

import app.simulation.ApplicationSimulation;
import processkit.session.MissionPlayer;
import robotkit.simulation.SimulationStepObserver;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

/**
 * Evidence, for one gripper channel of a mission, that the parts it carries are held by contact
 * physics (MT14 C4): during every transport move of a confirmed grasp both pads press the part,
 * the part stays a free dynamic body, and it does not slip relative to the tool centre point.
 * Slip is measured from the start of each carry's first transport move, so seating during the
 * pickup itself is not counted.
 */
@:access(processkit.session.MissionPlayer)
@:access(app.simulation.ApplicationSimulation)
class GripperCarryEvidence implements SimulationStepObserver {
  public static inline final SLIP_LIMIT_METRES:Float = 0.0005;
  public final channel:String;
  public private(set) var carries = 0;
  public private(set) var transportTicks = 0;
  /** Transport ticks on which some pad pressed the part with no force. */
  public private(set) var padGapTicks = 0;
  /** The smallest summed normal force of one pad on the part over all transport ticks, N. */
  public private(set) var minPadForce = Math.POSITIVE_INFINITY;
  /** The largest drift of a part corner relative to the tool centre point during transport, m. */
  public private(set) var worstSlip = 0.0;
  /** Whether a carried part was ever attached to the gripper instead of held by contacts. */
  public private(set) var attached = false;
  /**
   * Each carry's part, its largest slip (m) and the mission step where it peaked, with a trace every 50 ticks of
   * the part's turn and offset in the tool since the pick and both pads' forces, for a failure report.
   */
  public final carryLog:Array<{
    part:String,
    slip:Float,
    step:Int,
    translation:Float,
    rotation:Float,
    trace:Array<String>
  }> = [];

  final mission:MissionPlayer;
  var carrying = false;
  var part:Null<nativekit.sim.SimObject> = null;
  var corners:Array<Vec3> = [];
  var baseline:Null<Transform3> = null;
  /** The part in the tool when the carry began (the pick confirmed), for the trace. */
  var picked:Null<Transform3> = null;
  var carryTicks = 0;
  var padBaselines:Array<Transform3> = [];

  /** Evidence for every gripper channel of `simulation`'s mission, observing every tick from now on. */
  public static function attach(simulation:ApplicationSimulation, mission:MissionPlayer):Array<GripperCarryEvidence> {
    final physics = simulation.simulation;
    if (physics == null) throw "Gripper evidence needs a running simulation";
    final result = [
      for (channel in mission.handling.grippers.keys()) new GripperCarryEvidence(mission, channel, simulation)
    ];
    for (evidence in result) physics.addStepObserver(evidence);
    return result;
  }

  final application:Null<ApplicationSimulation>;

  public function afterSimulationStep(sourceTimestampNs:Int64):Void {
    final simulation = application;
    if (simulation != null) observe(simulation);
  }

  public function new(mission:MissionPlayer, channel:String, ?application:ApplicationSimulation) {
    this.application = application;
    this.mission = mission;
    this.channel = channel;
    final tool = mission.handling.tools.get(channel);
    if (tool == null || tool.gripper == null) throw 'Gripper evidence needs a physical gripper on "$channel"';
    if (tool.gripper.padMembers.length < 2) throw 'Gripper "$channel" needs two pads';
  }

  public function slipFailure():Null<String> return worstSlip < SLIP_LIMIT_METRES
    ? null : 'parts carried by $channel slip ${worstSlip * 1000} mm against the tool during transport';

  public function observe(simulation:ApplicationSimulation):Void {
    final nowCarrying = mission.handling.carrying.get(channel) == true;
    if (nowCarrying && !carrying) {
      final held = mission.handling.heldParts.get(channel);
      if (held == null) throw 'Gripper "$channel" carries no named part';
      part = simulation.environmentObject("project:" + held.occurrence);
      final object = part;
      if (object == null) throw 'Carried part ${held.occurrence} has no physics object';
      final half = object.shape.boundingHalfExtents();
      if (half == null) throw 'Carried part ${held.occurrence} has no finite extent';
      corners = [
        for (x in [-half.x, half.x]) for (y in [-half.y, half.y]) for (z in [-half.z, half.z]) new Vec3(x, y, z)
      ];
      baseline = null;
      picked = null;
      carryTicks = 0;
      padBaselines = [];
      carries++;
      carryLog.push({part: held.occurrence, slip: 0.0, step: -1, translation: 0.0, rotation: 0.0, trace: []});
    }
    carrying = nowCarrying;
    final object = part;
    if (!carrying || object == null) return;
    if (mission.simulation.objectCarrier(object).rawValue != 0) attached = true;
    final step = mission.mission.steps[mission.stepIndex];
    final relative = partInTool(mission, channel, object);
    var start = picked;
    if (start == null) {
      picked = relative;
      start = relative;
    }
    final entry = carryLog[carryLog.length - 1];
    if (carryTicks++ % 50 == 0) {
      // Separate contact slip from deflection between the pad links and the TCP.
      final objectFrame = mission.simulation.objectPose(object);
      final inPads = [for (index in padLinks(mission, channel)) {
        final pad = mission.simulation.linkPose(mission.robotIndex, index);
        Transform3.fromArrays(pad.position, pad.rotation).inverse().compose(objectFrame);
      }];
      if (padBaselines.length == 0) padBaselines = inPads;
      final padDrift = [for (index in 0...inPads.length) {
        final difference = inPads[index].translation().sub(padBaselines[index].translation());
        [
          Math.fround(difference.x * 1e6) / 1000,
          Math.fround(difference.y * 1e6) / 1000,
          Math.fround(difference.z * 1e6) / 1000
        ];
      }];
      final drift = relative.translation().sub(start.translation());
      entry.trace.push('step ${mission.stepIndex} ${step == null ? "?" : step.kind} turned '
        + '${Math.fround(start.rotation().angularDistance(relative.rotation()) * 1e4) / 10} mrad, moved '
        + '${Math.fround(drift.norm() * 1e5) / 100} mm ([${Math.fround(drift.x * 1e6) / 1000}, ${Math.fround(drift.y * 1e6) / 1000}, ${Math.fround(drift.z * 1e6) / 1000}] in tool axes), pads '
        + '${[for (f in padForces(mission, channel, object)) f.roundTo(1)]} N, part drift in pad axes $padDrift mm');
    }
    if (step == null || step.kind != "moveVia") return;
    transportTicks++;
    final forces = padForces(mission, channel, object);
    var gap = false;
    for (force in forces) {
      if (!(force > 0.0)) gap = true;
      minPadForce = Math.min(minPadForce, force);
    }
    if (gap) padGapTicks++;
    final transportStart = baseline;
    if (transportStart == null) {
      baseline = relative;
      return;
    }
    start = transportStart;
    for (corner in corners) {
      final slip = relative.transformPointVec(corner).sub(start.transformPointVec(corner)).norm();
      worstSlip = Math.max(worstSlip, slip);
      if (slip > entry.slip) {
        entry.slip = slip;
        entry.step = mission.stepIndex;
        entry.translation = relative.translation().sub(start.translation()).norm();
        entry.rotation = relative.rotation().angularDistance(start.rotation());
      }
    }
  }

  /**
   * Starts the counts again, as production begins: carries, transport ticks, gaps, least force and slip cover what
   * follows. A carry in progress counts from here.
   */
  public function restart():Void {
    carries = 0;
    transportTicks = 0;
    padGapTicks = 0;
    minPadForce = Math.POSITIVE_INFINITY;
    worstSlip = 0.0;
    attached = false;
    carryLog.truncate(0);
    if (carrying) {
      final held = mission.handling.heldParts.get(channel);
      carries++;
      carryLog.push({
        part: held == null ? "?" : held.occurrence,
        slip: 0.0,
        step: -1,
        translation: 0.0,
        rotation: 0.0,
        trace: []
      });
      baseline = null;
      padBaselines = [];
    }
  }

  /** A carried part's pose in the frame of the tool centre point of `channel`. */
  public static function partInTool(mission:MissionPlayer, channel:String, part:nativekit.sim.SimObject):Transform3
    return toolCentre(mission, channel).inverse().compose(mission.simulation.objectPose(part));

  /** Summed normal force of each pad of `channel` on `part` this tick, N. */
  public static function padForces(mission:MissionPlayer, channel:String, part:nativekit.sim.SimObject):Array<Float> {
    final links = padLinks(mission, channel);
    final forces = [for (_ in links) 0.0];
    for (contact in mission.simulation.robotContacts(mission.robot.runtime)) {
      final pad = links.indexOf(contact.linkIndex);
      if (pad >= 0 && contact.active && contact.wrenchValid
        && contact.otherKind == robotkit.runtime.RobotContactOtherKind.Object
        && contact.otherObject == part.handle.rawValue) {
        forces[pad] += Math.max(0.0, -contact.force.dot(contact.normal));
      }
    }
    return forces;
  }

  static function padLinks(mission:MissionPlayer, channel:String):Array<Int> {
    final tool = mission.handling.tools.get(channel);
    final gripper = tool?.gripper;
    if (gripper == null) throw 'No physical gripper on "$channel"';
    return [for (member in gripper.padMembers) mission.robot.part("project:" + member).linkIndex];
  }

  static function toolCentre(mission:MissionPlayer, channel:String):Transform3 {
    final kinematics = mission.handling.kinematics.get(channel);
    if (kinematics == null) throw 'Gripper "$channel" has no tool kinematics';
    final link = mission.simulation.linkPose(mission.robotIndex, kinematics.link);
    final tip = kinematics.tip;
    return Transform3.fromArrays(link.position, link.rotation)
      .compose(new Transform3(tip.x, tip.y, tip.z, tip.qx, tip.qy, tip.qz, tip.qw));
  }
}
