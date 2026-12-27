package processkit.session;

import cnckit.controller.RobotInterfaceChannels;
import collisionkit.CollisionPairRule;
import collisionkit.CollisionPairStatus;
import collisionkit.native.NativeCollisionWorld;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneScrewDefinition.SceneScrew;
import motionkit.planner.MotionPlanner;
import motionkit.planner.RrtConnect;
import motionkit.robot.CollisionPlannerSpace;
import motionkit.robot.ManipulatorKinematics;
import motionkit.robot.ManipulatorPlannerSpace;
import processkit.session.SimulatedTools.GripObject;
import robotkit.collision.CollisionClearance;
import robotkit.collision.CollisionSceneBuilder;
import robotkit.collision.CollisionSceneBuilder.CollisionOwner;
import robotkit.manipulation.Manipulator;
import robotkit.simulation.Simulation;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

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

  /** `depositedWeldHulls` reads the runtime weld metal, in world coordinates, each time a scene is captured. */
  public function new(mission:SceneArtifactMission,
      robot:AssemblyRobot,
      robotIndex:Int,
      cellRobots:Array<AssemblyRobot>,
      simulation:Simulation,
      objects:Array<GripObject>,
      ownTools:Array<SceneArtifactRobotTool>,
      services:MissionCellServices,
      assemblyParts:SimulationAssemblyParts,
      handling:MissionHandling,
      depositedWeldHulls:Void->Array<{name:String, vertices:Array<Float>}>) {
    this.mission = mission;
    this.robot = robot;
    this.robotIndex = robotIndex;
    this.cellRobots = cellRobots;
    this.simulation = simulation;
    this.objects = objects;
    this.ownTools = ownTools;
    this.services = services;
    this.assemblyParts = assemblyParts;
    this.handling = handling;
    this.depositedWeldHulls = depositedWeldHulls;
  }

  /**
   * The cell's collision bodies for `arm` where it is now, without `ignored`, with the welding policy for the mission's
   * work: the torch and seam faces may come as close as the contact margin.
   */
  public function scene(arm:Manipulator, ignored:Array<String>):CollisionSceneBuilder {
    var positions = robot.robot.snapshot().positions;
    var described = snapshot(ignored).describe(arm,
      [for (index in arm.jointIndices()) positions.get(index)],
      CollisionClearance.MARGIN);
    processkit.WeldCollisionPolicy.apply(described,
      described.memberObjects(MissionWelding.members(mission)),
      processkit.WeldPathPlanner.AIR_MARGIN,
      CollisionClearance.CONTACT_MARGIN);
    return described;
  }

  /** Read live poses and carrier facts; CadBridge owns the collision geometry collection. */
  public function snapshot(ignored:Array<String>, ?forcedCarriers:Map<String, String>):CellCollisionCapture {
    function linkPose(index:Int, link:Int):Transform3 {
      var pose = simulation.linkPose(index, link);
      return Transform3.fromArrays(pose.position, pose.rotation);
    }
    var captured = services.cellCollision(robot.robot.id(), linkPose(robotIndex, 0), ignored);
    var toolMembers:Array<String> = [];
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
      robotkit.kinematics.RobotKinematics.observedState(robot.model, robot.robot.snapshot().positions.toArray()));
    var heldCarriers = handling.carriers();
    var objectsByBody = new Map<Int, GripObject>();
    for (entry in objects) objectsByBody.set(simulation.objectBody(entry.object).rawValue, entry);
    function carrier(entry:GripObject):Null<String> {
      var current:Null<GripObject> = entry;
      // A fastened housing and its screws follow the plate, including while a planned pickup
      // forces only the plate's future carrier. Preserve each descendant's own measured geometry.
      for (_ in 0...(objects.length + 1)) {
        if (current == null) return null;
        var name = current.id.removePrefix("project:");
        var forcedMap = forcedCarriers;
        var forced = forcedMap?.get(name);
        if (forced != null) return forced;
        var confirmed = heldCarriers.get(name);
        if (confirmed != null) return confirmed;
        var body = simulation.objectCarrier(current.object);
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
        var index = other.parts[0].robotIndex;
        captured.mechanism(other.robot.id(),
          other.model,
          other.shapes,
          [for (link in 0...other.model.links.length) linkPose(index, link)]);
        var doorChannels = [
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
              var boxes = sensor.zoneBoxes;
              if (sensor.kind != "zone_input" || boxes == null) continue;
              var mount = linkPose(index, sensor.link)
                .compose(new Transform3(sensor.position.get(0), sensor.position.get(1), sensor.position.get(2),
                sensor.rotation.get(0), sensor.rotation.get(1), sensor.rotation.get(2),
                sensor.rotation.get(3)));
              for (box in 0...(boxes.length / 6).toInt()) {
                var shape = collisionkit.CollisionGeometry.Box(boxes.get(6 * box + 3),
                  boxes.get(6 * box + 4),
                  boxes.get(6 * box + 5));
                var vertices = collisionkit.CollisionBounds.of(shape, Transform3.identity()).corners();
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
        var name = entry.id.removePrefix("project:");
        if (captured.includes(name)) continue;
        var part = assemblyParts.get(entry.id);
        if (part == null || part.pieces.length == 0) continue;
        var pose = part.pose();
        captured.object(name,
          part.pieces,
          Transform3.fromArrays(pose.position, pose.rotation),
          carrier(entry),
          entry.object.motion == nativekit.sim.MotionType.Static ? CollisionOwner.Fixture : CollisionOwner.Loose);
      }
    }
    for (entry in objects) {
      var name = entry.id.removePrefix("project:");
      if (captured.includes(name) || ignored.contains(name)) continue;
      var vertices = entry.object.shape.convexVertices().copy();
      if (vertices.length == 0) {
        var half = entry.object.shape.boundingHalfExtents();
        if (half == null) throw 'Joint clearance needs finite geometry for "${entry.id}"';
        vertices = collisionkit.CollisionBounds.of(collisionkit.CollisionGeometry.Box(half.x, half.y, half.z),
          Transform3.identity()).corners();
      }
      var pose = simulation.objectPose(entry.object);
      captured.object(name,
        [vertices],
        Transform3.from(new Vec3(pose.x, pose.y, pose.z), new Quat(pose.qx, pose.qy, pose.qz, pose.qw)),
        carrier(entry),
        entry.object.motion == nativekit.sim.MotionType.Static ? CollisionOwner.Fixture : CollisionOwner.Loose);
    }
    for (hull in depositedWeldHulls()) captured.fixture(hull.name, hull.vertices, Transform3.identity());
    return captured;
  }

  /**
   * A planner for `arm` from `reference` among the bodies of `snapshot`, and the space it checks, which the caller
   * disposes. `contactScrew` may touch the screwdriver's bit; `escape` plans away from a screw that was lost.
   */
  public function planner(arm:Manipulator,
      reference:Array<Float>,
      snapshot:CellCollisionCapture,
      ?escape:{screw:String, link:String, contacts:Array<String>},
      ?contactScrew:String):{
        planner:MotionPlanner,
        space:ManipulatorPlannerSpace
      } {
    var scene = snapshot.describe(arm, reference, CollisionClearance.MARGIN);
    var members = MissionWelding.members(mission);
    if (members.length > 0) {
      processkit.ToolWorkCollisionPolicy.apply(scene,
        scene.memberObjects(members),
        processkit.WeldPathPlanner.AIR_MARGIN,
        processkit.WeldPathPlanner.AIR_MARGIN,
        CollisionClearance.CONTACT_MARGIN);
    }
    var screwConnections = fasteningCollisionConnections();
    if (screwConnections.length > 0 || contactScrew != null) {
      var bitMember:Null<String> = null;
      if (contactScrew != null) {
        var driverTools = [for (tool in ownTools) if (tool.kind == "screwdriver") tool];
        if (driverTools.length != 1 || driverTools[0].screwdriver
          == null) {
          throw 'Fastening collision for "$contactScrew" needs exactly one screwdriver with CAD bit identity';
        }
        bitMember = driverTools[0].screwdriver.bitMember;
      }
      processkit.screwdriving.ScrewCollisionPolicy.apply(scene,
        screwConnections,
        contactScrew,
        bitMember,
        CollisionClearance.MARGIN);
    }
    for (channel => value in handling.carrying) {
      if (value == true) {
        var held = handling.heldParts.get(channel), tool = handling.tools.get(channel);
        if (held == null || tool == null) throw "Confirmed payload lost its named tool or workpiece";
        var gripper = tool.gripper;
        if (tool.kind == "gripper" && gripper == null) throw "Held stock lost its typed gripper contact members";
        var cups = tool.suctionContacts;
        if (tool.kind == "suction" && (cups == null || cups.length == 0))
          throw "Held stock lost its typed suction contacts";
        var contacts = gripper == null ? (cups == null ? [tool.contact.occurrence] : [for (cup in cups) cup.occurrence])
          : gripper.padMembers;
        var pads = scene.contacts(contacts);
        for (name in scene.contacts([held.occurrence])) {
          scene.payload(name,
            pads,
            CollisionPairRule.Allow,
            CollisionPairStatus.ProcessContact,
            0.0);
        }
      }
    }
    var world = new NativeCollisionWorld();
    var build = scene.build(world);
    var collisionSpace = new CollisionPlannerSpace(scene.description, build, scene.bodies, scene.margins());
    // The CAD-seated spindle envelope can start close to the active screw;
    // refine its remaining checked contacts to prove approach and retreat.
    if (contactScrew != null) collisionSpace.depthLimit = 16;
    var space = new ManipulatorPlannerSpace(collisionSpace, arm, reference, scene.bodies.reference.q);
    var planner:MotionPlanner = new RrtConnect(space, 17);
    if (escape != null) {
      var modelLink = scene.bodies.model.bodyIndex(escape.link);
      if (modelLink < 0) throw 'Lost-screw escape has no spindle link "${escape.link}"';
      // Each physical member on the link is its own described body following it.
      var spindleObjects = [for (i in 0...scene.description.objects.length) if (scene.description.objects[i].body >= 0
        && scene.bodies.carrier(scene.description.objects[i].body) == modelLink) i];
      var screwObjects = [for (name in scene.contacts([escape.screw])) scene.object(name)];
      if (spindleObjects.length
        == 0) {
        throw 'Lost-screw escape has no collision geometry on spindle link "${escape.link}"';
      }
      if (screwObjects.length == 0) throw 'Lost-screw escape has no observed geometry for screw "${escape.screw}"';

      // The transition may start with the loose screw inside the usual margin.
      // Measure only the identified screw/spindle pairs and retain half of each
      // positive gap, capped at the normal contact margin.
      var pairs:Array<collisionkit.CollisionPair> = [];
      var pairIndices:Array<{first:Int, second:Int}> = [];
      var pairKeys = new Map<String, Bool>();
      function addPairs(objects:Array<Int>):Void {
        for (first in spindleObjects) {
          for (second in objects) {
            if (first == second
              || scene.description.objects[first].body == scene.description.objects[second].body) {
              continue;
            }
            var a = first, b = second;
            if (a > b) {
              var swap = a;
              a = b;
              b = swap;
            }
            var key = '$a\n$b';
            if (pairKeys.exists(key)) continue;
            pairKeys.set(key, true);
            pairIndices.push({first: a, second: b});
            var firstObject = scene.description.objects[a], secondObject = scene.description.objects[b];
            pairs.push(new collisionkit.CollisionPair(build.objects[a],
              build.objects[b],
              build.bodies[firstObject.body],
              build.bodies[secondObject.body]));
          }
        }
      }
      addPairs(screwObjects);
      var screwPairCount = pairs.length;
      var fixtureObjects = [for (name in scene.contacts(escape.contacts)) scene.object(name)];
      if (fixtureObjects.length == 0) throw "Lost-screw escape has no observed contact fixtures";
      addPairs(fixtureObjects);
      if (pairs.length == 0) throw "Lost-screw escape has no identified spindle contact pairs";

      // Pose the model at the measured start before querying the exact pairs.
      var _ = space.violation(reference);
      var distances = build.world.pairDistances(pairs);
      if (distances.length != pairs.length) throw "Lost-screw escape could not measure every named contact pair";
      var escapeMargins:Array<{first:Int, second:Int, margin:Float, air:Float, contact:Float}> = [];
      for (i in 0...pairIndices.length) {
        var pair = pairIndices[i], margin = CollisionClearance.CONTACT_MARGIN;
        if (i < screwPairCount && distances[i].distance > 0) margin = Math.min(margin, distances[i].distance / 2);
        escapeMargins.push({
          first: build.objects[pair.first],
          second: build.objects[pair.second],
          margin: margin,
          air: scene.description.marginBetweenObjects(pair.first, pair.second),
          contact: scene.description.marginBetweenObjects(pair.first, pair.second, true)
        });
      }
      collisionSpace.depthLimit = 20;
      planner = new ScrewEscapePlanner(space, space, new ManipulatorKinematics(arm, 1e-8), world, escapeMargins);
    }
    return {planner: planner, space: space};
  }

  /** Rebuild exact screw/clamp and screw/thread pairs carried by CAD-derived fastening jobs. */
  function fasteningCollisionConnections():Array<{screw:String, member:String}> {
    var result:Array<{screw:String, member:String}> = [];
    var keys = new Map<String, Bool>();
    function add(screw:String, member:String):Void {
      var key = '${screw.byteLength()}:$screw${member.byteLength()}:$member';
      if (keys.exists(key)) return;
      keys.set(key, true);
      result.push({screw: screw, member: member});
    }
    var jobs:Array<SceneScrew> = [], seenJobs = new Map<String, Bool>();
    for (step in mission.steps) {
      if (step.screw != null) {
        var job = materia.project.SceneScrewInvocation.job(step.screw, mission.steps);
        if (job != null && !seenJobs.exists(job.fastening)) {
          seenJobs.set(job.fastening, true);
          jobs.push(job);
        }
      }
    }
    if (jobs.length == 0) return result;
    for (job in jobs) {
      var replacement = job.recovery?.replacement?.screw;
      for (screw in [job.screw, replacement]) {
        if (screw != null) {
          add(screw, job.clamped);
          add(screw, job.frame);
        }
      }
    }
    return result;
  }
}
