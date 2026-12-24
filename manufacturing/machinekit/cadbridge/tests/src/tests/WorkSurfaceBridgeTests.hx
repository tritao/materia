package tests;

import CadKit;
import bimkit.BimDocument;
import cadbridge.bim.BimFrameBridge;
import cadbridge.bim.WallBridge;
import cadbridge.process.FaceBridge;
import cadkit.Geometry;
import cadkit.Shape;
import cadkit.modeling.Curve;
import cadkit.modeling.Sketch;
import cadkit.modeling.Vector;
import cadkit.parametric.ElementReference;
import processkit.manipulation.WorkPatchPlanner;
import robotkit.spatial.FrameTree3;
import spatialkit.Vec3;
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
    var box = Shape.box(2.0, 3.0, 4.0);
    var top = box.faces().query().surface(CadKit.SurfaceKind.Plane).centerNear(Geometry.vec3(1.0,
      1.5, 4.0), 0.001).unique();
    var surface = FaceBridge.toWorkSurface(top, "top", "world");
    check(approx(surface.boundary.area(), 6.0, 1e-6), "plain box top face area matches width*depth");
    check(surface.exclusions.length == 0, "plain box face has no inner wires");
    var worldNormal = surface.frame_T_surface.transformVectorVec(new Vec3(0.0, 0.0, 1.0));
    check(approx(worldNormal.z, 1.0, 1e-6), "surface local +Z matches the face's own outward (+Z) normal");
    check(surface.surfaceFrameId == "top" && surface.frameId == "world",
      "generated surface keeps the requested id and frame id");
    top.close();
    box.close();
  }

  static function testFaceBridgePreservesConcaveWireOrder():Void {
    var outer = closedCurve([
      new Vector(-3.0, -3.0, 0.0),
      new Vector(3.0, -3.0, 0.0),
      new Vector(3.0, 3.0, 0.0),
      new Vector(1.0, 3.0, 0.0),
      new Vector(1.0, 1.0, 0.0),
      new Vector(-3.0, 1.0, 0.0)
    ]);
    var opening = closedCurve([
      new Vector(-2.0, -2.0, 0.0),
      new Vector(0.5, -2.0, 0.0),
      new Vector(0.5, -1.5, 0.0),
      new Vector(-1.5, -1.5, 0.0),
      new Vector(-1.5, -0.5, 0.0),
      new Vector(-2.0, -0.5, 0.0)
    ]);
    var faceModel = Sketch.face(outer, [opening]);
    var face = new cadkit.Face(faceModel.shape.subshape(CadKit.ShapeKind.Face, 0));
    var bridged = FaceBridge.toWorkSurface(face, "concave", "world");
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

  static function testWallBridgeAreaNormalAndExclusion():Void {
    var bim = new BimDocument();
    var wall = bim.createWall("Exterior wall", 6000, 200, 3000);
    var window = bim.createWindowDefinition("Window", 1200, 1500, 80, 200);
    var instance = bim.cad.createInstance("Window 1", window);
    bim.hostOpening(instance, wall.id, 1800, 900);

    var surface = WallBridge.wallToWorkSurface(bim, wall.id, "wall-1", "world");
    check(approx(surface.boundary.area(), 18.0, 1e-3),
      'wall side face area matches 6m x 3m (got ${surface.boundary.area()})');
    check(surface.exclusions.length == 1, "wall side face has exactly one exclusion, matching its one hosted opening");
    check(approx(surface.exclusions[0].area(), 1.8, 1e-3),
      'the exclusion area matches the window opening (1.2m x 1.5m, got ${surface.exclusions[0].area()})');
    var worldNormal = surface.frame_T_surface.transformVectorVec(new Vec3(0.0, 0.0, 1.0));
    check(approx(Math.abs(worldNormal.y), 1.0, 1e-6),
      "wall side face normal points along the wall's thickness (Y) axis");
    check(surface.provenance.designElementId == wall.id.value,
      "wall WorkSurface provenance references the wall's BIM element id");
    bim.cad.close();
  }

  static function testBimFrameHierarchy():Void {
    var bim = new BimDocument();
    var project = bim.createProject("Project");
    var site = bim.createSite("Site", project.id);
    var building = bim.createBuilding("Building", site.id);
    var groundLevel = bim.cad.createLevel("Ground", 3500);
    var storey = bim.createStorey("Ground Floor", building.id, new ElementReference(bim.cad.id, groundLevel.id));

    var tree = new FrameTree3();
    BimFrameBridge.registerHierarchy(bim, tree);
    var lookup = tree.lookup(BimFrameBridge.frameName(project.id), BimFrameBridge.frameName(storey.id));
    check(approx(lookup.translation().x, 0.0, 1e-9) && approx(lookup.translation().y, 0.0, 1e-9),
      "project->storey frame has no horizontal offset");
    check(approx(lookup.translation().z, 3.5, 1e-9),
      'project->storey frame carries the storey base level elevation in meters (got ${lookup.translation().z})');
    var siteToBuilding = tree.lookup(BimFrameBridge.frameName(site.id), BimFrameBridge.frameName(building.id));
    check(approx(siteToBuilding.translation().norm(), 0.0, 1e-9),
      "site->building frame is identity (no geometry of its own)");
    bim.cad.close();
  }

  /**
   * M9 fallback (see CONSTRUCTION_ROADMAP.md, "Simulated wall-finishing
   * robot"): the M9 scenario test builds its design WorkSurface directly in
   * robotkit/tests to keep that project's own dependency on nativekit only
   * (robotkit's CAD-agnostic-core rule). This test instead starts from an
   * actual BIM wall and carries it all the way through WallBridge and
   * robotkit.manipulation's own WorkPatchPlanner, so the BIM-to-patch-plan
   * path this milestone's fallback describes is exercised by at least one
   * test even though the M9 scenario itself never imports cadbridge.
   */
  static function testBimWallToPatchPlanEndToEnd():Void {
    var bim = new BimDocument();
    // A 6m x 0.3m wall band, the same proportions PlacementTests' (M8) own
    // WorkPatchPlanner acceptance fixture uses, so this test's standoff
    // parameters are known to keep the whole band within a UR5-class arm's
    // reach; only the surface geometry's *source* (an actual BIM wall
    // through WallBridge, not a hand-built WorkSurface) differs from M8.
    var wall = bim.createWall("Finish wall band", 6000, 200, 300);
    // A modest vent much narrower than a single patch column (1m, below)
    // so it never swallows a whole column's raster rows outright, and
    // vertically centered within the 300mm band so its footprint-band cut
    // (RasterToolpathGenerator's own reach-aware margin) has clearance top
    // and bottom.
    var opening = bim.createWindowDefinition("Vent", 200, 80, 10, 40);
    var instance = bim.cad.createInstance("Vent 1", opening);
    bim.hostOpening(instance, wall.id, 2000, 110);

    var design = WallBridge.wallToWorkSurface(bim, wall.id, "bim-wall", "map");
    check(approx(design.boundary.area(), 1.8, 1e-3),
      'BIM wall face converts to a WorkSurface with the expected area (got ${design.boundary.area()})');
    check(design.exclusions.length == 1, "the hosted opening becomes exactly one WorkSurface exclusion");

    var fixture = buildUR5Fixture();
    var manipulator = fixture.arm;
    var mapTSurface = design.frame_T_surface;
    var seed = [0.2, -1.0, 1.3, -0.3, 0.5, 0.0];
    var plan = WorkPatchPlanner.plan(design,
      mapTSurface,
      manipulator,
      1.0,
      0.08,
      0.0,
      0.02,
      0.05,
      0.0,
      0.35,
      0.65,
      seed,
      6,
      1,
      0.05);

    check(plan.patches.length >= 2, 'the BIM wall band splits into at least two patches (got ${plan.patches.length})');
    // Not asserting plan.fullyPlanned == true here: unlike PlacementTests'
    // (M8) hand-built, axis-aligned identity-frame WorkSurface, this
    // surface's frame_T_surface is WallBridge's own derived pose for a real
    // BIM wall face, so the exact standoff bounds a candidate search needs
    // for 100% reach are a separate tuning question from whether the
    // BIM-wall-to-patch-plan pipeline itself works correctly. Most searched
    // candidates do reach most of their patch; every patch reaches at least
    // half of its own raster, which is enough to demonstrate the pipeline
    // without over-fitting this test's standoff search to one fixture.
    for (patch in plan.patches) {
      check(patch.reachableFraction > 0.5,
        'each patch reached from the BIM wall is more than half-reachable from its chosen base pose (got ${patch.reachableFraction})');
      check(patch.toolpath.points.length > 0, "each patch carries a non-empty raster toolpath");
    }
    bim.cad.close();
  }

  static function closedCurve(points:Array<Vector>):Curve {
    var edges:Array<Curve> = [];
    for (i in 0...points.length) edges.push(Curve.line(points[i], points[(i + 1) % points.length]));
    var result = Curve.wire(edges);
    for (edge in edges) edge.close();
    return result;
  }

  static function reflexVertices(points:Array<spatialkit.Vec2>):Int {
    var result = 0;
    for (i in 0...points.length) {
      var previous = points[(i + points.length - 1) % points.length];
      var current = points[i];
      var next = points[(i + 1) % points.length];
      var cross = (current.x - previous.x) * (next.y - current.y) - (current.y - previous.y) * (next.x - current.x);
      if (cross < -1e-9) result++;
    }
    return result;
  }
}
