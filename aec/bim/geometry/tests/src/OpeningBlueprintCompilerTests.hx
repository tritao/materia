import materia.arch.DoorBlueprint;
import materia.arch.OpeningBlueprint;
import materia.arch.WindowBlueprint;
import materia.bim.BimSchema;
import materia.bim.IfcExporter;
import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.geometry.LiveModel;
import materia.bim.geometry.Materialize;
import materia.bim.geometry.OpeningDefinition;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.Definition;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.TypedProperty;
import std.expression.Value;
import std.test.Expect;

function propText(prop:Null<TypedProperty>):String {
  if (prop == null) throw Exception("Missing expected property");
  return cast(prop.value, String);
}

@:test function compileWindowAndDoorBlueprintsWithExactVolumeAndBounds():Void {
  // 1. Compile WindowBlueprint directly via BlueprintCompiler & OpeningDefinition.compileBlueprint.
  final winBp = WindowBlueprint.descriptor().build([
    "width" => Number(1200.0, "length"),
    "height" => Number(1200.0, "length"),
    "sill" => Number(900.0, "length"),
    "frameWidth" => Number(55.0, "length"),
    "frameDepth" => Number(90.0, "length"),
    "framePosition" => Text("centre"),
    "sillThickness" => Number(40.0, "length"),
    "sillProjection" => Number(50.0, "length"),
    "mullions" => Number(0.0, ""),
    "transoms" => Number(0.0, ""),
    "operation" => Text("fixed"),
    "frameFinish" => Text("aluminium")
  ], WindowBlueprint.host(250.0, null, null, "south")).unwrap();

  final compiledWin = OpeningDefinition.compileBlueprint(winBp).unwrap();
  defer compiledWin.close();

  // Expected exact B-rep volume:
  // perimeter frame = (1200*1200 - 1090*1090)*90 = 22,671,000 mm^3
  // sill = 1200 * (250 + 50) * 40 = 14,400,000 mm^3
  // glazing = 1090 * 8 * 1090 = 9,504,800 mm^3
  final expectedWinVol = (1200.0 * 1200.0 - 1090.0 * 1090.0) * 90.0 + 1200.0 * 300.0 * 40.0
    + 1090.0 * 1090.0 * 8.0;
  Expect.that(Math.abs(compiledWin.part.volume() - expectedWinVol) < 1.0);

  // Corner-aligned bounding box: X in [0, 1200], Y in [-50, 250], Z in [-40, 1200].
  final winBounds = compiledWin.part.shape.bounds();
  Expect.that(Math.abs(winBounds.get_min().get_x() - 0.0) < 0.01);
  Expect.that(Math.abs(winBounds.get_max().get_x() - 1200.0) < 0.01);
  Expect.that(Math.abs(winBounds.get_min().get_y() + 50.0) < 0.01);
  Expect.that(Math.abs(winBounds.get_max().get_y() - 250.0) < 0.01);
  Expect.that(Math.abs(winBounds.get_min().get_z() + 40.0) < 0.01);
  Expect.that(Math.abs(winBounds.get_max().get_z() - 1200.0) < 0.01);

  // Resolved 3D ports (DatumFrame + TopologyAnchor).
  final winOpenPort = compiledWin.port("opening") ?? throw Exception("Missing opening port");
  final winExtPort = compiledWin.port("exterior_face") ?? throw Exception("Missing exterior_face port");
  Expect.that(winOpenPort.pose.isValid() && winExtPort.pose.isValid());
  Expect.that(Math.abs(winOpenPort.frame.x - 600.0) < 0.05);
  Expect.that(Math.abs(winOpenPort.frame.y - 125.0) < 0.05);
  Expect.that(Math.abs(winOpenPort.frame.z - 600.0) < 0.05);
  Expect.that(Math.abs(winExtPort.frame.y - 80.0) < 0.05);

  // 2. Compile DoorBlueprint directly via BlueprintCompiler.
  final doorBp = DoorBlueprint.descriptor().build([
    "width" => Number(900.0, "length"),
    "height" => Number(2100.0, "length"),
    "frameWidth" => Number(55.0, "length"),
    "frameDepth" => Number(90.0, "length"),
    "framePosition" => Text("centre"),
    "thresholdHeight" => Number(0.0, "length"),
    "operation" => Text("hinged"),
    "hingeSide" => Text("left"),
    "swing" => Text("inward"),
    "finish" => Text("timber")
  ], DoorBlueprint.host(200.0, null, null, "east")).unwrap();

  final compiledDoor = BlueprintCompiler.compile(doorBp).unwrap();
  defer compiledDoor.close();

  // Exact door volume: (900*2100 - 790*2045)*90 + 790*2045*40
  final leafArea = 790.0 * 2045.0;
  final expectedDoorVol = (900.0 * 2100.0 - leafArea) * 90.0 + leafArea * 40.0;
  Expect.that(Math.abs(compiledDoor.part.volume() - expectedDoorVol) < 1.0);

  // Corner-aligned bounding box: X in [0, 900], Y in [55, 145], Z in [0, 2100].
  final doorBounds = compiledDoor.part.shape.bounds();
  Expect.that(Math.abs(doorBounds.get_min().get_x() - 0.0) < 0.01);
  Expect.that(Math.abs(doorBounds.get_max().get_x() - 900.0) < 0.01);
  Expect.that(Math.abs(doorBounds.get_min().get_y() - 55.0) < 0.01);
  Expect.that(Math.abs(doorBounds.get_max().get_y() - 145.0) < 0.01);
  Expect.that(Math.abs(doorBounds.get_min().get_z() - 0.0) < 0.01);
  Expect.that(Math.abs(doorBounds.get_max().get_z() - 2100.0) < 0.01);

  final doorExtPort = compiledDoor.port("exterior_face") ?? throw Exception("Missing door exterior_face port");
  Expect.that(doorExtPort.pose.isValid());
  Expect.that(Math.abs(doorExtPort.frame.y - 55.0) < 0.05);
}

@:test function hostBlueprintOpeningsInWallVerifyBooleanCutsGuidsAndIfc():Void {
  // 6000 mm long x 200 mm thick x 3000 mm high wall projected via LiveModel.
  final assembly = Assembly("ext", "Exterior", 200, [Layer("core", "Masonry", 200)]);
  final wallSpec = Wall("w1", "South Wall", "", "", "", assembly, 0, 0, false, 6000, [], 0, 0);
  final storeySpec = Storey("g0", "Ground", 0, 3000, 3000, [], [], [], [wallSpec]);
  final buildingSpec = Building.create("studio-1", "Studio", [storeySpec]).unwrap();
  final live = LiveModel(buildingSpec);
  defer live.close();

  final storey = live.element("g0");
  final wall = live.element("w1");
  final uncutWallVol = 6000.0 * 200.0 * 3000.0;
  Expect.that(Math.abs(wall.shape().volume() - uncutWallVol) < 0.1);

  final types = Map<String, Definition>();

  final host = {cad: live.cad, buildingId: "studio-1", storey: storey, wall: wall, types: types};
  // Host a WindowBlueprint (1200x1200, sill 900, sillThickness 40, lintelHeight 120) via OpeningBlueprint bridge.
  final winSpec = Opening("win-1", "South Window", "window", 800, 1200, 1200, 900, 55, 1, 0, "fixed",
    frameFinish: "aluminium", frameDepth: 90, lintelHeight: 120, sillThickness: 40, sillProjection: 50);
  final winInstance = Materialize.hostedOpeningBlueprint(host, 200.0, 800.0, winSpec, "south").unwrap();

  // Host a DoorBlueprint (900x2100, hinged, timber) directly via Materialize.hostedBlueprint.
  final doorBp = DoorBlueprint.descriptor().build([
    "width" => Number(900.0, "length"),
    "height" => Number(2100.0, "length"),
    "frameWidth" => Number(55.0, "length"),
    "frameDepth" => Number(90.0, "length"),
    "operation" => Text("hinged"),
    "finish" => Text("timber")
  ], DoorBlueprint.host(200.0, null, null, "south")).unwrap();
  final doorInstance = Materialize.hostedBlueprint(host, {
    along: 3200.0,
    sill: 0.0,
    id: "door-1",
    label: "Entry Door"
  }, doorBp).unwrap();

  // Verify exact wall boolean cuts match Opening.cutArea() * wallDepth.
  final expectedCutVol = (winSpec.cutArea() + 900.0 * 2100.0) * 200.0;
  Expect.that(Math.abs(wall.shape().volume() - (uncutWallVol - expectedCutVol)) < 1.0);

  // Verify opening instance volumes match BlueprintCompiler output directly.
  final winBpDirect = OpeningBlueprint.fromOpening(winSpec, 200.0, "south").unwrap();
  final winCompiled = BlueprintCompiler.compile(winBpDirect).unwrap();
  defer winCompiled.close();
  Expect.that(Math.abs(winInstance.shape().volume() - winCompiled.part.volume()) < 1.0);

  final doorCompiled = BlueprintCompiler.compile(doorBp).unwrap();
  defer doorCompiled.close();
  Expect.that(Math.abs(doorInstance.shape().volume() - doorCompiled.part.volume()) < 1.0);

  // Verify IFC GUID parity with IfcExporter.guidFor and ifc.ArchKit.Source tagging.
  final expectedWinGuid = IfcExporter.guidFor("archkit:studio-1:win-1");
  final expectedDoorGuid = IfcExporter.guidFor("archkit:studio-1:door-1");
  Expect.equal(propText(winInstance.property(BimSchema.GlobalId)), expectedWinGuid);
  Expect.equal(propText(doorInstance.property(BimSchema.GlobalId)), expectedDoorGuid);
  Expect.equal(propText(winInstance.property(Materialize.SourceProperty)), "win-1");
  Expect.equal(propText(doorInstance.property(Materialize.SourceProperty)), "door-1");

  // Verify Blueprint metadata attached to definitions.
  final winDef = live.cad.definition(winInstance.definitionId);
  final doorDef = live.cad.definition(doorInstance.definitionId);
  Expect.equal(propText(winDef.property("ifc.ArchKit.BlueprintId")), WindowBlueprint.ID);
  Expect.equal(propText(winDef.property("ifc.ArchKit.BlueprintHash")), winBpDirect.hash());
  Expect.equal(propText(doorDef.property("ifc.ArchKit.BlueprintId")), DoorBlueprint.ID);
  Expect.equal(propText(doorDef.property("ifc.ArchKit.BlueprintHash")), doorBp.hash());

  // Verify IFC4 export includes both openings, voids, fills, and deterministic GUIDs.
  final ifc = live.exportIfc();
  Expect.that(ifc.contains('=IFCWINDOW(\'$expectedWinGuid\','), "Missing IFCWINDOW with expected GUID");
  Expect.that(ifc.contains('=IFCDOOR(\'$expectedDoorGuid\','), "Missing IFCDOOR with expected GUID");
  Expect.equal(ifc.split("=IFCOPENINGELEMENT(").length - 1, 2);
  Expect.equal(ifc.split("=IFCRELVOIDSELEMENT(").length - 1, 2);
  Expect.equal(ifc.split("=IFCRELFILLSELEMENT(").length - 1, 2);
  Expect.equal(ifc.split("=IFCWINDOWTYPE(").length - 1, 1);
  Expect.equal(ifc.split("=IFCDOORTYPE(").length - 1, 1);

  // Verify DocumentCodec roundtrip preserves hosted blueprint solids cleanly.
  final encoded = DocumentCodec.encode(live.cad);
  final restored = DocumentCodec.decode(encoded);
  defer restored.close();
  Expect.that(Math.abs(restored.element(wall.id).shape().volume() - wall.shape().volume()) < 1.0);
  Expect.that(Math.abs(restored.element(winInstance.id).shape().volume() - winInstance.shape().volume()) < 1.0);
  Expect.that(Math.abs(restored.element(doorInstance.id).shape().volume() - doorInstance.shape().volume()) < 1.0);
}
