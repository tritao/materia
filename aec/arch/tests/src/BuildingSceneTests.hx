import materia.arch.BuildingScene;
import materia.arch.BuildingSceneMesh;
import materia.arch.BuildingSceneStyle;
import materia.arch.Plan;
import materia.arch.ServiceLayout;
import std.test.Expect;

@:test function buildingSceneBuildsGeometryForRoofedStudio():Void {
  final plan = Plan.load(Embed.text("../../examples/roof.hxon")).unwrap();
  final routes = ServiceLayout.routes(plan).unwrap();
  final scene = BuildingScene.fromPlan(plan, routes);

  Expect.that(scene.bounds.initialized);
  Expect.that(scene.bounds.maxX > scene.bounds.minX);
  Expect.that(scene.bounds.maxY > scene.bounds.minY);
  Expect.that(scene.bounds.maxZ > scene.bounds.minZ);
  Expect.that(scene.boxes.exists(b -> b.layer == "architecture"));
  Expect.that(scene.boxes.exists(b -> b.layer == "openings"));
  Expect.that(scene.meshes.exists(m -> m.isRoof && m.kind == "roof_plane"));
  Expect.that(scene.meshes.exists(m -> m.kind == "gable_wall"));

  for (m in scene.meshes) {
    Expect.that(m.positions.length >= 9);
    Expect.that(m.positions.length % 3 == 0);
    Expect.that(m.indices.length >= 3);
    Expect.that(m.indices.length % 3 == 0);
  }
}

@:test function buildingSceneMeshGeneratesTubesAndSpheres():Void {
  final tube = BuildingSceneMesh.tube(1000.0, 0.0, 0.0, 25.0);
  Expect.that(tube.positions.length > 0 && tube.normals.length == tube.positions.length);
  Expect.that(tube.indices.length >= BuildingSceneMesh.TUBE_SIDES * 12);
  Expect.equal(tube.size[0], 1000.0);
  Expect.equal(tube.size[1], 50.0);
  Expect.equal(tube.size[2], 50.0);

  final ball = BuildingSceneMesh.sphere(20.0);
  Expect.that(ball.positions.length > 0 && ball.normals.length == ball.positions.length);
  Expect.equal(ball.size[0], 40.0);
}

@:test function buildingSceneStyleIdsAndColors():Void {
  Expect.equal(BuildingSceneStyle.sourceId("hxon:w1:derived:stud/0"), "w1");
  Expect.equal(BuildingSceneStyle.sourceId("hxon:s1"), "s1");
  Expect.equal(BuildingSceneStyle.rgbToHex(0x0a1b2c), "#0a1b2c");
  Expect.equal(BuildingSceneStyle.rgbToHex(0xffffff), "#ffffff");
}
