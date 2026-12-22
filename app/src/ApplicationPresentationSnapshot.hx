package app;

import app.ApplicationSimulation.SimulationPoseVisual;
import app.ApplicationSimulation.SimulationRobotVisual;
import nativekit.sim.SimulationFidelity;
import robotkit.simulation.SimulationPresentationSnapshot;

/** Physics poses and robot stream observations captured together for one UI frame. */
class ApplicationPresentationSnapshot {
  public final revision:Int;
  public final fidelity:SimulationFidelity;
  public final simulationTime:Float;
  public final robots:Array<SimulationRobotVisual>;
  public final environment:Array<SimulationPoseVisual>;
  public final sheets:Array<SheetStockPresentation>;

  public function new(nativeSnapshot:Null<SimulationPresentationSnapshot>,
      robots:Array<SimulationRobotVisual>,
      environment:Array<SimulationPoseVisual>,
      actual:SimulationFidelity,
      presentationEpoch:Int = 0,
      ?sheets:Array<SheetStockPresentation>,
      ?geometryTime:Float,
      ?geometryRevision:Int) {
    this.fidelity = actual;
    this.revision = geometryRevision != null ? geometryRevision : (nativeSnapshot
      == null ? 0 : std.Int64.toInt(nativeSnapshot.stepIndex)) + presentationEpoch * 1000000;
    this.simulationTime = geometryTime != null ? geometryTime
      : nativeSnapshot == null ? 0.0 : nativeSnapshot.simulationTime;
    this.robots = robots;
    this.environment = environment;
    this.sheets = sheets == null ? [] : sheets;
    if (nativeSnapshot != null) nativeSnapshot.dispose();
  }
}
