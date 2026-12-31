package materia.machine.sim.ui;

import materia.machine.sim.runtime.RuntimePresentationSnapshot;
import materia.machine.sim.ui.SensorPanel.SensorPresentationSnapshot;
import materia.sim.ui.PlaybackRuntime.PlaybackFrame;

/** A runtime presentation frame as the telemetry and sensor panels read it. */
class ApplicationPresentationSnapshot extends RuntimePresentationSnapshot implements PlaybackFrame implements SensorPresentationSnapshot {}
