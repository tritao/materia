package machinekit.sensing;

import machinekit.component.ComponentFacet;
import machinekit.component.MachineComponent;
import materia.project.SceneArtifact.SceneArtifactLaser;
import sensorkit.LaserCalibration;

/** Hardware optical calibration and capture timing at a CAD camera connector. */
class LaserLineProfilerFacet implements ComponentFacet {
  public final cameraConnector:String;
  public final calibration:LaserCalibration;
  public final rateHz:Float;
  public final deliveryLatencySeconds:Float;

  public function new(cameraConnector:String, calibration:LaserCalibration, rateHz:Float,
      deliveryLatencySeconds:Float) {
    if (cameraConnector == null || cameraConnector.length == 0 || calibration == null || !Math.isFinite(rateHz)
      || rateHz <= 0 || !Math.isFinite(deliveryLatencySeconds) || deliveryLatencySeconds < 0)
      throw "Laser profiler needs a connector, calibration, rate and delivery latency";
    this.cameraConnector = cameraConnector;
    this.calibration = calibration;
    this.rateHz = rateHz;
    this.deliveryLatencySeconds = deliveryLatencySeconds;
  }

  public function check(component:MachineComponent):Void component.connector(cameraConnector);

  public function describe():String
    return 'laser profiler $cameraConnector ${calibration.width}x${calibration.height} $rateHz Hz';

  public function configuration():SceneArtifactLaser {
    var c = calibration;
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
    for (facet in component.facets()) if ((facet is LaserLineProfilerFacet)) return cast(facet, LaserLineProfilerFacet);
    return null;
  }
}
