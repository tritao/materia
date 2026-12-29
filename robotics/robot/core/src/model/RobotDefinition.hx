package materia.robot.model;

import materia.robot.profile.RobotProfile;

/** A mechanical model and its separately authored interpretation, passed together by consumers. */
class RobotDefinition {
  public function new(public final model:RobotModel, public final profile:RobotProfile) {
    if (model == null || profile == null) throw "Robot definition requires a model and profile";
  }
}
