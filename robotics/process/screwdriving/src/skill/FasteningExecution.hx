package materia.process.screwdriving.skill;

import materia.process.screwdriving.FasteningRunReport;
import materia.robot.skill.Skill;

/** Measured execution and an explicitly skipped final pass expose the same reporting boundary. */
interface FasteningExecution extends Skill {
  function runReport():FasteningRunReport;
}
