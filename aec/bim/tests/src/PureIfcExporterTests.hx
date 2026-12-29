import materia.bim.BimError;
import materia.bim.IfcCeiling;
import materia.bim.IfcExporter;
import materia.bim.IfcExporter.IfcExportOptions;
import materia.bim.IfcGeometry.IfcPlane;
import materia.bim.IfcGeometry.IfcPoint3;
import materia.bim.IfcSolidMesh;
import materia.bim.IfcWallPart;
import materia.bim.core.Assembly;
import materia.bim.core.Beam.BeamSpec;
import materia.bim.core.Building;
import materia.bim.core.Column;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.PadFooting.PadSpec;
import materia.bim.core.PolygonRoom;
import materia.bim.core.PolygonRoom.Corner;
import materia.bim.core.Roof.RoofSpec;
import materia.bim.core.Slab;
import materia.bim.core.Space;
import materia.bim.core.Stair.RailingSpec;
import materia.bim.core.Stair.StairSpec;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import std.test.Expect;

function countEntities(ifc:String, kind:String):Int return ifc.split("=" + kind + "(").length - 1;

function twoStoreyBuilding():Building {
  final ext = Assembly("ext", "Exterior Wall", 200, [
    Layer("brick", "Brick", 100),
    Layer("insul", "Mineral Wool", 50),
    Layer("block", "Concrete Block", 50)
  ]);
  final part = Assembly("part", "Interior Partition", 100, [Layer("stud", "Timber Stud", 100)]);
  final floorAsm = Assembly("slab-asm", "Concrete Floor", 200, [Layer("conc", "Concrete", 200)]);

  final lobby = Space("lobby", "Lobby", "entry", {x: 0, y: 0, width: 6000, depth: 5000});
  final office = Space("office", "Office", "work", {x: 0, y: 0, width: 6000, depth: 5000});

  final win1 = Opening("win-1", "North Window 01", "window", 900, 1200, 1400, 900, 80);
  final win2 = Opening("win-2", "North Window 02", "window", 3600, 1200, 1400, 900, 80);
  final door1 = Opening("door-1", "Lobby Door", "door", 900, 900, 2100, 0, 55);
  final door2 = Opening("door-2", "Upper Door", "door", 3000, 900, 2100, 0, 55);

  final gNorth = Wall("g-north", "North Exterior Wall", "lobby", "north", "", ext, 0, 4800, false, 6000,
    [win1, win2], 0, 0);
  final gSouth = Wall("g-south", "South Exterior Wall", "lobby", "south", "", ext, 0, 0, false, 6000, [], 0, 0);
  final gInt = Wall("g-int", "Ground Interior Wall", "lobby", "north", "", part, 1500, 2400, false, 3000,
    [door1], 0, 0);
  final uNorth = Wall("u-north", "Upper North Wall", "office", "north", "", ext, 0, 4800, false, 6000, [], 0, 0);
  final uSouth = Wall("u-south", "Upper South Wall", "office", "south", "", ext, 0, 0, false, 6000, [door2], 0, 0);

  final ground = Storey("ground", "Ground Storey", 0, 3200, 3000, [lobby], [],
    [Slab("g-slab", lobby, 200, null, floorAsm)], [gNorth, gSouth, gInt]);
  final upper = Storey("upper", "Upper Storey", 3200, 3000, 3000, [office], [],
    [Slab("u-slab", office, 200, null, floorAsm)], [uNorth, uSouth]);

  return Building.create("studio-demo", "Studio Building", [ground, upper]).unwrap();
}

@:test function pureDataTwoStoreyIfc4Export():Void {
  final building = twoStoreyBuilding();
  final ifc = IfcExporter.exportBuilding(building, IfcExportOptions(timestamp: "2026-01-02T03:04:05")).unwrap();

  Expect.that(ifc.startsWith("ISO-10303-21;\nHEADER;\n"));
  Expect.that(ifc.contains("FILE_SCHEMA(('IFC4'));"));
  Expect.that(ifc.endsWith("ENDSEC;\nEND-ISO-10303-21;\n"));
  Expect.that(ifc.contains("'2026-01-02T03:04:05'"));

  Expect.equal(countEntities(ifc, "IFCPROJECT"), 1);
  Expect.equal(countEntities(ifc, "IFCSITE"), 1);
  Expect.equal(countEntities(ifc, "IFCBUILDING"), 1);
  Expect.equal(countEntities(ifc, "IFCBUILDINGSTOREY"), 2);
  Expect.equal(countEntities(ifc, "IFCSPACE"), 2);
  Expect.equal(countEntities(ifc, "IFCWALL"), 5);
  Expect.equal(countEntities(ifc, "IFCSLAB"), 2);
  Expect.equal(countEntities(ifc, "IFCWINDOW"), 2);
  Expect.equal(countEntities(ifc, "IFCDOOR"), 2);
  Expect.equal(countEntities(ifc, "IFCWINDOWTYPE"), 1);
  Expect.equal(countEntities(ifc, "IFCDOORTYPE"), 2);
  Expect.equal(countEntities(ifc, "IFCOPENINGELEMENT"), 4);
  Expect.equal(countEntities(ifc, "IFCRELVOIDSELEMENT"), 4);
  Expect.equal(countEntities(ifc, "IFCRELFILLSELEMENT"), 4);
  Expect.equal(countEntities(ifc, "IFCRELDEFINESBYTYPE"), 3);

  // Material layer sets emitted directly from Assembly layers.
  Expect.equal(countEntities(ifc, "IFCMATERIALLAYERSET"), 3);
  Expect.equal(countEntities(ifc, "IFCMATERIALLAYER"), 5);
  Expect.equal(countEntities(ifc, "IFCMATERIAL"), 5);
  Expect.that(ifc.contains("IFCMATERIAL('Brick'"));
  Expect.that(ifc.contains("IFCMATERIAL('Mineral Wool'"));
  Expect.that(ifc.contains("IFCMATERIAL('Concrete'"));

  // Stable GUID parity with guidFor.
  final projectGuid = IfcExporter.guidFor("archkit:studio-demo:project");
  final winGuid = IfcExporter.guidFor("archkit:studio-demo:win-1");
  Expect.that(ifc.contains("=IFCPROJECT('" + projectGuid + "',"));
  Expect.that(ifc.contains("=IFCWINDOW('" + winGuid + "',"));

  // Deterministic across repeated exports.
  final again = IfcExporter.exportBuilding(building, IfcExportOptions(timestamp: "2026-01-02T03:04:05")).unwrap();
  Expect.equal(again, ifc);

  // Invalid timestamp rejected cleanly via Result.Err and BimError.
  Expect.that(IfcExporter.exportBuilding(building, IfcExportOptions(timestamp: "not-a-timestamp")).isErr());
  var threw = false;
  try IfcExporter.encodeBuilding(building, IfcExportOptions(timestamp: "2026-02-30T00:00:00"))
  catch (_:BimError) threw = true;
  Expect.equal(threw, true);
}

@:test function pureDataRoofStairBeamColumnFootingAndPolygonExport():Void {
  final ext = Assembly("ext", "Wall", 200, [Layer("m", "Masonry", 200)]);
  final roofAsm = Assembly("roof-asm", "Timber Roof", 240, [
    Layer("rafter", "Timber", 200),
    Layer("tile", "Clay Tile", 40)
  ]);

  final lowerSpace = Space("s1", "Ground Hall", "living", {x: 0, y: 0, width: 8000, depth: 6000});
  final upperSpace = Space("s2", "Upper Hall", "living", {x: 0, y: 0, width: 8000, depth: 6000});
  final poly = PolygonRoom.create("poly1", "Octagon", [
    Corner("p1", "Edge 1", 10000, 0),
    Corner("p2", "Edge 2", 14000, 0),
    Corner("p3", "Edge 3", 14000, 4000),
    Corner("p4", "Edge 4", 10000, 4000)
  ], {
    thickness: 200,
    z: 0,
    height: 3000,
    slab: 200
  }).unwrap();

  final ground = Storey("g", "Ground", 0, 3200, 3000, [lowerSpace], [],
    [Slab("slab-g", lowerSpace, 200)], [
      Wall("w-s", "South", "s1", "south", "", ext, 0, 0, false, 8000, [], 0, 0)
    ], [poly]);
  final upper = Storey("u", "Upper", 3200, 3000, 3000, [upperSpace], [],
    [Slab("slab-u", upperSpace, 200)], []);

  final c1 = Column("c1", "Column 1", ground, upper, {x: 2000, y: 3000, width: 300, depth: 300},
    PadSpec(1200, 1200, 400));
  final c2 = Column("c2", "Column 2", ground, upper, {x: 6000, y: 3000, width: 300, depth: 300},
    PadSpec(1200, 1200, 400));
  final beam = BeamSpec("b1", "Main Beam", "g", "c1", "c2", 300, 400);
  final roof = RoofSpec("r1", "Hip Roof", "u", "hip", "x", 30, 240, 300, assembly: roofAsm);
  final stair = StairSpec("st1", "Main Stair", "g", "u", 1000, 1000, "east", 3600, 1000, 16, 2100,
    "straight", 0, 0, 40, 0, 1000, 0, false, RailingSpec.preset("none", "match", "none", false));

  final building = Building.create("full-house", "Full House", [ground, upper], {
    members: [c1, c2],
    spans: [beam],
    covers: [roof],
    flights: [stair]
  }).unwrap();
  final ifc = IfcExporter.exportBuilding(building).unwrap();

  Expect.equal(countEntities(ifc, "IFCCOLUMN"), 2);
  Expect.equal(countEntities(ifc, "IFCBEAM"), 1);
  Expect.equal(countEntities(ifc, "IFCFOOTING"), 2);
  Expect.equal(countEntities(ifc, "IFCROOF"), 1);
  Expect.equal(countEntities(ifc, "IFCSTAIR"), 1);
  // 1 straight wall + 4 polygon walls.
  Expect.equal(countEntities(ifc, "IFCWALL"), 5);
  // Hip roof produces closed triangulated face sets directly without OCCT.
  Expect.that(countEntities(ifc, "IFCTRIANGULATEDFACESET") >= 4);
  Expect.that(ifc.contains(",$,.T.,("));
  // Stair produces extruded solid items directly without OCCT.
  Expect.that(ifc.contains("=IFCSTAIR("));
  Expect.that(ifc.contains("IFCARBITRARYCLOSEDPROFILEDEF"));
}

@:test function pureDataWallPartsCeilingsAndSolidMeshWelding():Void {
  final asm = Assembly("w", "Framed Wall", 150, [Layer("core", "Steel", 150)]);
  final room = Space("r1", "Room", "work", {x: 0, y: 0, width: 4000, depth: 3000});
  final wall = Wall("w1", "Wall 1", "r1", "south", "", asm, 0, 0, false, 4000, [], 0, 0);
  final storey = Storey("g", "Ground", 0, 3000, 3000, [room], [], [Slab("sl1", room, 200)], [wall]);
  final building = Building.create("parts-demo", "Parts Demo", [storey]).unwrap();

  // Build a closed unit cube via IfcSolidMesh.fromPoints to verify pure-data manifold welding.
  final cubePts = [
    IfcPoint3(0, 0, 0), IfcPoint3(100, 0, 0), IfcPoint3(100, 100, 0), IfcPoint3(0, 100, 0),
    IfcPoint3(0, 0, 100), IfcPoint3(100, 0, 100), IfcPoint3(100, 100, 100), IfcPoint3(0, 100, 100)
  ];
  final cubeTris = [
    0, 2, 1, 0, 3, 2,
    4, 5, 6, 4, 6, 7,
    0, 1, 5, 0, 5, 4,
    2, 3, 7, 2, 7, 6,
    1, 2, 6, 1, 6, 5,
    3, 0, 4, 3, 4, 7
  ];
  final welded = IfcSolidMesh.fromPoints(cubePts, cubeTris, "cube-fastener");

  final parts = Map<String, Array<IfcWallPart>>();
  parts.set("w1", [
    IfcWallPart(IfcExporter.guidFor("parts-demo:stud-1"), "w1/stud-1", "Stud 1", "stud", Stud, "Steel",
      IfcPlane.xy(), Box(41, 90, 3000), profile: "C90S41", thickness: 1.2, length: 3000, volume: 819000,
      mark: "S1"),
    IfcWallPart(IfcExporter.guidFor("parts-demo:bolt-1"), "w1/bolt-1", "Anchor", "base-anchor",
      AnchorBolt(12, 80), "Steel", IfcPlane(IfcPoint3(200, 45, 0), IfcPoint3.unitX(), IfcPoint3.unitZ()),
      welded, length: 80, volume: 1000000)
  ]);
  final ceilings = Map<String, IfcCeiling>();
  ceilings.set("ceiling:sl1", IfcCeiling("g", IfcExporter.guidFor("parts-demo:ceiling"), "sl1", "Ceiling",
    IfcPlane(IfcPoint3(0, 0, 2700), IfcPoint3.unitX(), IfcPoint3.unitZ())));
  parts.set("ceiling:sl1", [
    IfcWallPart(IfcExporter.guidFor("parts-demo:board-1"), "sl1/board-1", "Gypsum Board", "finish", Panel,
      "Gypsum", IfcPlane(IfcPoint3(2000, 1500, 0), IfcPoint3.unitX(), IfcPoint3.unitZ()),
      Box(4000, 3000, 12.5), thickness: 12.5, area: 12000000, volume: 150000000)
  ]);

  final ifc = IfcExporter.exportBuilding(building, IfcExportOptions(wallParts: parts, ceilings:)).unwrap();
  Expect.equal(countEntities(ifc, "IFCMEMBER"), 1);
  Expect.equal(countEntities(ifc, "IFCMECHANICALFASTENER"), 1);
  Expect.equal(countEntities(ifc, "IFCCOVERING"), 1);
  Expect.equal(countEntities(ifc, "IFCBUILDINGELEMENTPART"), 1);
  Expect.equal(countEntities(ifc, "IFCELEMENTQUANTITY"), 3);
  Expect.that(ifc.contains("Pset_MateriaPart"));
  Expect.that(ifc.contains("Qto_MateriaPart"));
  Expect.that(ifc.contains("'Mark',$,IFCTEXT('S1')"));
  // Decomposed wall drops its own solid body in favor of aggregated parts.
  Expect.that(ifc.split("\n").exists(line -> line.contains("=IFCWALL(") && line.endsWith(",$,$,.STANDARD.);")));
}
