import CadKit;
import materia.cad.Face;
import materia.cad.modeling.Part;
import materia.cam.CamContour;
import materia.cam.CamJob;
import materia.cam.MachiningMaterialCatalog;
import materia.cam.MillingForces;
import materia.cnc.CncController;
import materia.cnc.CncWriter;
import materia.material.MaterialLibrary;
import materia.spatial.Vec3;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;

typedef BearingBlockSetup = {
  var tools:Array<materia.toolpath.tool.Tool>;
  var fixtures:Array<materia.toolpath.setup.Fixture>;
  /** Machine coordinates in millimetres; work origin is the blank's front-left top corner. */
  var workOffset:Array<Float>;
  var start:Array<Float>;
}

/** The single-tool bearing-block program reads pocket outlines and floors from its solid. */
class BearingBlockJob {
  /**
   * How closely the part's round edges are followed, in metres: CAM samples them within this, and fits
   * its cutting lines back into arcs within it, so circles are cut as G2/G3. The 1 µm
   * geometric budget stays below the 10 µm machining depth tolerance without adding stock.
   */
  static inline final CHORD = 0.000001;
  /**
   * How far cutting moves may round the corners left between them (G64 P), in metres: half the 0.02 mm
   * the app counts as on target.
   */
  static inline final BLEND = 0.00001;
  /** Spindle speed, rev/min. */
  public static inline final SPINDLE_RPM = 8000.0;
  /** Pocketing feed, m/s. */
  public static inline final FEED = 0.02;
  /** Pocketing step-over and depth of cut per pass, m. */
  public static inline final STEP_OVER = 0.003;
  public static inline final STEP_DOWN = 0.002;
  /** Plunge feed, m/s. */
  public static inline final PLUNGE_FEED = 0.005;

  /**
   * The peak tangential force of one tooth in the job's deepest pass, in newtons, from the stock
   * material's cutting force and the mill's tool (CAM's chip-section estimate).
   */
  public static function peakToothForce(router:BenchMill):Float {
    final machining = MachiningMaterialCatalog.get(MaterialLibrary.fromSpec(BenchMill.STOCK_MATERIAL));
    if (machining == null) throw 'The bearing block material ${BenchMill.STOCK_MATERIAL} has no cutting data';
    return MillingForces.peakToothForce(machining.specificCuttingForce, router.tools()[0], FEED, SPINDLE_RPM,
      STEP_DOWN);
  }

  /** The G-code that makes the plate's features on `mill`, read from its faces. */
  public static function program(router:BenchMill, plate:BearingBlock, part:Part, ?loadPosition:Array<Float>):String {
    return generate({
      tools: router.tools(),
      fixtures: router.fixtures(),
      workOffset: router.workOffset(),
      start: [for (spec in router.specs) spec.initial]
    },
      plate,
      part,
      loadPosition);
  }

  public static function generate(binding:BearingBlockSetup,
      plate:BearingBlock, part:Part, ?loadPosition:Array<Float>):String {
    final width = plate.width;
    final depth = plate.depth;
    final height = plate.height;
    final faces = part.shape.faces().all();
    // Work coordinates put the stock's front-left top corner at zero.
    final shiftX = width / 2;
    final shiftY = depth / 2;
    final top = height;
    final upward = [for (face in faces) if (face.surfaceKind() == CadKit.SurfaceKind.Plane
      && face.normal().get_z() > 1 - 1e-9) face];
    final topFace = [for (face in upward) if (Math.abs(face.center().get_z() - top) < 1e-6) face];
    if (topFace.length != 1) throw "The bearing block should have one top face";
    final outlines = CamContour.fromFaceBoundaries(topFace[0], "mm", CHORD).slice(1);
    if (outlines.length == 0) throw "The bearing block's top face has no recesses";
    final tools = binding.tools;
    final mill = tools[0];
    // The setup's work origin is the mill's G54: work coordinates put the stock's front-left top corner at zero.
    final offset = binding.workOffset;
    final setup = Setup("1",
      Vec3(offset[0] / 1000, offset[1] / 1000, offset[2] / 1000),
      SetupStock({
        minX: 0.0,
        maxX: width / 1000,
        minY: 0.0,
        maxY: depth / 1000,
        top: 0.0,
        bottom: -height / 1000,
        safeZ: 0.02,
        fixtures: binding.fixtures
      }));
    // The machine starts at its initial pose, which in work coordinates is above the stock's middle.
    final start = binding.start;
    final job = CamJob(0.02,
      SPINDLE_RPM,
      Vec3((start[0] - offset[0]) / 1000, (start[1] - offset[1]) / 1000, (start[2] - offset[2]) / 1000),
      BLEND,
      CHORD);
    for (outline in outlines) {
      final floor = floorBelow(upward, outline, top);
      // The outline in work coordinates, and its depth to the floor found in the part.
      final shifted = CamContour([for (point in outline.vertices) Vec3(point.x + shiftX / 1000,
        point.y + shiftY / 1000,
        0.0)]);
      job.pocket(shifted, mill, (floor - top) / 1000, FEED, STEP_OVER, STEP_DOWN, {plungeFeed: PLUNGE_FEED});
    }
    final controller = CncController();
    for (tool in tools) controller.toolLibrary.set(tool);
    if (loadPosition != null)
      job.endAt(Vec3(loadPosition[0] / 1000, loadPosition[1] / 1000, loadPosition[2] / 1000));
    final program = job.finish(setup);
    return CncWriter.write(program, controller);
  }

  /** Height of the floor under a recess outline: the upward face whose centre lies inside it. */
  static function floorBelow(upward:Array<Face>, outline:CamContour, top:Float):Float {
    var cx = 0.0;
    var cy = 0.0;
    for (point in outline.vertices) {
      cx += point.x * 1000;
      cy += point.y * 1000;
    }
    cx /= outline.vertices.length;
    cy /= outline.vertices.length;
    for (face in upward) {
      final center = face.center();
      if (center.get_z() < top - 1e-6
        && Math.abs(center.get_x() - cx) < 1e-3 && Math.abs(center.get_y() - cy) < 1e-3) {
        return center.get_z();
      }
    }
    throw 'No floor under the recess at ($cx, $cy)';
  }
}
