package processkit.session;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactGrasp;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import motionkit.kinematics.SixAxisConfiguration;
import motionkit.robot.HandlingPlanRunner;
import motionkit.robot.PlanningLimits;
import robotkit.autonomy.skill.HandlePart;
import robotkit.control.PneumaticGripperFeedback;
import robotkit.core.RobotSnapshot;
import robotkit.localization.Localization;
import robotkit.manipulation.Grasp;
import robotkit.manipulation.Grasp.GraspFrame;
import robotkit.manipulation.Grasp.GraspPlane;
import robotkit.manipulation.Manipulator;
import robotkit.model.SteadyLoads;
import robotkit.simulation.Simulation;
import robotkit.spatial.SpatialOps;
import spatialkit.Quat;
import spatialkit.Vec3;

/** Where a handling tool's contact sits: on which robot link, and the tip frame on it. */
typedef HandlingToolKinematics = {
  var link:Int;
  var tip:AssemblyFrame;
};

/**
 * A mission robot's handling tools: suction cups or physical grippers on logical channels, each planning its arm moves,
 * and what each one carries. A gripper's grasp is planned from the part's faces; each jaw keeps its own workpiece and
 * the tool-to-part transform measured when it picked it up, so a part that slipped is set down where it belongs.
 */
class MissionHandling {
  /** How far a planned grasp may stray from its certified grasp: numerical noise between face sources, not slop. */
  static inline var CERTIFIED_GRASP_TOLERANCE_M:Float = 1e-5;
  static inline var CERTIFIED_GRASP_TOLERANCE_RAD:Float = 1e-5;

  /** Handling tool definitions, planning contexts and physical contacts, keyed by their logical channel. */
  public final tools:Map<String, SceneArtifactRobotTool> = new Map();
  public final grippers:Map<String, SceneArtifactRobotTool> = new Map();
  public final kinematics:Map<String, HandlingToolKinematics> = new Map();
  /** The part each channel picked, and whether it carries it now. */
  public final heldParts:Map<String, SceneArtifactPlace> = new Map();
  public final carrying:Map<String, Bool> = new Map();
  final runners:Map<String, HandlingPlanRunner> = new Map();
  final makeRunner:Map<String, Void -> HandlingPlanRunner> = new Map();
  final currentGrasps:Map<String, GraspFrame> = new Map();
  final heldToolOffsets:Map<String, Vec3> = new Map();
  public final heldToolRotations:Map<String, Quat> = new Map();
  final heldToolYaws:Map<String, Float> = new Map();
  final heldApproaches:Map<String, Vec3> = new Map();

  final robot:AssemblyRobot;
  final simulation:Simulation;
  final robotIndex:Int;
  final project:SessionBuildContext;
  final assembly:Null<AssemblyDefinition>;
  final metres:Float;
  final assemblyParts:SimulationAssemblyParts;
  final localization:Localization;
  /** What the robot's cameras measured: picks take measured parts, places a registered target's real places. */
  public var perception:Null<MissionPerception> = null;

  /**
   * `definitions` are the robot's suction and gripper tools (never both kinds); `toolArm` makes the arm that works a
   * tool, and `acceleration` caps its joints where their drives give no limit.
   */
  public function new(definitions:Array<SceneArtifactRobotTool>,
      robot:AssemblyRobot,
      simulation:Simulation,
      robotIndex:Int,
      project:SessionBuildContext,
      assembly:Null<AssemblyDefinition>,
      metres:Float,
      assemblyParts:SimulationAssemblyParts,
      localization:Localization,
      toolArm:SceneArtifactRobotTool->Manipulator,
      acceleration:Float,
      ?orientedTool:String->Bool) {
    this.robot = robot;
    this.simulation = simulation;
    this.robotIndex = robotIndex;
    this.project = project;
    this.assembly = assembly;
    this.metres = metres;
    this.assemblyParts = assemblyParts;
    this.localization = localization;
    var suctions = [for (tool in definitions) if (tool.kind == "suction") tool].length;
    var physical = [for (tool in definitions) if (tool.kind == "gripper") tool].length;
    if (suctions > 0 && physical > 0) throw "A handling mission cannot mix suction and physical gripper tools";
    for (tool in definitions) {
      if (tool.channel == null || tool.channel.length == 0 || tools.exists(tool.channel))
        throw 'Handling tool channel "${tool.channel}" is missing or duplicated';
      if (tool.sensor == null || tool.sensor.length == 0)
        throw 'Handling tool "${tool.channel}" has no grasp sensor';
      var selectedTool = tool;
      var isGripper = selectedTool.kind == "gripper";
      if (isGripper && selectedTool.gripper == null)
        throw 'Physical gripper "${selectedTool.channel}" has no jaw limits';
      var arm = toolArm(selectedTool);
      var carrier = robot.part("project:" + selectedTool.contact.occurrence);
      var tip = robot.toolFrames.get(selectedTool.contact.occurrence);
      if (tip == null) throw 'The robot has no frame for handling tool "${selectedTool.channel}"';
      kinematics.set(selectedTool.channel, {
        link: carrier.linkIndex,
        tip: {
          x: tip.position[0],
          y: tip.position[1],
          z: tip.position[2],
          qx: tip.rotation[0],
          qy: tip.rotation[1],
          qz: tip.rotation[2],
          qw: tip.rotation[3]
        }
      });
      var selectedArm = arm;
      var sensor = selectedTool.sensor;
      if (isGripper && sensor == null) throw 'Gripper tool "${selectedTool.channel}" has no jaw switch';
      var opening = isGripper && sensor != null ? new PneumaticGripperFeedback(robot.blueprint, sensor) : null;
      var openCheck:Null<Void->Bool> = null;
      if (opening != null) {
        final activeOpening = opening;
        openCheck = () -> activeOpening.isOpen(robot.runtime.snapshot(),
          robot.runtime.channelValue(selectedTool.channel));
      }
      var isOriented = orientedTool != null && orientedTool(selectedTool.channel);
      var make:Void->HandlingPlanRunner = () -> {
        var state = robot.runtime.snapshot();
        return HandlingPlanRunner.create(robot.robot,
          selectedArm,
          () -> robot.runtime.pollEvents(),
          selectedTool.channel,
          PlanningLimits.ofGroup(selectedArm,
          new SteadyLoads(),
          acceleration,
          null,
          state.modelRevision,
          state.calibrationRevision),
          HandlingPlanRunner.DEFAULT_APPROACH_HEIGHT,
          0.3,
          0.08,
          0.4,
          isGripper ? 0.0 : suctionPickupDepth(selectedTool),
          isGripper,
          isGripper || isOriented ? HandlingPlanRunner.gripperTolerance() : null,
          openCheck);
      };
      tools.set(selectedTool.channel, selectedTool);
      if (isGripper) grippers.set(selectedTool.channel, selectedTool);
      makeRunner.set(selectedTool.channel, make);
      runners.set(selectedTool.channel, make());
    }
  }

  /** Plans every tool's arm moves afresh, from where the arm is now. */
  public function refreshRunners():Void
    for (channel => make in makeRunner) runners.set(channel, make());

  /** Nothing picked, nothing carried, every runner fresh: as at the start. */
  public function reset():Void {
    carrying.clear();
    heldParts.clear();
    currentGrasps.clear();
    heldToolOffsets.clear();
    heldToolRotations.clear();
    heldToolYaws.clear();
    heldApproaches.clear();
    runners.clear();
    refreshRunners();
  }

  /** The tool channel a pick or place step uses: its own, or the only one there is. */
  public function channelFor(step:SceneArtifactMissionStep):String {
    if (step.tool != null) return step.tool;
    var selected:Null<String> = null;
    for (channel in tools.keys()) {
      if (selected != null) throw "A multi-tool handling step must select its tool channel";
      selected = channel;
    }
    if (selected == null) throw "Handling step has no configured tool";
    return selected;
  }

  /** The skill that picks `step.at`, with arm moves pinned to `configuration`. */
  public function pick(step:SceneArtifactMissionStep, configuration:Null<SixAxisConfiguration>):HandlePart {
    var at = step.at;
    if (at == null) throw "Pick needs a mission frame";
    final pickAt = at;
    var channel = channelFor(step), tool = tools.get(channel);
    if (tool == null) throw 'Pick selects unknown handling tool "$channel"';
    heldParts.set(channel, pickAt);
    var runner = runnerFor(step, channel);
    runner.configuration = configuration;
    return HandlePart.pick(runner,
      localization,
      () -> graspPoint(pickAt, channel, step.grasp),
      tool.sensor,
      graspThreshold(tool),
      orientation(step, channel),
      approach(step, channel));
  }

  /** The skill that sets the held part down on `step.at`. */
  public function place(step:SceneArtifactMissionStep, configuration:Null<SixAxisConfiguration>):HandlePart {
    var at = step.at;
    if (at == null) throw "Place needs a mission frame";
    final placeAt = at;
    var channel = channelFor(step), tool = tools.get(channel);
    if (tool == null) throw 'Place selects unknown handling tool "$channel"';
    // A contact grip can slip during transit. Placement uses the currently
    // observed part-to-tool transform, frozen for this handling program.
    captureHeldTransform(channel);
    var runner = runnerFor(step, channel);
    runner.configuration = configuration;
    return HandlePart.place(runner,
      localization,
      () -> placeContact(placeAt, step.yaw, channel, step.toolRotation),
      tool.sensor,
      graspThreshold(tool),
      orientation(step, channel),
      approach(step, channel));
  }

  /** A pick or place step finished: its channel now carries its part, or nothing. */
  public function finished(step:SceneArtifactMissionStep):Void {
    var channel = channelFor(step);
    if (step.kind == "pick") {
      // The part has moved with the tool: its measured pose no longer holds.
      var held = heldParts.get(channel);
      var seen = perception;
      if (held != null && seen != null) seen.forget(held.occurrence);
      carrying.set(channel, true);
      captureHeldTransform(channel);
      return;
    }
    forgetHeld(channel);
  }

  public function forgetHeld(channel:String):Void {
    carrying.remove(channel);
    heldParts.remove(channel);
    currentGrasps.remove(channel);
    heldToolOffsets.remove(channel);
    heldToolRotations.remove(channel);
    heldToolYaws.remove(channel);
    heldApproaches.remove(channel);
  }

  /** The first carrying channel whose grasp sensor opened, except `releasing`, or null. */
  public function dropped(snapshot:RobotSnapshot, releasing:Null<String>):Null<String> {
    for (channel in carrying.keys()) if (carrying.get(channel) == true && channel != releasing) {
      var tool = tools.get(channel);
      if (tool == null || !sensorActive(snapshot, tool)) return channel;
    }
    return null;
  }

  /** Keeps every carrying gripper's valve closed, after a stop de-energized it. */
  public function holdCarriedGrips():Void
    for (channel in carrying.keys()) if (carrying.get(channel) == true && grippers.exists(channel))
      robot.runtime.writeDigitalOutput(channel, true);

  /**
   * After an operator reseated a dropped part: when every carrying gripper confirms its grasp, takes the live grasp as
   * the held transform and returns true.
   */
  public function regrasp(snapshot:RobotSnapshot):Bool {
    for (channel in carrying.keys()) if (carrying.get(channel) == true && grippers.exists(channel)) {
      var tool = tools.get(channel);
      if (tool == null || !sensorActive(snapshot, tool)) return false;
    }
    for (channel in carrying.keys()) if (carrying.get(channel) == true) captureHeldTransform(channel);
    return true;
  }

  /** Each carried part's occurrence and the robot link carrying it. */
  public function carriers():Map<String, String> {
    var result = new Map<String, String>();
    for (channel in carrying.keys()) if (carrying.get(channel) == true) {
      var held = heldParts.get(channel), tool = kinematics.get(channel);
      if (held != null && tool != null) result.set(held.occurrence, robot.model.links[tool.link].id);
    }
    return result;
  }

  public static function sensorActive(snapshot:RobotSnapshot, tool:SceneArtifactRobotTool):Bool {
    var sensor = tool.sensor;
    if (sensor == null) return false;
    for (index in 0...snapshot.sensors.length) {
      var frame = snapshot.sensors.get(index);
      if (frame.sensorId == sensor) return frame.values.length > 0 && frame.values.get(0) >= graspThreshold(tool);
    }
    return false;
  }

  static function suctionPickupDepth(tool:SceneArtifactRobotTool):Float {
    var model = tool.suction;
    if (model == null) throw 'Suction tool "${tool.channel}" has no pickup penetration assumption';
    return model.pickupPressDepthMetres;
  }

  public static function graspThreshold(tool:SceneArtifactRobotTool):Float {
    if (tool.kind == "gripper") return 0.5;
    var model = tool.suction;
    if (model == null) throw 'Suction tool "${tool.channel}" has no grasp pressure assumption';
    return model.graspThresholdKpa;
  }

  public function runnerFor(step:SceneArtifactMissionStep, channel:String):HandlingPlanRunner {
    var active = runners.get(channel);
    if (active == null) throw 'Handling tool "$channel" has no arm runner';
    var approachDistance = step.approachDistance;
    return approachDistance == null ? active : active.withApproachDistance(approachDistance);
  }

  /**
   * Where the grasp connector `at` of a free part is now, in metres. A gripper's grasp is planned from the part's
   * faces; when the mission declares the grasp it was certified with, the two must agree.
   */
  function graspPoint(at:SceneArtifactPlace, channel:String, ?certified:SceneArtifactGrasp):Vec3 {
    if (grippers.exists(channel)) {
      var selected = findGrasp(at, channel);
      if (certified != null) {
        var offset = new Vec3(selected.contact.x / 1000 - certified.x,
          selected.contact.y / 1000 - certified.y,
          selected.contact.z / 1000 - certified.z).norm();
        var turn = selected.toolRotation.angularDistance(new Quat(certified.qx, certified.qy, certified.qz,
          certified.qw));
        if (offset > CERTIFIED_GRASP_TOLERANCE_M || turn > CERTIFIED_GRASP_TOLERANCE_RAD)
          throw 'The grasp of ${at.occurrence} differs from its certified grasp by ${offset * 1000} mm and $turn rad';
      }
      currentGrasps.set(channel, selected);
      var frame = partFrame(at.occurrence);
      var point = AssemblyFrames.transformPoint(frame,
        selected.contact.x / 1000,
        selected.contact.y / 1000,
        selected.contact.z / 1000);
      return new Vec3(point.x, point.y, point.z);
    }
    var frame = partFrame(at.occurrence);
    var local = connectorFrame(at);
    var point = AssemblyFrames.transformPoint(frame, local.x * metres, local.y * metres, local.z * metres);
    return new Vec3(point.x, point.y, point.z);
  }

  /**
   * Where the tool's contact must be to set the held part down on the seat `at`: the seat, offset by
   * where the tool's contact now stands from the part's origin, which rests on the seat. Both are read
   * as they are, so a grip a little off the grasp point still sets the part down where it belongs.
   */
  public function placeContact(at:SceneArtifactPlace,
      ?yaw:Float,
      channel:String,
      ?targetToolRotation:Array<Float>):Vec3 {
    var held = heldParts.get(channel);
    if (held == null) throw "Nothing was picked to place";
    var seat = liveConnectorFrame(at);
    if (targetToolRotation != null) {
      var offset = heldToolOffsets.get(channel), relative = heldToolRotations.get(channel);
      if (offset == null || relative == null) throw "Oriented placement has no measured grasp transform";
      var desired = rootRotation(new Quat(targetToolRotation[0], targetToolRotation[1], targetToolRotation[2],
        targetToolRotation[3]));
      var shifted = desired.multiply(relative.conjugate()).rotate(offset);
      return new Vec3(seat.x + shifted.x, seat.y + shifted.y, seat.z + shifted.z);
    }
    if (grippers.exists(channel)) {
      var offset = heldToolOffsets.get(channel);
      if (offset == null) throw "The gripper has no measured tool-to-part transform";
      var rotation = placementRotation(at, yaw);
      var shifted = rotation.rotate(offset);
      return new Vec3(seat.x + shifted.x, seat.y + shifted.y, seat.z + shifted.z);
    }
    var origin = partFrame(held.occurrence);
    var tool = toolContact(channel);
    var offset = new Vec3(tool.x - origin.x, tool.y - origin.y, tool.z - origin.z);
    if (yaw != null) offset = yawRotation(yaw - frameYaw(origin)).rotate(offset);
    return new Vec3(seat.x + offset.x, seat.y + offset.y, seat.z + offset.z);
  }

  static function frameYaw(frame:AssemblyFrame):Float {
    var x = new Quat(frame.qx, frame.qy, frame.qz, frame.qw).rotate(new Vec3(1, 0, 0));
    return Math.atan2(x.y, x.x);
  }

  static function yawRotation(yaw:Float):Quat return Quat.fromAxisAngle(new Vec3(0, 0, 1), yaw);

  /** The target tool roll is absolute; a held part carries the roll used when it was grasped. */
  function toolYawDelta(channel:String, targetYaw:Null<Float>):Float {
    if (targetYaw == null) return 0.0;
    var pickedYaw = heldToolYaws.get(channel);
    return targetYaw - (pickedYaw == null ? 0.0 : pickedYaw);
  }

  function rootRotation(local:Quat):Quat {
    var state = localization.state();
    if (state == null) throw "Handling orientation needs a localized robot root";
    return SpatialOps.fromPose2(state.pose).rotation().multiply(local);
  }

  /** Fix the part's heading while preserving the tool-to-part grasp rotation. */
  public function orientation(step:SceneArtifactMissionStep, channel:String):Null<Void->Quat> {
    var explicit = step.toolRotation;
    if (explicit != null) {
      var configured = explicit.copy();
      return () -> rootRotation(new Quat(configured[0], configured[1], configured[2], configured[3]));
    }
    if (grippers.exists(channel)) {
      if (step.kind == "pick") return () -> {
        var selected = currentGrasps.get(channel);
        var at = step.at;
        if (selected == null || at == null) throw "Gripper grasp frame was not derived before motion";
        var part = frameRotation(partFrame(at.occurrence));
        heldToolRotations.set(channel, selected.toolRotation);
        heldApproaches.set(channel, selected.approachAxis);
        var targetYaw = step.toolYaw;
        if (targetYaw == null) {
          heldToolYaws.remove(channel);
          return part.multiply(selected.toolRotation);
        }
        heldToolYaws.set(channel, targetYaw);
        return Grasp.rolledOrientation(part.multiply(selected.toolRotation), part.rotate(selected.approachAxis),
          targetYaw);
      };
      if (step.kind == "place") return () -> {
        var at = step.at;
        var relative = heldToolRotations.get(channel);
        if (at == null || relative == null) throw "Gripper place has no measured grasp orientation";
        var placed = placementRotation(at, step.yaw).multiply(relative);
        var correction = toolYawDelta(channel, step.toolYaw);
        var approach = heldApproaches.get(channel);
        if (approach == null) throw "Gripper place has no grasp approach frame";
        return correction == 0.0 ? placed : Grasp.rolledOrientation(placed,
          placementRotation(at, step.yaw).rotate(approach),
          correction);
      };
      return null;
    }
    var yaw = step.yaw;
    var toolYaw = step.toolYaw;
    if (yaw == null && toolYaw == null) return null;
    return () -> {
      if (step.kind == "pick") {
        var home = runnerFor(step, channel).homePose;
        var state = localization.state();
        if (state == null) throw "Handling orientation needs a localized base";
        var worldHome = SpatialOps.fromPose2(state.pose).rotation().multiply(new Quat(home.qx, home.qy, home.qz,
          home.qw));
        var at = step.at;
        if (at == null) throw "Pick needs a mission frame";
        var target = yaw == null
          ? worldHome : yawRotation(yaw - frameYaw(partFrame(at.occurrence))).multiply(worldHome);
        var activeToolYaw = toolYaw;
        if (activeToolYaw == null) {
          heldToolYaws.remove(channel);
          return target;
        }
        heldToolYaws.set(channel, activeToolYaw);
        return yawRotation(activeToolYaw).multiply(target);
      }
      var held = heldParts.get(channel);
      var tool = kinematics.get(channel);
      if (held == null || tool == null) throw "A heading-constrained place needs a held part and tool";
      var target = yaw == null ? toolRotation(channel)
        : yawRotation(yaw - frameYaw(partFrame(held.occurrence))).multiply(toolRotation(channel));
      if (toolYaw == null) return target;
      var correction = toolYawDelta(channel, toolYaw);
      return correction == 0.0 ? target : yawRotation(correction).multiply(target);
    };
  }

  /** The world-space direction away from the grasp surface, used for approach and retract. */
  public function approach(step:SceneArtifactMissionStep, channel:String):Null<Void->Vec3> {
    var explicit = step.approachAxis;
    if (explicit != null) {
      var configured = explicit.copy();
      return () -> rootRotation(Quat.identity()).rotate(new Vec3(configured[0], configured[1], configured[2]))
        .normalized();
    }
    if (!grippers.exists(channel)) return null;
    if (step.kind == "pick") return () -> {
      var selected = currentGrasps.get(channel);
      var at = step.at;
      if (selected == null || at == null) throw "Gripper approach was not derived before motion";
      return frameRotation(partFrame(at.occurrence)).rotate(selected.approachAxis).normalized();
    };
    if (step.kind == "place") return () -> {
      var at = step.at;
      var away = heldApproaches.get(channel);
      if (at == null || away == null) throw "Gripper place has no grasp approach frame";
      return placementRotation(at, step.yaw).rotate(away).normalized();
    };
    return null;
  }

  function findGrasp(at:SceneArtifactPlace, channel:String):GraspFrame {
    var tool = grippers.get(channel);
    if (tool == null) throw "Mission gripper has no physical jaw limits";
    var limit = tool.gripper;
    if (limit == null) throw "Mission gripper has no physical jaw limits";
    var definitionId = definitionOf(at.occurrence);
    var measuredFaces = project.assemblyPlanarFaces(definitionId);
    var physical = project.physical();
    if (measuredFaces == null || physical == null)
      throw 'Part "${at.occurrence}" has no saved planar-face and collision-hull data for grasp planning';
    var parts = [for (part in physical.parts) if (part.id == definitionId) part];
    if (parts.length != 1) throw 'Part "${at.occurrence}" has no usable convex hull for grasp planning';
    var vertices = parts[0].collisionHull;
    if (vertices == null || vertices.length < 12 || vertices.length % 3 != 0)
      throw 'Part "${at.occurrence}" has no usable convex hull for grasp planning';
    var millimetresPerUnit = metres * 1000;
    var faces:Array<GraspPlane> = [
      for (face in measuredFaces) {
        origin: new Vec3(face.origin.x * millimetresPerUnit,
          face.origin.y * millimetresPerUnit,
          face.origin.z * millimetresPerUnit),
        normal: new Vec3(face.normal.x, face.normal.y, face.normal.z)
      }
    ];
    var hull:Array<Vec3> = [];
    for (index in 0...(vertices.length / 3).toInt()) hull.push(new Vec3(vertices[index * 3] * millimetresPerUnit,
      vertices[index * 3 + 1] * millimetresPerUnit,
      vertices[index * 3 + 2] * millimetresPerUnit));
    var connector = connectorFrame(at);
    // Face connectors define their outward normal on local +Y (ConnectorRole.Face),
    // including the top face's +Z normal. +Z is the gripper finger insertion axis.
    var outward = AssemblyFrames.transformVector(connector, 0, 1, 0);
    return Grasp.find(faces,
      hull,
      new Vec3(outward.x, outward.y, outward.z),
      limit.minimumPartWidthMm,
      limit.nominalPartWidthMm,
      limit.maximumPartWidthMm,
      limit.fingerLengthMm);
  }

  public function captureHeldTransform(channel:String):Void {
    var at = heldParts.get(channel);
    if (at == null) throw "Handling tool picked a part without a grasp occurrence";
    var part = partFrame(at.occurrence);
    var rotation = frameRotation(part);
    var origin = new Vec3(part.x, part.y, part.z);
    heldToolOffsets.set(channel, rotation.conjugate().rotate(toolContact(channel).sub(origin)));
    heldToolRotations.set(channel, rotation.conjugate().multiply(toolRotation(channel)));
  }

  function toolRotation(channel:String):Quat {
    var tool = kinematics.get(channel);
    if (tool == null) throw 'The mission has no tool frame for "$channel"';
    var tip = tool.tip;
    var link = simulation.linkPose(robotIndex, tool.link);
    return new Quat(link.rotation[0], link.rotation[1], link.rotation[2],
      link.rotation[3]).multiply(new Quat(tip.qx, tip.qy, tip.qz, tip.qw));
  }

  function placementRotation(at:SceneArtifactPlace, ?yaw:Float):Quat {
    var registered = perception == null ? null : perception.registeredPlace(at);
    // Registration gives the connector frame. Remove its authored local rotation
    // to retain the carrier-relative grasp convention used by ordinary placements.
    var result = registered == null ? frameRotation(partFrame(at.occurrence))
      : frameRotation(registered).multiply(frameRotation(connectorFrame(at)).conjugate());
    if (yaw == null) return result;
    var heading = result.rotate(new Vec3(1, 0, 0));
    return yawRotation(yaw - Math.atan2(heading.y, heading.x)).multiply(result);
  }

  static function frameRotation(frame:AssemblyFrame):Quat return new Quat(frame.qx, frame.qy, frame.qz, frame.qw);

  /** Where the tool's contact is now, in metres. */
  function toolContact(channel:String):Vec3 {
    var tool = kinematics.get(channel);
    if (tool == null) throw 'The mission has no tool frame for "$channel"';
    var tip = tool.tip;
    var link = simulation.linkPose(robotIndex, tool.link);
    var at:AssemblyFrame = {
      x: link.position[0],
      y: link.position[1],
      z: link.position[2],
      qx: link.rotation[0],
      qy: link.rotation[1],
      qz: link.rotation[2],
      qw: link.rotation[3]
    };
    var point = AssemblyFrames.transformPoint(at, tip.x, tip.y, tip.z);
    return new Vec3(point.x, point.y, point.z);
  }

  /** A CAD occurrence's live origin in metres, resolved across controller owners and free bodies. */
  public function partFrame(occurrence:String):AssemblyFrame {
    var seen = perception;
    var measured = seen == null ? null : seen.measuredPart(occurrence);
    if (measured != null) return measured;
    var pose = assemblyParts.get("project:" + occurrence).pose();
    return {
      x: pose.position[0],
      y: pose.position[1],
      z: pose.position[2],
      qx: pose.rotation[0],
      qy: pose.rotation[1],
      qz: pose.rotation[2],
      qw: pose.rotation[3]
    };
  }

  /** The named station follows its actual carrier; only connector translations need CAD-unit conversion. */
  public function liveConnectorFrame(at:SceneArtifactPlace):AssemblyFrame {
    var seen = perception;
    var registered = seen == null ? null : seen.registeredPlace(at);
    if (registered != null) return registered;
    var connector = connectorFrame(at);
    return AssemblyFrames.compose(partFrame(at.occurrence),
      {
        x: connector.x * metres,
        y: connector.y * metres,
        z: connector.z * metres,
        qx: connector.qx,
        qy: connector.qy,
        qz: connector.qz,
        qw: connector.qw
      });
  }

  /** An occurrence's frame as the assembly places it, never as a camera measured it: design geometry. */
  public function designFrame(occurrence:String):AssemblyFrame {
    var pose = assemblyParts.get("project:" + occurrence).pose();
    return {
      x: pose.position[0],
      y: pose.position[1],
      z: pose.position[2],
      qx: pose.rotation[0],
      qy: pose.rotation[1],
      qz: pose.rotation[2],
      qw: pose.rotation[3]
    };
  }

  /** A part's design extent in its own frame, metres: the box its collision pieces span. */
  public function partBounds(occurrence:String):{minimum:Array<Float>, maximum:Array<Float>} {
    var minimum = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var maximum = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (piece in assemblyParts.get("project:" + occurrence).pieces)
      for (index in 0...(piece.length / 3).toInt()) for (axis in 0...3) {
        minimum[axis] = Math.min(minimum[axis], piece[3 * index + axis]);
        maximum[axis] = Math.max(maximum[axis], piece[3 * index + axis]);
      }
    return {minimum: minimum, maximum: maximum};
  }

  /** The connector named by `at`, in its occurrence's frame and CAD units. */
  public function connectorFrame(at:SceneArtifactPlace):AssemblyFrame {
    var flat = assembly;
    if (flat == null) throw "The mission has no assembly";
    return AssemblyRobot.connectorFrame(flat, at);
  }

  function definitionOf(occurrence:String):String {
    var flat = assembly;
    if (flat == null) throw "The mission has no assembly";
    for (item in flat.occurrences) if (item.id == occurrence) return item.definition;
    throw 'The assembly has no occurrence "$occurrence"';
  }
}
