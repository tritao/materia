package tests;

import CadKit;
import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.geometry.LiveModel;
import materia.cad.Geometry;
import materia.cad.Shape;
import materia.cad.modeling.Curve;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.cadbridge.bim.BimFrameBridge;
import materia.cadbridge.bim.WallBridge;
import materia.cadbridge.process.FaceBridge;
import materia.process.manipulation.WorkPatchPlanner;
import materia.robot.spatial.FrameTree3;
import materia.spatial.Vec3;
import tests.CadBridgeTestSupport.approx;
import tests.CadBridgeTestSupport.buildUR5Fixture;
import tests.CadBridgeTestSupport.check;

/** CadKit faces and BimKit walls as work surfaces, and the BIM hierarchy as a frame tree. */
class WorkSurfaceBridgeTests {
  public static function run():Void {
    testFaceBridgeOnPlainBoxFace();
    testFaceBridgePreservesConcaveWireOrder();
    testWallBridgeAreaNormalAndExclusion();
    testBimFrameHierarchy();
    testBimWallToPatchPlanEndToEnd();
  }

  static function testFaceBridgeOnPlainBoxFace():Void {
    final box = Shape.box(2.0, 3.0, 4.0);
    final top = box.faces().query().surface(CadKit.SurfaceKind.Plane).centerNear(Geometry.vec3(1.0,
      1.5, 4.0), 0.001).unique();
    final surface = FaceBridge.toWorkSurface(top, "top", "world");
    check(approx(surface.boundary.area(), 6.0, 1e-6), "plain box top face area matches width*depth");
    check(surface.exclusions.length == 0, "plain box face has no inner wires");
    final worldNormal = surface.frame_T_surface.transformVectorVec(Vec3(0.0, 0.0, 1.0));
    check(approx(worldNormal.z, 1.0, 1e-6), "surface local +Z matches the face's own outward (+Z) normal");
    check(surface.surfaceFrameId == "top" && surface.frameId == "world",
      "generated surface keeps the requested id and frame id");
    top.close();
    box.close();
  }

  static function testFaceBridgePreservesConcaveWireOrder():Void {
    final outer = closedCurve([
      Vector(-3.0, -3.0, 0.0),
      Vector(3.0, -3.0, 0.0),
      Vector(3.0, 3.0, 0.0),
      Vector(1.0, 3.0, 0.0),
      Vector(1.0, 1.0, 0.0),
      Vector(-3.0, 1.0, 0.0)
    ]);
    final opening = closedCurve([
      Vector(-2.0, -2.0, 0.0),
      Vector(0.5, -2.0, 0.0),
      Vector(0.5, -1.5, 0.0),
      Vector(-1.5, -1.5, 0.0),
      Vector(-1.5, -0.5, 0.0),
      Vector(-2.0, -0.5, 0.0)
    ]);
    final faceModel = Sketch.face(outer, [opening]);
    final face = materia.cad.Face(faceModel.shape.subshape(CadKit.ShapeKind.Face, 0));
    final bridged = FaceBridge.toWorkSurface(face, "concave", "world");
    check(bridged.boundary.vertices().length == 6, "concave outer wire retains every source vertex");
    check(approx(bridged.boundary.area(), 28.0, 1e-9),
      'concave outer wire keeps its connected-loop area (got ${bridged.boundary.area()})');
    check(reflexVertices(bridged.boundary.vertices()) == 1, "concave outer wire retains its single reflex corner");
    check(bridged.exclusions.length == 1 && bridged.exclusions[0].vertices().length == 6,
      "concave opening becomes one connected six-vertex exclusion");
    check(approx(bridged.exclusions[0].area(), 1.75, 1e-9),
      'concave opening keeps its connected-loop area (got ${bridged.exclusions[0].area()})');
    check(reflexVertices(bridged.exclusions[0].vertices()) == 1, "concave opening retains its single reflex corner");
    face.close();
    faceModel.close();
    outer.close();
    opening.close();
  }

  static function singleWallBuilding(id:String, length:Int, thickness:Int, height:Int,
      openings:Array<Opening>, elevation:Int = 0):Building {
    final assembly = Assembly("ext", "Exterior wall", thickness, [Layer("core", "Masonry", thickness)]);
    final wall = Wall("wall-1", "Exterior wall", "", "", "", assembly, 0, 0, false, length, openings, 0, 0);
    final storey = Storey("ground", "Ground Floor", elevation, height, height, [], [], [], [wall]);
    return Building.create(id, "Building", [storey]).unwrap();
  }

  static function testWallBridgeAreaNormalAndExclusion():Void {
    final win = Opening("win-1", "Window 1", "window", 1800, 1200, 1500, 900, 80);
    final live = LiveModel(singleWallBuilding("bldg-wall", 6000, 200, 3000, [win]));
    defer live.close();

    final surface = WallBridge.wallToWorkSurface(live, "wall-1", "wall-1", "world");
    check(approx(surface.boundary.area(), 18.0, 1e-3),
      'wall side face area matches 6m x 3m (got ${surface.boundary.area()})');
    check(surface.exclusions.length == 1, "wall side face has exactly one exclusion, matching its one hosted opening");
    check(approx(surface.exclusions[0].area(), 1.8, 1e-3),
      'the exclusion area matches the window opening (1.2m x 1.5m, got ${surface.exclusions[0].area()})');
    final worldNormal = surface.frame_T_surface.transformVectorVec(Vec3(0.0, 0.0, 1.0));
    check(approx(Math.abs(worldNormal.y), 1.0, 1e-6),
      "wall side face normal points along the wall's thickness (Y) axis");
    check(surface.provenance.designElementId == "wall-1",
      "wall WorkSurface provenance references the wall's BIM id");
  }

  static function testBimFrameHierarchy():Void {
    final building = singleWallBuilding("bldg-frames", 6000, 200, 3000, [], 3500);

    final tree = FrameTree3();
    BimFrameBridge.registerHierarchy(building, tree);
    final lookup = tree.lookup(BimFrameBridge.frameName(":project"), BimFrameBridge.frameName("ground"));
    check(approx(lookup.translation().x, 0.0, 1e-9) && approx(lookup.translation().y, 0.0, 1e-9),
      "project->storey frame has no horizontal offset");
    check(approx(lookup.translation().z, 3.5, 1e-9),
      'project->storey frame carries the storey elevation in meters (got ${lookup.translation().z})');
    final siteToBuilding = tree.lookup(BimFrameBridge.frameName(":site"), BimFrameBridge.frameName(building.id));
    check(approx(siteToBuilding.translation().norm(), 0.0, 1e-9),
      "site->building frame is identity (no geometry of its own)");
  }

  /**
   * M9 fallback (see CONSTRUCTION_ROADMAP.md, "Simulated wall-finishing
   * robot"): the M9 scenario test builds its design WorkSurface directly in
   * robot/tests to keep that project's own dependency on nativekit only
   * (robotkit's CAD-agnostic-core rule). This test instead starts from an
   * actual BIM wall and carries it all the way through WallBridge and
   * materia.robot.manipulation's own WorkPatchPlanner, so the BIM-to-patch-plan
   * path this milestone's fallback describes is exercised by at least one
   * test even though the M9 scenario itself never imports cadbridge.
   */
  static function testBimWallToPatchPlanEndToEnd():Void {
    // A 6m x 0.55m wall band with a 400x400mm window opening vertically centered
    // in the band (meeting WindowBlueprint's 400mm minimum dimension) while staying
    // comfortably within a UR5-class arm's reach.
    final vent = Opening("vent-1", "Vent 1", "window", 2000, 400, 400, 75, 20, frameDepth: 40);
    final live = LiveModel(singleWallBuilding("bldg-finish", 6000, 200, 550, [vent]));
    defer live.close();

    final design = WallBridge.wallToWorkSurface(live, "wall-1", "bim-wall", "map");
    check(approx(design.boundary.area(), 3.3, 1e-3),
      'BIM wall face converts to a WorkSurface with the expected area (got ${design.boundary.area()})');
    check(design.exclusions.length == 1, "the hosted opening becomes exactly one WorkSurface exclusion");

    final fixture = buildUR5Fixture();
    final manipulator = fixture.arm;
    final mapTSurface = design.frame_T_surface;
    final seed = [0.2, -1.0, 1.3, -0.3, 0.5, 0.0];
    final plan = WorkPatchPlanner.plan(design, mapTSurface, manipulator, seed, {
      maxPatchWidth: 1.0,
      toolWidth: 0.08,
      overlap: 0.0,
      standoff: 0.02,
      feedRate: 0.05,
      leadInOut: 0.0,
      standoffDistanceMin: 0.35,
      standoffDistanceMax: 0.65
    }, {
      standoffSteps: 6,
      lateralSteps: 1,
      clearance: 0.05
    });

    check(plan.patches.length >= 2, 'the BIM wall band splits into at least two patches (got ${plan.patches.length})');
    for (patch in plan.patches) {
      check(patch.reachableFraction > 0.5,
        'each patch reached from the BIM wall is more than half-reachable from its chosen base pose (got ${patch.reachableFraction})');
      check(patch.toolpath.points.length > 0, "each patch carries a non-empty raster toolpath");
    }
  }

  static function closedCurve(points:Array<Vector>):Curve {
    final edges:Array<Curve> = [];
    for (i in 0...points.length) edges.push(Curve.line(points[i], points[(i + 1) % points.length]));
    final result = Curve.wire(edges);
    for (edge in edges) edge.close();
    return result;
  }

  static function reflexVertices(points:Array<materia.spatial.Vec2>):Int {
    var result = 0;
    for (i in 0...points.length) {
      final previous = points[(i + points.length - 1) % points.length];
      final current = points[i];
      final next = points[(i + 1) % points.length];
      final cross = (current.x - previous.x) * (next.y - previous.y) - (current.y - previous.y) * (next.x - current.x);
      if (cross < -1e-9) result++;
    }
    return result;
  }
}
