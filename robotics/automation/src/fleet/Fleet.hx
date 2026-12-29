package materia.automation.fleet;

import materia.automation.mission.Mission;
import materia.robot.core.RobotStatus;
import materia.robot.world.RobotWorld;

/** Fleet roster and mission reservations composed over a live RobotWorld. */
class Fleet {
  final memberIds = Map<String, Bool>();
  final assignmentsByMission = Map<String, FleetAssignment>();
  final missionByRobot = Map<String, String>();

  public function new(public final id:String, public final world:RobotWorld) {
    if (id == null || id == "" || world == null) throw "Fleet requires an ID and RobotWorld";
  }

  public function addRobot(robotId:String):Void {
    if (robotId == null || memberIds.exists(robotId)) throw "Fleet robot ID is missing or duplicated";
    if (world.robot(robotId) == null) throw 'Robot "$robotId" is not attached to RobotWorld';
    memberIds.set(robotId, true);
  }

  public function removeRobot(robotId:String):Void {
    if (!memberIds.exists(robotId)) return;
    if (missionByRobot.exists(robotId)) throw "Cannot remove a robot with an active mission";
    memberIds.remove(robotId);
  }

  public function containsRobot(robotId:String):Bool return memberIds.exists(robotId);

  public function robotIds():Array<String> {
    final result = [for (id in memberIds.keys()) id];
    std.Comparison.sort(result);
    return result;
  }

  public function availableRobotIds():Array<String> {
    final result:Array<String> = [];
    for (robotId in robotIds()) {
      if (missionByRobot.exists(robotId)) continue;
      final robot = world.robot(robotId);
      if (robot != null && robot.status() == RobotStatus.Ready) result.push(robotId);
    }
    return result;
  }

  public function assignmentForRobot(robotId:String):Null<FleetAssignment> {
    final missionId = missionByRobot.get(robotId);
    return missionId == null ? null : assignmentsByMission.get(missionId);
  }

  public function assignmentForMission(missionId:String):Null<FleetAssignment> return assignmentsByMission.get(missionId);

  public function assign(robotId:String, mission:Mission):FleetAssignment {
    if (mission == null || !(switch (mission.status) {
      case Pending: true;
      default: false;
    })) {
      throw "Only a pending mission can be assigned";
    }
    if (!memberIds.exists(robotId)) throw 'Robot "$robotId" is not in fleet "$id"';
    if (assignmentsByMission.exists(mission.id)) throw "Mission already has a fleet assignment";
    if (missionByRobot.exists(robotId)) throw 'Robot "$robotId" already has an active mission';
    final robot = world.robot(robotId);
    if (robot == null || robot.status() != RobotStatus.Ready) throw 'Robot "$robotId" is not ready';
    final assignment = FleetAssignment(robotId, mission);
    assignmentsByMission.set(mission.id, assignment);
    missionByRobot.set(robotId, mission.id);
    mission.start();
    return assignment;
  }

  public function release(missionId:String):Void {
    final assignment = assignmentsByMission.get(missionId);
    if (assignment == null) return;
    if (!assignment.mission.isTerminal()) throw "Mission must be terminal before its robot is released";
    assignmentsByMission.remove(missionId);
    missionByRobot.remove(assignment.robotId);
  }
}
