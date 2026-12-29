package materia.robot.skill;

/** Terminal skill outcome returned for application logging and orchestration. */
class SkillResult {

  public function new(public final status:SkillStatus, public final message:String) {
    if (status == null || message == null) throw "Skill result requires a status and message";
  }
}
