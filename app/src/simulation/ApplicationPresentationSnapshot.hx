package app.simulation;

import machinekit.process.pressbrake.SheetStockPresentation;
import machinekit.ui.SensorPanel.SensorPresentationSnapshot;
import machinekit.ui.SimulationControlSurface.SimulationFrameSummary;

import app.simulation.ApplicationSimulation.SimulationPoseVisual;
import app.simulation.ApplicationSimulation.SimulationRobotVisual;
import nativekit.sim.SimulationFidelity;
import robotkit.core.SensorFrame;
import robotkit.simulation.SimulationPresentationSnapshot;

/** Optional presentation epoch, sheet overlays, and kinematic clock override for `ApplicationPresentationSnapshot`. */
typedef PresentationSnapshotOptions = {
  ?presentationEpoch:Int,
  ?sheets:Array<SheetStockPresentation>,
  ?geometryTime:Float,
  ?geometryRevision:Int
}

/** Physics poses and robot stream observations captured together for one UI frame. */
class ApplicationPresentationSnapshot implements SimulationFrameSummary implements SensorPresentationSnapshot {
  public final revision:Int;
  public final fidelity:SimulationFidelity;
  public final simulationTime:Float;
  public final sheets:Array<SheetStockPresentation>;

  public function new(nativeSnapshot:Null<SimulationPresentationSnapshot>,
      public final robots:Array<SimulationRobotVisual>,
      public final environment:Array<SimulationPoseVisual>,
      actual:SimulationFidelity,
      ?options:PresentationSnapshotOptions) {
    final presentationEpoch = options?.presentationEpoch ?? 0;
    this.fidelity = actual;
    this.revision = options?.geometryRevision ?? (if (nativeSnapshot
      == null) 0 else std.Int64.toInt(nativeSnapshot.stepIndex)) + presentationEpoch * 1000000;
    this.simulationTime = options?.geometryTime ?? (if (nativeSnapshot == null) 0.0 else nativeSnapshot.simulationTime);
    this.sheets = options?.sheets ?? [];
    nativeSnapshot?.dispose();
  }

  public function sensorFrame(robotId:Null<String>, sensorId:String):Null<SensorFrame> {
    for (robot in robots) {
      if (robotId == null || robot.id == robotId) {
        for (frame in robot.sensors) {
          if (frame.sensorId == sensorId) return frame;
        }
      }
    }
    return null;
  }
}
