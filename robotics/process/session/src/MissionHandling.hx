package materia.process.session;

import materia.sim.runtime.SessionBuildContext;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.motion.kinematics.SixAxisConfiguration;
import materia.motion.robot.HandlingPlanRunner;
import materia.motion.robot.PlanningLimits;
import materia.process.SuctionArtifact;
import materia.project.SceneArtifact.SceneArtifactGrasp;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.robot.autonomy.skill.HandlePart;
import materia.robot.control.PneumaticGripperFeedback;
import materia.robot.core.RobotSnapshot;
import materia.robot.localization.Localization;
import materia.robot.manipulation.Grasp;
import materia.robot.manipulation.Grasp.GraspFrame;
import materia.robot.manipulation.Grasp.GraspPlane;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.SteadyLoads;
import materia.robot.simulation.Simulation;
import materia.robot.spatial.SpatialOps;
import materia.spatial.Quat;
import materia.spatial.Vec3;

/** Where a handling tool's contact sits: on which robot link, and the tip frame on it. */
typedef HandlingToolKinematics = {
  var link:Int;
  var tip:AssemblyFrame;
};

/** Simulation, assembly and localization context for `MissionHandling`. */
typedef MissionHandlingContext = {
  robot:AssemblyRobot,
  simulation:Simulation,
  robotIndex:Int,
  project:SessionBuildContext,
  assembly:Null<AssemblyDefinition>,
  metres:Float,
  assemblyParts:SimulationAssemblyParts,
  localization:Localization
};

/**
 * A mission robot's handling tools: suction cups or physical grippers on logical channels, each planning its arm moves,
 * and what each one carries. A gripper's grasp is planned from the part's faces; each jaw keeps its own workpiece and
 * the tool-to-part transform measured when it picked it up, so a part that slipped is set down where it belongs.
 */
class MissionHandling {
  /** How far a planned grasp may stray from its certified grasp: numerical noise between face sources, not slop. */
  static inline final CERTIFIED_GRASP_TOLERANCE_M:Float = 1e-5;
  static inline final CERTIFIED_GRASP_TOLERANCE_RAD:Float = 1e-5;

  /** Handling tool definitions, planning contexts and physical contacts, keyed by their logical channel. */
  public final tools:Map<String, SceneArtifactRobotTool> = Map();
  public final grippers:Map<String, SceneArtifactRobotTool> = Map();
  public final kinematics:Map<String, HandlingToolKinematics> = Map();
  /** The part each channel picked, and whether it carries it now. */
  public final heldParts:Map<String, SceneArtifactPlace> = Map();
  public final carrying:Map<String, Bool> = Map();
  final robot:AssemblyRobot;
  final simulation:Simulation;
  final robotIndex:Int;
  final project:SessionBuildContext;
  final assembly:Null<AssemblyDefinition>;
  final metres:Float;
  final assemblyParts:SimulationAssemblyParts;
  final localization:Localization;
  final runners:Map<String, HandlingPlanRunner> = Map();
  final makeRunner:Map<String, Void -> HandlingPlanRunner> = Map();
  final currentGrasps:Map<String, GraspFrame> = Map();
  final heldToolOffsets:Map<String, Vec3> = Map();
  public final heldToolRotations:Map<String, Quat> = Map();
  final heldToolYaws:Map<String, Float> = Map();
  final heldApproaches:Map<String, Vec3> = Map();

  /** What the robot's cameras measured: picks take measured parts, places a registered target's real places. */
  public var perception:Null<MissionPerception> = null;

  /**
   * `definitions` are the robot's suction and gripper tools (never both kinds); `toolArm` makes the arm that works a
   * tool, and `acceleration` caps its joints where their drives give no limit.
   */
  public function new(definitions:Array<SceneArtifactRobotTool>,
      context:MissionHandlingContext,
      toolArm:(SceneArtifactRobotTool) -> Manipulator,
      acceleration:Float,
      ?orientedTool:(String) -> Bool) {
    this.robot = context.robot;
    this.simulation = context.simulation;
    this.robotIndex = context.robotIndex;
    this.project = context.project;
    this.assembly = context.assembly;
    this.metres = context.metres;
    this.assemblyParts = context.assemblyParts;
    this.localization = context.localization;
    final suctions = [for (tool in definitions) if (tool.kind == "suction") tool].length;
    final physical = [for (tool in definitions) if (tool.kind == "gripper") tool].length;
    if (suctions > 0 && physical > 0) throw "A handling mission cannot mix suction and physical gripper tools";
    for (tool in definitions) {
      if (tool.channel == null || tool.channel == "" || tools.exists(tool.channel))
        throw 'Handling tool channel "${tool.channel}" is missing or duplicated';
      if (tool.sensor == null || tool.sensor == "")
        throw 'Handling tool "${tool.channel}" has no grasp sensor';
      final selectedTool = tool;
      final isGripper = selectedTool.kind == "gripper";
      if (isGripper && selectedTool.gripper == null)
        throw 'Physical gripper "${selectedTool.channel}" has no jaw limits';
      final arm = toolArm(selectedTool);
      final carrier = robot.part("project:" + selectedTool.contact.occurrence);
      final tip = robot.toolFrames.get(selectedTool.contact.occurrence);
      if (tip == null) throw 'The robot has no frame for handling tool "${selectedTool.channel}"';
      kinematics.set(selectedTool.channel, {
        link: carrier.linkIndex,
        tip: AssemblyFrame(tip.position[0], tip.position[1], tip.position[2], tip.rotation[0], tip.rotation[1],
          tip.rotation[2], tip.rotation[3])
      });
      final selectedArm = arm;
      final sensor = selectedTool.sensor;
      if (isGripper && sensor == null) throw 'Gripper tool "${selectedTool.channel}" has no jaw switch';
      final opening = isGripper && sensor != null ? PneumaticGripperFeedback(robot.blueprint, sensor) : null;
      var openCheck:Null<() -> Bool> = null;
      if (opening != null) {
        final activeOpening = opening;
        openCheck = () -> activeOpening.isOpen(robot.runtime.snapshot(),
          robot.runtime.channelValue(selectedTool.channel));
      }
      final isOriented = orientedTool != null && orientedTool(selectedTool.channel);
      final make:() -> HandlingPlanRunner = () -> {
        final state = robot.runtime.snapshot();
        return HandlingPlanRunner.create(robot.robot,
          selectedArm,
          () -> robot.runtime.pollEvents(),
          selectedTool.channel,
          PlanningLimits.ofGroup(selectedArm,
          SteadyLoads(),
          acceleration,
          null,
          state.modelRevision,
          state.calibrationRevision),
          {
            approachHeight: HandlingPlanRunner.DEFAULT_APPROACH_HEIGHT,
            travelSpeed: 0.3,
            contactSpeed: 0.08,
            dwell: 0.4,
            pressDepth: isGripper ? 0.0 : suctionPickupDepth(selectedTool),
            openBeforePick: isGripper,
            ikTolerance: isGripper || isOriented ? HandlingPlanRunner.gripperTolerance() : null,
            openReady: openCheck
          });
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
    final at = step.at;
    if (at == null) throw "Pick needs a mission frame";
    final pickAt = at;
    final channel = channelFor(step);
    final tool = tools.get(channel);
    if (tool == null) throw 'Pick selects unknown handling tool "$channel"';
    heldParts.set(channel, pickAt);
    final runner = runnerFor(step, channel);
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
    final at = step.at;
    if (at == null) throw "Place needs a mission frame";
    final placeAt = at;
    final channel = channelFor(step);
    final tool = tools.get(channel);
    if (tool == null) throw 'Place selects unknown handling tool "$channel"';
    // A contact grip can slip during transit. Placement uses the currently
    // observed part-to-tool transform, frozen for this handling program.
    captureHeldTransform(channel);
    final runner = runnerFor(step, channel);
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
    final channel = channelFor(step);
    if (step.kind == "pick") {
      // The part has moved with the tool: its measured pose no longer holds.
      final held = heldParts.get(channel);
      final seen = perception;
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
    for (channel => value in carrying) {
      if (value == true && channel != releasing) {
        final tool = tools.get(channel);
        if (tool == null || !sensorActive(snapshot, tool)) return channel;
      }
    }
    return null;
  }

  /** Keeps every carrying gripper's valve closed, after a stop de-energized it. */
  public function holdCarriedGrips():Void
    for (channel => value in carrying) if (value == true && grippers.exists(channel))
      robot.runtime.writeDigitalOutput(channel, true);

  /**
   * After an operator reseated a dropped part: when every carrying gripper confirms its grasp, takes the live grasp as
   * the held transform and returns true.
   */
  public function regrasp(snapshot:RobotSnapshot):Bool {
    for (channel => value in carrying) {
      if (value == true && grippers.exists(channel)) {
        final tool = tools.get(channel);
        if (tool == null || !sensorActive(snapshot, tool)) return false;
      }
    }
    for (channel => value in carrying) {
      if (value == true) captureHeldTransform(channel);
    }
    return true;
  }

  /** Each carried part's occurrence and the robot link carrying it. */
  public function carriers():Map<String, String> {
    final result = Map<String, String>();
    for (channel => value in carrying) {
      if (value == true) {
        final held = heldParts.get(channel);
        final tool = kinematics.get(channel);
        if (held != null && tool != null) result.set(held.occurrence, robot.model.links[tool.link].id);
      }
    }
    return result;
  }

  public static function sensorActive(snapshot:RobotSnapshot, tool:SceneArtifactRobotTool):Bool {
    final sensor = tool.sensor;
    if (sensor == null) return false;
    for (index in 0...snapshot.sensors.length) {
      final frame = snapshot.sensors.get(index);
      if (frame.sensorId == sensor) return frame.values.length > 0 && frame.values.get(0) >= graspThreshold(tool);
    }
    return false;
  }

  static function suctionPickupDepth(tool:SceneArtifactRobotTool):Float {
    final model = SuctionArtifact.suction(tool)?.model;
    if (model == null) throw 'Suction tool "${tool.channel}" has no pickup penetration assumption';
    return model.pickupPressDepthMetres;
  }

  public static function graspThreshold(tool:SceneArtifactRobotTool):Float {
    if (tool.kind == "gripper") return 0.5;
    final model = SuctionArtifact.suction(tool)?.model;
    if (model == null) throw 'Suction tool "${tool.channel}" has no grasp pressure assumption';
    return model.graspThresholdKpa;
  }

  public function runnerFor(step:SceneArtifactMissionStep, channel:String):HandlingPlanRunner {
    final active = runners.get(channel);
    if (active == null) throw 'Handling tool "$channel" has no arm runner';
    final approachDistance = step.approachDistance;
    return approachDistance == null ? active : active.withApproachDistance(approachDistance);
  }

  /**
   * Where the grasp connector `at` of a free part is now, in metres. A gripper's grasp is planned from the part's
   * faces; when the mission declares the grasp it was certified with, the two must agree.
   */
  function graspPoint(at:SceneArtifactPlace, channel:String, ?certified:SceneArtifactGrasp):Vec3 {
    if (grippers.exists(channel)) {
      final selected = findGrasp(at, channel);
      if (certified != null) {
        final offset = Vec3(selected.contact.x / 1000 - certified.x,
          selected.contact.y / 1000 - certified.y,
          selected.contact.z / 1000 - certified.z).norm();
        final turn = selected.toolRotation.angularDistance(Quat(certified.qx, certified.qy, certified.qz,
          certified.qw));
        if (offset > CERTIFIED_GRASP_TOLERANCE_M || turn > CERTIFIED_GRASP_TOLERANCE_RAD)
          throw 'The grasp of ${at.occurrence} differs from its certified grasp by ${offset * 1000} mm and $turn rad';
      }
      currentGrasps.set(channel, selected);
      final frame = partFrame(at.occurrence);
      final point = AssemblyFrames.transformPoint(frame,
        selected.contact.x / 1000,
        selected.contact.y / 1000,
        selected.contact.z / 1000);
      return Vec3(point.x, point.y, point.z);
    }
    final frame = partFrame(at.occurrence);
    final local = connectorFrame(at);
    final point = AssemblyFrames.transformPoint(frame, local.x * metres, local.y * metres, local.z * metres);
    return Vec3(point.x, point.y, point.z);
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
    final held = heldParts.get(channel);
    if (held == null) throw "Nothing was picked to place";
    final seat = liveConnectorFrame(at);
    if (targetToolRotation != null) {
      final offset = heldToolOffsets.get(channel);
      final relative = heldToolRotations.get(channel);
      if (offset == null || relative == null) throw "Oriented placement has no measured grasp transform";
      final desired = rootRotation(Quat(targetToolRotation[0], targetToolRotation[1], targetToolRotation[2],
        targetToolRotation[3]));
      final shifted = desired.multiply(relative.conjugate()).rotate(offset);
      return Vec3(seat.x + shifted.x, seat.y + shifted.y, seat.z + shifted.z);
    }
    if (grippers.exists(channel)) {
      final offset = heldToolOffsets.get(channel);
      if (offset == null) throw "The gripper has no measured tool-to-part transform";
      final rotation = placementRotation(at, yaw);
      final shifted = rotation.rotate(offset);
      return Vec3(seat.x + shifted.x, seat.y + shifted.y, seat.z + shifted.z);
    }
    final origin = partFrame(held.occurrence);
    final tool = toolContact(channel);
    var offset = Vec3(tool.x - origin.x, tool.y - origin.y, tool.z - origin.z);
    if (yaw != null) offset = yawRotation(yaw - frameYaw(origin)).rotate(offset);
    return Vec3(seat.x + offset.x, seat.y + offset.y, seat.z + offset.z);
  }

  static function frameYaw(frame:AssemblyFrame):Float {
    final x = Quat(frame.qx, frame.qy, frame.qz, frame.qw).rotate(Vec3(1, 0, 0));
    return Math.atan2(x.y, x.x);
  }

  static function yawRotation(yaw:Float):Quat return Quat.fromAxisAngle(Vec3(0, 0, 1), yaw);

  /** The target tool roll is absolute; a held part carries the roll used when it was grasped. */
  function toolYawDelta(channel:String, targetYaw:Null<Float>):Float {
    if (targetYaw == null) return 0.0;
    final pickedYaw = heldToolYaws.get(channel);
    return targetYaw - (pickedYaw ?? 0.0);
  }

  function rootRotation(local:Quat):Quat {
    final state = localization.state();
    if (state == null) throw "Handling orientation needs a localized robot root";
    return SpatialOps.fromPose2(state.pose).rotation().multiply(local);
  }

  /** Fix the part's heading while preserving the tool-to-part grasp rotation. */
  public function orientation(step:SceneArtifactMissionStep, channel:String):Null<() -> Quat> {
    final explicit = step.toolRotation;
    if (explicit != null) {
      final configured = explicit.copy();
      return () -> rootRotation(Quat(configured[0], configured[1], configured[2], configured[3]));
    }
    if (grippers.exists(channel)) {
      if (step.kind == "pick") {
        return () -> {
          final selected = currentGrasps.get(channel);
          final at = step.at;
          if (selected == null || at == null) throw "Gripper grasp frame was not derived before motion";
          final part = frameRotation(partFrame(at.occurrence));
          heldToolRotations.set(channel, selected.toolRotation);
          heldApproaches.set(channel, selected.approachAxis);
          final targetYaw = step.toolYaw;
          if (targetYaw == null) {
            heldToolYaws.remove(channel);
            return part.multiply(selected.toolRotation);
          }
          heldToolYaws.set(channel, targetYaw);
          return Grasp.rolledOrientation(part.multiply(selected.toolRotation), part.rotate(selected.approachAxis),
            targetYaw);
        };
      }
      if (step.kind == "place") {
        return () -> {
          final at = step.at;
          final relative = heldToolRotations.get(channel);
          if (at == null || relative == null) throw "Gripper place has no measured grasp orientation";
          final placed = placementRotation(at, step.yaw).multiply(relative);
          final correction = toolYawDelta(channel, step.toolYaw);
          if (correction == 0.0) return placed;
          final approach = heldApproaches.get(channel);
          if (approach == null) throw "Gripper place has no grasp approach frame";
          return Grasp.rolledOrientation(placed, placementRotation(at, step.yaw).rotate(approach), correction);
        };
      }
      return null;
    }
    final yaw = step.yaw;
    final toolYaw = step.toolYaw;
    if (yaw == null && toolYaw == null) return null;
    return () -> {
      if (step.kind == "pick") {
        final home = runnerFor(step, channel).homePose;
        final state = localization.state();
        if (state == null) throw "Handling orientation needs a localized base";
        final worldHome = SpatialOps.fromPose2(state.pose).rotation().multiply(Quat(home.qx, home.qy, home.qz,
          home.qw));
        final at = step.at;
        if (at == null) throw "Pick needs a mission frame";
        final target = yaw == null
          ? worldHome : yawRotation(yaw - frameYaw(partFrame(at.occurrence))).multiply(worldHome);
        final activeToolYaw = toolYaw;
        if (activeToolYaw == null) {
          heldToolYaws.remove(channel);
          return target;
        }
        heldToolYaws.set(channel, activeToolYaw);
        return yawRotation(activeToolYaw).multiply(target);
      }
      final held = heldParts.get(channel);
      final tool = kinematics.get(channel);
      if (held == null || tool == null) throw "A heading-constrained place needs a held part and tool";
      final target = yaw == null ? toolRotation(channel)
        : yawRotation(yaw - frameYaw(partFrame(held.occurrence))).multiply(toolRotation(channel));
      if (toolYaw == null) return target;
      final correction = toolYawDelta(channel, toolYaw);
      return correction == 0.0 ? target : yawRotation(correction).multiply(target);
    };
  }

  /** The world-space direction away from the grasp surface, used for approach and retract. */
  public function approach(step:SceneArtifactMissionStep, channel:String):Null<() -> Vec3> {
    final explicit = step.approachAxis;
    if (explicit != null) {
      final configured = explicit.copy();
      return () -> rootRotation(Quat.identity()).rotate(Vec3(configured[0], configured[1], configured[2]))
        .normalized();
    }
    if (!grippers.exists(channel)) return null;
    if (step.kind == "pick") {
      return () -> {
        final selected = currentGrasps.get(channel);
        final at = step.at;
        if (selected == null || at == null) throw "Gripper approach was not derived before motion";
        return frameRotation(partFrame(at.occurrence)).rotate(selected.approachAxis).normalized();
      };
    }
    if (step.kind == "place") {
      return () -> {
        final at = step.at;
        final away = heldApproaches.get(channel);
        if (at == null || away == null) throw "Gripper place has no grasp approach frame";
        return placementRotation(at, step.yaw).rotate(away).normalized();
      };
    }
    return null;
  }

  function findGrasp(at:SceneArtifactPlace, channel:String):GraspFrame {
    final tool = grippers.get(channel);
    if (tool == null) throw "Mission gripper has no physical jaw limits";
    final limit = tool.gripper;
    if (limit == null) throw "Mission gripper has no physical jaw limits";
    final definitionId = definitionOf(at.occurrence);
    final measuredFaces = project.assemblyPlanarFaces(definitionId);
    final physical = project.physical();
    if (measuredFaces == null || physical == null)
      throw 'Part "${at.occurrence}" has no saved planar-face and collision-hull data for grasp planning';
    final parts = [for (part in physical.parts) if (part.id == definitionId) part];
    if (parts.length != 1) throw 'Part "${at.occurrence}" has no usable convex hull for grasp planning';
    final vertices = parts[0].collisionHull;
    if (vertices == null || vertices.length < 12 || vertices.length % 3 != 0)
      throw 'Part "${at.occurrence}" has no usable convex hull for grasp planning';
    final millimetresPerUnit = metres * 1000;
    final faces:Array<GraspPlane> = [
      for (face in measuredFaces) GraspPlane(origin: Vec3(face.origin.x * millimetresPerUnit,
        face.origin.y * millimetresPerUnit,
        face.origin.z * millimetresPerUnit),
        normal: Vec3(face.normal.x, face.normal.y, face.normal.z))
    ];
    final hull:Array<Vec3> = [];
    for (index in 0...(vertices.length / 3).toInt()) {
      hull.push(Vec3(vertices[index * 3] * millimetresPerUnit,
        vertices[index * 3 + 1] * millimetresPerUnit,
        vertices[index * 3 + 2] * millimetresPerUnit));
    }
    final connector = connectorFrame(at);
    // Face connectors define their outward normal on local +Y (ConnectorRole.Face),
    // including the top face's +Z normal. +Z is the gripper finger insertion axis.
    final outward = AssemblyFrames.transformVector(connector, 0, 1, 0);
    return Grasp.find(faces, hull, Vec3(outward.x, outward.y, outward.z), {
      minimumWidthMm: limit.minimumPartWidthMm,
      nominalWidthMm: limit.nominalPartWidthMm,
      maximumWidthMm: limit.maximumPartWidthMm,
      fingerLengthMm: limit.fingerLengthMm
    });
  }

  public function captureHeldTransform(channel:String):Void {
    final at = heldParts.get(channel);
    if (at == null) throw "Handling tool picked a part without a grasp occurrence";
    final part = partFrame(at.occurrence);
    final rotation = frameRotation(part);
    final origin = Vec3(part.x, part.y, part.z);
    heldToolOffsets.set(channel, rotation.conjugate().rotate(toolContact(channel).sub(origin)));
    heldToolRotations.set(channel, rotation.conjugate().multiply(toolRotation(channel)));
  }

  function toolRotation(channel:String):Quat {
    final tool = kinematics.get(channel);
    if (tool == null) throw 'The mission has no tool frame for "$channel"';
    final tip = tool.tip;
    final link = simulation.linkPose(robotIndex, tool.link);
    return Quat(link.rotation[0], link.rotation[1], link.rotation[2],
      link.rotation[3]).multiply(Quat(tip.qx, tip.qy, tip.qz, tip.qw));
  }

  function placementRotation(at:SceneArtifactPlace, ?yaw:Float):Quat {
    final registered = perception?.registeredPlace(at);
    // Registration gives the connector frame. Remove its authored local rotation
    // to retain the carrier-relative grasp convention used by ordinary placements.
    final result = registered == null ? frameRotation(partFrame(at.occurrence))
      : frameRotation(registered).multiply(frameRotation(connectorFrame(at)).conjugate());
    if (yaw == null) return result;
    final heading = result.rotate(Vec3(1, 0, 0));
    return yawRotation(yaw - Math.atan2(heading.y, heading.x)).multiply(result);
  }

  static function frameRotation(frame:AssemblyFrame):Quat return Quat(frame.qx, frame.qy, frame.qz, frame.qw);

  /** Where the tool's contact is now, in metres. */
  function toolContact(channel:String):Vec3 {
    final tool = kinematics.get(channel);
    if (tool == null) throw 'The mission has no tool frame for "$channel"';
    final tip = tool.tip;
    final link = simulation.linkPose(robotIndex, tool.link);
    final at:AssemblyFrame = AssemblyFrame(link.position[0], link.position[1], link.position[2], link.rotation[0],
      link.rotation[1], link.rotation[2], link.rotation[3]);
    final point = AssemblyFrames.transformPoint(at, tip.x, tip.y, tip.z);
    return Vec3(point.x, point.y, point.z);
  }

  /** A CAD occurrence's live origin in metres, resolved across controller owners and free bodies. */
  public function partFrame(occurrence:String):AssemblyFrame {
    final seen = perception;
    final measured = seen?.measuredPart(occurrence);
    if (measured != null) return measured;
    final pose = assemblyParts.get("project:" + occurrence).pose();
    return AssemblyFrame(pose.position[0], pose.position[1], pose.position[2], pose.rotation[0], pose.rotation[1],
      pose.rotation[2], pose.rotation[3]);
  }

  /** The named station follows its actual carrier; only connector translations need CAD-unit conversion. */
  public function liveConnectorFrame(at:SceneArtifactPlace):AssemblyFrame {
    final seen = perception;
    final registered = seen?.registeredPlace(at);
    if (registered != null) return registered;
    final connector = connectorFrame(at);
    return AssemblyFrames.compose(partFrame(at.occurrence),
      AssemblyFrame(connector.x * metres, connector.y * metres, connector.z * metres, connector.qx, connector.qy,
      connector.qz, connector.qw));
  }

  /** An occurrence's frame as the assembly places it, never as a camera measured it: design geometry. */
  public function designFrame(occurrence:String):AssemblyFrame {
    final pose = assemblyParts.get("project:" + occurrence).pose();
    return AssemblyFrame(pose.position[0], pose.position[1], pose.position[2], pose.rotation[0], pose.rotation[1],
      pose.rotation[2], pose.rotation[3]);
  }

  /** A part's design extent in its own frame, metres: the box its collision pieces span. */
  public function partBounds(occurrence:String):{minimum:Array<Float>, maximum:Array<Float>} {
    final minimum = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final maximum = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (piece in assemblyParts.get("project:" + occurrence).pieces) {
      for (index in 0...(piece.length / 3).toInt()) {
        for (axis in 0...3) {
          minimum[axis] = Math.min(minimum[axis], piece[3 * index + axis]);
          maximum[axis] = Math.max(maximum[axis], piece[3 * index + axis]);
        }
      }
    }
    return {minimum: minimum, maximum: maximum};
  }

  /** The connector named by `at`, in its occurrence's frame and CAD units. */
  public function connectorFrame(at:SceneArtifactPlace):AssemblyFrame {
    final flat = assembly;
    if (flat == null) throw "The mission has no assembly";
    return AssemblyRobot.connectorFrame(flat, at);
  }

  function definitionOf(occurrence:String):String {
    final flat = assembly;
    if (flat == null) throw "The mission has no assembly";
    for (item in flat.occurrences) {
      if (item.id == occurrence) return item.definition;
    }
    throw 'The assembly has no occurrence "$occurrence"';
  }
}
