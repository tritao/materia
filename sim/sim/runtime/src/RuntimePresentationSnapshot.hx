package materia.sim.runtime;

import materia.robot.core.SensorFrame;
import materia.robot.simulation.SimulationPresentationSnapshot;
import materia.scene.GeometryData;
import materia.scene.ScenePoseOverride;
import materia.sim.SimulationFidelity;

/** Complete object geometry for one captured frame; later captures never mutate these meshes. */
class GeometryOverlay {
  public final meshes:Array<GeometryData>;

  public function new(public final id:String, meshes:Array<GeometryData>) {
    this.meshes = meshes.copy();
  }
}

typedef SimulationRobotVisual = {
  var id:String;
  var position:Array<Float>;
  var rotation:Array<Float>;
  var sensors:Array<SensorFrame>;
  var links:Array<SimulationPoseVisual>;
}

typedef SimulationPoseVisual = ScenePoseOverride;

/** Optional presentation epoch, geometry overlays, and kinematic clock override for `RuntimePresentationSnapshot`. */
typedef PresentationSnapshotOptions = {
  ?presentationEpoch:Int,
  ?overlays:Array<GeometryOverlay>,
  ?geometryTime:Float,
  ?geometryRevision:Int
}

/** Opaque physics snapshot wrapper so consumers of `RuntimePresentationSnapshot` do not import `materia.robot.simulation`. */
final class RuntimePhysicsFrame {
  public function new(public final snapshot:Null<SimulationPresentationSnapshot>) {}
}

/** Physics poses and robot stream observations captured together for one UI frame. */
class RuntimePresentationSnapshot {
  public final revision:Int;
  public final fidelity:SimulationFidelity;
  public final simulationTime:Float;
  public final overlays:Array<GeometryOverlay>;
  /** Compatibility view for physical sheet playback clients. */
  public var sheets:Array<GeometryOverlay> {
    get return overlays;
  }

  public function new(nativeFrame:Null<RuntimePhysicsFrame>,
      public final robots:Array<SimulationRobotVisual>,
      public final environment:Array<SimulationPoseVisual>,
      actual:SimulationFidelity,
      ?options:PresentationSnapshotOptions) {
    final nativeSnapshot = nativeFrame?.snapshot;
    final presentationEpoch = options?.presentationEpoch ?? 0;
    this.fidelity = actual;
    this.revision = options?.geometryRevision ?? (if (nativeSnapshot
      == null) 0 else std.Int64.toInt(nativeSnapshot.stepIndex)) + presentationEpoch * 1000000;
    this.simulationTime = options?.geometryTime ?? (if (nativeSnapshot == null) 0.0 else nativeSnapshot.simulationTime);
    this.overlays = options?.overlays ?? [];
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
