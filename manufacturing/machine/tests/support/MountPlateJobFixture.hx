package materia.machine.testing;

import CadKit;
import materia.cad.Face;
import materia.cad.modeling.Part;
import materia.cam.CamContour;
import materia.cam.CamJob;
import materia.cnc.CncController;
import materia.cnc.CncWriter;
import materia.machine.testing.CncRouterFixture.TwistDrill;
import materia.spatial.Vec3;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;

/**
 * Programs the router's job from the part it makes. The motor plate is modelled in the stock block's
 * frame; CAM reads its top face, whose inner boundaries are the recesses' outlines, finds each
 * recess's floor below it, and pockets each outline down to its floor with the router's end mill,
 * keeping clear of the step clamps. Then the drill makes the screws' clearance holes from the
 * counterbore floors through into the spoilboard. Work zero (G54) is the stock's front-left top
 * corner, and each tool is programmed at its tip through G43.
 */
class MountPlateJobFixture {
  /** The stock block, as the router clamps it, in millimetres. */
  static final WIDTH = CncRouterFixture.STOCK_WIDTH;
  static final DEPTH = CncRouterFixture.STOCK_DEPTH;
  static final HEIGHT = CncRouterFixture.STOCK_HEIGHT;
  /**
   * How closely the part's round edges are followed, in metres: CAM samples them within this, and fits
   * its cutting lines back into arcs within it, so circles are cut as G2/G3.
   */
  static inline final CHORD = 0.00002;
  /**
   * How far cutting moves may round the corners left between them (G64 P), in metres: half the 0.02 mm
   * the app counts as on target.
   */
  static inline final BLEND = 0.00001;
  /** How far the drill's full diameter goes past the plate's underside, in millimetres. */
  static inline final BREAKTHROUGH = 0.5;

  /** The G-code that makes the plate's features on `router`, read from its faces. */
  public static function program(router:CncRouterFixture, plate:NemaMountPlateFixture, part:Part):String {
    final faces = part.shape.faces().all();
    // Work coordinates put the stock's front-left top corner at zero.
    final shiftX = WIDTH / 2;
    final shiftY = DEPTH / 2;
    final top = HEIGHT;
    final upward = [for (face in faces) if (face.surfaceKind() == CadKit.SurfaceKind.Plane
      && face.normal().get_z() > 1 - 1e-9) face];
    final topFace = [for (face in upward) if (Math.abs(face.center().get_z() - top) < 1e-6) face];
    if (topFace.length != 1) throw "The motor plate should have one top face";
    final outlines = CamContour.fromFaceBoundaries(topFace[0], "mm", CHORD).slice(1);
    if (outlines.length == 0) throw "The motor plate's top face has no recesses";
    final tools = router.tools();
    final mill = tools[0];
    final drill = tools[1];
    if (Math.abs(router.drill.diameter - plate.holeDiameter)
      > 1e-9) {
      throw 'The router\'s ${router.drill.diameter} mm drill does not make the plate\'s ${plate.holeDiameter} mm holes';
    }
    // The drill's point and then its full diameter go through into the spoilboard, which is there to be cut.
    final drillDepth = HEIGHT + TwistDrill.pointHeight(router.drill.diameter) + BREAKTHROUGH;
    // Step clamps hold the stock's left and right edges: bar and bolt, 18 mm above its top.
    final clamps = [
      Fixture("clamp-left", -0.042, 0.008, 0.0325, 0.0575, 0.0, 0.018),
      Fixture("clamp-right", 0.112, 0.162, 0.0325, 0.0575, 0.0, 0.018)
    ];
    final setup = Setup("1",
      Vec3(0, 0, 0),
      SetupStock({
        minX: 0.0,
        maxX: WIDTH / 1000,
        minY: 0.0,
        maxY: DEPTH / 1000,
        top: 0.0,
        bottom: -drillDepth / 1000,
        safeZ: 0.02,
        fixtures: clamps
      }));
    // The machine starts at its initial pose, which in work coordinates is above the stock's middle.
    final offset = CncRouterFixture.workOffset();
    final start = [for (spec in router.specs) spec.initial];
    final job = CamJob(0.02,
      12000,
      Vec3((start[0] - offset[0]) / 1000, (start[1] - offset[1]) / 1000, (start[2] - offset[2]) / 1000),
      BLEND,
      CHORD);
    for (outline in outlines) {
      final floor = floorBelow(upward, outline, top);
      // The outline in work coordinates, and its depth to the floor found in the part.
      final shifted = CamContour([for (point in outline.vertices) Vec3(point.x + shiftX / 1000,
        point.y + shiftY / 1000,
        0.0)]);
      job.pocket(shifted, mill, (floor - top) / 1000, 0.02, 0.003, 0.002, {plungeFeed: 0.005});
    }
    final holes = [for (point in plate.motor.boltPattern()) Vec3((point.x + shiftX) / 1000,
      (point.y + shiftY) / 1000,
      -plate.counterboreDepth / 1000)];
    job.drill(holes, drill, -drillDepth / 1000, 0.002, 0.002);
    final controller = CncController();
    for (tool in tools) controller.toolLibrary.set(tool);
    return CncWriter.write(job.finish(setup), controller);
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
