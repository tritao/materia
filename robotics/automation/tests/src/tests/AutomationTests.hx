package tests;

import haxeon.platform.app.Runtime;
import materia.facility.Charger;
import materia.automation.navigation.FacilityNavigation;
import materia.facility.Facility;
import materia.facility.FloorPath;
import materia.facility.FloorPolygon;
import materia.facility.FacilityRouter;
import materia.facility.Intersection;
import materia.facility.Lane;
import materia.facility.Rack;
import materia.facility.RackSlot;
import materia.facility.RackSlotPose;
import materia.facility.Station;
import materia.facility.Surface;
import materia.facility.Zone;
import materia.automation.fleet.Dispatcher;
import materia.automation.fleet.Fleet;
import materia.automation.fleet.FleetAssignment;
import materia.automation.fleet.TrafficManager;
import materia.automation.fleet.TrafficSpeedZone;
import materia.automation.mission.Mission;
import materia.automation.mission.MissionExecutionStatus;
import materia.automation.mission.MissionExecutor;
import materia.automation.mission.MissionStatus;
import materia.automation.mission.TaskSkillFactory;
import materia.automation.task.Charge;
import materia.automation.task.Pick;
import materia.automation.task.Place;
import materia.automation.task.Task;
import materia.automation.task.TaskKind;
import materia.automation.task.Transport;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.autonomy.skill.FollowPath;
import materia.robot.core.Robot;
import materia.robot.core.RobotCapabilities;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotDescription;
import materia.robot.core.RobotFault;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.RobotStatus;
import materia.robot.core.StopMode;
import materia.robot.localization.Localization;
import materia.robot.localization.LocalizationQuality;
import materia.robot.localization.LocalizationState;
import materia.robot.localization.PoseCovariance2;
import materia.robot.localization.WheelOdometryLocalization;
import materia.robot.material.Payload;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.navigation.Navigation;
import materia.robot.navigation.NavigationGoal;
import materia.robot.profile.RobotDriveConfiguration;
import materia.robot.profile.RobotMobileConfiguration;
import materia.robot.recording.McapRecordingReader;
import materia.robot.recording.McapRobotRecording;
import materia.robot.recording.RecordingRobot;
import materia.robot.recording.ReplayRobot;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.robot.world.RobotWorld;
import materia.spatial.Pose2;
import std.Int64;

class AutomationTests {
  static var assertions = 0;

  static function main():Void {
    final nativeRuntime = Runtime.start();
    final world = RobotWorld();
    var worldClosed = false;
    final robotDefinition = configuredMobileRobotModel();
    final robotModel = robotDefinition.model;
    final robot = AutomationFakeRobot("forklift-1", robotModel);
    try {
      final payload = Payload(500.0, 1.2, 0.8, 0.15, 0.6);
      final facility = Facility("warehouse", "Warehouse A");
      facility.addZone(Zone("main", "Main floor", "map", FloorPolygon.rectangle(40.0, 20.0)));
      final inbound = Station("inbound", "Inbound", "main", "map", Pose2(0.0, 0.0));
      final outbound = Station("outbound", "Outbound", "main", "map", Pose2(4.0, 0.0));
      final rack = Rack("rack-4",
        "Rack 4",
        "main",
        "map",
        Pose2(2.0, 1.0, Math.PI / 2),
        [RackSlot("A1", RackSlotPose(0.2, 0.1, 0.8)), RackSlot("A2", RackSlotPose(0.2, -0.1, 1.2))]);
      final charger = Charger("charger-2", "Charger 2", "main", "map", Pose2(-1.0, 0.0), "type-2", 11.0);
      facility.addStation(inbound);
      facility.addStation(outbound);
      facility.addRack(rack);
      facility.addCharger(charger);
      facility.addLane(Lane("inbound-outbound",
        inbound.id,
        outbound.id,
        FloorPath([inbound.pose, outbound.pose], "map"),
        2.0,
        0.2,
        false));
      facility.addLane(Lane("inbound-rack",
        inbound.id,
        rack.id,
        FloorPath([inbound.pose, Pose2(2.0, 0.0), rack.pose], "map"),
        1.5,
        1.5));
      facility.addLane(Lane("rack-outbound",
        rack.id,
        outbound.id,
        FloorPath([rack.pose, Pose2(3.0, 1.0), outbound.pose], "map"),
        1.5,
        0.3));
      facility.addIntersection(Intersection("crossing",
        "Main crossing",
        "main",
        "map",
        ["inbound-outbound", "inbound-rack"]));
      final lane:Lane = facility.lane("inbound-outbound") ?? throw Exception("Missing lane");
      final storedRack:Rack = facility.rack("rack-4") ?? throw Exception("Missing stored rack");
      equal(facility.stations().length, 4, "facility indexes stations and specialized locations");
      check(storedRack.hasSlot("A2"), "rack exposes a known slot");
      final slotPose = storedRack.slotPose("A2");
      check(Math.abs(slotPose.x - 2.1) < 1e-9 && Math.abs(slotPose.y - 1.2) < 1e-9
        && Math.abs(slotPose.z - 1.2) < 1e-9 && Math.abs(slotPose.yaw - Math.PI / 2) < 1e-9,
        "rack transforms its relative slot into the facility frame");
      equal(lane.centerline.frameId, "map", "lane preserves its facility frame");
      throws(() -> facility.addLane(Lane("bad-frame",
        inbound.id,
        outbound.id,
        FloorPath([inbound.pose, outbound.pose], "odom"),
        1.0,
        0.5)),
        "facility rejects a lane whose frame differs from its stations");
      throws(() -> Rack("bad-rack",
        "Bad",
        "main",
        "map",
        Pose2(),
        [RackSlot("A", RackSlotPose(0, 0, 1)), RackSlot("A", RackSlotPose(0, 0, 2))]),
        "rack rejects duplicate slot IDs");
      // A surface is the top a worker reaches over, positioned relative to its owner and turning with it.
      final top = Surface(0.3, 0.2, 1.05, 0.5, 0.0, 0.25);
      final topCenter = top.centerIn(Pose2(2.0, 1.0, Math.PI / 2));
      check(Math.abs(topCenter.x - 2.0) < 1e-9
        && Math.abs(topCenter.y - 1.5) < 1e-9 && Math.abs(topCenter.yaw - (Math.PI / 2 + 0.25)) < 1e-9,
        "a surface's centre and turn follow the pose of its owner");
      throws(() -> Surface(0.0, 0.2, 1.0), "a surface needs a positive width");
      throws(() -> Surface(0.3, Math.NaN, 1.0), "a surface needs a finite depth");
      final bench = Station("bench", "Bench", "main", "map", Pose2(1.0, 0.0), top);
      check(bench.surface == top && outbound.surface == null, "a station keeps the surface it was given, or none");
      final shelf = Rack("shelf",
        "Shelf",
        "main",
        "map",
        Pose2(6.0, 0.0),
        [RackSlot("S1", RackSlotPose(0, 0, 1.0), [0.05, 0.04, 0.03])],
        Surface(0.4, 0.3, 0.9));
      final shelfSlot = shelf.slot("S1");
      final plainSlot = storedRack.slot("A1");
      final shelfItem = shelfSlot?.itemHalfExtents;
      check(shelf.surface != null && shelfItem != null
        && shelfItem[1] == 0.04 && storedRack.surface == null && plainSlot != null && plainSlot.itemHalfExtents == null,
        "a rack keeps its surface, and its slots keep the size of what they hold, through its defensive copy");
      throws(() -> RackSlot("S", RackSlotPose(0, 0, 1), [0.05, 0.04]),
        "a slot's item extents need x, y, and z");
      throws(() -> RackSlot("S", RackSlotPose(0, 0, 1), [0.05, -0.04, 0.03]),
        "a slot's item extents must be positive");
      final router = FacilityRouter(facility);
      final route = router.route(inbound.id, outbound.id);
      final routeLegs = route.legs();
      check(routeLegs.length == 2 && routeLegs[0].lane.id == "inbound-rack"
        && route.maximumSpeedMetersPerSecond == 0.3 && route.path.frameId == "map"
        && route.path.start().x == inbound.pose.x && route.path.goal().x == outbound.pose.x,
        "facility router chooses the fastest lane sequence and composes its framed path");
      final routeSpeedLimits = route.speedLimits();
      check(routeSpeedLimits.length == 2 && routeSpeedLimits[0].maximumSpeedMetersPerSecond == 1.5
        && routeSpeedLimits[1].maximumSpeedMetersPerSecond == 0.3
        && Math.abs(routeSpeedLimits[0].endDistanceMeters - routeSpeedLimits[1].startDistanceMeters) < 1e-9,
        "facility route preserves each lane speed interval along the composed path");
      final reverseRoute = router.route(outbound.id, inbound.id);
      final reverseLegs = reverseRoute.legs();
      check(reverseLegs.length == 2 && reverseLegs[0].reversed && reverseLegs[1].reversed,
        "facility router traverses bidirectional lanes while excluding one-way lanes");

      final tasks:Array<Task> = [
        Pick("pick-1", rack.id, "A1", payload),
        Transport("move-1", inbound.id, outbound.id, payload),
        Place("place-1", rack.id, "A2", payload),
        Charge("charge-1", charger.id, 0.9)
      ];
      final mission = Mission("mission-17", "Restock order 17", tasks);
      final firstTask:Task = mission.currentTask() ?? throw Exception("Missing first task");
      equal(firstTask.id, "pick-1", "mission starts at its first task");
      equal(mission.tasks().length, 4, "mission owns a copy of its task sequence");
      final source:Array<Task> = tasks;
      source.pop();
      equal(mission.tasks().length, 4, "mutating input cannot change the mission");

      world.attach(robot);
      final fleet = Fleet("warehouse-east", world);
      fleet.addRobot(robot.id());
      final dispatcher = Dispatcher(fleet);
      final assignment:FleetAssignment = dispatcher.dispatch(mission) ?? throw Exception("Missing assignment");
      check(assignment != null && assignment.robotId == robot.id(),
        "dispatcher assigns a pending mission to the first ready robot");
      check(switch mission.status {
        case Running:
          true;
        case _:
          false;
      }, "dispatch starts the mission lifecycle");
      equal(fleet.availableRobotIds().length, 0, "assigned robots are unavailable to other missions");
      final secondMission = Mission("mission-18", "Second order", [Charge("charge-2", charger.id, 0.8)]);
      equal(dispatcher.dispatch(secondMission), null, "dispatcher leaves work queued when no robot is free");

      final secondRobot = AutomationFakeRobot("forklift-2", robotModel);
      world.attach(secondRobot);
      fleet.addRobot(secondRobot.id());
      final secondAssignment:FleetAssignment = dispatcher.dispatch(secondMission)
        ?? throw Exception("Missing second assignment");
      equal(secondAssignment.robotId, secondRobot.id(), "dispatcher assigns the next mission to the next ready robot");
      final traffic = TrafficManager(facility, fleet);
      check(traffic.reserve("inbound-outbound", robot.id()), "fleet member reserves a free lane");
      check(traffic.reserve("inbound-outbound", robot.id()), "lane reservation is idempotent for its owner");
      check(!traffic.reserve("inbound-outbound", secondRobot.id()),
        "traffic manager prevents a second robot from entering an occupied lane");
      equal(traffic.owner("inbound-outbound"), robot.id(), "traffic manager reports the lane owner");
      check(traffic.release("inbound-outbound", robot.id()), "owner releases its lane");
      check(traffic.reserve("inbound-outbound", secondRobot.id()), "waiting robot can reserve the released lane");
      check(traffic.release("inbound-outbound", secondRobot.id()), "second lane owner releases its reservation");
      check(traffic.reserve("inbound-outbound", robot.id()) && !traffic.reserve("inbound-rack",
        secondRobot.id()) && traffic.conflictRegionOwner("crossing") == robot.id()
        && traffic.release("inbound-outbound",
        robot.id()) && traffic.reserve("inbound-rack",
        secondRobot.id()) && traffic.release("inbound-rack",
        secondRobot.id()),
        "intersecting lanes require exclusive passage through their shared region");
      traffic.setSpeedZone(TrafficSpeedZone("slow-rack", ["inbound-rack"], 0.1));
      final slowed = traffic.route(inbound.id, outbound.id);
      check(slowed.legs().length == 1
        && slowed.legs()[0].lane.id == "inbound-outbound" && traffic.clearSpeedZone("slow-rack"),
        "a temporary speed cap changes the fastest route and can be cleared");
      check(traffic.reserve("inbound-outbound",
        robot.id()) && !traffic.reserveIntersection(rack.id, robot.id()) && traffic.release("inbound-outbound",
        robot.id()) && traffic.reserveIntersection(rack.id,
        robot.id()) && traffic.releaseIntersection(rack.id,
        robot.id()),
        "individual resource locks reject acquisition that violates global deadlock order");

      for (_ in 0...4) mission.completeCurrentTask();
      check(switch mission.status {
        case Succeeded:
          true;
        case _:
          false;
      }, "mission succeeds after all tasks complete");
      dispatcher.releaseCompleted(mission);
      secondMission.completeCurrentTask();
      check(switch secondMission.status {
        case Succeeded:
          true;
        case _:
          false;
      }, "single-task mission succeeds after its task completes");
      dispatcher.releaseCompleted(secondMission);
      equal(fleet.availableRobotIds().length, 2, "terminal releases return robots to the fleet");
      equal(fleet.assignmentForMission(mission.id), null, "terminal release removes the assignment");

      final thirdRobot = AutomationFakeRobot("forklift-3", robotModel);
      world.attach(thirdRobot);
      fleet.addRobot(thirdRobot.id());
      check(traffic.reserveRoute(route, robot.id(), 1),
        "traffic manager atomically reserves every lane and intermediate junction for a route");
      equal(traffic.owner("inbound-rack"), robot.id(), "route reservation owns its first lane");
      equal(traffic.intersectionOwner(rack.id), robot.id(), "route reservation owns the shared rack junction");
      check(!traffic.reserveRoute(reverseRoute, secondRobot.id(), 5) && !traffic.reserveRoute(reverseRoute,
        thirdRobot.id(),
        10),
        "conflicting route reservations wait without holding partial resources");
      final routeQueue = traffic.waitingForLane("inbound-rack");
      check(routeQueue.length == 2 && routeQueue[0] == thirdRobot.id() && routeQueue[1] == secondRobot.id(),
        "traffic route waiters are ordered by priority and then arrival");
      check(!traffic.releaseRoute(reverseRoute, secondRobot.id()) && traffic.waitingForLane("inbound-rack").length == 1
        && traffic.waitingForLane("inbound-rack")[0] == thirdRobot.id(),
        "cancelling a pending route request removes its waiter without releasing another robot's route");
      check(traffic.releaseRoute(route, robot.id()) && traffic.reserveRoute(reverseRoute, thirdRobot.id(), 10),
        "highest-priority route acquires the complete resource bundle when released");
      check(!traffic.reserveRoute(reverseRoute, secondRobot.id(), 5),
        "lower-priority route remains queued behind an active reservation");
      check(traffic.releaseRoute(reverseRoute,
        thirdRobot.id()) && traffic.reserveRoute(reverseRoute, secondRobot.id(), 5)
        && traffic.releaseRoute(reverseRoute,
        secondRobot.id()),
        "queued route proceeds after the higher-priority robot releases its bundle");
      traffic.blockLane("inbound-rack", "pallet spill");
      check(!traffic.reserveRoute(route, robot.id(), 10)
        && traffic.laneBlockReason("inbound-rack") == "pallet spill" && traffic.reservedLanes(robot.id()).length == 0,
        "blocked lanes reject route acquisition without partial reservations");
      check(traffic.unblockLane("inbound-rack") && traffic.reserveRoute(route, robot.id())
        && traffic.releaseRoute(route,
        robot.id()),
        "clearing a lane block allows a complete route reservation");

      final executableMission = Mission("mission-19",
        "Execute work order",
        [Transport("move-2", inbound.id, outbound.id, payload), Charge("charge-3", charger.id, 0.95)]);
      final executableAssignment:FleetAssignment = dispatcher.dispatch(executableMission)
        ?? throw Exception("Missing executable assignment");
      final skillFactory = ScriptedTaskSkillFactory();
      final executor = MissionExecutor(fleet, executableAssignment, facility, skillFactory);
      executor.start();
      check(switch executor.status {
        case MissionExecutionStatus.Running:
          true;
        case _:
          false;
      }, "mission executor starts the first task skill");
      equal(skillFactory.createdTaskIds.length, 1, "executor creates one skill for the active task");
      check(switch executor.update(0.02) {
        case MissionExecutionStatus.Running:
          true;
        case _:
          false;
      }, "mission executor advances to the next task after skill success");
      equal(executableMission.completedTaskCount(), 1, "skill completion advances mission progress");
      equal(skillFactory.createdTaskIds.length, 2, "executor composes a skill for each mission task");
      check(switch executor.update(0.02) {
        case MissionExecutionStatus.Succeeded:
          true;
        case _:
          false;
      }, "mission executor completes after all task skills succeed");
      check(switch executableMission.status {
        case MissionStatus.Succeeded:
          true;
        case _:
          false;
      }, "skill completion propagates to the mission lifecycle");
      equal(fleet.assignmentForMission(executableMission.id),
        null,
        "mission executor releases its fleet assignment at completion");

      final rejectedMission = Mission("mission-20", "Rejected task", [Charge("charge-4", charger.id, 0.8)]);
      final rejectedAssignment:FleetAssignment = dispatcher.dispatch(rejectedMission)
        ?? throw Exception("Missing rejected assignment");
      final rejectingFactory = ScriptedTaskSkillFactory(true);
      final rejectedExecutor = MissionExecutor(fleet, rejectedAssignment, facility, rejectingFactory);
      rejectedExecutor.start();
      check(switch rejectedExecutor.status {
        case MissionExecutionStatus.Failed(_):
          true;
        case _:
          false;
      }, "skill construction failure terminates the mission");
      check(switch rejectedMission.status {
        case MissionStatus.Failed(_):
          true;
        case _:
          false;
      }, "executor failure propagates to mission status");
      equal(fleet.assignmentForMission(rejectedMission.id), null, "failed mission releases its fleet assignment");

      final cancellableMission = Mission("mission-22",
        "Cancellable order",
        [Charge("charge-5", charger.id, 0.85)]);
      final cancellableAssignment:FleetAssignment = dispatcher.dispatch(cancellableMission)
        ?? throw Exception("Missing cancellable assignment");
      final pendingSkillFactory = ScriptedTaskSkillFactory(false, false);
      final cancellableExecutor = MissionExecutor(fleet, cancellableAssignment, facility, pendingSkillFactory);
      cancellableExecutor.start();
      cancellableExecutor.cancel();
      check(switch cancellableExecutor.status {
        case MissionExecutionStatus.Cancelled:
          true;
        case _:
          false;
      }, "mission executor cancels its active skill and mission");
      check(switch cancellableMission.status {
        case MissionStatus.Cancelled:
          true;
        case _:
          false;
      }, "executor cancellation propagates to mission status");
      final lastSkill = pendingSkillFactory.lastSkill;
      check(lastSkill != null && switch lastSkill.status() {
        case SkillStatus.Cancelled:
          true;
        case _:
          false;
      }, "executor cancellation reaches the active RobotKit skill");
      equal(fleet.assignmentForMission(cancellableMission.id), null, "cancelled mission releases its fleet assignment");

      final transportMission = Mission("mission-21",
        "Drive between stations",
        [Transport("move-3", inbound.id, outbound.id, payload)]);
      final transportAssignment:FleetAssignment = dispatcher.dispatch(transportMission)
        ?? throw Exception("Missing transport assignment");
      final transportExecutor = MissionExecutor(fleet,
        transportAssignment,
        facility,
        FacilityTransportSkillFactory(robotModel, robotDefinition.profile));
      transportExecutor.start();
      check(switch transportExecutor.update(0.02) {
        case MissionExecutionStatus.Succeeded:
          true;
        case _:
          false;
      }, "facility transport task executes through a RobotKit FollowPath skill");
      check(switch transportMission.status {
        case MissionStatus.Succeeded:
          true;
        case _:
          false;
      }, "RobotKit skill completion finishes the facility transport mission");

      testSimulatedMissionReplay(robotModel, robotDefinition.profile);

      world.close();
      worldClosed = true;
      nativeRuntime.dispose();
      println('Materia automation tests passed ($assertions assertions)');
    } catch (error:Exception) {
      if (!worldClosed) world.close();
      nativeRuntime.dispose();
      throw error;
    }
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }

  static function equal<T>(actual:Null<T>, expected:Null<T>, message:String):Void check(actual == expected,
    '$message (expected ${expected}, got ${actual})');

  static function throws(action:() -> Void, message:String):Void {
    var didThrow = false;
    try action() catch (_:Exception) didThrow = true;
    check(didThrow, message);
  }

  static function configuredMobileRobotModel():materia.robot.model.RobotDefinition {
    final model = RobotModel("authored-automation-forklift");
    final profile = materia.robot.profile.RobotProfile();
    final base = model.addLink(Link("base", "link/base"));
    final lift = model.addLink(Link("mast", "link/mast"));
    final leftWheel = model.addLink(Link("left wheel", "link/left-wheel"));
    final rightWheel = model.addLink(Link("right wheel", "link/right-wheel"));
    final liftJoint = model.addJoint(Joint("mast lift", JointType.Prismatic, base, lift, "joint/lift"));
    liftJoint.limits = JointLimits(0.0, 1.0, 1.0, 100.0);
    final leftJoint = model.addJoint(Joint("left wheel joint",
      JointType.Continuous,
      base,
      leftWheel,
      "joint/left-wheel"));
    leftJoint.axis = [0.0, 1.0, 0.0];
    leftJoint.limits = JointLimits(-100.0, 100.0, 100.0, 100.0);
    final rightJoint = model.addJoint(Joint("right wheel joint",
      JointType.Continuous,
      base,
      rightWheel,
      "joint/right-wheel"));
    rightJoint.axis = [0.0, 1.0, 0.0];
    rightJoint.limits = JointLimits(-100.0, 100.0, 100.0, 100.0);
    profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
      "joint/right-wheel", 0.1, 0.5),
      1.0,
      1.0);
    return materia.robot.model.RobotDefinition(model, profile);
  }

  static function testSimulatedMissionReplay(model:RobotModel, profile:materia.robot.profile.RobotProfile):Void {
    final simulationHarness = SimulationHarness(0.01);

    final simulation = simulationHarness.simulation;
    final world = RobotWorld();
    var replayWorld:Null<RobotWorld> = null;
    final recordingPath = '/tmp/materia-automation-${std.process.Environment.id()}-mission.mcap';
    var writer:Null<McapRobotRecording> = null;
    var closed = false;
    try {
      writer = McapRobotRecording(recordingPath, 4 * 1024 * 1024);
      final linkNames = [for (link in model.links) link.name];
      final jointNames = [for (joint in model.joints) joint.name];
      final blueprint = RobotRuntimeCompiler.compile(model, profile);
      final simulationRobot = SimulatedRobot("mission-forklift",
        simulation.addRobot(blueprint),
        "mission forklift",
        linkNames,
        jointNames);
      final liveRobot = RecordingRobot(simulationRobot, writer ?? throw Exception("Missing writer"));
      world.attach(liveRobot);

      final facility = Facility("test-warehouse", "Test warehouse");
      facility.addZone(Zone("floor", "Floor", "map", FloorPolygon.rectangle(10.0, 5.0)));
      final origin = Station("origin", "Origin", "floor", "map", Pose2());
      final destination = Station("destination", "Destination", "floor", "map", Pose2(0.18, 0.0, 0.0));
      facility.addStation(origin);
      facility.addStation(destination);
      facility.addLane(Lane("main-lane",
        origin.id,
        destination.id,
        FloorPath([origin.pose, destination.pose], "map"),
        1.5,
        0.5));

      final fleet = Fleet("test-fleet", world);
      fleet.addRobot(liveRobot.id());
      final dispatcher = Dispatcher(fleet);
      final task = Transport("transport-1", origin.id, destination.id, Payload(100.0, 0.8, 0.6, 0.4, 0.4));
      final mission = Mission("sim-mission", "Simulated station transfer", [task]);
      final assignment:FleetAssignment = dispatcher.dispatch(mission) ?? throw Exception("Missing assignment");
      final liveFactory = MobileTransportSkillFactory(model, profile);
      final trafficRobot = AutomationFakeRobot("traffic-owner", model);
      world.attach(trafficRobot);
      fleet.addRobot(trafficRobot.id());
      final traffic = TrafficManager(facility, fleet);
      final route = FacilityRouter(facility).route(origin.id, destination.id);
      check(traffic.reserveRoute(route, trafficRobot.id()),
        "another fleet robot can hold a transport route before mission execution");
      final executor = MissionExecutor(fleet, assignment, facility, liveFactory, traffic);
      executor.start();
      final waitingNavigation:Navigation = liveFactory.lastNavigation
        ?? throw Exception("Missing waiting navigation");
      check(switch executor.status {
        case MissionExecutionStatus.Running:
          true;
        case _:
          false;
      }
        && switch waitingNavigation.status {
        case materia.robot.navigation.NavigationStatus.Idle:
          true;
        case _:
          false;
      }
        && traffic.owner("main-lane") == trafficRobot.id()
        && traffic.waitingForLane("main-lane").contains(liveRobot.id()),
        "mission waits for an occupied route before starting its transport skill");
      traffic.releaseRoute(route, trafficRobot.id());
      final acquiredStatus = executor.update(0.01);
      check(switch acquiredStatus {
        case MissionExecutionStatus.Running:
          true;
        case _:
          false;
      }
        && traffic.owner("main-lane") == liveRobot.id() && switch waitingNavigation.status {
        case materia.robot.navigation.NavigationStatus.Following:
          true;
        case _:
          false;
      }, "unblocking a lane lets the mission reserve its route before navigation starts");
      var executionStatus = executor.status;
      var ticks = 0;
      while (switch executionStatus {
        case MissionExecutionStatus.Running:
          true;
        case _:
          false;
      }
        && ticks < 300) {
        executionStatus = executor.update(0.01);
        if (switch executionStatus {
          case MissionExecutionStatus.Running:
            true;
          case _:
            false;
        }) {
          simulationHarness.step(Int64.ofInt((ticks + 1) * 10000000));
        }
        ticks++;
      }
      check(switch executionStatus {
        case MissionExecutionStatus.Succeeded:
          true;
        case _:
          false;
      }
        && ticks < 300, "fleet mission drives the simulated robot to its facility destination");
      check(switch mission.status {
        case MissionStatus.Succeeded:
          true;
        case _:
          false;
      }, "simulated skill completion closes the assigned mission");
      equal(traffic.owner("main-lane"), null, "mission completion releases its route reservation");

      check(traffic.reserveRoute(route, trafficRobot.id()),
        "another robot can reserve the route for a pending-mission cancellation check");
      final cancelledMission = Mission("cancelled-transport", "Cancel a queued transport", [task]);
      final cancelledAssignment:FleetAssignment = dispatcher.dispatch(cancelledMission)
        ?? throw Exception("Missing cancelled assignment");
      final cancelledFactory = MobileTransportSkillFactory(model, profile);
      final cancelledExecutor = MissionExecutor(fleet, cancelledAssignment, facility, cancelledFactory, traffic);
      cancelledExecutor.start();
      check(traffic.waitingForLane("main-lane").contains(liveRobot.id()),
        "queued transport records its robot in the route waiter list");
      cancelledExecutor.cancel();
      check(traffic.waitingForLane("main-lane").length == 0
        && traffic.owner("main-lane") == trafficRobot.id() && switch cancelledMission.status {
          case MissionStatus.Cancelled:
            true;
          case _:
            false;
        }, "cancelling a queued mission removes its waiter and preserves the route owner");
      traffic.releaseRoute(route, trafficRobot.id());
      final liveNavigation:Navigation = liveFactory.lastNavigation ?? throw Exception("Missing live navigation");
      final liveEstimateValue:LocalizationState = liveNavigation.localization.state()
        ?? throw Exception("Missing live estimate");
      check(Math.abs(liveEstimateValue.pose.x - destination.pose.x) <= 0.02,
        "mission executor leaves the live odometry at the station goal");
      check(liveRobot.recordingError == null, "recording adapter preserves an error-free live run");

      final liveWriter:McapRobotRecording = writer ?? throw Exception("Missing live writer");
      check(Int64.compare(liveWriter.status().dropped, Int64.ofInt(0)) == 0,
        "MCAP writer has no dropped mission events before shutdown");
      liveWriter.close();
      writer = null;
      final recording = McapRecordingReader.load(recordingPath);
      check(recording.commands.length > 0, "RecordingRobot captures the skill's joint target batches in MCAP");
      check(recording.snapshots.length > 1, "RecordingRobot captures the mission's observation stream in MCAP");
      final replay = ReplayRobot(liveRobot.id(),
        recording,
        RobotDescription(liveRobot.id(), "recorded mission forklift", linkNames, jointNames),
        RobotCapabilities(liveRobot.id(),
        jointNames.length,
        [
          materia.robot.core.JointTargetMode.Position,
          materia.robot.core.JointTargetMode.Velocity,
          materia.robot.core.JointTargetMode.Effort
        ],
        materia.robot.core.ExecutionCapabilities.unavailable(),
        materia.robot.core.TimingCapabilities(false, false,
        materia.trajectory.validation.ValidationGuarantee.Unchecked)));
      replayWorld = RobotWorld();
      replayWorld.attach(replay);
      final replayFleet = Fleet("replay-fleet", replayWorld);
      replayFleet.addRobot(replay.id());
      final replayDispatcher = Dispatcher(replayFleet);
      final replayMission = Mission("replay-mission", "Replay station transfer", [task]);
      final replayAssignment:FleetAssignment = replayDispatcher.dispatch(replayMission)
        ?? throw Exception("Missing replay assignment");
      final replayFactory = MobileTransportSkillFactory(model, profile);
      final replayTraffic = TrafficManager(facility, replayFleet);
      final replayExecutor = MissionExecutor(replayFleet, replayAssignment, facility, replayFactory, replayTraffic);
      replayExecutor.start();
      var replayStatus = replayExecutor.status;
      var replayTicks = 0;
      while (switch replayStatus {
        case MissionExecutionStatus.Running:
          true;
        case _:
          false;
      }
        && replayTicks < 300) {
        replayStatus = replayExecutor.update(0.01);
        replayTicks++;
        if (switch replayStatus {
          case MissionExecutionStatus.Running:
            true;
          case _:
            false;
        }) {
          if (!replay.advance()) break;
        }
      }
      check(switch replayStatus {
        case MissionExecutionStatus.Succeeded:
          true;
        case _:
          false;
      }
        && replayTicks < 300, "the recorded facility mission succeeds through ReplayRobot");
      equal(replayTraffic.owner("main-lane"), null, "replayed mission releases its route reservation");
      check(replay.generatedCommands.commands.length > 0,
        "ReplayRobot captures commands generated by the same task skill factory");
      check(replay.generatedCommands.commands.length == recording.commands.length,
        "replayed mission emits the same number of target batches as the MCAP run");
      var commandsMatch = replay.generatedCommands.commands.length == recording.commands.length;
      for (commandIndex in 0...recording.commands.length) {
        switch recording.commands[commandIndex] {
          case JointTargets(sourceTargets, _):
            switch replay.generatedCommands.commands[commandIndex] {
              case JointTargets(replayTargets, _):
                if (sourceTargets.length != replayTargets.length) commandsMatch = false;
                else for (targetIndex in 0...sourceTargets.length) {
                  final sourceTarget = sourceTargets[targetIndex];
                  final replayTarget = replayTargets[targetIndex];
                  if (sourceTarget.joint != replayTarget.joint
                    || '${sourceTarget.mode}' != '${replayTarget.mode}'
                    || Math.abs(sourceTarget.target - replayTarget.target) > 1e-9) {
                    commandsMatch = false;
                  }
                }
              case _:
                commandsMatch = false;
            }
          case _:
            commandsMatch = false;
        }
      }
      check(commandsMatch, "MCAP skill commands replay with the same joint targets and values");
      final replayNavigation:Navigation = replayFactory.lastNavigation
        ?? throw Exception("Missing replay navigation");
      final replayEstimateValue:LocalizationState = replayNavigation.localization.state()
        ?? throw Exception("Missing replay estimate");
      check(Math.abs(replayEstimateValue.pose.x - destination.pose.x) <= 0.02,
        "replayed mission reaches the same facility station pose");

      replayWorld.close();
      replayWorld = null;
      world.close();
      simulationHarness.dispose();
      cleanupRecording(recordingPath);
      closed = true;
    } catch (error:Exception) {
      replayWorld?.close();
      world.close();
      if (!closed) simulationHarness.dispose();
      if (writer != null) {
        try cast(writer, McapRobotRecording).close() catch (_:Exception) {}
      }
      cleanupRecording(recordingPath);
      throw error;
    }
  }

  static function cleanupRecording(path:String):Void {
    for (suffix in ["", ".incomplete", ".incomplete.status"]) {
      final candidate = path + suffix;
      if (std.fs.Files.metadata(candidate).isOk()) std.fs.Files.delete(candidate).unwrap();
    }
  }
}

private class AutomationFakeRobot implements Robot {
  final logicalId:RobotId;
  final descriptionValue:RobotDescription;
  final capabilitiesValue:RobotCapabilities;
  final snapshotValue:RobotSnapshot;
  var changeListener:Null<(RobotId) -> Void> = null;

  public function new(id:RobotId, model:RobotModel) {
    logicalId = id;
    final links = [for (link in model.links) link.name];
    final joints = [for (joint in model.joints) joint.name];
    descriptionValue = RobotDescription(logicalId, model.name, links, joints);
    capabilitiesValue = RobotCapabilities(logicalId,
      joints.length,
      [
        materia.robot.core.JointTargetMode.Position,
        materia.robot.core.JointTargetMode.Velocity,
        materia.robot.core.JointTargetMode.Effort
      ],
      materia.robot.core.ExecutionCapabilities.unavailable(),
      materia.robot.core.TimingCapabilities(false, false, materia.trajectory.validation.ValidationGuarantee.Unchecked));
    snapshotValue = RobotSnapshot(logicalId, Int64.ofInt(0), Int64.ofInt(0), {
      positions: [for (_ in joints) 0.0],
      velocities: [for (_ in joints) 0.0],
      efforts: [for (_ in joints) 0.0]
    }, 0, 0);
  }
  public function id():RobotId return logicalId;
  public function status():RobotStatus return Ready;
  public function description():RobotDescription return descriptionValue;
  public function capabilities():RobotCapabilities return capabilitiesValue;
  public function snapshot():RobotSnapshot return snapshotValue;
  public function streams():materia.robot.streams.SensorStreams return materia.robot.streams.SensorStreams();
  public function events(afterOrdinal:Int64, max:Int):Array<materia.robot.core.RobotEvent> return [];
  public function fault():Null<RobotFault> return null;
  public function submit(command:RobotCommand):Void {}
  public function stop(mode:StopMode):Void {}
  public function resetSafety():Void {}
  public function setChangeListener(listener:Null<(RobotId) -> Void>):Void changeListener = listener;
  public function close():Void changeListener = null;
}

private class ScriptedTaskSkillFactory implements TaskSkillFactory {
  public final createdTaskIds:Array<String> = [];
  public private(set) var lastSkill:Null<ScriptedTaskSkill> = null;

  public function new(final rejectCreation:Bool = false, final finishOnUpdate:Bool = true) {}

  public function create(task:Task, robot:Robot, facility:Facility):Skill {
    if (rejectCreation) throw "no configured skill for task";
    createdTaskIds.push(task.id);
    lastSkill = ScriptedTaskSkill(finishOnUpdate);
    return lastSkill;
  }
}

private class ScriptedTaskSkill implements Skill {
  final finishOnUpdate:Bool;
  var currentStatus:SkillStatus = Idle;

  public function new(finishOnUpdate:Bool) this.finishOnUpdate = finishOnUpdate;
  public function start():Void currentStatus = Running;
  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (finishOnUpdate && switch currentStatus {
      case Running:
        true;
      case _:
        false;
    }) {
      currentStatus = Succeeded;
    }
    return currentStatus;
  }
  public function cancel():Void {
    if (switch currentStatus {
      case Running:
        true;
      case _:
        false;
    }) {
      currentStatus = Cancelled;
    }
  }
  public function status():SkillStatus return currentStatus;
  public function result():Null<SkillResult> return null;
}

private class FacilityTransportSkillFactory implements TaskSkillFactory {

  public function new(final model:RobotModel, final profile:materia.robot.profile.RobotProfile) {}

  public function create(task:Task, robot:Robot, facility:Facility):Skill {
    return switch task.kind {
      case TaskKind.Transport:
        final transport = cast(task, Transport);
        final pickup:Station = facility.station(transport.pickupStationId) ?? throw Exception("Missing pickup");
        final destination:Station = facility.station(transport.destinationStationId)
          ?? throw Exception("Missing destination");
        if (pickup == null || destination == null) throw "transport task references an unknown facility station";
        final base = MobileBase.fromRobot(robot, model, profile);
        final localization = FixedPoseLocalization(destination.pose);
        final navigation = Navigation(base, localization, 0.2, 0.2, 0.8);
        final route = FacilityRouter(facility).route(pickup.id, destination.id);
        FollowPath(navigation,
          FacilityNavigation.path(route),
          NavigationGoal(destination.pose, destination.frameId),
          FacilityNavigation.speedLimits(route));
      case _:
        throw 'unsupported task kind ${task.kind}';
    }
  }
}

private class FixedPoseLocalization implements Localization {
  final pose:Pose2;
  var currentState:Null<LocalizationState> = null;

  public function new(pose:Pose2) this.pose = pose;

  public function update(snapshot:RobotSnapshot):LocalizationState {
    currentState = LocalizationState(snapshot.sourceSequence, pose, "map", "base", PoseCovariance2.zero(),
      LocalizationQuality.Good, {
        sourceTimestampNs: snapshot.sourceTimestampNs,
        receivedTimestampNs: snapshot.receivedTimestampNs,
        sourceClockId: snapshot.sourceClockId,
        receivedClockId: snapshot.receivedClockId
      });
    return currentState;
  }

  public function state():Null<LocalizationState> return currentState;
  public function reset(?pose:Pose2):Void currentState = null;
}

private class MobileTransportSkillFactory implements TaskSkillFactory {
  public private(set) var lastNavigation:Null<Navigation> = null;

  public function new(final model:RobotModel, final profile:materia.robot.profile.RobotProfile) {}

  public function create(task:Task, robot:Robot, facility:Facility):Skill {
    return switch task.kind {
      case TaskKind.Transport:
        final transport = cast(task, Transport);
        final pickup:Station = facility.station(transport.pickupStationId) ?? throw Exception("Missing pickup");
        final destination:Station = facility.station(transport.destinationStationId)
          ?? throw Exception("Missing destination");
        if (pickup == null || destination == null) throw "transport task references an unknown facility station";
        final base = MobileBase.fromRobot(robot, model, profile);
        final localization = WheelOdometryLocalization(base, destination.frameId);
        final navigation = Navigation(base, localization, 0.2, 0.2, 0.8);
        lastNavigation = navigation;
        final route = FacilityRouter(facility).route(pickup.id, destination.id);
        FollowPath(navigation,
          FacilityNavigation.path(route),
          NavigationGoal(destination.pose, destination.frameId, 0.02, 0.1),
          FacilityNavigation.speedLimits(route));
      case _:
        throw 'unsupported task kind ${task.kind}';
    }
  }
}
