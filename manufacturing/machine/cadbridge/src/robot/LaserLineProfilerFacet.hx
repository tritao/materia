package materia.cadbridge.robot;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;
import materia.project.SceneArtifact.SceneArtifactLaser;
import materia.sensor.laser.LaserCalibration;

/** Hardware optical calibration and capture timing at a CAD camera connector. */
class LaserLineProfilerFacet implements ComponentFacet {

  public function new(public final cameraConnector:String, public final calibration:LaserCalibration,
      public final rateHz:Float,
      public final deliveryLatencySeconds:Float) {
    if (cameraConnector == null || cameraConnector == "" || calibration == null || !Math.isFinite(rateHz)
      || rateHz <= 0 || !Math.isFinite(deliveryLatencySeconds) || deliveryLatencySeconds < 0) {
      throw "Laser profiler needs a connector, calibration, rate and delivery latency";
    }
  }

  public function check(component:MachineComponent):Void component.connector(cameraConnector);

  public function describe():String
    return 'laser profiler $cameraConnector ${calibration.width}x${calibration.height} $rateHz Hz';

  public function configuration():SceneArtifactLaser {
    final c = calibration;
    return {
      width: c.width,
      height: c.height,
      fovY: c.fovY,
      nearMeters: c.nearMeters,
      farMeters: c.farMeters,
      sheetNormal: [c.normal.x, c.normal.y, c.normal.z],
      sheetOffsetMeters: c.offsetMeters,
      transverseAxis: [c.axis.x, c.axis.y, c.axis.z],
      maxSurfaceStepMeters: c.maxSurfaceStepMeters,
      deliveryLatencySeconds: deliveryLatencySeconds
    };
  }

  public static function of(component:MachineComponent):Null<LaserLineProfilerFacet> {
    for (facet in component.facets()) {
      if (facet is LaserLineProfilerFacet) return facet;
    }
    return null;
  }
}
