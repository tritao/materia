package materia.robot.skill;

/** Shared lifecycle state for a composable robot skill. */
enum SkillStatus implements Equatable {
  Idle;
  Running;
  Succeeded;
  Cancelled;
  Failed(message:String);
}
