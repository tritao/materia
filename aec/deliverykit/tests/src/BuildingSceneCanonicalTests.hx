import archkit.BuildingScene;
import archkit.BuildingSceneMesh;
import framingkit.OrientedBox as FramingBoxes;
import framingkit.authoring.FramingPipeline;
import geokit.SurveyFrame;
import std.test.Expect;
import terrainkit.Earthworks;
import terrainkit.Grading;
import terrainkit.Terrain;
import terrainkit.Terrain.SurveyPoint;

function loadCanonical(source:String, sourcePath:String):archkit.Plan {
  final kitSource = Embed.text("../../../archkit/examples/kits/casa-patio-lgs.hxon");
  final t2PlanSource = Embed.text("../../../framingkit/examples/kits/casa-patio-t2-plan.hxon");
  return FramingPipeline.loadWithImports(source, path -> {
    final normalized = path.replace("\\", "/");
    if (normalized.endsWith("/casa-patio-lgs.hxon") || normalized == "casa-patio-lgs.hxon") {
      return Ok(kitSource);
    }
    if (normalized.endsWith("/casa-patio-t2-plan.hxon") || normalized == "casa-patio-t2-plan.hxon") {
      return Ok(t2PlanSource);
    }
    return Err('Unexpected import $path');
  }, sourcePath).unwrap();
}

function assertCleanBuildingScene(name:String, source:String, sourcePath:String, expectStair:Bool,
    expectTwoStoreys:Bool):Void {
  final plan = loadCanonical(source, sourcePath);
  final pipe = FramingPipeline.run(plan).unwrap();
  final steel = FramingBoxes.taggedSteel(pipe.framing);
  final scene = BuildingScene.fromPlan(pipe.plan, pipe.routes, steel);

  Expect.that(scene.bounds.initialized, '$name bounds initialized');
  Expect.that(scene.bounds.maxX > scene.bounds.minX + 1000.0, '$name X span');
  Expect.that(scene.bounds.maxY > scene.bounds.minY + 1000.0, '$name Y span');
  Expect.that(scene.bounds.maxZ > scene.bounds.minZ + 2000.0, '$name Z span');

  Expect.that(scene.boxes.length > 50, '$name boxes');
  Expect.that(scene.meshes.length >= 2, '$name meshes');
  Expect.that(scene.pipes.length >= 5, '$name pipes');

  Expect.that(scene.boxes.exists(b -> b.layer == "architecture"), '$name architecture layer');
  Expect.that(scene.boxes.exists(b -> b.layer == "openings"), '$name openings layer');
  Expect.that(scene.boxes.exists(b -> b.layer == "framing" && b.axes != null), '$name oriented framing layer');
  Expect.that(scene.meshes.exists(m -> m.isRoof), '$name roof mesh');

  if (expectStair) {
    Expect.that(scene.meshes.exists(m -> m.kind == "stair"), '$name stair mesh');
    Expect.that(scene.meshes.exists(m -> m.kind == "roof_feature"), '$name dormer/roof feature mesh');
  }
  if (expectTwoStoreys) {
    final storeys = new Map<String, Bool>();
    for (b in scene.boxes) {
      if (b.storey != "") storeys.set(b.storey, true);
    }
    Expect.that(storeys.keyArray().length >= 2, '$name multi-storey tags');
  }

  // Shared pure-data MEP tube & point descriptors match pipe count cleanly.
  final tubes = BuildingSceneMesh.serviceTubes(pipe.routes);
  Expect.equal(tubes.length, scene.pipes.length);
  for (m in scene.meshes) {
    Expect.that(m.positions.length >= 9 && m.positions.length % 3 == 0, '$name mesh positions');
    Expect.that(m.indices.length >= 3 && m.indices.length % 3 == 0, '$name mesh indices');
  }
}

@:test function buildingSceneCanonicalCasaPatioT2():Void {
  assertCleanBuildingScene("Casa Patio T2", Embed.text("../../../framingkit/examples/housing-t2.hxon"),
    "aec/framingkit/examples/housing-t2.hxon", false, false);
}

@:test function buildingSceneCanonicalCasaSerraT3():Void {
  assertCleanBuildingScene("Casa Serra T3", Embed.text("../../../framingkit/examples/housing-two-storey-hip.hxon"),
    "aec/framingkit/examples/housing-two-storey-hip.hxon", true, true);
}

@:test function buildingSceneCanonicalWarehouse500():Void {
  assertCleanBuildingScene("Warehouse 500", Embed.text("../../examples/warehouse-500.hxon"),
    "aec/deliverykit/examples/warehouse-500.hxon", false, false);
}

@:test function buildingSceneMeshGeneratesTerrainSoilAndRetainingWalls():Void {
  final terrain = Terrain.create("plot", new SurveyFrame(0, 0, 0, 0), [
    new SurveyPoint("p0", "SW", 0, 0, 0),
    new SurveyPoint("p1", "SE", 20000, 0, 1000),
    new SurveyPoint("p2", "NE", 20000, 15000, 1000),
    new SurveyPoint("p3", "NW", 0, 15000, 0)
  ], 1000).unwrap();
  final earthworks = Earthworks.create(terrain, [], 500,
    new Grading(true, 4000, 3000, 8000, 6000, 0, 0, "vertical", 1, 200, 0)).unwrap();

  final soil = BuildingSceneMesh.terrain(terrain, earthworks, false);
  Expect.that(soil.positions.length > 0 && soil.positions.length == soil.normals.length);
  Expect.equal(soil.indices.length * 3, soil.positions.length);
  Expect.that(soil.size[0] > 0 && soil.size[1] > 0 && soil.size[2] > 0);
}
