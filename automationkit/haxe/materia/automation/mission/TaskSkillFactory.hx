package materia.automation.mission;

import materia.automation.facility.Facility;
import materia.automation.task.Task;
import robotkit.core.Robot;
import robotkit.skill.Skill;

/** Explicit application adapter from facility task data to configured RobotKit skills. */
interface TaskSkillFactory {
  function create(task:Task, robot:Robot, facility:Facility):Skill;
}
