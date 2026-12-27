package processkit.screwdriving.skill;

import processkit.screwdriving.FasteningRunReport;
import robotkit.skill.Skill;

/** Measured execution and an explicitly skipped final pass expose the same reporting boundary. */
interface FasteningExecution extends Skill {
  function runReport():FasteningRunReport;
}
