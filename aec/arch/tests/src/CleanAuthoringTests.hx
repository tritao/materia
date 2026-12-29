package materia.arch.tests;

import materia.arch.Authoring;
import materia.arch.Plan;
import materia.arch.ServiceLayout;
import std.document.ImportResolver;
import std.test.Expect;

function kitResolver(extra:Map<String, String>):ImportResolver {
  final kit = Embed.text("../../examples/kits/casa-patio-lgs.hxon");
  return path -> {
    final override = extra.get(path);
    if (override != null) return Ok(override);
    if (path == "kits/casa-patio-lgs.hxon") return Ok(kit);
    return Err('missing file "$path"');
  };
}

@:test function kitImportAndLoadFileWorkAndRejectCycles():Void {
  final source = Embed.text("../../examples/clean-kit-house.hxon");
  final plan = Plan.loadWithImports(source, kitResolver([])).unwrap();
  Expect.equal(plan.levels.length, 1);
  Expect.equal(plan.levels[0].spaces.length, 3);
  Expect.equal(plan.components.length, 3);

  #if wasm
  // Exercise Plan.loadFile against the Wasm in-memory filesystem with embedded fixtures.
  final dir = std.fs.TempDir.create("archkit-clean-").unwrap();
  defer dir.dispose();
  std.fs.Files.createDirectory(dir.path.join("kits")).unwrap();
  std.fs.Files.writeText(dir.path.join("kits/casa-patio-lgs.hxon"),
    Embed.text("../../examples/kits/casa-patio-lgs.hxon")).unwrap();
  final housePath = dir.path.join("clean-kit-house.hxon");
  std.fs.Files.writeText(housePath, source).unwrap();
  final disk = Plan.loadFile(housePath.toString()).unwrap();
  #else
  // Load directly from disk via Plan.loadFile (relative to package test directory or workspace).
  final disk = Plan.loadFile("../examples/clean-kit-house.hxon").unwrap();
  #end
  Expect.equal(disk.levels[0].spaces.length, 3);
  Expect.equal(disk.components.length, 3);

  // Import cycles are cleanly rejected.
  final cyclic =
    Plan.loadWithImports('import "a.hxon"\nBuilding "Loop" #1 { level "G" #10 { elevation = 0mm height = 3m } }',
    kitResolver([
      "a.hxon" => 'import "b.hxon"\nmaterial "M" #m1 { color = "#ffffff" density = 100 }',
      "b.hxon" => 'import "a.hxon"\nmaterial "N" #m2 { color = "#000000" density = 100 }'
    ]));
  switch cyclic {
    case Ok(_): Expect.that(false);
    case Err(msg): Expect.that(msg.contains("Import cycle"));
  }

  // Missing import is cleanly rejected.
  final missing =
    Plan.loadWithImports('import "kits/does-not-exist.hxon"\nBuilding "Missing" #1 { level "G" #10 { elevation = 0mm height = 3m } }',
    kitResolver([]));
  Expect.that(missing.isErr());
}

@:test function defaultsInheritOverrideAndPreserveProvenanceOnEdit():Void {
  final source = Embed.text("../../examples/clean-kit-house.hxon");
  final plan = Plan.loadWithImports(source, kitResolver([])).unwrap();
  final living = plan.binding.value.level[0].space[0];
  final bath = plan.binding.value.level[0].space[1];
  final hall = plan.binding.value.level[0].space[2];

  // Living and Hall inherit defaults space from the imported kit.
  Expect.equal(living.floorFinish ?? "", "aa1");
  Expect.equal(living.skirtingAssembly ?? "", "aa9");
  Expect.equal(living.skirtingHeight.amount, 80.0);
  Expect.equal(living.ceilingAssembly ?? "", "da5");
  Expect.equal(living.ceilingHeight.amount, 2650.0);
  Expect.equal(hall.skirtingAssembly ?? "", "aa9");

  // Bath overrides skirtingAssembly while inheriting the rest.
  Expect.equal(bath.skirtingAssembly ?? "", "aa7");
  Expect.equal(bath.floorFinish ?? "", "aa1");
  Expect.equal(bath.ceilingHeight.amount, 2650.0);

  // Window inherits workshop fitting and installationGap from kit defaults window.
  final southWall = plan.levels[0].walls.find(w -> w.openings.exists(o -> o.id == "w1"));
  final southWin = southWall?.openings?.find(o -> o.id == "w1");
  Expect.that(southWin != null && southWin.workshop && southWin.installationGap == 10);

  // Editing one room's ceilingHeight writes only to that room and preserves defaults on siblings.
  final raised = Authoring.setProperty(plan, "a3", "ceilingHeight", Number(2750, "length")).unwrap();
  Expect.equal(raised.binding.value.level[0].space[2].ceilingHeight.amount, 2750.0);
  Expect.equal(raised.binding.value.level[0].space[0].ceilingHeight.amount, 2650.0);
  Expect.that(raised.binding.document.byId("a3")?.field("ceilingHeight") != null);
  Expect.that(raised.binding.document.byId("a1")?.field("ceilingHeight") == null);

  // Local defaults block inside Building overrides imported kit defaults.
  final overridden =
    Plan.loadWithImports('import "kits/casa-patio-lgs.hxon"
Building "Override" #1 {
  exterior = #c2
  partition = #c1
  defaults space { ceilingHeight = 2700mm }
  level "G" #10 {
    elevation = 0mm height = 3m
    space "Room" #a1 { use = "room" width = 4m depth = 3m }
  }
}',
    kitResolver([])).unwrap();
  Expect.equal(overridden.binding.value.level[0].space[0].ceilingHeight.amount, 2700.0);
  Expect.equal(overridden.binding.value.level[0].space[0].floorFinish ?? "", "aa1");
}

@:test function monotonicIdsNeverReuseDeletedIds():Void {
  final base =
    Plan.load('Building "Mono" #1 {
  exterior = #e0 partition = #e0
  assembly "Wall" #e0 { layer "Core" #e1 { thickness = 150mm } }
  level "Ground" #10 {
    elevation = 0mm height = 3m slab = 200mm
    space "A" #a1 { use = "room" x = 0m y = 0m width = 4m depth = 3m }
    space "B" #a2 { use = "room" x = 4m y = 0m width = 4m depth = 3m }
    space "C" #a3 { use = "room" x = 8m y = 0m width = 4m depth = 3m }
  }
}')
    .unwrap();

  // Delete an interior ID (#a2) and add a new room -> must NOT reuse #a2 (must be #a4).
  final withoutA2 = Authoring.remove(base, "a2").unwrap();
  final added1 = Authoring.room(withoutA2, "10", 4000, 0, 4000, 3000, {label: "D"}).unwrap();
  final id1 = added1.levels[0].spaces.find(s -> s.label == "D")?.id ?? "";
  Expect.equal(id1, "a4");

  // Delete the highest ID (#a4) and add another room -> must NOT reuse #a4 (must be #a5).
  final withoutA4 = Authoring.remove(added1, "a4").unwrap();
  final added2 = Authoring.room(withoutA4, "10", 4000, 0, 4000, 3000, {label: "E"}).unwrap();
  final id2 = added2.levels[0].spaces.find(s -> s.label == "E")?.id ?? "";
  Expect.equal(id2, "a5");
}

@:test function faceHostedOpeningsResolveOnDerivedExteriorAndSharedWalls():Void {
  final source = Embed.text("../../examples/clean-kit-house.hxon");
  final plan = Plan.loadWithImports(source, kitResolver([])).unwrap();
  final walls = plan.levels[0].walls;

  // No manual `wall` blocks were needed at all.
  Expect.equal(plan.binding.value.wall.length, 0);

  // South exterior wall of #a1 hosts both #d1 (along=1800) and #w1 (fromEnd=600 -> 6000-1200-600=4200).
  final southWall = walls.find(w -> w.owner == "a1" && w.face == "south");
  Expect.that(southWall != null);
  if (southWall != null) {
    final d1 = southWall.openings.find(o -> o.id == "d1");
    final w1 = southWall.openings.find(o -> o.id == "w1");
    Expect.that(d1 != null && d1.along == 1800 && d1.width == 1800);
    Expect.that(w1 != null && w1.along == 4200 && w1.width == 1200);
  }

  // Shared wall between #a1 (north) and #a3 (south): #d4 was authored inside neighbor #a3 with face="south"!
  final hallLivingWall = walls.find(w -> w.owner == "a1" && w.neighbor == "a3" && w.face == "north");
  Expect.that(hallLivingWall != null);
  if (hallLivingWall != null) {
    final d4 = hallLivingWall.openings.find(o -> o.id == "d4");
    Expect.that(d4 != null && d4.along == 1200 && d4.width == 900);
  }

  // Opening marks and door lookup include space-hosted openings.
  Expect.that(plan.door("d4") != null);
  Expect.that(plan.openingTag("d1") != "" && plan.openingTag("w1") != "");

  // Reject opening inside space without a face, and opening on an open boundary.
  final noFace =
    Plan.load('Building "Bad" #1 {
  exterior = #e0 assembly "W" #e0 { layer "L" #e1 { thickness = 150mm } }
  level "G" #10 { elevation = 0mm height = 3m
    space "R" #a1 { use = "room" width = 4m depth = 3m
      door "D" #d1 { along = 500mm width = 900mm height = 2100mm }
    }
  }
}');
  Expect.that(noFace.isErr());

  final onOpen =
    Plan.load('Building "Open" #1 {
  exterior = #e0 assembly "W" #e0 { layer "L" #e1 { thickness = 150mm } }
  wall "NoWall" #w1 { owner = #a1 face = "south" open = true }
  level "G" #10 { elevation = 0mm height = 3m
    space "R" #a1 { use = "room" width = 4m depth = 3m
      door "D" #d1 { face = "south" along = 500mm width = 900mm height = 2100mm }
    }
  }
}');
  Expect.that(onOpen.isErr());
}

@:test function interiorFaceFurnitureAnchoringAndWallThickening():Void {
  final source = Embed.text("../../examples/clean-kit-house.hxon");
  final plan = Plan.loadWithImports(source, kitResolver([])).unwrap();
  final living = plan.levels[0].spaces[0];

  function box(id:String) return living.furniture.find(f -> f.bounds.id == id)?.bounds;

  // Exterior 153 west wall -> interior face inset = 153/2 + 12.5 = 89mm.
  // Interior 93 north wall -> interior face inset = 93/2 + 12.5 = 59mm.
  // #corner (600x600) flush to north & west: x = 89, y = 4200 - 59 - 600 = 3541.
  final corner = box("corner");
  final prep = box("prep");
  final hob = box("hob");
  final dw = box("dw");
  final sink = box("sink");
  final pantry = box("pantry");
  final fridge = box("fridge");
  Expect.that(corner != null && corner.x == 89 && corner.y == 3541);
  Expect.that(prep != null && prep.x == 689 && prep.y == 3541);
  Expect.that(hob != null && hob.x == 1289 && hob.y == 3541);
  Expect.that(dw != null && dw.x == 1889 && dw.y == 3541);
  Expect.that(sink != null && sink.x == 2489 && sink.y == 3541);
  // West wall run: south exterior inset = 89mm -> along=400mm starts at y = 89 + 400 = 489mm.
  Expect.that(pantry != null && pantry.x == 89 && pantry.y == 489);
  Expect.that(fridge != null && fridge.x == 89 && fridge.y == 1089);

  // Thickening the exterior wall shifts furniture automatically to stay flush!
  final thickerKit = Embed.text("../../examples/kits/casa-patio-lgs.hxon").replace("steelCore = 153mm",
    "steelCore = 203mm");
  final thicker = Plan.loadWithImports(source, kitResolver(["kits/casa-patio-lgs.hxon" => thickerKit])).unwrap();
  final thickLiving = thicker.levels[0].spaces[0];
  final thickCorner = thickLiving.furniture.find(f -> f.bounds.id == "corner")?.bounds;
  final thickSink = thickLiving.furniture.find(f -> f.bounds.id == "sink")?.bounds;
  // New west interior face inset = 203/2 + 12.5 = 114mm!
  Expect.that(thickCorner != null && thickCorner.x == 114 && thickCorner.y == 3541);
  Expect.that(thickSink != null && thickSink.x == 2514 && thickSink.y == 3541);

  // Clearance and fromEnd reverse chaining work cleanly.
  final reverse =
    Plan.load('Building "Rev" #1 {
  exterior = #e0 assembly "W" #e0 { layer "Core" #e1 { thickness = 200mm } }
  level "G" #10 { elevation = 0mm height = 3m
    space "R" #a1 { use = "room" width = 4000mm depth = 3000mm
      furniture "End" #f1 { face = "north" fromEnd = 0mm clearance = 20mm width = 600mm depth = 500mm }
      furniture "Prev" #f2 { after = #f1 width = 600mm depth = 500mm }
    }
  }
}')
    .unwrap();
  final f1 = reverse.levels[0].spaces[0].furniture[0].bounds;
  final f2 = reverse.levels[0].spaces[0].furniture[1].bounds;
  // 200mm symmetric wall -> 100mm inset on all sides.
  // f1: east edge = 4000 - 100 = 3900 -> x = 3300; top edge = 3000 - 100 - 20 = 2880 -> y = 2380.
  Expect.equal(f1.x, 3300);
  Expect.equal(f1.y, 2380);
  // f2 chained backward from f1: east edge = 3300 -> x = 2700; clearance default 0 -> top = 2900 -> y = 2400.
  Expect.equal(f2.x, 2700);
  Expect.equal(f2.y, 2400);

  // Cyclic `after` chain is rejected.
  final cycle =
    Plan.load('Building "Cyc" #1 {
  exterior = #e0 assembly "W" #e0 { layer "Core" #e1 { thickness = 200mm } }
  level "G" #10 { elevation = 0mm height = 3m
    space "R" #a1 { use = "room" width = 4m depth = 3m
      furniture "A" #f1 { after = #f2 width = 600mm depth = 600mm }
      furniture "B" #f2 { after = #f1 width = 600mm depth = 600mm }
    }
  }
}');
  Expect.that(cycle.isErr());
}

@:test function roomOwnedServicesResolveAndCascadeDeleteWithRoom():Void {
  final source = Embed.text("../../examples/clean-kit-house.hxon");
  final plan = Plan.loadWithImports(source, kitResolver([])).unwrap();
  final routes = ServiceLayout.routes(plan).unwrap();

  // All 4 room-owned servicePoints and 1 room-owned serviceBox resolved cleanly.
  Expect.equal(routes.points.length, 4);
  Expect.equal(plan.building.serviceBoxes.length, 1);
  final media = routes.points.find(p -> p.id == "sp_liv_sock");
  // East exterior wall of #a1 (x=6000) has 89mm interior inset -> x = 6000 - 89 = 5911.
  Expect.that(media != null && media.x == 5911.0 && media.y == 1500.0 && media.z == 300.0);

  // Wall-owned servicePoint and serviceBox also inherit their parent wall cleanly.
  final wallOwned =
    Plan.load('Building "WallMep" #1 {
  exterior = #e0 assembly "W" #e0 { layer "Core" #e1 { thickness = 200mm } }
  circuit "Sockets" #c01 { code = "01" type = "sockets" group = "A" }
  serviceRun "Feed" #r1 { system = "electrical" diameter = 20mm path = [#sp1, #sp2] }
  wall "North" #w1 {
    owner = #a1 face = "north"
    serviceBox "Board" #sb1 { along = 1000mm z = 1200mm width = 400mm depth = 120mm height = 500mm spaces = 18 }
    servicePoint "Board pt" #sp1 { device = "board" along = 1200mm offset = -60mm height = 1450mm }
    servicePoint "Socket" #sp2 { device = "socket" circuit = "01" along = 2500mm offset = 0mm height = 300mm }
  }
  level "G" #10 { elevation = 0mm height = 3m
    space "R" #a1 { use = "room" width = 4m depth = 3m }
  }
}')
    .unwrap();
  Expect.equal(wallOwned.building.serviceBoxes.length, 1);
  Expect.equal(ServiceLayout.routes(wallOwned).unwrap().points.length, 2);

  // Deleting a room cleanly cascades all of its owned servicePoints, openings, furniture, and components!
  final twoRooms =
    Plan.load('Building "Cascade" #1 {
  exterior = #e0 partition = #e0
  assembly "W" #e0 { layer "Core" #e1 { thickness = 200mm } }
  use "San" #u_san { component = "archkit.sanitary_fixture" }
  level "G" #10 { elevation = 0mm height = 3m
    space "Keep" #a1 {
      use = "room" x = 0m y = 0m width = 4m depth = 3m
      servicePoint "Keep supply" #sp1 { x = 2m y = 1500mm drop = 0mm }
    }
    space "Remove" #a2 {
      use = "room" x = 4m y = 0m width = 3m depth = 3m
      door "Door" #d1 { face = "west" along = 1m width = 900mm height = 2100mm }
      servicePoint "Wall stub" #sp2 { face = "north" along = 1200mm offset = 0mm height = 600mm }
      servicePoint "Ceiling stub" #sp3 { x = 1500mm y = 1500mm drop = 0mm }
      component "Basin" #c_basin { of = #u_san x = 1200mm y = 2400mm set "kind" { value = "basin" } }
    }
  }
}')
    .unwrap();
  Expect.equal(ServiceLayout.routes(twoRooms).unwrap().points.length, 3);
  Expect.equal(twoRooms.components.length, 1);
  final pruned = Authoring.remove(twoRooms, "a2").unwrap();
  Expect.equal(pruned.levels[0].spaces.length, 1);
  Expect.equal(ServiceLayout.routes(pruned).unwrap().points.length, 1);
  Expect.equal(pruned.components.length, 0);
  Expect.that(pruned.binding.document.byId("sp2") == null && pruned.binding.document.byId("sp3") == null);
  Expect.that(pruned.binding.document.byId("c_basin") == null);
}

@:test function adr006UseAndComponentHostContextAndFindings():Void {
  // All 6 ADR-006 materia.arch component blueprints evaluate cleanly inside a Building with automatic host context.
  final allSix = Plan.loadWithImports('import "kits/casa-patio-lgs.hxon"
Building "AllComponents" #1 {
  exterior = #c2
  partition = #c1
  use "Win" #u_win { component = "archkit.window" }
  use "Door" #u_door { component = "archkit.door" }
  use "HVAC" #u_hvac { component = "archkit.hvac_unit" }
  use "Cab" #u_cab { component = "archkit.electrical_cabinet" }
  use "San" #u_san { component = "archkit.sanitary_fixture" }
  use "Frame" #u_sf { component = "archkit.service_frame" }
  level "Ground" #10 {
    elevation = 0mm height = 3000mm
    space "Studio" #a1 {
      use = "living" width = 6000mm depth = 4000mm
      component "South Window" #c_win {
        of = #u_win face = "south" along = 1000mm
        set "width" { value = 1200mm }
        set "height" { value = 1200mm }
      }
      component "East Door" #c_door {
        of = #u_door face = "east" along = 1000mm
        set "width" { value = 900mm }
        set "height" { value = 2100mm }
      }
      component "Split AC" #c_hvac {
        of = #u_hvac face = "west" along = 1000mm height = 2200mm
        set "kind" { value = "indoor" }
        set "capacityBtu" { value = 9000 }
      }
      component "ITED ATI" #c_cab {
        of = #u_cab face = "north" along = 500mm
        set "kind" { value = "ited_ati" }
        set "recessed" { value = true }
        set "depth" { value = 150mm }
      }
      component "Basin" #c_san {
        of = #u_san x = 4500mm y = 3200mm
        set "kind" { value = "basin" }
      }
      component "Wet Frame" #c_sf {
        of = #u_sf face = "north" along = 2500mm
        set "layout" { value = "bathroom" }
        set "width" { value = 2400mm }
      }
    }
  }
}', kitResolver([])).unwrap();

  Expect.equal(allSix.components.length, 6);
  final win = allSix.component("c_win");
  Expect.that(win != null && win.componentId == "archkit.window" && win.face == "south");
  // Exterior 153 total thickness = 153 + 12.5 + 12 + 80 + 6 = 263.5mm supplied automatically!
  if (win != null) {
    Expect.that(win.hostInputs.get("wallDepth") == Number(263.5, "length"));
    Expect.that(win.hostInputs.get("wallFace") == Text("south"));
    Expect.that(win.hostInputs.get("wallOpeningHeight") == Number(3000.0, "length"));
  }

  final sf = allSix.component("c_sf");
  Expect.that(sf != null && sf.blueprint.body.match(SubAssembly(_)));

  // Placing a 150mm recessed ITED cabinet on a thin 118mm Interior 93 partition wall surfaces the Error finding!
  final tooThin =
    Plan.loadWithImports('import "kits/casa-patio-lgs.hxon"
Building "ThinWall" #1 {
  exterior = #c2
  partition = #c1
  use "Cab" #u_cab { component = "archkit.electrical_cabinet" }
  level "Ground" #10 {
    elevation = 0mm height = 3000mm
    space "A" #a1 {
      use = "room" x = 0m y = 0m width = 4m depth = 3m
      component "Deep ITED" #c_cab {
        of = #u_cab face = "east" along = 1000mm
        set "kind" { value = "ited_ati" }
        set "recessed" { value = true }
        set "depth" { value = 150mm }
      }
    }
    space "B" #a2 { use = "room" x = 4m y = 0m width = 3m depth = 3m }
  }
}',
    kitResolver([]));
  switch tooThin {
    case Ok(_): Expect.that(false);
    case Err(msg): Expect.that(msg.contains("exceeds host wall depth"));
  }
}
