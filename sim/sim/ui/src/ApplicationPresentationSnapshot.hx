package materia.sim.ui;

import materia.machine.sim.runtime.RuntimePresentationSnapshot;
import materia.sim.ui.SensorPanel.SensorPresentationSnapshot;
import materia.sim.ui.SimulationControlSurface.SimulationFrameSummary;

/** A runtime presentation frame as the telemetry and sensor panels read it. */
class ApplicationPresentationSnapshot extends RuntimePresentationSnapshot implements SimulationFrameSummary implements SensorPresentationSnapshot {}
