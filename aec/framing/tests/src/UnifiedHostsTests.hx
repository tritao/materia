import materia.drawing.Sheet;
import materia.drawing.SheetSvg;
import materia.framing.AssemblyPlan;
import materia.framing.AssemblyPlan.KitLimits;
import materia.framing.FabricationSheets;
import materia.framing.GeneralRoofFraming.RoofMemberRole;
import materia.framing.HouseManual;
import materia.framing.ManufacturingReport;
import materia.framing.OrientedBox;
import materia.framing.ProductionPlan.ProductionLimits;
import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.WallGuide;
import materia.framing.WallSheathing;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.json.JsonValue;
import std.test.Expect;

function sheetLabels(sheet:Sheet):Array<String> {
  final list:Array<String> = [];
  for (mark in sheet.marks) {
    switch mark {
      case Label(_, _, text, _, _) | VerticalLabel(_, _, text, _, _): list.push(text);
      default:
    }
  }
  for (view in sheet.views) {
    for (mark in view.marks) {
      switch mark {
        case Label(_, _, text, _, _) | VerticalLabel(_, _, text, _, _): list.push(text);
        default:
      }
    }
  }
  return list;
}

function arrayField(value:JsonValue, name:String):Array<JsonValue> return switch value.field(name) {
  case List(items): items;
  default: throw Exception('Missing array field "$name"');
}

@:test function unifiedHostsCoverWallsFloorsAndGeneralRoofOnTwoStoreyHipHouse():Void {
  HouseFiles.ensureVirtualFs();
  final plan = FramingPipeline.loadFile("../examples/housing-two-storey-hip.hxon",
    extensions: MepAuthoring.extensions()).unwrap();
  final framing = ResolvedFraming(plan.building);

  // Unified host view preserves existing fields and covers walls, floors, and general roofs.
  final hosts = framing.hosts();
  final expectedCount = framing.walls.length + framing.floors.length + framing.cassettes.length
    + framing.generalRoofs.length;
  Expect.equal(hosts.length, expectedCount);
  Expect.equal(hosts.count(h -> h.isWall()), framing.walls.length);
  Expect.equal(hosts.count(h -> h.isFloor()), framing.floors.length);
  Expect.equal(hosts.count(h -> h.isRoof()), framing.cassettes.length + framing.generalRoofs.length);
  Expect.equal(framing.roofs().length, 1);
  Expect.equal(framing.cassettes.length, 0);
  Expect.equal(framing.generalRoofs.length, 1);
  Expect.that(framing.floors.length > 0);
  Expect.that(ResolvedFraming.connected(plan.building));

  final rf = framing.generalRoofs[0];
  final roofHost = framing.hostById(rf.id, rf.roof.spec.level) ?? throw Exception("Missing roof host");
  Expect.equal(roofHost.kind(), "General roof");
  Expect.equal(roofHost.schedule.length, rf.members.length);
  Expect.equal(roofHost.fastenerCount(), rf.connections.length);

  final floor0 = framing.floors[0];
  final floorHost = framing.hostById(floor0.panel.id, floor0.storey.id) ?? throw Exception("Missing floor host");
  Expect.equal(floorHost.kind(), "Floor");
  Expect.equal(floorHost.schedule.length, floor0.schedule.length);

  // Hardware index resolves every general roof connection and floor rivet without Review fallback.
  final hardware = framing.hardwareById();
  for (conn in rf.connections) Expect.equal(hardware.get(conn.id) ?? "", "R48");
  for (floor in framing.floors) {
    for (pin in floor.rivets) Expect.that(hardware.exists(pin.id));
  }
}

@:test function fabricationSheetsCoverFloorsAndGeneralRoofOnTwoStoreyHipHouse():Void {
  HouseFiles.ensureVirtualFs();
  final plan = FramingPipeline.loadFile("../examples/housing-two-storey-hip.hxon",
    extensions: MepAuthoring.extensions()).unwrap();
  final framing = ResolvedFraming(plan.building);
  final rf = framing.generalRoofs[0];
  final sheets = FabricationSheets.pages(plan.building, framing);

  // Every wall, floor, and general roof sheet is valid A3 layout and renders to SVG cleanly.
  Expect.that(sheets.length > framing.walls.length + framing.floors.length + rf.topology.faces.length);
  for (sheet in sheets) Expect.equal(sheet.problem(), "");

  // Floor framing plans exist for every LGS floor panel with joists and rim tracks.
  for (floor in framing.floors) {
    final floorSheet = sheets.find(s -> s.id == floor.panel.id)
      ?? throw Exception('Missing floor sheet ${floor.panel.id}');
    final labels = sheetLabels(floorSheet);
    Expect.that(labels.exists(t -> t.contains("LGS floor framing plan")));
    Expect.that(labels.exists(t -> t == "JSTART"));
    Expect.that(labels.exists(t -> t == "RTSTART"));
    Expect.that(SheetSvg.render(floorSheet).unwrap().contains('width="420mm" height="297mm"'));
  }

  // General roof plan, per-face developed sheets, dormer detail, and cut schedule sheets exist.
  final planSheet = sheets.find(s -> s.id == rf.id + "-plan")
    ?? throw Exception("Missing general roof plan sheet");
  final planText = sheetLabels(planSheet).join("\n");
  Expect.that(planText.contains("General roof framing plan"));
  Expect.that(planText.contains("ridge"));
  Expect.that(planText.contains("hip"));
  Expect.that(planText.contains("valley"));
  Expect.that(SheetSvg.render(planSheet).unwrap().contains('width="420mm" height="297mm"'));

  for (face in rf.topology.faces) {
    final faceSheet = sheets.find(s -> s.id == rf.id + "-face-" + face.index)
      ?? throw Exception('Missing roof face sheet ${face.index}');
    Expect.that(sheetLabels(faceSheet).exists(t -> t.contains('Face ${face.index}')));
  }

  final dormer = rf.dormers[0];
  final dormerSheet = sheets.find(s -> s.id == rf.id + "-dormer-" + dormer.id)
    ?? throw Exception("Missing dormer sheet");
  final dormerText = sheetLabels(dormerSheet).join("\n");
  Expect.that(dormerText.contains('Dormer #${dormer.id}'));
  Expect.that(dormerText.contains("dormer-"));
  Expect.that(SheetSvg.render(dormerSheet).unwrap().contains('width="420mm" height="297mm"'));

  final scheduleSheets = sheets.filter(s -> s.id.startsWith(rf.id + "-schedule-"));
  Expect.that(scheduleSheets.length >= 2);
  final scheduleText = [for (s in scheduleSheets) sheetLabels(s).join("\n")].join("\n");
  Expect.that(scheduleText.contains("ridge-beam"));
  Expect.that(scheduleText.contains("hip-rafter"));
  Expect.that(scheduleText.contains("valley-rafter"));
  Expect.that(scheduleText.contains("jack-rafter"));
  Expect.that(scheduleText.contains("dormer-rafter"));
  Expect.that(scheduleText.contains("BEVEL"));
  Expect.that(scheduleText.contains("PLUMB"));
}

@:test function houseManualAndWallGuideIncludeFloorsAndGeneralRoofOnTwoStoreyHipHouse():Void {
  HouseFiles.ensureVirtualFs();
  final plan = FramingPipeline.loadFile("../examples/housing-two-storey-hip.hxon",
    extensions: MepAuthoring.extensions()).unwrap();
  final framing = ResolvedFraming(plan.building);
  final rf = framing.generalRoofs[0];
  final assembly = AssemblyPlan(framing, KitLimits(revision: "SERRA-01"), ProductionLimits());
  final manual = HouseManual(assembly);

  Expect.equal(manual.unlinked, 0);
  Expect.equal(manual.walls.length, framing.walls.length);
  Expect.that(manual.joints.length >= rf.connections.length);
  // Zero Review hardware fallbacks across walls, floors, and general roof connections.
  Expect.equal(manual.joints.count(j -> j.code == "Review"), 0);
  Expect.that(manual.joints.exists(j -> j.hosts.contains(rf.id)));
  Expect.that(manual.joints.exists(j -> framing.floors.exists(f -> j.hosts.contains(f.panel.id))));

  final data = manual.payload();
  final wallsJson = arrayField(data, "walls");
  final floorsJson = arrayField(data, "floors");
  final roofsJson = arrayField(data, "roofs");
  final pinsJson = arrayField(data, "pins");
  Expect.equal(wallsJson.length, framing.walls.length);
  Expect.equal(floorsJson.length, framing.floors.length);
  Expect.equal(roofsJson.length, 1);
  Expect.equal(pinsJson.length, manual.joints.length);

  // Every floor payload carries joists and rim tracks with 3D world axes.
  var floorPartsTotal = 0;
  for (fl in floorsJson) {
    final parts = arrayField(fl, "parts");
    floorPartsTotal += parts.length;
    Expect.that(parts.exists(p -> p.field("role")?.asText() == "joist"));
    Expect.that(parts.exists(p -> p.field("role")?.asText() == "rim-track"));
    for (p in parts) Expect.equal(arrayField(p, "axis").length, 2);
  }
  var expectedFloorParts = 0;
  for (f in framing.floors) expectedFloorParts += f.schedule.length;
  Expect.equal(floorPartsTotal, expectedFloorParts);

  // General roof payload carries all rafters, hips, valleys, jacks, and dormer framing with cut metadata.
  final roofJson = roofsJson[0];
  Expect.equal(roofJson.field("id")?.asText() ?? "", rf.id);
  Expect.equal(roofJson.field("kind")?.asText() ?? "", "general-roof");
  final roofParts = arrayField(roofJson, "parts");
  Expect.equal(roofParts.length, rf.members.length);
  Expect.that(roofParts.exists(p -> p.field("role")?.asText() == "ridge-beam"));
  Expect.that(roofParts.exists(p -> p.field("role")?.asText() == "hip-rafter"));
  Expect.that(roofParts.exists(p -> p.field("role")?.asText() == "valley-rafter"));
  Expect.that(roofParts.exists(p -> p.field("role")?.asText() == "jack-rafter"));
  Expect.that(roofParts.exists(p -> p.field("role")?.asText() == "dormer-rafter"));
  Expect.that(roofParts.exists(p -> (p.field("endCut")?.asText() ?? "").contains("BEVEL")));

  final html = manual.html();
  Expect.that(!html.contains("HOUSE_MANUAL_DATA"));
  Expect.that(html.contains(rf.id));
  Expect.that(html.contains(framing.floors[0].panel.id));
  Expect.that(manual.csv().contains(rf.id));

  // WallGuide resolves hardware cleanly on both ground and upper storey walls.
  final groundWall = framing.walls.find(w -> w.storey.id == "10") ?? throw Exception("Missing ground wall");
  final upperWall = framing.walls.find(w -> w.storey.id == "20") ?? throw Exception("Missing upper wall");
  for (w in [groundWall, upperWall]) {
    final guide = WallGuide(assembly, w.wall.id, w.storey.id);
    Expect.equal(guide.unlinked, 0);
    Expect.equal(guide.fixings.count(f -> f.hardware == "Review"), 0);
  }
}

@:test function orientedBoxCutListMachiningTakeoffAndReportCoverFloorsAndGeneralRoof():Void {
  HouseFiles.ensureVirtualFs();
  final plan = FramingPipeline.loadFile("../examples/housing-two-storey-hip.hxon",
    extensions: MepAuthoring.extensions()).unwrap();
  final framing = ResolvedFraming(plan.building);
  final rf = framing.generalRoofs[0];

  // OrientedBox.steel covers walls, floors, AND every general roof member with exact endpoint containment.
  final boxes = OrientedBox.steel(framing);
  final roofBoxes = boxes.filter(b -> b.id.startsWith(rf.id + "/"));
  final floorBoxes = boxes.filter(b -> framing.floors.exists(f -> b.id.startsWith(f.panel.id + "/")));
  Expect.equal(roofBoxes.length, rf.members.length);
  var expectedFloorMembers = 0;
  for (f in framing.floors) expectedFloorMembers += f.schedule.length;
  Expect.equal(floorBoxes.length, expectedFloorMembers);
  for (m in rf.members) {
    final box = roofBoxes.find(b -> b.id == rf.id + "/" + m.id)
      ?? throw Exception('Missing OrientedBox for ${m.id}');
    Expect.that(box.square(m.start.x, m.start.y, m.start.z) < 1e-4);
    Expect.that(box.square(m.end.x, m.end.y, m.end.z) < 1e-4);
    final mid = m.stationPoint(m.length / 2);
    Expect.that(box.square(mid.x, mid.y, mid.z) < 1e-6);
  }

  // SteelFraming.cutList & machiningSchedule include floors and general roofs (and match resolved vs unresolved).
  final cutResolved = SteelFraming.cutList(plan.building, framing);
  final cutDirect = SteelFraming.cutList(plan.building);
  Expect.equal(cutResolved, cutDirect);
  final cutLines = cutResolved.trim().split("\n");
  Expect.that(cutLines.exists(l -> l.contains('"${rf.id}"') && l.contains("joint/edge/")));
  Expect.that(cutLines.exists(l -> l.contains('"${rf.id}"') && l.contains("dormer/")));
  Expect.that(cutLines.exists(l -> l.contains('"${framing.floors[0].panel.id}"') && l.contains("C150S41")));

  final machResolved = SteelFraming.machiningSchedule(plan.building, framing);
  final machDirect = SteelFraming.machiningSchedule(plan.building);
  Expect.equal(machResolved, machDirect);
  Expect.that(machResolved.contains('"${rf.id}"'));
  Expect.that(machResolved.contains(",hip-rafter,"));
  Expect.that(machResolved.contains(",valley-rafter,"));
  Expect.that(machResolved.contains(",jack-rafter,"));
  Expect.that(machResolved.contains(",dormer-rafter,"));
  Expect.that(machResolved.contains(",CONNECTION_HOLE,"));
  Expect.that(machResolved.contains('"${framing.floors[0].panel.id}"'));

  // WallSheathing.takeoff includes general roof steel and roof fasteners.
  final takeoffResolved = WallSheathing.takeoff(plan.building, framing);
  final takeoffDirect = WallSheathing.takeoff(plan.building);
  Expect.equal(takeoffResolved, takeoffDirect);
  Expect.that(takeoffResolved.contains('"${rf.roof.spec.level}","${rf.id}",Steel,${rf.preset.profile},${rf.members.length},'));
  Expect.that(takeoffResolved.contains('"${rf.roof.spec.level}","${rf.id}",Fastener,Rivet'));
  Expect.that(takeoffResolved.contains('"${framing.floors[0].storey.id}","${framing.floors[0].panel.id}",Steel,C150S41,'));

  // ManufacturingReport includes Host assemblies table with floors and general roof details.
  final report = ManufacturingReport.read(framing);
  Expect.that(report.contains("## Host assemblies"));
  Expect.that(report.contains('| 20 | ${rf.id} | General roof | ${rf.members.length} | ${rf.connections.length} |'));
  Expect.that(report.contains('| 20 | ${framing.floors[0].panel.id} | Floor | ${framing.floors[0].schedule.length} |'));
  Expect.that(report.contains('${rf.topology.faces.length} faces'));
  Expect.that(report.contains('${rf.dormers.length} dormers'));
  Expect.that(report.contains("0 errors"));
}

@:test function standaloneGeneralRoofFlowsThroughUnifiedPipelineWithoutWalls():Void {
  final plan =
    FramingPipeline.load('Building "Standalone Hip" #1 {
    level "Ground" #10 {
      elevation = 0mm height = 3000mm
      space "Room" #a1 { use = "living" x = 0mm y = 0mm width = 8000mm depth = 5000mm }
    }
    roof "Hip" #r1 { level = "10" form = "hip" ridge = "x" pitch = 30 thickness = 250mm overhang = 400mm }
  }',
    extensions: MepAuthoring.extensions())
    .unwrap();
  Expect.that(ResolvedFraming.connected(plan.building));
  final framing = ResolvedFraming(plan.building);
  final rf = framing.generalRoofs[0];
  Expect.equal(framing.hosts().length, 1);
  Expect.equal(framing.roofs().length, 1);
  Expect.equal(OrientedBox.steel(framing).length, rf.members.length);
  Expect.equal(SteelFraming.cutList(plan.building), SteelFraming.cutList(plan.building, framing));
  Expect.equal(SteelFraming.machiningSchedule(plan.building), SteelFraming.machiningSchedule(plan.building, framing));
  Expect.equal(WallSheathing.takeoff(plan.building), WallSheathing.takeoff(plan.building, framing));
  Expect.that(SteelFraming.cutList(plan.building).contains('"r1/frame"'));
  Expect.that(rf.membersByRole(HipRafter).length == 4);
  final pages = FabricationSheets.pages(plan.building);
  Expect.that(pages.length >= 6);
  for (page in pages) Expect.equal(page.problem(), "");
}
