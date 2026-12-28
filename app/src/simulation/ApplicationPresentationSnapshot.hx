package app.simulation;

import simkit.runtime.RuntimePresentationSnapshot;
import simkit.ui.SensorPanel.SensorPresentationSnapshot;
import simkit.ui.SimulationControlSurface.SimulationFrameSummary;

/** A runtime presentation frame as the telemetry and sensor panels read it. */
class ApplicationPresentationSnapshot extends RuntimePresentationSnapshot implements SimulationFrameSummary implements SensorPresentationSnapshot {}
