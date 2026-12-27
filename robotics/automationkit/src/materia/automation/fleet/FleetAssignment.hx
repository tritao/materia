package materia.automation.fleet;

import materia.automation.mission.Mission;

/** One mission reservation on one RobotWorld member. */
class FleetAssignment {

  public function new(public final robotId:String, public final mission:Mission) {}
}
