import materia.arch.BuildingScene;
import materia.arch.BuildingScene.BuildingSceneBounds;
import materia.arch.BuildingSceneMesh;
import materia.arch.BuildingSceneMesh.BuildingSolidPart;
import materia.arch.DoorBlueprint;
import materia.arch.Plan;
import materia.arch.WindowBlueprint;
import materia.bim.core.Assembly;
import materia.bim.core.Beam;
import materia.bim.core.Building;
import materia.bim.core.Column;
import materia.bim.core.DoorTrim;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.PadFooting;
import materia.bim.core.Roof;
import materia.bim.core.Slab;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.geometry.FastPreviewModel;
import materia.bim.geometry.FastPreviewModel.FastPreviewCache;
import materia.bim.geometry.FastPreviewModel.PreviewBackend;
import materia.bim.geometry.LiveModel;
import materia.bim.geometry.Materialize;
import materia.cabinetry.KitchenCabinetBlueprint;
import materia.cad.Mesh;
import materia.cad.parametric.BlueprintCompiler;
import materia.component.Blueprint;
import std.expression.Value;
import std.test.Expect;
import std.time.Instant;

function expectBoundsClose(actual:CadKit.Bounds, expected:CadKit.Bounds, tolMm:Float = 0.05):Void {
  final aMin = actual.get_min();
  final aMax = actual.get_max();
  final eMin = expected.get_min();
  final eMax = expected.get_max();
  Expect.that(Math.abs(aMin.get_x() - eMin.get_x()) <= tolMm);
  Expect.that(Math.abs(aMin.get_y() - eMin.get_y()) <= tolMm);
  Expect.that(Math.abs(aMin.get_z() - eMin.get_z()) <= tolMm);
  Expect.that(Math.abs(aMax.get_x() - eMax.get_x()) <= tolMm);
  Expect.that(Math.abs(aMax.get_y() - eMax.get_y()) <= tolMm);
  Expect.that(Math.abs(aMax.get_z() - eMax.get_z()) <= tolMm);
}

function expectValidMesh(mesh:Mesh, bounds:CadKit.Bounds):Void {
  Expect.that(mesh.vertexCount >= 4);
  Expect.that(mesh.indexCount >= 12);
  Expect.equal(mesh.indexCount % 3, 0);
  Expect.equal(mesh.vertices.length, mesh.vertexCount * 24);
  Expect.equal(mesh.normals.length, mesh.vertexCount * 24);
  Expect.equal(mesh.indices.length, mesh.indexCount * 4);

  final lo = bounds.get_min();
  final hi = bounds.get_max();
  final tol = 1e-2;
  for (v in 0...mesh.vertexCount) {
    final off = v * 24;
    final x = mesh.vertices.getDouble(off);
    final y = mesh.vertices.getDouble(off + 8);
    final z = mesh.vertices.getDouble(off + 16);
    Expect.that(Math.isFinite(x) && Math.isFinite(y) && Math.isFinite(z));
    Expect.that(x >= lo.get_x() - tol && x <= hi.get_x() + tol);
    Expect.that(y >= lo.get_y() - tol && y <= hi.get_y() + tol);
    Expect.that(z >= lo.get_z() - tol && z <= hi.get_z() + tol);

    final nx = mesh.normals.getDouble(off);
    final ny = mesh.normals.getDouble(off + 8);
    final nz = mesh.normals.getDouble(off + 16);
    Expect.that(Math.isFinite(nx) && Math.isFinite(ny) && Math.isFinite(nz));
    final nLen = Math.sqrt(nx * nx + ny * ny + nz * nz);
    Expect.that(Math.abs(nLen - 1.0) < 0.05);
  }

  final triCount = (mesh.indexCount / 3).toInt();
  var nonDegenerate = 0;
  for (t in 0...triCount) {
    final off = t * 12;
    final i0 = mesh.indices.getInt32(off);
    final i1 = mesh.indices.getInt32(off + 4);
    final i2 = mesh.indices.getInt32(off + 8);
    Expect.that(i0 >= 0 && i0 < mesh.vertexCount);
    Expect.that(i1 >= 0 && i1 < mesh.vertexCount);
    Expect.that(i2 >= 0 && i2 < mesh.vertexCount);
    if (i0 != i1 && i1 != i2 && i2 != i0) nonDegenerate++;
  }
  Expect.that(nonDegenerate > 0);
}

function multiRoomBuilding(id:String, shiftMm:Int = 0, roofForm:String = "gable"):Building {
  final ext = Assembly("ext", "Exterior Brick", 240, [
    Layer("ext_brick", "Brick", 100),
    Layer("ext_core", "Masonry", 140)
  ]);
  final interior = Assembly("int", "Interior Partition", 120, [Layer("int_core", "Gypsum", 120)]);
  final floorAsm = Assembly("flr", "Floor Slab", 200, [
    Layer("flr_struct", "Concrete", 160),
    Layer("flr_screed", "Screed", 40)
  ]);

  final living = Space("living", "Living Room", "living", {x: 0, y: 0, width: 6000 + shiftMm, depth: 4500});
  final kitchen = Space("kitchen", "Kitchen", "kitchen", {x: 6000 + shiftMm, y: 0, width: 4000, depth: 4500});
  final hall = Space("hall", "Hall", "circulation", {x: 0, y: 4500, width: 10000 + shiftMm, depth: 2500});

  final sLiving = Slab("slab_living", living, 200, null, floorAsm);
  final sKitchen = Slab("slab_kitchen", kitchen, 200, null, floorAsm);
  final sHall = Slab("slab_hall", hall, 200, null, floorAsm);

  final wSouth = Wall("w_south", "South Wall", "living", "south", "", ext, 0, 0, false, 10000 + shiftMm, [
    Opening("win_s1", "Living Window 1", "window", 800, 1500, 1300, 850, 55, 1, 0, "fixed",
      frameFinish: "aluminium", frameDepth: 90, lintelHeight: 120, sillThickness: 40, sillProjection: 50),
    Opening("win_s2", "Living Window 2", "window", 3400, 1500, 1300, 850, 55, 1, 0, "fixed",
      frameFinish: "aluminium", frameDepth: 90, lintelHeight: 120, sillThickness: 40, sillProjection: 50),
    Opening("win_k1", "Kitchen Window", "window", 6800 + shiftMm, 1200, 1100, 1050, 55, 0, 0, "fixed",
      frameFinish: "white", frameDepth: 90, sillThickness: 40, sillProjection: 50)
  ], 0, 0);

  final wNorth = Wall("w_north", "North Wall", "hall", "north", "", ext, 0, 7000, false, 10000 + shiftMm, [
    Opening("door_entry", "Entry Door", "door", 1200, 1000, 2100, 0, 55, 0, 0, "single",
      frameFinish: "timber", frameDepth: 90, trim: DoorTrim(threshold: "raised", thickness: 25)),
    Opening("win_n1", "Hall Window", "window", 4600, 1200, 1200, 900, 55, 0, 0, "fixed",
      frameFinish: "aluminium", frameDepth: 90, sillThickness: 40, sillProjection: 50),
    Opening("door_patio", "Patio Door", "door", 7200 + shiftMm, 1800, 2100, 0, 55, 0, 0, "double",
      frameFinish: "black", frameDepth: 90)
  ], 0, 0);

  final wWest = Wall("w_west", "West Wall", "living", "west", "", ext, 0, 0, true, 7000, [
    Opening("win_w1", "West Window", "window", 1400, 1200, 1200, 900, 55, 0, 1, "fixed",
      frameFinish: "aluminium", frameDepth: 90, sillThickness: 40, sillProjection: 50)
  ], 120, 120);

  final wEast = Wall("w_east", "East Wall", "kitchen", "east", "", ext, 10000 + shiftMm, 0, true, 7000, [
    Opening("win_e1", "East Window", "window", 1600, 1000, 1200, 900, 55, 0, 0, "fixed",
      frameFinish: "aluminium", frameDepth: 90, sillThickness: 40, sillProjection: 50, installationGap: 15)
  ], 120, 120);

  final wPartition = Wall("w_part", "Kitchen Partition", "living", "east", "kitchen", interior,
    6000 + shiftMm, 0, true, 4500, [
      Opening("door_int1", "Kitchen Door", "door", 1600, 900, 2050, 0, 45, 0, 0, "single",
        frameFinish: "timber", frameDepth: 80)
    ], 120, 60);

  final wHallPart = Wall("w_hall_part", "Hall Partition", "living", "north", "hall", interior,
    0, 4500, false, 10000 + shiftMm, [
      Opening("door_int2", "Living Door", "door", 2200, 900, 2050, 0, 45, 0, 0, "single",
        frameFinish: "timber", frameDepth: 80)
    ], 120, 120);

  final ground = Storey("g0", "Ground Floor", 0, 3000, 2800,
    [living, kitchen, hall], [], [sLiving, sKitchen, sHall],
    [wSouth, wNorth, wWest, wEast, wPartition, wHallPart]);

  final colA = Column("col_a", "Column A", ground, ground, {x: 2500, y: 2200, width: 300, depth: 300},
    PadSpec(width: 1200, depth: 1200, thickness: 400));
  final colB = Column("col_b", "Column B", ground, ground, {x: 7500 + shiftMm, y: 2200, width: 300, depth: 300});
  final beam = BeamSpec("beam_main", "Main Beam", "g0", "col_a", "col_b", 250, 400);

  final roofs = roofForm == "" ? [] : [
    RoofSpec("roof_main", "Main Roof", "g0", roofForm, "x", roofForm == "flat" ? 0 : 35, 220, 400)
  ];

  return Building.create(id, 'House $id', [ground], {members: [colA, colB], spans: [beam], covers: roofs}).unwrap();
}

function makeCabinetBp(kind:String, widthMm:Float = 600.0):Blueprint {
  final defaults = KitchenCabinetBlueprint.defaultParams(kind);
  return KitchenCabinetBlueprint.descriptor().build([
    "kind" => Text(kind),
    "width" => Number(widthMm, "length"),
    "depth" => Number(defaults.depth.toMm(), "length"),
    "height" => Number(defaults.height.toMm(), "length"),
    "plinthHeight" => Number(defaults.plinthHeight.toMm(), "length"),
    "doorStyle" => Text("slab"),
    "facing" => Text("south")
  ]).unwrap();
}

@:test function multiRoomBuildingManifoldParityAgainstOcctLiveModel():Void {
  for (roofForm in ["gable", "hip", "mono", "flat"]) {
    final house = multiRoomBuilding('parity_$roofForm', 0, roofForm);
    final live = LiveModel(house);
    defer live.close();

    final preview = LiveModel.previewMeshes(house, null, 0, true);
    Expect.equal(preview.stats.occtFallbackEntries, 0);
    Expect.equal(preview.stats.analyticBoxEntries, 0);
    Expect.that(preview.stats.manifoldEntries == preview.stats.totalEntries);
    Expect.that(preview.stats.totalTriangles > 100);

    // Every materialized element must match exact OCCT bounds, volume, and watertight triangles.
    for (id in preview.orderedIds) {
      final entry = preview.get(id) ?? throw Exception('Missing preview entry $id');
      Expect.that(entry.watertight);
      Expect.equal(entry.backend, PreviewBackend.Manifold);
      expectValidMesh(entry.mesh, entry.bounds);

      final occtShape = live.element(id).shape();
      expectBoundsClose(entry.bounds, occtShape.bounds(), 0.05);

      final occtVol = occtShape.volume();
      final isMullionedWindow = id == "win_s1" || id == "win_s2" || id == "win_w1";
      if (isMullionedWindow) {
        // OCCT TopoDS_Compound sums overlapping mullion/transom + glazing solids separately,
        // while Manifold boolean union returns the exact non-overlapping union volume.
        Expect.that(entry.volume > 0.0 && entry.volume <= occtVol + 1.0);
      } else {
        final relErr = Math.abs(entry.volume - occtVol) / Math.max(1.0, occtVol);
        Expect.that(relErr < 1e-3);
      }
    }

    // Verify wall cutout parity explicitly: walls with openings have more than 12 triangles
    // and match exact net solid volume (gross - openings + roof head).
    for (w in house.storeys[0].walls) {
      final entry = preview.get(w.id) ?? throw Exception('Missing wall ${w.id}');
      Expect.that(entry.triangleCount > 12);
      var area = w.span() * house.storeys[0].clearHeight;
      for (o in w.openings) area -= o.cutArea();
      final headVol = Roof.headFor(house, w)?.volume ?? 0.0;
      final expectedVol = area * w.assembly.thickness + headVol;
      Expect.that(Math.abs(entry.volume - expectedVol) / expectedVol < 1e-3);
    }

    // Verify per-material opening buckets (infill, frame, trim/threshold) exist and stay inside opening bounds.
    final winParts = preview.openingParts.get("win_s1") ?? throw Exception("Missing win_s1 buckets");
    final winWhole = preview.get("win_s1") ?? throw Exception("Missing win_s1");
    for (partName in [FastPreviewModel.PART_INFILL, FastPreviewModel.PART_FRAME, FastPreviewModel.PART_TRIM]) {
      final part = winParts.get(partName) ?? throw Exception('Missing win_s1 bucket $partName');
      Expect.that(part.watertight);
      expectValidMesh(part.mesh, part.bounds);
      Expect.that(part.bounds.get_min().get_x() >= winWhole.bounds.get_min().get_x() - 0.1);
      Expect.that(part.bounds.get_max().get_x() <= winWhole.bounds.get_max().get_x() + 0.1);
      Expect.that(part.bounds.get_min().get_z() >= winWhole.bounds.get_min().get_z() - 0.1);
      Expect.that(part.bounds.get_max().get_z() <= winWhole.bounds.get_max().get_z() + 0.1);
    }

    final doorParts = preview.openingParts.get("door_entry") ?? throw Exception("Missing door_entry buckets");
    Expect.that(doorParts.exists(FastPreviewModel.PART_INFILL));
    Expect.that(doorParts.exists(FastPreviewModel.PART_FRAME));
    Expect.that(doorParts.exists(FastPreviewModel.PART_THRESHOLD));
  }
}

@:test function archkitPlanPolygonWallsStairsAndRoofsPreviewParity():Void {
  for (source in [
    Embed.text("../../../../arch/examples/polygon-room.hxon"),
    Embed.text("../../../../arch/examples/house.hxon")
  ]) {
    final plan = Plan.load(source).unwrap();
    final live = LiveModel(plan.building);
    defer live.close();

    final preview = Materialize.preview(plan.building);
    Expect.that(preview.orderedIds.length > 0);
    Expect.equal(preview.stats.occtFallbackEntries, 0);
    for (id in preview.orderedIds) {
      final entry = preview.get(id) ?? throw Exception('Missing preview entry $id');
      expectValidMesh(entry.mesh, entry.bounds);
      final occtShape = live.element(id).shape();
      expectBoundsClose(entry.bounds, occtShape.bounds(), 0.05);
    }
  }
}

/** The pure-data scene and the Manifold preview must realize the same shared solids. */
@:test function pureDataSceneAndPreviewShareElementSolids():Void {
  var compared = 0;
  for (source in [
    Embed.text("../../../../arch/examples/polygon-pad.hxon"),
    Embed.text("../../../../arch/examples/polygon-strips.hxon"),
    Embed.text("../../../../arch/examples/skylights.hxon"),
    Embed.text("../../../../arch/examples/dormers.hxon")
  ]) {
    final building = Plan.load(source).unwrap().building;
    final preview = Materialize.preview(building);
    final scene = BuildingScene.build(building);

    function compare(id:String, sceneId:String, parts:Array<BuildingSolidPart>, inScene:Bool):Void {
      final entry = preview.get(id) ?? throw Exception('Missing preview entry $id');
      final shared = BuildingSceneBounds();
      Expect.that(parts.length > 0);
      for (part in parts) {
        final mesh = BuildingSceneMesh.triangulate(part.solid) ?? throw Exception('Degenerate $id:${part.key}');
        shared.includePositions(mesh.positions);
        final itemId = '$sceneId:${part.key}';
        if (inScene) Expect.that(scene.meshes.exists(m -> m.id == itemId) || scene.boxes.exists(b -> b.id == itemId));
      }
      final lo = entry.bounds.get_min();
      final hi = entry.bounds.get_max();
      for (delta in [
        lo.get_x() - shared.minX,
        lo.get_y() - shared.minY,
        lo.get_z() - shared.minZ,
        hi.get_x() - shared.maxX,
        hi.get_y() - shared.maxY,
        hi.get_z() - shared.maxZ
      ]) {
        Expect.that(Math.abs(delta) <= 0.05);
      }
      compared++;
    }

    for (pad in building.pads)
      compare(pad.id, 'pad:${pad.column.id}', BuildingSceneMesh.concreteSolids(pad.parts), true);
    final strip = building.foundation;
    if (strip != null) compare(strip.id, strip.id, BuildingSceneMesh.concreteSolids(strip.boxes, strip), true);
    for (roof in building.roofs) {
      for (trim in roof.trim) {
        // Edge boards are deliberately left out of the pure-data scene.
        final edge = trim.covering || trim.id.endsWith(":derived:fascia") || trim.id.endsWith(":derived:soffit");
        compare(trim.id, trim.id, BuildingSceneMesh.roofTrimSolids(trim), !edge);
      }
    }
  }
  Expect.that(compared >= 6);
}

@:test function blueprintPreviewParityForWindowsDoorsAndCabinets():Void {
  final cache = FastPreviewCache();
  final blueprints:Array<{bp:Blueprint, exactVolume:Bool}> = [
    {
      bp: WindowBlueprint.descriptor().build([
        "width" => Number(1200.0, "length"),
        "height" => Number(1200.0, "length"),
        "sill" => Number(900.0, "length"),
        "mullions" => Number(0.0, ""),
        "transoms" => Number(0.0, ""),
        "sillThickness" => Number(40.0, "length"),
        "sillProjection" => Number(50.0, "length"),
        "lintelHeight" => Number(120.0, "length")
      ], WindowBlueprint.host(240.0, null, null, "south")).unwrap(),
      exactVolume: true
    },
    {
      bp: WindowBlueprint.descriptor().build([
        "width" => Number(1400.0, "length"),
        "height" => Number(1200.0, "length"),
        "sill" => Number(900.0, "length"),
        "mullions" => Number(1.0, ""),
        "transoms" => Number(1.0, ""),
        "sillThickness" => Number(40.0, "length"),
        "sillProjection" => Number(50.0, "length"),
        "lintelHeight" => Number(120.0, "length")
      ], WindowBlueprint.host(240.0, null, null, "south")).unwrap(),
      exactVolume: false
    },
    {
      bp: DoorBlueprint.descriptor().build([
        "width" => Number(1600.0, "length"),
        "height" => Number(2100.0, "length"),
        "operation" => Text("double"),
        "thresholdHeight" => Number(20.0, "length")
      ], DoorBlueprint.host(240.0, null, null, "north")).unwrap(),
      exactVolume: true
    },
    {bp: makeCabinetBp("base", 600.0), exactVolume: false},
    {bp: makeCabinetBp("sink_base", 800.0), exactVolume: false},
    {bp: makeCabinetBp("wall_unit", 600.0), exactVolume: false},
    {bp: makeCabinetBp("tall", 600.0), exactVolume: false}
  ];

  for (item in blueprints) {
    final fast = Materialize.previewBlueprint(item.bp, cache).unwrap();
    Expect.that(fast.watertight);
    expectValidMesh(fast.mesh, fast.bounds);

    final exact = BlueprintCompiler.compile(item.bp).unwrap();
    defer exact.close();
    expectBoundsClose(fast.bounds, exact.part.shape.bounds(), 0.05);
    final exactVol = exact.part.volume();
    if (item.exactVolume) {
      Expect.that(Math.abs(fast.volume - exactVol) / Math.max(1.0, exactVol) < 1e-3);
    } else {
      Expect.that(fast.volume > 0.0 && fast.volume <= exactVol + 1.0);
    }
  }

  // Second pass must hit FastPreviewCache for every blueprint.
  final hitsBefore = cache.hits;
  for (item in blueprints) {
    final hit = Materialize.previewBlueprint(item.bp, cache).unwrap();
    Expect.that(hit.watertight);
  }
  Expect.equal(cache.hits - hitsBefore, blueprints.length);
  Expect.equal(cache.blueprintCacheSize(), blueprints.length);
}

@:test function previewCandidateDoesNotMutateAuthoritativeLiveModel():Void {
  final initial = multiRoomBuilding("immutable_live", 0, "gable");
  final dragged = multiRoomBuilding("immutable_live", 800, "gable");
  final live = LiveModel(initial);
  defer live.close();

  final ifcBefore = live.exportIfc("2026-01-01T00:00:00");
  final southVolBefore = live.element("w_south").shape().volume();

  final cache = FastPreviewCache();
  final preview = live.previewCandidate(dragged, cache, 0, true);
  Expect.that(preview.get("w_south") != null);
  final draggedSouth = preview.get("w_south") ?? throw Exception("Missing dragged w_south");
  Expect.that(draggedSouth.bounds.get_max().get_x() > 10700.0);

  // Authoritative OCCT LiveModel, its building snapshot, and IFC4 export must be completely untouched.
  Expect.that(live.building == initial);
  Expect.that(Math.abs(live.element("w_south").shape().volume() - southVolBefore) < 1e-6);
  Expect.equal(live.exportIfc("2026-01-01T00:00:00"), ifcBefore);

  // Committing via exact OCCT LiveModel.apply still works identically.
  live.apply(dragged);
  Expect.that(live.building == dragged);
  expectBoundsClose(draggedSouth.bounds, live.element("w_south").shape().bounds(), 0.05);
}

@:test function fastPreviewLeavesZeroLeakedNativeHandles():Void {
  final before = CadKit.resourceCountsGetChecked();
  final cache = FastPreviewCache();

  for (step in 0...25) {
    final house = multiRoomBuilding("leak_check", step * 50, step % 2 == 0 ? "gable" : "hip");
    final preview = LiveModel.previewMeshes(house, cache, 0, true);
    Expect.that(preview.orderedIds.length > 0);
  }

  // Also run standalone blueprint previews through Materialize.previewBlueprint.
  final cabBp = makeCabinetBp("base", 600.0);
  for (_ in 0...10) {
    final fast = Materialize.previewBlueprint(cabBp, null).unwrap();
    Expect.that(fast.triangleCount > 0);
  }

  final after = CadKit.resourceCountsGetChecked();
  Expect.equal(after.get_shapeCount(), before.get_shapeCount());
  Expect.equal(after.get_meshCount(), before.get_meshCount());
  Expect.equal(after.get_operationCount(), before.get_operationCount());
}

@:test function benchmarkManifoldPreviewVsOcctLiveModelRebuild():Void {
  final baseHouse = multiRoomBuilding("bench", 0, "gable");
  final dragSteps = [for (i in 1...6) multiRoomBuilding("bench", i * 100, "gable")];

  // Warm up native code paths once before timing.
  final warmPreview = LiveModel.previewMeshes(baseHouse, null, 0, false);
  Expect.that(warmPreview.orderedIds.length > 0);

  // 1. Cold full-building build + mesh generation: OCCT LiveModel + tessellation vs Manifold preview.
  final occtColdStart = Instant.now();
  final occtColdLive = LiveModel(baseHouse);
  var occtColdTris = 0;
  for (id in warmPreview.orderedIds) {
    final mesh = occtColdLive.element(id).shape().tessellate(0.5, 0.75);
    occtColdTris += (mesh.indexCount / 3).toInt();
  }
  final occtColdMs = occtColdStart.elapsed() * 1000.0;

  final manifoldColdStart = Instant.now();
  final manifoldCold = LiveModel.previewMeshes(baseHouse, null, 0, false);
  final manifoldColdMs = manifoldColdStart.elapsed() * 1000.0;
  Expect.that(manifoldCold.stats.totalTriangles > 0 && occtColdTris > 0);

  // 2. Interactive drag sequence (5 drag frames): OCCT live.apply + tessellate vs Manifold cached preview.
  final occtDragStart = Instant.now();
  for (candidate in dragSteps) {
    occtColdLive.apply(candidate);
    for (id in warmPreview.orderedIds) {
      _ = occtColdLive.element(id).shape().tessellate(0.5, 0.75);
    }
  }
  final occtDragMs = occtDragStart.elapsed() * 1000.0;
  occtColdLive.close();

  final dragCache = FastPreviewCache();
  _ = LiveModel.previewMeshes(baseHouse, dragCache, 0, false);
  final manifoldDragStart = Instant.now();
  var lastDragHits = 0;
  for (candidate in dragSteps) {
    final frame = LiveModel.previewMeshes(candidate, dragCache, 0, false);
    lastDragHits = frame.stats.cacheHits;
  }
  final manifoldDragMs = manifoldDragStart.elapsed() * 1000.0;

  final coldSpeedup = occtColdMs / Math.max(0.001, manifoldColdMs);
  final dragSpeedup = occtDragMs / Math.max(0.001, manifoldDragMs);
  println('AEC Fast-Preview Benchmark (${warmPreview.orderedIds.length} elements, 8 openings, gable roof):');
  println('  Cold full rebuild+mesh: OCCT=${std.text.Numbers.fixed(occtColdMs, 2)} ms vs Manifold=${std.text.Numbers.fixed(manifoldColdMs, 2)} ms (${std.text.Numbers.fixed(coldSpeedup, 1)}x faster)');
  println('  5-step drag rebuild:    OCCT=${std.text.Numbers.fixed(occtDragMs, 2)} ms vs Manifold=${std.text.Numbers.fixed(manifoldDragMs, 2)} ms (${std.text.Numbers.fixed(dragSpeedup, 1)}x faster, lastCacheHits=$lastDragHits)');

  // Verify Manifold preview is meaningfully faster than exact OCCT + tessellation.
  Expect.that(manifoldColdMs < occtColdMs);
  Expect.that(manifoldDragMs < occtDragMs);
}
