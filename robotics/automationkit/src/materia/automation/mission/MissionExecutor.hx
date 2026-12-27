package materia.automation.mission;

import materia.automation.facility.Facility;
import materia.automation.facility.FacilityRoute;
import materia.automation.facility.FacilityRouter;
import materia.automation.fleet.Fleet;
import materia.automation.fleet.FleetAssignment;
import materia.automation.fleet.TrafficManager;
import materia.automation.mission.MissionExecutionStatus;
import materia.automation.task.TaskKind;
import materia.automation.task.Transport;
import robotkit.core.Robot;
import robotkit.skill.Skill;
import robotkit.skill.SkillStatus;

/** Advances one assigned mission by composing its ordered tasks from RobotKit skills. */
class MissionExecutor {
  public final fleet:Fleet;
  public final assignment:FleetAssignment;
  public final facility:Facility;
  public final skillFactory:TaskSkillFactory;
  public final trafficManager:Null<TrafficManager>;
  public final trafficPriority:Int;
  public private(set) var status:MissionExecutionStatus = Idle;
  public private(set) var currentSkill:Null<Skill> = null;

  var hasStarted = false;
  var currentSkillStarted = false;
  var currentTrafficRoute:Null<FacilityRoute> = null;

  public function new(fleet:Fleet,
      assignment:FleetAssignment,
      facility:Facility,
      skillFactory:TaskSkillFactory,
      ?trafficManager:TrafficManager,
      trafficPriority:Int = 0) {
    if (fleet == null || assignment == null || facility == null
      || skillFactory == null) {
      throw "MissionExecutor requires a fleet assignment, facility, and task skill factory";
    }
    if (fleet.assignmentForMission(assignment.mission.id)
      != assignment) {
      throw "MissionExecutor assignment is not active in the supplied fleet";
    }
    if (trafficManager != null && (trafficManager.fleet != fleet || trafficManager.facility
      != facility)) {
      throw "MissionExecutor traffic manager must use the same fleet and facility";
    }
    this.fleet = fleet;
    this.assignment = assignment;
    this.facility = facility;
    this.skillFactory = skillFactory;
    this.trafficManager = trafficManager;
    this.trafficPriority = trafficPriority;
  }

  public function start():Void {
    if (hasStarted) throw "MissionExecutor can only be started once";
    hasStarted = true;
    if (!(switch (assignment.mission.status) {
      case MissionStatus.Running: true;
      default: false;
    })) {
      fail("assigned mission is not running");
      return;
    }
    status = Running;
    startCurrentTask();
  }

  /** Advances the current skill with the latest snapshot from its assigned robot. */
  public function update(durationSeconds:Float):MissionExecutionStatus {
    if (!(switch (status) {
      case Running: true;
      default: false;
    })) {
      return status;
    }
    if (!Math.isFinite(durationSeconds)
      || durationSeconds <= 0.0) {
      return fail("mission update duration must be finite and positive");
    }
    var robotValue = assignedRobot();
    if (robotValue == null) return fail("assigned robot is no longer attached to RobotWorld");
    var activeSkill = currentSkill;
    if (activeSkill == null) return fail("mission has no skill for its current task");
    var robot:Robot = robotValue;
    if (!currentSkillStarted) {
      if (!startCurrentSkillIfReserved()) {
        if (!(switch (status) {
          case Running: true;
          default: false;
        })) {
          return status;
        }
        return status;
      }
    }
    var skill:Skill = activeSkill;
    var skillStatus:SkillStatus;
    try skillStatus = skill.update(robot.snapshot(),
      durationSeconds) catch (error:Exception) return fail('$error');

    switch skillStatus {
      case Running:
      case Succeeded:
        releaseCurrentTrafficRoute();
        try assignment.mission.completeCurrentTask() catch (error:Exception) return fail('$error');
        if (assignment.mission.isTerminal()) {
          status = Succeeded;
          fleet.release(assignment.mission.id);
        } else {
          currentSkill = null;
          startCurrentTask();
        }
      case Failed(message):
        fail(message);
      case Cancelled:
        releaseCurrentTrafficRoute();
        assignment.mission.cancel();
        currentSkill = null;
        currentSkillStarted = false;
        status = Cancelled;
        fleet.release(assignment.mission.id);
      case Idle:
        fail("task skill returned to idle");
    }
    return status;
  }

  public function cancel():Void {
    if (!(switch (status) {
      case Running: true;
      default: false;
    })) {
      return;
    }
    if (currentSkill != null) {
      try currentSkill.cancel() catch (_:Exception) {}
    }
    releaseCurrentTrafficRoute();
    if (!assignment.mission.isTerminal()) assignment.mission.cancel();
    currentSkill = null;
    currentSkillStarted = false;
    status = Cancelled;
    fleet.release(assignment.mission.id);
  }

  function startCurrentTask():Void {
    if (!(switch (status) {
      case Running: true;
      default: false;
    })) {
      return;
    }
    currentSkillStarted = false;
    currentTrafficRoute = null;
    var taskValue = assignment.mission.currentTask();
    if (taskValue == null) {
      fail("running mission has no current task");
      return;
    }
    var task:materia.automation.task.Task = taskValue;
    var robotValue = assignedRobot();
    if (robotValue == null) {
      fail("assigned robot is no longer attached to RobotWorld");
      return;
    }
    var robot:Robot = robotValue;
    try {
      currentSkill = skillFactory.create(task, robot, facility);
      if (currentSkill == null) {
        fail('task skill factory returned null for "${task.id}"');
        return;
      }
      currentTrafficRoute = routeFor(task);
      startCurrentSkillIfReserved();
    } catch (error:Exception) {
      fail('could not start task "${task.id}": ${error}');
    }
  }

  function routeFor(task:materia.automation.task.Task):Null<FacilityRoute> {
    if (trafficManager == null) return null;
    return switch task.kind {
      case TaskKind.Transport:
        var transport = task as? Transport ?? throw new Exception("Transport task must be a Transport");
        new FacilityRouter(facility).route(transport.pickupStationId, transport.destinationStationId);
      case _:
        null;
    };
  }

  /** Starts the task only after its complete route reservation is available. */
  function startCurrentSkillIfReserved():Bool {
    if (currentSkillStarted) return true;
    var route = currentTrafficRoute;
    if (route != null) {
      var manager = trafficManager;
      if (manager == null) {
        fail("mission has a traffic route without a traffic manager");
        return false;
      }
      try {
        if (!manager.reserveRoute(route, assignment.robotId, trafficPriority)) return false;
      } catch (error:Exception) {
        fail('could not reserve facility route: ${error}');
        return false;
      }
    }
    var skill = currentSkill;
    if (skill == null) {
      fail("mission has no skill for its current task");
      return false;
    }
    try skill.start() catch (error:Exception) {
      fail('could not start task skill: ${error}');
      return false;
    }
    currentSkillStarted = true;
    return true;
  }

  function releaseCurrentTrafficRoute():Void {
    var route = currentTrafficRoute, manager = trafficManager;
    if (route != null && manager != null) {
      manager.releaseRoute(route, assignment.robotId);
    }
    currentTrafficRoute = null;
  }

  function assignedRobot():Null<Robot> {
    if (!fleet.containsRobot(assignment.robotId)) return null;
    return fleet.world.robot(assignment.robotId);
  }

  function fail(message:String):MissionExecutionStatus {
    if (currentSkill != null) {
      try currentSkill.cancel() catch (_:Exception) {}
    }
    releaseCurrentTrafficRoute();
    if (!assignment.mission.isTerminal()) {
      switch assignment.mission.status {
        case MissionStatus.Running:
          assignment.mission.fail(message);
        case MissionStatus.Pending:
          assignment.mission.cancel();
        case _:
          // The mission reached a terminal state outside this executor.
      }
    }
    currentSkill = null;
    currentSkillStarted = false;
    status = Failed(message);
    fleet.release(assignment.mission.id);
    return status;
  }
}
