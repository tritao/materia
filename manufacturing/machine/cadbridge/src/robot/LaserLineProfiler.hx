package materia.cadbridge.robot;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartRecordings;
import materia.machine.component.ProcurementIntent;
import materia.sensor.laser.LaserCalibration;
import materia.sensor.laser.LaserProfile.LaserPoint;

/** Camera window at the origin, near the housing edge; +X forward, +Z up. */
class LaserLineProfiler extends MachineComponent {
  public static inline final LENGTH:Float = 25;
  public static inline final WIDTH:Float = 25;
  public static inline final HEIGHT:Float = 40;
  public static inline final MASS:Float = 0.15;
  /** Window centre inset from the housing's -Y edge, millimetres. */
  public static inline final WINDOW_INSET:Float = 3;
  /** Installation clearance between the central optical ray and the gas nozzle, millimetres. */
  public static inline final OPTICAL_CLEARANCE:Float = 3;

  public function new(?calibration:LaserCalibration) {
    super(calibration == null ? "LASER-PROFILER-256X64" : 'LASER-PROFILER-${calibration.width}X${calibration.height}',
      "Calibrated laser line profiler", "aluminium 6061", true);
    addFacet(ProcurementIntent(Buy(null, null, null)));
    addConnector("mount", Mount, AssemblyFrames.identity());
    addConnector("camera", Mount, AssemblyFrames.identity());
    final optical = calibration ?? LaserCalibration(256, 64, 0.4, 0.02, 0.25, {
      normal: LaserPoint(0, 0, 1),
      offsetMeters: 0,
      axis: LaserPoint(0, -1, 0),
      maxSurfaceStepMeters: 0.01
    });
    addFacet(LaserLineProfilerFacet("camera", optical, 50, 0.02));
    declareMass(MASS, Vector(-LENGTH / 2, WIDTH / 2 - WINDOW_INSET, 0));
  }

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part return housing();

  public static function housing():Part
    return PartRecordings.evaluate(b -> b.label(b.boxBetween(-LENGTH, 0, -WINDOW_INSET, WIDTH - WINDOW_INSET,
      -HEIGHT / 2, HEIGHT / 2), "housing"));
}
