package materia.machine.ui;

import app.headless.MachineJobs;

/** Machine artifacts always include the job decoder. Older test hosts may still call register. */
typedef ProcessJobDecoder = MachineJobs;
