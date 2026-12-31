package materia.machine.ui;

import materia.machine.artifacts.MachineJobs;

/** Machine artifacts always include the job decoder. Older test hosts may still call register. */
typedef ProcessJobDecoder = MachineJobs;
