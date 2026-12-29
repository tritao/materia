import materia.framing.ResolvedFraming;
import materia.framing.RoofCassette;
import materia.framing.RoofTopology;
import materia.framing.RoofTopology.RoofEdgeRole;
import materia.framing.RoofTopology.RoofFaceNode;
import materia.framing.RoofTopology.RoofOpeningKind;
import materia.framing.authoring.FramingPipeline;
import std.test.Expect;

function near(a:Float, b:Float, tol:Float = 1e-6):Void Expect.that(Math.abs(a - b) < tol);

function assertFaceFrame(face:RoofFaceNode):Void {
  near(face.x.length(), 1.0, 1e-9);
  near(face.y.length(), 1.0, 1e-9);
  near(face.normal.length(), 1.0, 1e-9);
  near(face.x.dot(face.y), 0.0, 1e-9);
  near(face.x.dot(face.normal), 0.0, 1e-9);
  near(face.y.dot(face.normal), 0.0, 1e-9);
  Expect.that(face.normal.z > 0);
  final cross = face.x.cross(face.y);
  near(cross.x, face.normal.x, 1e-9);
  near(cross.y, face.normal.y, 1e-9);
  near(cross.z, face.normal.z, 1e-9);
  // Every face vertex lies on the face plane and inside [0, length] x [0, width].
  for (i in 0...face.worldPolygon.length) {
    final local = face.toLocal(face.worldPolygon[i]);
    near(local.z, 0.0, 1e-6);
    near(local.x, face.localPolygon[i].u, 1e-6);
    near(local.y, face.localPolygon[i].v, 1e-6);
    Expect.that(local.x >= -1e-6 && local.x <= face.length + 1e-6);
    Expect.that(local.y >= -1e-6 && local.y <= face.width + 1e-6);
    final back = face.point(local.x, local.y, 0);
    near(back.x, face.worldPolygon[i].x, 1e-6);
    near(back.y, face.worldPolygon[i].y, 1e-6);
    near(back.z, face.worldPolygon[i].z, 1e-6);
  }
  // Pose matches the face axes directly.
  final pose = face.pose();
  near(pose.origin.x, face.origin.x, 1e-9);
  near(pose.xDirection.x, face.x.x, 1e-9);
  near(pose.yDirection.y, face.y.y, 1e-9);
  near(pose.normal.z, face.normal.z, 1e-9);
}

function assertSingleOwnerJoints(graph:RoofTopology):Void {
  for (edge in graph.edges) {
    final owners =
      [for (f in graph.faces) for (ref in f.edges) if (ref.edgeIndex == edge.index && ref.ownsJoint) f.index];
    Expect.equal(owners.length, 1);
    Expect.equal(owners[0], edge.ownerFace);
    final incident = [for (f in graph.faces) for (ref in f.edges) if (ref.edgeIndex == edge.index) f.index];
    Expect.equal(incident.length, edge.isShared() ? 2 : 1);
  }
}

@:test function gableAndMonoTopologyMatchExistingCassetteFrames():Void {
  // Rectangular gable (both ridge = x and ridge = y)
  for (src in [
    Embed.text("../../examples/cassettes.hxon"),
    Embed.text("../../examples/cassettes.hxon").replace('ridge = "x"', 'ridge = "y"')
      .replace("width = 2000mm", "x = 250mm y = 500mm width = 5600mm")
  ]) {
    final roof = FramingPipeline.load(src).unwrap().building.roofs[0];
    final graph = RoofTopology.from(roof);
    Expect.that(graph.isRegularGableOrMono());
    Expect.equal(graph.faces.length, 2);
    Expect.equal(graph.edgesByRole(Ridge).length, 1);
    Expect.equal(graph.edgesByRole(Eave).length, 2);
    Expect.equal(graph.edgesByRole(Rake).length, 4);
    Expect.equal(graph.edgesByRole(Hip).length, 0);
    Expect.equal(graph.edgesByRole(Valley).length, 0);
    assertSingleOwnerJoints(graph);
    final ridge = graph.edgesByRole(Ridge)[0];
    Expect.equal(ridge.ownerFace, 1);
    Expect.equal(ridge.secondaryFace ?? -1, 2);
    Expect.that(ridge.dihedralDeg > 0);
    final units = RoofCassette.resolve(roof);
    Expect.equal(units.length, 2);
    for (u in units) {
      final f = graph.face(u.index);
      assertFaceFrame(f);
      Expect.that(f.isRectangular());
      near(f.length, u.length);
      near(f.width, u.width);
      near(f.x.x, u.x.x);
      near(f.x.y, u.x.y);
      near(f.y.x, u.y.x);
      near(f.y.y, u.y.y);
      near(f.y.z, u.y.z);
      near(f.normal.z, u.normal.z);
    }
  }

  // Mono-pitch (positive and negative pitch)
  final monoBase = Embed.text("../../examples/mono-roof.hxon");
  for (src in [monoBase, monoBase.replace("pitch = 20", "pitch = -20")]) {
    final roof = FramingPipeline.load(src).unwrap().building.roofs[0];
    final graph = RoofTopology.from(roof);
    Expect.that(graph.isRegularGableOrMono());
    Expect.equal(graph.faces.length, 1);
    Expect.equal(graph.edgesByRole(Eave).length, 1);
    Expect.equal(graph.edgesByRole(HighEave).length, 1);
    Expect.equal(graph.edgesByRole(Rake).length, 2);
    Expect.equal(graph.sharedEdges().length, 0);
    assertSingleOwnerJoints(graph);
    assertFaceFrame(graph.faces[0]);
    final units = RoofCassette.resolve(roof);
    Expect.equal(units.length, 1);
    Expect.equal(units[0].neighbor, 0);
  }
}

@:test function hipAndPyramidRoofsClassifyRidgesHipsAndEavesWithSingleOwners():Void {
  // Rectangular hip roof: 4 faces, 1 ridge, 4 hips, 4 eaves.
  final rectHip =
    FramingPipeline.load('Building "Rect Hip" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Room" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 5000mm }
    }
    roof "Hip" #r1 { level = "10" form = "hip" ridge = "x" pitch = 30 thickness = 250mm overhang = 400mm }
  }')
    .unwrap().building.roofs[0];
  final g = RoofTopology.from(rectHip);
  Expect.that(!g.isRegularGableOrMono());
  Expect.equal(g.faces.length, 4);
  Expect.equal(g.edgesByRole(Ridge).length, 1);
  Expect.equal(g.edgesByRole(Hip).length, 4);
  Expect.equal(g.edgesByRole(Eave).length, 4);
  Expect.equal(g.edgesByRole(Valley).length, 0);
  Expect.equal(g.edgesByRole(Rake).length, 0);
  assertSingleOwnerJoints(g);
  var totalAreaM2 = 0.0;
  for (f in g.faces) {
    assertFaceFrame(f);
    near(f.slope, 0.3, 1e-6);
    Expect.equal(f.edgesByRole(Eave).length, 1);
    Expect.equal(f.edgesByRole(Hip).length, 2);
    totalAreaM2 += f.area / 1e6;
  }
  near(totalAreaM2, rectHip.surface.surfaceAreaM2(), 1e-6);
  for (hip in g.edgesByRole(Hip)) Expect.that(hip.dihedralDeg > 10 && hip.dihedralDeg < 90);

  // Square pyramid hip roof: 4 triangular faces meeting at apex, 0 ridge, 4 hips, 4 eaves.
  final pyramid =
    FramingPipeline.load('Building "Pyramid" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Square" #a1 { use = "living" x = 0mm y = 0mm width = 6000mm depth = 6000mm }
    }
    roof "Pyramid" #r1 { level = "10" form = "hip" ridge = "x" pitch = 35 thickness = 200mm overhang = 300mm }
  }')
    .unwrap().building.roofs[0];
  final pg = RoofTopology.from(pyramid);
  Expect.equal(pg.faces.length, 4);
  Expect.equal(pg.edgesByRole(Ridge).length, 0);
  Expect.equal(pg.edgesByRole(Hip).length, 4);
  Expect.equal(pg.edgesByRole(Eave).length, 4);
  assertSingleOwnerJoints(pg);
  for (f in pg.faces) {
    assertFaceFrame(f);
    Expect.equal(f.worldPolygon.length, 3);
    Expect.that(!f.isRectangular());
  }
}

@:test function lShapedRoofExtractsValleysHipsRidgesAndSingleOwners():Void {
  final lPlan =
    FramingPipeline.load('Building "L House" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Main" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 5000mm }
      space "Wing" #a2 { use = "work" x = 0mm y = 5000mm width = 4000mm depth = 4000mm }
    }
    roof "L Hip" #r1 { level = "10" form = "hip" ridge = "x" pitch = 30 thickness = 250mm overhang = 300mm }
  }')
    .unwrap().building.roofs[0];
  final g = RoofTopology.from(lPlan);
  Expect.that(g.faces.length >= 6);
  Expect.that(g.edgesByRole(Valley).length >= 1);
  Expect.that(g.edgesByRole(Hip).length >= 4);
  Expect.that(g.edgesByRole(Ridge).length >= 2);
  Expect.that(g.edgesByRole(Eave).length >= 6);
  assertSingleOwnerJoints(g);
  var sumArea = 0.0;
  for (f in g.faces) {
    assertFaceFrame(f);
    sumArea += f.area / 1e6;
  }
  near(sumArea, lPlan.surface.surfaceAreaM2(), 1e-6);
  for (v in g.edgesByRole(Valley)) {
    Expect.that(v.isShared());
    Expect.that(v.dihedralDeg > 10);
  }
}

@:test function flatRoofTopologyUsesCanonicalHorizontalFrame():Void {
  final flat =
    FramingPipeline.load('Building "Flat" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Box" #a1 { use = "living" x = 0mm y = 0mm width = 5000mm depth = 4000mm }
    }
    roof "Flat" #r1 { level = "10" form = "flat" ridge = "x" pitch = 0 thickness = 250mm overhang = 200mm }
  }')
    .unwrap().building.roofs[0];
  final g = RoofTopology.from(flat);
  Expect.equal(g.faces.length, 1);
  Expect.that(g.faces[0].isFlat());
  Expect.that(g.faces[0].isRectangular());
  Expect.equal(g.edgesByRole(Eave).length, 4);
  Expect.equal(g.sharedEdges().length, 0);
  assertFaceFrame(g.faces[0]);
  assertSingleOwnerJoints(g);
}

@:test function openingsProjectOntoTheirHostFacesForSkylightsPenetrationsAndDormers():Void {
  // Rectangular skylight on cassette gable roof
  final lightPlan = FramingPipeline.load(Embed.text("../../examples/roof-light.hxon")).unwrap();
  final lightRoof = lightPlan.building.roofs[0];
  final lightGraph = RoofTopology.from(lightRoof);
  Expect.that(lightGraph.openings.length >= 1);
  for (o in lightGraph.openings) {
    Expect.equal(o.kind, Skylight);
    Expect.that(!o.round);
    final host = lightGraph.face(o.faceIndex);
    Expect.that(o.minU >= 0 && o.maxU <= host.length);
    Expect.that(o.minV >= 0 && o.maxV <= host.width);
    Expect.that(o.width() > 0 && o.depth() > 0);
  }
  // Verify existing cassette opening framing stays completely intact.
  final frame = ResolvedFraming(lightPlan.building);
  Expect.that(frame.cassettes.exists(u -> u.cuts.length > 0));

  // Circular service penetration + gable dormer on a multi-opening roof
  final mixed =
    FramingPipeline.load('Building "Dormer and Vent" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Hall" #a1 { use = "living" x = 0mm y = 0mm width = 10000mm depth = 8000mm }
    }
    roof "Gable" #r1 {
      level = "10" form = "gable" ridge = "x" pitch = 45 thickness = 250mm overhang = 300mm
      skylight "Light" #s1 { x = 2500mm y = 2000mm width = 1000mm depth = 1200mm }
      penetration "Flue" #p1 { kind = "vent" profile = "circular" x = 7500mm y = 2000mm width = 200mm depth = 200mm height = 600mm thickness = 20mm }
      dormer "North dormer" #d1 { x = 5000mm y = 6000mm width = 1600mm depth = 1800mm height = 1400mm form = "shed" pitch = 15 }
    }
  }')
    .unwrap().building.roofs[0];
  final mg = RoofTopology.from(mixed);
  Expect.equal(mg.openings.length, 3);
  final skylight = mg.openings.find(o -> o.id == "s1") ?? throw Exception("Missing skylight");
  final flue = mg.openings.find(o -> o.id == "p1") ?? throw Exception("Missing penetration");
  final dormer = mg.openings.find(o -> o.id == "d1") ?? throw Exception("Missing dormer");
  Expect.equal(skylight.kind, Skylight);
  Expect.equal(flue.kind, Penetration);
  Expect.that(flue.round);
  Expect.equal(dormer.kind, Dormer);
  Expect.that(dormer.dormer != null);
  Expect.equal(skylight.faceIndex, flue.faceIndex);
  Expect.that(dormer.faceIndex != skylight.faceIndex);
  // Adding or moving an opening preserves face-local axes identically.
  final moved =
    FramingPipeline.load('Building "Dormer and Vent" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Hall" #a1 { use = "living" x = 0mm y = 0mm width = 10000mm depth = 8000mm }
    }
    roof "Gable" #r1 {
      level = "10" form = "gable" ridge = "x" pitch = 45 thickness = 250mm overhang = 300mm
      skylight "Light" #s1 { x = 3000mm y = 2000mm width = 1000mm depth = 1200mm }
    }
  }')
    .unwrap().building.roofs[0];
  final mg2 = RoofTopology.from(moved);
  for (i in 0...mg.faces.length) {
    final a = mg.faces[i];
    final b = mg2.faces[i];
    Expect.equal(a.origin, b.origin);
    Expect.equal(a.x, b.x);
    Expect.equal(a.y, b.y);
    Expect.equal(a.normal, b.normal);
  }
}
