package materia.process.session;

import materia.cnc.controller.RobotInterfaceChannels;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.native.NativeCollisionWorld;
import materia.motion.planner.MotionPlanner;
import materia.motion.planner.RrtConnect;
import materia.motion.robot.CollisionPlannerSpace;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ManipulatorPlannerSpace;
import materia.process.SuctionArtifact;
import materia.process.session.MissionProcessSkill.MissionCollisionPolicy;
import materia.process.session.SimulatedTools.GripObject;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.robot.collision.CollisionClearance;
import materia.robot.collision.CollisionSceneBuilder;
import materia.robot.collision.CollisionSceneBuilder.CollisionOwner;
import materia.robot.manipulation.Manipulator;
import materia.robot.simulation.Simulation;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Cell context and live collision sources for `MissionCollision`. */
internal typedef MissionCollisionContext = {
  mission:SceneArtifactMission,
  robot:AssemblyRobot,
  robotIndex:Int,
  cellRobots:Array<AssemblyRobot>,
  simulation:Simulation,
  objects:Array<GripObject>,
  ownTools:Array<SceneArtifactRobotTool>,
  services:MissionCellServices,
  assemblyParts:SimulationAssemblyParts,
  handling:MissionHandling,
  depositedWeldHulls:Void->Array<{name:String, vertices:Array<Float>}>,
  /** What the mission's processes add to every planned motion. */
  processPolicies:() -> Array<MissionCollisionPolicy>
};

/**
 * The collision scenes a mission robot plans in, each captured from where the cell stands now: the robot and what it
 * carries, the cell's other machines and their protected zones, loose and fixed parts, and the weld metal laid so far.
 */
internal class MissionCollision {
  final mission:SceneArtifactMission;
  final robot:AssemblyRobot;
  final robotIndex:Int;
  final cellRobots:Array<AssemblyRobot>;
  final simulation:Simulation;
  final objects:Array<GripObject>;
  final ownTools:Array<SceneArtifactRobotTool>;
  final services:MissionCellServices;
  final assemblyParts:SimulationAssemblyParts;
  final handling:MissionHandling;
  final depositedWeldHulls:Void->Array<{name:String, vertices:Array<Float>}>;
  final processPolicies:() -> Array<MissionCollisionPolicy>;

  /** `context.depositedWeldHulls` reads the runtime weld metal, in world coordinates, each time a scene is captured. */
  public function new(context:MissionCollisionContext) {
    this.mission = context.mission;
    this.robot = context.robot;
    this.robotIndex = context.robotIndex;
    this.cellRobots = context.cellRobots;
    this.simulation = context.simulation;
    this.objects = context.objects;
    this.ownTools = context.ownTools;
    this.services = context.services;
    this.assemblyParts = context.assemblyParts;
    this.handling = context.handling;
    this.depositedWeldHulls = context.depositedWeldHulls;
    this.processPolicies = context.processPolicies;
  }

  /**
   * The cell's collision bodies for `arm` where it is now, without `ignored`, with the welding policy for the mission's
   * work: the torch and seam faces may come as close as the contact margin.
   */
  public function scene(arm:Manipulator, ignored:Array<String>):CollisionSceneBuilder {
    final positions = robot.robot.snapshot().positions;
    final described = snapshot(ignored).describe(arm,
      [for (index in arm.jointIndices()) positions.get(index)],
      CollisionClearance.MARGIN);
    materia.process.WeldCollisionPolicy.apply(described,
      described.memberObjects(MissionWelding.members(mission)),
      materia.process.WeldPathPlanner.AIR_MARGIN,
      CollisionClearance.CONTACT_MARGIN);
    return described;
  }

  /** Read live poses and carrier facts; CadBridge owns the collision geometry collection. */
  public function snapshot(ignored:Array<String>, ?forcedCarriers:Map<String, String>):CellCollisionCapture {
    function linkPose(index:Int, link:Int):Transform3 {
      final pose = simulation.linkPose(index, link);
      return Transform3.fromArrays(pose.position, pose.rotation);
    }
    final captured = services.cellCollision(robot.robot.id(), linkPose(robotIndex, 0), ignored);
    final toolMembers:Array<String> = [];
    for (tool in ownTools) {
      for (member in tool.members) {
        if (!toolMembers.contains(member)) toolMembers.push(member);
      }
    }
    captured.mechanism(robot.robot.id(),
      robot.model,
      robot.shapes,
      [for (index in 0...robot.model.links.length) linkPose(robotIndex, index)],
      toolMembers,
      materia.robot.kinematics.RobotKinematics.observedState(robot.model, robot.robot.snapshot().positions.toArray()));
    final heldCarriers = handling.carriers();
    final objectsByBody = Map<Int, GripObject>();
    for (entry in objects) objectsByBody.set(simulation.objectBody(entry.object).rawValue, entry);
    function carrier(entry:GripObject):Null<String> {
      var current:Null<GripObject> = entry;
      // A fastened housing and its screws follow the plate, including while a planned pickup
      // forces only the plate's future carrier. Preserve each descendant's own measured geometry.
      for (_ in 0...(objects.length + 1)) {
        if (current == null) return null;
        final name = current.id.removePrefix("project:");
        final forcedMap = forcedCarriers;
        final forced = forcedMap?.get(name);
        if (forced != null) return forced;
        final confirmed = heldCarriers.get(name);
        if (confirmed != null) return confirmed;
        final body = simulation.objectCarrier(current.object);
        for (index in 0...robot.model.links.length) {
          if (simulation.linkBody(robotIndex,
            index) == body) {
            return robot.model.links[index].id;
          }
        }
        current = objectsByBody.get(body.rawValue);
      }
      throw "Collision capture found a cycle in the physical object carrier graph";
    }
    for (other in cellRobots) {
      if (other != robot && other.parts.length > 0) {
        final index = other.parts[0].robotIndex;
        captured.mechanism(other.robot.id(),
          other.model,
          other.shapes,
          [for (link in 0...other.model.links.length) linkPose(index, link)]);
        final doorChannels = [
          for (channel in other.blueprint.channels) if (channel.id == RobotInterfaceChannels.DOOR_CLOSED) channel
        ];
        if (doorChannels.length > 0) {
          // A partly open jammed door still permits a checked retreat. Its actual
          // hull remains geometry; the protected zone applies when closed or cutting.
          var protectedZone = false;
          for (channel in other.blueprint.channels) {
            if (channel.id == RobotInterfaceChannels.DOOR_CLOSED || channel.id == RobotInterfaceChannels.IN_CYCLE) {
              switch other.runtime.channelValue(channel.id) {
                case Digital(value):
                  if (value) protectedZone = true;
                case _:
                  protectedZone = true;
              }
            }
          }
          if (protectedZone) {
            for (sensor in other.blueprint.externalSensorLayout()) {
              final boxes = sensor.zoneBoxes;
              if (sensor.kind != "zone_input" || boxes == null) continue;
              final mount = linkPose(index, sensor.link)
                .compose(Transform3(sensor.position.get(0), sensor.position.get(1), sensor.position.get(2),
                sensor.rotation.get(0), sensor.rotation.get(1), sensor.rotation.get(2),
                sensor.rotation.get(3)));
              for (box in 0...(boxes.length / 6).toInt()) {
                final shape = materia.collision.CollisionGeometry.Box(boxes.get(6 * box + 3),
                  boxes.get(6 * box + 4),
                  boxes.get(6 * box + 5));
                final vertices = materia.collision.CollisionBounds.of(shape, Transform3.identity()).corners();
                captured.fixture('robot-zone/${other.robot.id()}/${sensor.id}/$box',
                  vertices,
                  mount.compose(Transform3.fromTranslation(boxes.get(6 * box), boxes.get(6 * box + 1),
                  boxes.get(6 * box + 2))));
              }
            }
          }
        }
      }
    }
    for (entry in objects) {
      if (entry.id.startsWith("project:")) {
        final name = entry.id.removePrefix("project:");
        if (captured.includes(name)) continue;
        final part = assemblyParts.get(entry.id);
        if (part == null || part.pieces.length == 0) continue;
        final pose = part.pose();
        captured.object(name,
          part.pieces,
          Transform3.fromArrays(pose.position, pose.rotation),
          carrier(entry),
          entry.object.motion == materia.sim.MotionType.Static ? CollisionOwner.Fixture : CollisionOwner.Loose);
      }
    }
    for (entry in objects) {
      final name = entry.id.removePrefix("project:");
      if (captured.includes(name) || ignored.contains(name)) continue;
      var vertices = entry.object.shape.convexVertices().copy();
      if (vertices.length == 0) {
        final half = entry.object.shape.boundingHalfExtents();
        if (half == null) throw 'Joint clearance needs finite geometry for "${entry.id}"';
        vertices = materia.collision.CollisionBounds.of(materia.collision.CollisionGeometry.Box(half.x, half.y, half.z),
          Transform3.identity()).corners();
      }
      final pose = simulation.objectPose(entry.object);
      captured.object(name,
        [vertices],
        Transform3.from(Vec3(pose.x, pose.y, pose.z), Quat(pose.qx, pose.qy, pose.qz, pose.qw)),
        carrier(entry),
        entry.object.motion == materia.sim.MotionType.Static ? CollisionOwner.Fixture : CollisionOwner.Loose);
    }
    for (hull in depositedWeldHulls()) captured.fixture(hull.name, hull.vertices, Transform3.identity());
    return captured;
  }

  /**
   * A planner for `arm` from `reference` among the bodies of `snapshot`, and the space it checks, which the caller
   * disposes. `policy` replaces what the mission's processes add by default.
   */
  public function planner(arm:Manipulator,
      reference:Array<Float>,
      snapshot:CellCollisionCapture,
      ?policy:MissionCollisionPolicy):{
        planner:MotionPlanner,
        space:ManipulatorPlannerSpace
      } {
    final scene = snapshot.describe(arm, reference, CollisionClearance.MARGIN);
    final members = MissionWelding.members(mission);
    if (members.length > 0) {
      materia.process.ToolWorkCollisionPolicy.apply(scene,
        scene.memberObjects(members),
        materia.process.WeldPathPlanner.AIR_MARGIN,
        materia.process.WeldPathPlanner.AIR_MARGIN,
        CollisionClearance.CONTACT_MARGIN);
    }
    final chosen = policy;
    final policies = chosen == null ? processPolicies() : [chosen];
    for (active in policies) active.apply(scene);
    for (channel => value in handling.carrying) {
      if (value == true) {
        final held = handling.heldParts.get(channel), tool = handling.tools.get(channel);
        if (held == null || tool == null) throw "Confirmed payload lost its named tool or workpiece";
        final gripper = tool.gripper;
        if (tool.kind == "gripper" && gripper == null) throw "Held stock lost its typed gripper contact members";
        final cups = SuctionArtifact.suction(tool)?.contacts;
        if (tool.kind == "suction" && (cups == null || cups.length == 0))
          throw "Held stock lost its typed suction contacts";
        final contacts = if (gripper == null)
          (if (cups == null) [tool.contact.occurrence] else [for (cup in cups) cup.occurrence]) else gripper.padMembers;
        final pads = scene.contacts(contacts);
        for (name in scene.contacts([held.occurrence])) {
          scene.payload(name,
            pads,
            CollisionPairRule.Allow,
            CollisionPairStatus.ProcessContact,
            0.0);
        }
      }
    }
    final world = NativeCollisionWorld();
    final build = scene.build(world);
    final collisionSpace = CollisionPlannerSpace(scene.description, build, scene.bodies, scene.margins());
    var depthLimit:Null<Int> = null;
    for (active in policies) depthLimit = active.depthLimit() ?? depthLimit;
    if (depthLimit != null) collisionSpace.depthLimit = depthLimit;
    final space = ManipulatorPlannerSpace(collisionSpace, arm, reference, scene.bodies.reference.q);
    var planner:Null<MotionPlanner> = null;
    for (active in policies) {
      planner = active.planner({
        scene: scene,
        build: build,
        world: world,
        space: space,
        kinematics: ManipulatorKinematics(arm, 1e-8),
        reference: reference
      }) ?? planner;
    }
    return {planner: planner ?? RrtConnect(space, 17), space: space};
  }

}
