import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.arch.ServiceReview;
import materia.framing.PurlinRoof;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import materia.mep.MepIntent.CircuitIntent;
import materia.mep.MepIntent.CircuitTopology;
import materia.mep.MepIntent.ManualRunIntent;
import materia.mep.MepIntent.MepEndpoint;
import materia.mep.MepIntent.MepPlanIntent;
import materia.mep.MepIntent.MepWaypoint;
import materia.mep.MepIntent.PipeIntent;
import materia.mep.MepIntent.RoutingCorridor;
import materia.mep.MepRouter;
import std.test.Expect;

/** Two-room steel-framed house with doors, windows, hollow cable skirting, and dropped ceiling. */
final twoRoomHouse = 'Building "Two-room MEP router test" #1 {
  exterior = "c2"
  material "Gypsum" #cc1 { color = "#F3F0E9" density = 800 }
  material "Mineral wool" #cc2 { color = "#D2B779" density = 40 }
  material "Exterior board" #cc3 { color = "#C7C4BC" density = 1100 }
  material "EPS" #cc4 { color = "#F5F5EF" density = 20 }
  material "Render" #cc5 { color = "#F3EFE4" density = 1600 }
  material "Cable skirting" #ac5 { color = "#F2F2EF" density = 350 }
  material "Porcelain" #fa1 { color = "#C6B9A5" density = 2300 }
  assembly "Interior 93" #c1 {
    steelAssembly = "Custom"
    steelCore = 93mm
    steelPreset = "FERMAC-LSF02"
    steelTrack = "FERMAC-LSF01"
    studSpacing = 600mm
    layer "Room lining" #ca1 { face = "interior" thickness = 12.5mm material = "cc1" }
    layer "Opposite lining" #ca2 { face = "exterior" thickness = 12.5mm material = "cc1" }
    layer "Partition fill" #ca3 { face = "cavity" thickness = 80mm material = "cc2" }
    layer "Door lining" #ca4 { face = "opening" thickness = 12.5mm material = "cc1" }
  }
  assembly "Exterior 153" #c2 {
    steelAssembly = "Custom"
    steelCore = 153mm
    steelPreset = "FERMAC-LSF04"
    steelTrack = "FERMAC-LSF03"
    studSpacing = 600mm
    layer "Room lining" #cb1 { face = "interior" thickness = 12.5mm material = "cc1" }
    layer "Sheathing" #cb2 { face = "exterior" thickness = 12mm material = "cc3" }
    layer "Continuous insulation" #cb3 { face = "exterior" thickness = 80mm material = "cc4" }
    layer "Facade finish" #cb4 { face = "exterior" thickness = 6mm material = "cc5" }
    layer "Wall fill" #cb5 { face = "cavity" thickness = 140mm material = "cc2" }
    layer "Opening returns" #cb6 { face = "opening" thickness = 12mm material = "cc3" }
  }
  assembly "Ground floor" #aa1 {
    layer "Screed" #aa2 { thickness = 150mm material = "fa1" }
  }
  assembly "Cable skirting" #aa9 {
    layer "Hollow skirting" #aa10 { thickness = 20mm material = "ac5" }
  }
  assembly "Insulated ceiling" #da5 {
    layer "Ceiling board" #da6 { thickness = 13mm material = "cc1" }
  }
  doorType "Entry" #de1 { width = 1000mm height = 2100mm }
  doorType "Internal" #de3 { width = 900mm height = 2100mm }
  windowType "Standard" #dw1 { width = 1200mm height = 1100mm sill = 1000mm }
  level "Ground" #10 {
    elevation = 0mm
    height = 3000mm
    space "Living" #a1 {
      use = "living"
      x = 0mm
      y = 0mm
      width = 4800mm
      depth = 4200mm
      floorFinish = "aa1"
      skirtingAssembly = "aa9"
      skirtingHeight = 80mm
      ceilingAssembly = "da5"
      ceilingHeight = 2650mm
    }
    space "Bedroom" #a2 {
      use = "bedroom"
      x = 4800mm
      y = 0mm
      width = 3600mm
      depth = 4200mm
      floorFinish = "aa1"
      skirtingAssembly = "aa9"
      skirtingHeight = 80mm
      ceilingAssembly = "da5"
      ceilingHeight = 2650mm
    }
  }
  wall "Living south" #w1 {
    owner = "a1"
    face = "south"
    assembly = "c2"
    door "Front door" #d1 { type = "de1" along = 1800mm }
  }
  wall "Living west" #w2 {
    owner = "a1"
    face = "west"
    assembly = "c2"
    window "Living window" #d2 { type = "dw1" along = 1500mm }
  }
  wall "Living north" #w3 {
    owner = "a1"
    face = "north"
    assembly = "c2"
  }
  wall "Partition" #w4 {
    owner = "a1"
    face = "east"
    neighbor = "a2"
    assembly = "c1"
    door "Bedroom door" #d3 { type = "de3" along = 2600mm }
  }
  wall "Bedroom south" #w5 {
    owner = "a2"
    face = "south"
    assembly = "c2"
    window "Bedroom window" #d4 { type = "dw1" along = 1200mm }
  }
  wall "Bedroom east" #w6 {
    owner = "a2"
    face = "east"
    assembly = "c2"
  }
  wall "Bedroom north" #w7 {
    owner = "a2"
    face = "north"
    assembly = "c2"
  }
}
';

function loadZRoofPlan():Plan return HouseFiles.load("housing-t2-z-roof.hxon");

function assertOrthogonal(run:materia.mep.MepRouter.RoutedRun):Void {
  for (i in 1...run.points.length) {
    final a = run.points[i - 1];
    final b = run.points[i];
    final dx = Math.abs(b.x - a.x) > 0.1 ? 1 : 0;
    final dy = Math.abs(b.y - a.y) > 0.1 ? 1 : 0;
    final dz = Math.abs(b.z - a.z) > 0.1 ? 1 : 0;
    Expect.equal(dx + dy + dz, 1);
  }
}

function clashSummary(routed:materia.mep.MepRouter.RoutedMep):String
  return [for (c in routed.clashes) '${c.run}[${c.segment}]:${c.other}(${c.overlap})'].join("; ");

@:test function electricalSkirtingAndLoftCircuitAcrossTwoRooms():Void {
  final plan = FramingPipeline.load(twoRoomHouse, extensions: MepAuthoring.extensions()).unwrap();
  final framing = ResolvedFraming(plan.building);

  final intent = MepPlanIntent([
    // Distribution board on Living south wall, west of the entry door.
    MepEndpoint.onWall("db1", "electrical", "board", {
      wallId: "w1",
      alongMm: 900.0,
      heightMm: 1550.0,
      offsetMm: -49.0,
      spaceId: "a1"
    }, {label: "Distribution board"}),
    // 3 sockets in Living (west wall below/beside window + north wall).
    MepEndpoint.onWall("sk1", "electrical", "socket", {
      wallId: "w2",
      alongMm: 900.0,
      heightMm: 450.0,
      offsetMm: -49.0,
      spaceId: "a1"
    }, {
      label: "Living west south",
      circuit: "04"
    }),
    MepEndpoint.onWall("sk2", "electrical", "socket", {
      wallId: "w2",
      alongMm: 3300.0,
      heightMm: 450.0,
      offsetMm: -49.0,
      spaceId: "a1"
    }, {
      label: "Living west north",
      circuit: "04"
    }),
    MepEndpoint.onWall("sk3", "electrical", "socket", {
      wallId: "w3",
      alongMm: 2100.0,
      heightMm: 450.0,
      offsetMm: -49.0,
      spaceId: "a1"
    }, {
      label: "Living north",
      circuit: "04"
    }),
    // 2 sockets in Bedroom (south wall beside window + east wall).
    MepEndpoint.onWall("sk4", "electrical", "socket", {
      wallId: "w5",
      alongMm: 750.0,
      heightMm: 450.0,
      offsetMm: -49.0,
      spaceId: "a2"
    }, {
      label: "Bedroom south",
      circuit: "04"
    }),
    MepEndpoint.onWall("sk5", "electrical", "socket", {
      wallId: "w6",
      alongMm: 2100.0,
      heightMm: 450.0,
      offsetMm: -49.0,
      spaceId: "a2"
    }, {
      label: "Bedroom east",
      circuit: "04"
    })
  ], [
    CircuitIntent("c04", "electrical", "db1", ["sk1", "sk2", "sk3", "sk4", "sk5"], 20.0,
      HollowSkirting(190.0, 10.0), "Power sockets", "04", 8)
  ]);

  final routed = MepRouter.route(plan, intent, framing).unwrap();
  Expect.equal(clashSummary(routed), "");
  Expect.equal(routed.slopeViolations.length, 0);
  Expect.that(routed.runs.length >= 2);
  Expect.that(routed.totalLengthM() > 10.0);

  // Every derived electrical segment must be strictly orthogonal.
  for (r in routed.runs) assertOrthogonal(r);

  // Skirting runs at z=190mm must sit inside the room's hollow skirting.
  final segments = routed.toServiceSegments();
  final skirtingSegs = segments.filter(s -> Math.abs(s.a.z - 190.0) < 0.5 && Math.abs(s.b.z - 190.0) < 0.5
    && s.length() > 100.0);
  Expect.that(skirtingSegs.length >= 2);
  for (s in skirtingSegs) Expect.that(ServiceLayout.inSkirting(plan.building, s));

  // Electrical containment tree must validate cleanly in ServiceReview.
  final review = routed.toServiceReview();
  Expect.that((review.circuitMetres.get("04") ?? 0.0) > 10.0);

  // Round-trip generated HXON through Plan.load + ServiceLayout + ServiceReview.clashes!
  final hxon = routed.toHxon(plan);
  final enriched = (twoRoomHouse.splitOnceLast("}")?.before ?? twoRoomHouse) + "\n" + hxon + "}\n";
  final reloaded = FramingPipeline.load(enriched, extensions: MepAuthoring.extensions()).unwrap();
  Expect.equal(ServiceLayout.resolve(reloaded).unwrap().length, segments.length);
  Expect.equal(ServiceReview.clashes(reloaded).unwrap().length, 0);

  // CSV summary includes header + one row per routed run.
  final csvLines = routed.csv().trim().split("\r\n");
  Expect.equal(csvLines.length, routed.runs.length + 1);
  Expect.that(csvLines[0].startsWith("run,label,system,corridor"));
}

@:test function automaticIpe160GirderHopOnZRoof():Void {
  final plan = loadZRoofPlan();
  final framing = ResolvedFraming(plan.building);

  // Verify the Z-roof model actually has both IPE160 girders.
  final purlinSteel = PurlinRoof.resolve(plan.building)[0];
  final girders = purlinSteel.parts.filter(p -> p.role == "girder");
  Expect.equal(girders.length, 2);

  // Route a living-room loft trunk straight across both IPE160 girders (ff2 at x=3600 and ff3 at x=7200)
  // at drop = -230mm (z = 3030mm), which intersects the girders' z = [3000, 3160]mm band.
  final intent = MepPlanIntent([
    MepEndpoint.inSpace("trunk_west", "electrical", "board", {
      spaceId: "a1",
      xMm: 2500.0,
      yMm: 3050.0,
      zMm: -230.0,
      fromCeiling: true
    }, {label: "Loft trunk west"}),
    MepEndpoint.inSpace("trunk_east", "electrical", "appliance", {
      spaceId: "a1",
      xMm: 8500.0,
      yMm: 3050.0,
      zMm: -230.0,
      fromCeiling: true
    }, {
      label: "Loft trunk east",
      circuit: "09"
    })
  ], [
    CircuitIntent("z_trunk", "electrical", "trunk_west", ["trunk_east"], 20.0, LoftTrunk(-230.0, 30.0),
      "Living room loft trunk", "09")
  ]);

  final routed = MepRouter.route(plan, intent, framing).unwrap();
  Expect.equal(clashSummary(routed), "");
  Expect.equal(routed.runs.length, 1);

  final trunkRun = routed.run("z_trunk") ?? throw Exception("Missing z_trunk run");
  assertOrthogonal(trunkRun);

  // Must automatically hop both IPE160 girders (ff2 and ff3) with zero manual waypoints.
  Expect.equal(trunkRun.girderHops.length, 2);
  final hoppedIds = [for (h in trunkRun.girderHops) h.obstacleId];
  Expect.that(hoppedIds.contains("ff2"));
  Expect.that(hoppedIds.contains("ff3"));
  for (h in trunkRun.girderHops) {
    Expect.equal(h.direction, "over");
    Expect.that(h.hopZ >= 3190.0);
    Expect.that(h.clearanceMm >= 29.5);
  }

  // Built-in girder clearance audit confirms every girder clearance passes.
  Expect.equal(routed.girderClearances.length, 2);
  for (gc in routed.girderClearances) {
    Expect.that(gc.ok);
    Expect.that(gc.minClearanceMm >= 29.5);
  }

  // Also test a trunk closer to the south eave (y=900mm) where the sloped roof panel sits low,
  // verifying the router still achieves 0 clashes (automatically stepping under if over hits the roof).
  final eaveIntent = MepPlanIntent([
    MepEndpoint.inSpace("eave_w", "electrical", "board", {
      spaceId: "a1",
      xMm: 2500.0,
      yMm: 900.0,
      zMm: -230.0,
      fromCeiling: true
    }, {label: "Eave trunk west"}),
    MepEndpoint.inSpace("eave_e", "electrical", "appliance", {
      spaceId: "a1",
      xMm: 8500.0,
      yMm: 900.0,
      zMm: -230.0,
      fromCeiling: true
    }, {
      label: "Eave trunk east",
      circuit: "10"
    })
  ], [
    CircuitIntent("eave_trunk", "electrical", "eave_w", ["eave_e"], 20.0, LoftTrunk(-230.0, 30.0),
      "South eave trunk", "10")
  ]);
  final eaveRouted = MepRouter.route(plan, eaveIntent, framing).unwrap();
  Expect.equal(eaveRouted.clashes.length, 0);
  final eaveRun = eaveRouted.run("eave_trunk") ?? throw Exception("Missing eave_trunk run");
  Expect.equal(eaveRun.girderHops.length, 2);
  assertOrthogonal(eaveRun);
}

@:test function itedTelecomStarTopology():Void {
  final plan = FramingPipeline.load(twoRoomHouse, extensions: MepAuthoring.extensions()).unwrap();
  final framing = ResolvedFraming(plan.building);

  final intent = MepPlanIntent([
    MepEndpoint.onWall("ati", "telecom", "cabinet", {
      wallId: "w1",
      alongMm: 900.0,
      heightMm: 1200.0,
      offsetMm: -49.0,
      spaceId: "a1"
    }, {label: "ATI cabinet"}),
    MepEndpoint.onWall("zap", "telecom", "main-outlet", {
      wallId: "w3",
      alongMm: 2100.0,
      heightMm: 450.0,
      offsetMm: -49.0,
      spaceId: "a1"
    }, {label: "Living ZAP"}),
    MepEndpoint.onWall("d_bed1", "telecom", "outlet", {
      wallId: "w5",
      alongMm: 750.0,
      heightMm: 450.0,
      offsetMm: -49.0,
      spaceId: "a2"
    }, {label: "Bedroom south data"}),
    MepEndpoint.onWall("d_bed2", "telecom", "outlet", {
      wallId: "w6",
      alongMm: 2100.0,
      heightMm: 450.0,
      offsetMm: -49.0,
      spaceId: "a2"
    }, {label: "Bedroom east data"})
  ], [
    CircuitIntent("ited", "telecom", "ati", ["zap", "d_bed1", "d_bed2"], 25.0, LoftTrunk(-230.0, 30.0),
      "ITED star network")
  ]);

  final routed = MepRouter.route(plan, intent, framing).unwrap();
  Expect.equal(clashSummary(routed), "");
  // 3 independent star conduits from ATI cabinet to each outlet.
  Expect.equal(routed.runs.length, 3);
  final ends:Array<String> = [];
  for (r in routed.runs) {
    Expect.equal(r.system, "telecom");
    Expect.equal(r.points[0].id, "ati");
    final lastId = r.points[r.points.length - 1].id;
    Expect.that(!ends.contains(lastId));
    ends.push(lastId);
    Expect.that(r.lengthM > 3.0);
    Expect.that(r.bendCount >= 4 && r.bendCount <= 14);
    assertOrthogonal(r);
  }
  Expect.equal(ends.join(","), "zap,d_bed1,d_bed2");
}

@:test function plumbingAndHvacGravityCondensateSlope():Void {
  final plan = FramingPipeline.load(twoRoomHouse, extensions: MepAuthoring.extensions()).unwrap();
  final framing = ResolvedFraming(plan.building);

  final intent = MepPlanIntent([
    // AC indoor unit -> outdoor condenser on Living north exterior wall w3 (between studs at along=2100mm).
    MepEndpoint.onWall("ac_in", "refrigerant", "", {
      wallId: "w3",
      alongMm: 2100.0,
      heightMm: 2400.0,
      offsetMm: 10.0,
      spaceId: "a1"
    }, {label: "AC indoor refrigerant"}),
    MepEndpoint.onWall("ac_out", "refrigerant", "outdoor-unit", {
      wallId: "w3",
      alongMm: 2100.0,
      heightMm: 350.0,
      offsetMm: -450.0,
      spaceId: "a1"
    }, {label: "AC outdoor unit"}),
    MepEndpoint.onWall("cond_in", "condensate", "", {
      wallId: "w3",
      alongMm: 2180.0,
      heightMm: 2370.0,
      offsetMm: 10.0,
      spaceId: "a1"
    }, {label: "AC condensate start"}),
    MepEndpoint.onWall("cond_out", "condensate", "", {
      wallId: "w3",
      alongMm: 2180.0,
      heightMm: -50.0,
      offsetMm: -450.0,
      spaceId: "a1"
    }, {label: "AC condensate drain"}),
    // Wet-core manifold -> basin cold/hot along north wall chase + under-slab gravity waste drain.
    MepEndpoint.onWall("cold_man", "cold", "", {
      wallId: "w3",
      alongMm: 900.0,
      heightMm: 600.0,
      offsetMm: 40.0,
      spaceId: "a1"
    }, {label: "Cold manifold"}),
    MepEndpoint.onWall("cold_tap", "cold", "", {
      wallId: "w3",
      alongMm: 3200.0,
      heightMm: 600.0,
      offsetMm: 40.0,
      spaceId: "a1"
    }, {label: "Basin cold"}),
    MepEndpoint.onWall("hot_man", "hot", "", {
      wallId: "w3",
      alongMm: 900.0,
      heightMm: 700.0,
      offsetMm: 40.0,
      spaceId: "a1"
    }, {label: "Hot manifold"}),
    MepEndpoint.onWall("hot_tap", "hot", "", {
      wallId: "w3",
      alongMm: 3200.0,
      heightMm: 700.0,
      offsetMm: 40.0,
      spaceId: "a1"
    }, {label: "Basin hot"}),
    MepEndpoint.inSpace("waste_in", "waste", "", {spaceId: "a1", xMm: 3200.0, yMm: 3800.0, zMm: 450.0},
      {label: "Basin trap"}),
    MepEndpoint.inSpace("waste_out", "waste", "", {spaceId: "a1", xMm: 900.0, yMm: 3800.0, zMm: -400.0},
      {label: "Main drain stack"})
  ], [], [
    PipeIntent("p_ref", "refrigerant", "ac_in", "ac_out", 40.0, WallCavity, "AC refrigerant"),
    PipeIntent("p_cond", "condensate", "cond_in", "cond_out", 20.0, WallCavity, "AC condensate", 2.0),
    PipeIntent("p_cold", "cold", "cold_man", "cold_tap", 20.0, ServiceChase("w3"), "Cold supply"),
    PipeIntent("p_hot", "hot", "hot_man", "hot_tap", 20.0, ServiceChase("w3"), "Hot supply"),
    PipeIntent("p_waste", "waste", "waste_in", "waste_out", 50.0, UnderSlab(250.0), "Basin waste", 2.0)
  ]);

  final routed = MepRouter.route(plan, intent, framing).unwrap();
  Expect.equal(clashSummary(routed), "");
  Expect.equal(routed.runs.length, 5);
  Expect.equal(routed.slopeViolations.length, 0);

  // Verify every segment of condensate & waste descends strictly with >= 2% slope on horizontal runs.
  for (id in ["p_cond", "p_waste"]) {
    final run = routed.run(id) ?? throw Exception('Missing $id');
    Expect.that(run.points.length >= 2);
    for (i in 1...run.points.length) {
      final a = run.points[i - 1];
      final b = run.points[i];
      Expect.that(b.z < a.z);
      final h = Math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
      if (h > 1.0) Expect.that((a.z - b.z) / h * 100.0 >= 1.99);
    }
  }

  // Impossible uphill condensate drain must be rejected with typed Err.
  final uphillIntent = MepPlanIntent([
    MepEndpoint.onWall("c_low", "condensate", "", {
      wallId: "w3",
      alongMm: 2180.0,
      heightMm: 500.0,
      offsetMm: 10.0,
      spaceId: "a1"
    }, {label: "Low start"}),
    MepEndpoint.onWall("c_high", "condensate", "", {
      wallId: "w3",
      alongMm: 2180.0,
      heightMm: 900.0,
      offsetMm: -450.0,
      spaceId: "a1"
    }, {label: "High end"})
  ], [], [
    PipeIntent("p_bad_uphill", "condensate", "c_low", "c_high", 20.0, WallCavity, "Impossible uphill", 2.0)
  ]);
  switch MepRouter.route(plan, uphillIntent, framing) {
    case Ok(_): Expect.that(false);
    case Err(msg): Expect.that(msg.contains("uphill"));
  }

  // Insufficient drop for required 2% slope over 3000mm (needs 60mm, only 20mm available) must also return Err.
  final flatIntent = MepPlanIntent([
    MepEndpoint.inSpace("w_a", "waste", "", {spaceId: "a1", xMm: 500.0, yMm: 2000.0, zMm: 400.0}, {label: "Start"}),
    MepEndpoint.inSpace("w_b", "waste", "", {spaceId: "a1", xMm: 3500.0, yMm: 2000.0, zMm: 380.0},
      {label: "Too shallow"})
  ], [], [
    PipeIntent("p_bad_slope", "waste", "w_a", "w_b", 50.0, UnderSlab(100.0), "Too shallow", 2.0)
  ]);
  switch MepRouter.route(plan, flatIntent, framing) {
    case Ok(_): Expect.that(false);
    case Err(msg): Expect.that(msg.contains("slope"));
  }
}

@:test function manualViaOverrideAndRoomRemovalStability():Void {
  final plan = FramingPipeline.load(twoRoomHouse, extensions: MepAuthoring.extensions()).unwrap();
  final framing = ResolvedFraming(plan.building);

  final pinnedVia = MepWaypoint.at(2400.0, 2100.0, 3030.0, "pinned_hub");
  final fullIntent = MepPlanIntent([
    MepEndpoint.onWall("db1", "electrical", "board", {
      wallId: "w1",
      alongMm: 900.0,
      heightMm: 1550.0,
      offsetMm: -49.0,
      spaceId: "a1"
    }, {label: "Board"}),
    MepEndpoint.onWall("l_a1", "electrical", "socket", {
      wallId: "w3",
      alongMm: 2100.0,
      heightMm: 450.0,
      offsetMm: -49.0,
      spaceId: "a1"
    }, {
      label: "Living socket",
      circuit: "04"
    }),
    MepEndpoint.onWall("l_a2", "electrical", "socket", {
      wallId: "w6",
      alongMm: 2100.0,
      heightMm: 450.0,
      offsetMm: -49.0,
      spaceId: "a2"
    }, {
      label: "Bedroom socket",
      circuit: "04"
    })
  ], [
    CircuitIntent("c_via", "electrical", "db1", ["l_a1", "l_a2"], 20.0, LoftTrunk(-230.0, 30.0),
      "Pinned loft circuit", "04", 4, [pinnedVia], CircuitTopology.TrunkAndBranch)
  ], [], [
    ManualRunIntent("m_spare", "Manual spare conduit", "cold", 20.0, "10", [
      MepWaypoint.at(1200.0, 1200.0, 3080.0, "ms1"),
      MepWaypoint.at(2600.0, 1200.0, 3080.0, "ms2")
    ])
  ]);

  final fullRouted = MepRouter.route(plan, fullIntent, framing).unwrap();
  Expect.equal(clashSummary(fullRouted), "");

  // Explicit `via` waypoint must appear verbatim in the routed polyline.
  final mainRun = fullRouted.run("c_via") ?? throw Exception("Missing c_via run");
  final foundPin = mainRun.points.find(p -> p.id == "pinned_hub");
  Expect.that(foundPin != null);
  if (foundPin != null) {
    Expect.equal(foundPin.x, 2400.0);
    Expect.equal(foundPin.y, 2100.0);
    Expect.equal(foundPin.z, 3030.0);
  }

  // Manual override run passes through verbatim.
  final manualRun = fullRouted.run("m_spare") ?? throw Exception("Missing m_spare run");
  Expect.that(manualRun.manual);
  Expect.equal(manualRun.points.length, 2);
  Expect.equal(manualRun.points[0].id, "ms1");
  Expect.equal(manualRun.points[1].id, "ms2");
  Expect.equal(manualRun.lengthM, 1.4);

  // Removing room a2's endpoints cleanly regenerates the remaining circuit with zero dangling waypoints.
  final reducedIntent = fullIntent.withoutSpace("a2", plan);
  Expect.equal(reducedIntent.endpoints.length, 2);
  Expect.equal(reducedIntent.circuits.length, 1);
  Expect.equal(reducedIntent.circuits[0].targetIds.join(","), "l_a1");

  final reducedRouted = MepRouter.route(plan, reducedIntent, framing).unwrap();
  Expect.equal(clashSummary(reducedRouted), "");
  // Zero references to removed room a2's endpoint l_a2 anywhere in derived runs or endpoints.
  Expect.that(!reducedRouted.endpoints.exists(e -> e.id == "l_a2"));
  for (r in reducedRouted.runs) Expect.that(!r.points.exists(p -> p.id == "l_a2"));
  // Pinned via point is still preserved verbatim in the reduced circuit.
  final reducedMain = reducedRouted.run("c_via") ?? throw Exception("Missing reduced c_via");
  Expect.that(reducedMain.points.exists(p -> p.id == "pinned_hub" && p.x == 2400.0 && p.y == 2100.0 && p.z == 3030.0));
  // Shorter total electrical length after removing Bedroom socket.
  Expect.that(reducedRouted.totalLengthM() < fullRouted.totalLengthM());

  // Enforce maxPointsPerCircuit limit.
  final overLimit = MepPlanIntent(fullIntent.endpoints, [
    CircuitIntent("c_limit", "electrical", "db1", ["l_a1", "l_a2"], 20.0, LoftTrunk(-230.0, 30.0), "Over limit",
      "04", 1)
  ]);
  switch MepRouter.route(plan, overLimit, framing) {
    case Ok(_): Expect.that(false);
    case Err(msg): Expect.that(msg.contains("maxPointsPerCircuit"));
  }
}

@:test function existingServicePointsObstacleExtractionAndDeterminism():Void {
  final base = HouseFiles.source("housing-t2-z-roof.hxon");
  final split = base.splitOnceLast("}") ?? throw Exception("Expected closing brace");
  final withPoints = split.before
    + '  servicePoint "Loft west" #lp_west { space = #a1 x = 2500mm y = 3050mm height = 3030mm }\n'
    + '  servicePoint "Loft east" #lp_east { space = #a1 x = 8500mm y = 3050mm height = 3030mm }\n}\n';
  final plan = FramingPipeline.load(withPoints, extensions: MepAuthoring.extensions()).unwrap();
  final framing = ResolvedFraming(plan.building);
  final extracted = MepRouter.extractObstacles(plan, framing).unwrap();
  Expect.equal(extracted.count(o -> o.role == "girder"), 2);
  Expect.that(extracted.exists(o -> o.role == "purlin"));
  Expect.that(extracted.exists(o -> o.role == "opening"));
  Expect.that(extracted.exists(o -> o.role == "steel"));

  // Existing ServicePoints from the real housing plan resolve cleanly and route deterministically.
  final intent = MepPlanIntent([
    MepEndpoint.existing("src_pt", "electrical", "board", "lp_west", {label: "West trunk start"}),
    MepEndpoint.existing("dst_pt", "electrical", "appliance", "lp_east", {label: "East trunk end", circuit: "08"})
  ], [
    CircuitIntent("det_trunk", "electrical", "src_pt", ["dst_pt"], 20.0, LoftTrunk(-230.0, 30.0),
      "Deterministic Z-roof trunk", "08")
  ]);

  final first = MepRouter.route(plan, intent, framing).unwrap();
  final second = MepRouter.route(plan, intent, framing).unwrap();
  Expect.equal(clashSummary(first), "");
  Expect.equal(first.totalGirderHops(), 2);
  Expect.equal(first.csv(), second.csv());
  Expect.equal(first.toHxon(plan), second.toHxon(plan));
}
