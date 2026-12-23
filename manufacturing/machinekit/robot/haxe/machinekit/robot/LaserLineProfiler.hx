package machinekit.robot;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.ProcurementIntent;
import machinekit.component.Solids;
import materia.assembly.AssemblyFrames;
import sensorkit.LaserCalibration;
import sensorkit.LaserProfile.LaserPoint;

/** Camera window at the origin, near the housing edge; +X forward, +Z up. */
class LaserLineProfiler extends MachineComponent {
  public static inline var LENGTH:Float = 25;
  public static inline var WIDTH:Float = 25;
  public static inline var HEIGHT:Float = 40;
  public static inline var MASS:Float = 0.15;
  /** Window centre inset from the housing's -Y edge, millimetres. */
  public static inline var WINDOW_INSET:Float = 3;
  /** Installation clearance between the central optical ray and the gas nozzle, millimetres. */
  public static inline var OPTICAL_CLEARANCE:Float = 3;

  public function new(?calibration:LaserCalibration) {
    super(calibration == null ? "LASER-PROFILER-256X64" : 'LASER-PROFILER-${calibration.width}X${calibration.height}',
      "Calibrated laser line profiler", "aluminium 6061", true);
    addFacet(new ProcurementIntent(Buy(null, null, null)));
    addConnector("mount", Mount, AssemblyFrames.identity());
    addConnector("camera", Mount, AssemblyFrames.identity());
    var optical = calibration == null ? new LaserCalibration(256, 64, 0.4, 0.02, 0.25, new LaserPoint(0, 0, 1), 0,
      new LaserPoint(0, -1, 0), 0.01) : calibration;
    addFacet(new LaserLineProfilerFacet("camera", optical, 50, 0.02));
    declareMass(MASS, new Vector(-LENGTH / 2, WIDTH / 2 - WINDOW_INSET, 0));
  }

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part return housing();

  public static function housing():Part
    return Solids.named(Part.box(LENGTH, WIDTH, HEIGHT, cadkit.modeling.Align.Max, cadkit.modeling.Align.Center,
      cadkit.modeling.Align.Center).translated(new Vector(0, WIDTH / 2 - WINDOW_INSET, 0)), "housing");
}
