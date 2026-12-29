import materia.bim.IfcCeiling;
import materia.bim.IfcExporter;
import materia.bim.IfcExporter.IfcExportOptions;
import materia.bim.IfcExporter.IfcProperty;
import materia.bim.IfcGeometry.IfcPlane;
import materia.bim.IfcGeometry.IfcPoint3;
import materia.bim.IfcReader;
import materia.bim.IfcReader.IfcIssueKind;
import materia.bim.IfcReader.IfcIssueSeverity;
import materia.bim.IfcReader.IfcQuantityKind;
import materia.bim.IfcReader.IfcReadPropertyValue;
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

function propValueText(val:IfcReadPropertyValue):String return switch val {
  case Text(s): s;
  case Label(s): s;
  default: "";
};

function findProp(doc:materia.bim.IfcReader.IfcDocument, entityId:Int, setName:String,
    propName:String):Null<IfcReadPropertyValue> {
  for (pset in doc.getPropertySets(entityId)) {
    if (pset.name != setName) continue;
    for (p in pset.properties) {
      if (p.name == propName) return p.value;
    }
  }
  return null;
}

function canonicalTwoStoreyBuilding():Building {
  final ext = Assembly("ext", "Exterior Wall", 200, [
    Layer("brick", "Brick", 100),
    Layer("insul", "Mineral Wool", 50),
    Layer("block", "Concrete Block", 50)
  ]);
  final part = Assembly("part", "Interior Partition", 100, [Layer("stud", "Timber Stud", 100)]);
  final floorAsm = Assembly("slab-asm", "Concrete Floor", 200, [Layer("conc", "Concrete", 200)]);

  final lobby = Space("lobby", "Café Lobby", "entry", {x: 0, y: 0, width: 6000, depth: 5000});
  final office = Space("office", "O'Brien Office", "work", {x: 0, y: 0, width: 6000, depth: 5000});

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

  return Building.create("reader-demo", "Studio Building", [ground, upper]).unwrap();
}

@:test function roundTripTwoStoreyExportAndRead():Void {
  final building = canonicalTwoStoreyBuilding();
  final extraProps = Map<String, Array<IfcProperty>>();
  extraProps.set("g-north", [
    IfcProperty("ifc.Pset_WallCommon.IsExternal", Boolean(true)),
    IfcProperty("ifc.Pset_WallCommon.FireRating", Label("REI 60")),
    IfcProperty("ifc.Pset_WallCommon.Note", Text("Line1\nLine2\t'quoted' \\ slash"))
  ]);
  final ifc = IfcExporter.exportBuilding(building, IfcExportOptions(timestamp: "2026-03-04T05:06:07",
    elementProperties: extraProps)).unwrap();

  final doc = IfcReader.parse(ifc).unwrap();
  Expect.equal(doc.schema(), "IFC4");
  Expect.equal(doc.header.timestamp, "2026-03-04T05:06:07");
  Expect.equal(doc.header.fileName, "cadkit.ifc");
  Expect.equal(doc.header.originatingSystem, "CadKit");
  Expect.that(doc.entityCount() > 50);

  // Spatial tree: Project -> Site -> Building -> 2 Storeys.
  final project = doc.project;
  Expect.that(project != null);
  Expect.equal(project?.name ?? "", "Studio Building");
  Expect.equal(doc.sites.length, 1);
  Expect.equal(doc.buildings.length, 1);
  Expect.equal(doc.storeys.length, 2);
  Expect.equal(doc.storeys[0].name, "Ground Storey");
  Expect.equal(doc.storeys[0].elevation ?? -1.0, 0.0);
  Expect.equal(doc.storeys[0].parentId ?? -1, doc.buildings[0].entityId);
  Expect.equal(doc.storeys[1].name, "Upper Storey");
  Expect.equal(doc.storeys[1].elevation ?? -1.0, 3.2);

  // Element counts.
  Expect.equal(doc.walls().length, 5);
  Expect.equal(doc.slabs().length, 2);
  Expect.equal(doc.windows().length, 2);
  Expect.equal(doc.doors().length, 2);
  Expect.equal(doc.openings().length, 4);
  Expect.equal(doc.spaces().length, 2);

  // Escaped Unicode & quotes preserved through export -> parse round-trip.
  final spaceNames = [for (s in doc.spaces()) s.name];
  Expect.that(spaceNames.contains("Café Lobby"));
  Expect.that(spaceNames.contains("O'Brien Office"));

  // Storey containment and hosted opening relationships.
  final groundWalls = doc.elementsInStorey("Ground Storey").filter(e -> e.entityType == "IFCWALL");
  final upperWalls = doc.elementsInStorey("Upper Storey").filter(e -> e.entityType == "IFCWALL");
  Expect.equal(groundWalls.length, 3);
  Expect.equal(upperWalls.length, 2);

  final winGuid = IfcExporter.guidFor("archkit:reader-demo:win-1");
  final win1 = doc.elementByGlobalId(winGuid);
  Expect.that(win1 != null);
  Expect.equal(win1?.name ?? "", "North Window 01");
  Expect.equal(win1?.storeyName ?? "", "Ground Storey");
  Expect.equal(win1?.predefinedType ?? "", "WINDOW");

  // Property sets decoded with exact types and unescaped strings.
  final northGuid = IfcExporter.guidFor("archkit:reader-demo:g-north");
  final northWall = doc.elementByGlobalId(northGuid);
  Expect.that(northWall != null);
  final northId = northWall?.entityId ?? 0;
  final isExt = findProp(doc, northId, "Pset_WallCommon", "IsExternal");
  Expect.that(isExt != null && isExt.match(Boolean(true)));
  final rating = findProp(doc, northId, "Pset_WallCommon", "FireRating");
  Expect.equal(rating == null ? "" : propValueText(rating), "REI 60");
  final note = findProp(doc, northId, "Pset_WallCommon", "Note");
  Expect.equal(note == null ? "" : propValueText(note), "Line1\nLine2\t'quoted' \\ slash");

  // Zero validation issues on canonical export!
  final issues = doc.validate();
  Expect.equal(issues.length, 0);
}

@:test function roundTripFullBuildingWithPartsAndQuantities():Void {
  final ext = Assembly("ext", "Wall", 200, [Layer("m", "Masonry", 200)]);
  final roofAsm = Assembly("roof-asm", "Timber Roof", 240, [
    Layer("rafter", "Timber", 200),
    Layer("tile", "Clay Tile", 40)
  ]);

  final lowerSpace = Space("s1", "Ground Hall", "living", {x: 0, y: 0, width: 8000, depth: 6000});
  final upperSpace = Space("s2", "Upper Hall", "living", {x: 0, y: 0, width: 8000, depth: 6000});
  final poly = PolygonRoom.create("poly1", "Annex", [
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

  final southWall = Wall("w-s", "South", "s1", "south", "", ext, 0, 0, false, 8000, [], 0, 0);
  final ground = Storey("g", "Ground", 0, 3200, 3000, [lowerSpace], [],
    [Slab("slab-g", lowerSpace, 200)], [southWall], [poly]);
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

  final building = Building.create("full-rt", "Full House", [ground, upper], {
    members: [c1, c2],
    spans: [beam],
    covers: [roof],
    flights: [stair]
  }).unwrap();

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
  final parts = Map<String, Array<IfcWallPart>>();
  parts.set("w-s", [
    IfcWallPart(IfcExporter.guidFor("full-rt:stud-1"), "w-s/stud-1", "Stud 1", "stud", Stud, "Steel",
      IfcPlane.xy(), Box(41, 90, 3000), profile: "C90S41", thickness: 1.2, length: 3000, area: 270000,
      volume: 819000, mark: "S1"),
    IfcWallPart(IfcExporter.guidFor("full-rt:bolt-1"), "w-s/bolt-1", "Anchor", "base-anchor",
      AnchorBolt(12, 80), "Steel", IfcPlane(IfcPoint3(200, 45, 0), IfcPoint3.unitX(), IfcPoint3.unitZ()),
      IfcSolidMesh.fromPoints(cubePts, cubeTris, "bolt-1"), length: 80, volume: 1000000)
  ]);
  final ceilings = Map<String, IfcCeiling>();
  ceilings.set("ceiling:slab-g", IfcCeiling("g", IfcExporter.guidFor("full-rt:ceiling"), "slab-g", "Ceiling",
    IfcPlane(IfcPoint3(0, 0, 2700), IfcPoint3.unitX(), IfcPoint3.unitZ())));
  parts.set("ceiling:slab-g", [
    IfcWallPart(IfcExporter.guidFor("full-rt:board-1"), "slab-g/board-1", "Gypsum Board", "finish", Panel,
      "Gypsum", IfcPlane(IfcPoint3(4000, 3000, 0), IfcPoint3.unitX(), IfcPoint3.unitZ()),
      Box(8000, 6000, 12.5), thickness: 12.5, area: 48000000, volume: 600000000)
  ]);

  final ifc = IfcExporter.exportBuilding(building, IfcExportOptions(wallParts: parts, ceilings:)).unwrap();
  final doc = IfcReader.parse(ifc).unwrap();

  Expect.equal(doc.schema(), "IFC4");
  Expect.equal(doc.elementsOfType("IFCCOLUMN").length, 2);
  Expect.equal(doc.elementsOfType("IFCBEAM").length, 1);
  Expect.equal(doc.elementsOfType("IFCFOOTING").length, 2);
  Expect.equal(doc.roofs().length, 1);
  Expect.equal(doc.stairs().length, 1);
  Expect.equal(doc.walls().length, 5);
  Expect.equal(doc.elementsOfType("IFCMEMBER").length, 1);
  Expect.equal(doc.elementsOfType("IFCMECHANICALFASTENER").length, 1);
  Expect.equal(doc.elementsOfType("IFCCOVERING").length, 1);
  Expect.equal(doc.elementsOfType("IFCBUILDINGELEMENTPART").length, 1);

  // Verify aggregated part inherits storey and carries Qto_MateriaPart quantities.
  final stud = doc.elementByGlobalId(IfcExporter.guidFor("full-rt:stud-1"));
  Expect.that(stud != null);
  Expect.equal(stud?.predefinedType ?? "", "STUD");
  Expect.equal(stud?.storeyName ?? "", "Ground");
  final studQtos = stud == null ? [] : stud.quantities;
  Expect.equal(studQtos.length, 1);
  Expect.equal(studQtos[0].name, "Qto_MateriaPart");
  Expect.equal(studQtos[0].quantities.length, 3);
  Expect.that(studQtos[0].quantities.exists(q -> q.kind.match(Length) && q.name == "Length"
    && Math.abs(q.value - 3.0) < 1e-6));
  Expect.that(studQtos[0].quantities.exists(q -> q.kind.match(Area) && q.name == "NetArea"
    && Math.abs(q.value - 0.27) < 1e-6));
  Expect.that(studQtos[0].quantities.exists(q -> q.kind.match(Volume) && q.name == "NetVolume"
    && Math.abs(q.value - 0.000819) < 1e-9));

  // Verify fastener predefined type.
  final bolt = doc.elementByGlobalId(IfcExporter.guidFor("full-rt:bolt-1"));
  Expect.equal(bolt?.predefinedType ?? "", "ANCHORBOLT");

  Expect.equal(doc.validate().length, 0);
}

@:test function stepParserEdgeCasesMepAndFurnishings():Void {
  final sample = [
    "ISO-10303-21;",
    "/* Leading header comment */",
    "HEADER;",
    "FILE_DESCRIPTION(('ViewDefinition [ReferenceView_V1.2]'),'2;1');",
    "FILE_NAME('sample.ifc','2026-04-05T06:07:08',('Alice'),('Acme'),'Pre','Sys','');",
    "FILE_SCHEMA(('IFC4'));",
    "ENDSEC;",
    "DATA;",
    "#1=IFCPROJECT('0123456789012345678901',$,'It''s \\X2\\004100E9\\X0\\ /* not a comment */',$,$,$,$,$,$);",
    "#2=IFCSITE('0123456789012345678902',$,'Site',$,$,$,$,$,.ELEMENT.,$,$,$,$,$);",
    "#3=IFCBUILDING('0123456789012345678903',$,'Bldg',$,$,$,$,$,.ELEMENT.,$,$,$);",
    "#4=IFCBUILDINGSTOREY('0123456789012345678904',$,'L1',$,$,$,$,$,.ELEMENT.,0.);",
    "#5=IFCPIPESEGMENT('0123456789012345678905',$,'Cold Water Pipe',$,$,$,$,'P-01',.RIGIDSEGMENT.);",
    "#6=IFCDUCTSEGMENT('0123456789012345678906',$,'Supply Duct',$,$,$,$,'D-01',.RIGIDSEGMENT.);",
    "#7=IFCCABLECARRIERSEGMENT('0123456789012345678907',$,'Tray',$,$,$,$,'C-01',.CABLETRAYSEGMENT.);",
    "#8=IFCFURNISHINGELEMENT('0123456789012345678908',$,'Desk',$,$,$,$,'F-01',.NOTDEFINED.);",
    "#9=IFCPLATE('0123456789012345678909',$,'Gusset',$,$,$,$,'PL-1',.CURTAIN_PANEL.);",
    "#10=IFCRELAGGREGATES('0123456789012345678910',$,$,$,#1,(#2));",
    "#11=IFCRELAGGREGATES('0123456789012345678911',$,$,$,#2,(#3));",
    "#12=IFCRELAGGREGATES('0123456789012345678912',$,$,$,#3,(#4));",
    "#13=IFCRELCONTAINEDINSPATIALSTRUCTURE('0123456789012345678913',$,$,$,(#5,#6,#7,#8,#9),#4);",
    "#14=IFCPROPERTYSINGLEVALUE('Mass',$,IFCREAL(12.5E-1),$);",
    "#15=IFCPROPERTYSINGLEVALUE('Unicode',$,IFCTEXT('\\X\\09tab\\X4\\0001F600\\X0\\'),$);",
    "#16=IFCPROPERTYSET('0123456789012345678916',$,'Pset_Custom',$,(#14,#15));",
    "#17=IFCRELDEFINESBYPROPERTIES('0123456789012345678917',$,$,$,(#5),#16);",
    "#18=IFCQUANTITYWEIGHT('NetWeight',$,$,4.25,$);",
    "#19=IFCQUANTITYCOUNT('Count',$,$,2.,$);",
    "#20=IFCELEMENTQUANTITY('0123456789012345678920',$,'Qto_Pipe',$,'Base',(#18,#19));",
    "#21=IFCRELDEFINESBYPROPERTIES('0123456789012345678921',$,$,$,(#5),#20);",
    "/* Trailing comment */",
    "ENDSEC;",
    "END-ISO-10303-21;"
  ].join("\n");

  final doc = IfcReader.parse(sample).unwrap();
  Expect.equal(doc.project?.name ?? "", "It's Aé /* not a comment */");
  Expect.equal(doc.elementsOfType("IfcPipeSegment").length, 1);
  Expect.equal(doc.elementsOfType("IFCDUCTSEGMENT").length, 1);
  Expect.equal(doc.elementsOfType("IFCCABLECARRIERSEGMENT").length, 1);
  Expect.equal(doc.elementsOfType("IFCFURNISHINGELEMENT").length, 1);
  Expect.equal(doc.elementsOfType("IFCPLATE").length, 1);

  final pipe = doc.elementsOfType("IFCPIPESEGMENT")[0];
  Expect.equal(pipe.tag ?? "", "P-01");
  Expect.equal(pipe.predefinedType ?? "", "RIGIDSEGMENT");
  Expect.equal(pipe.storeyName ?? "", "L1");

  final mass = findProp(doc, pipe.entityId, "Pset_Custom", "Mass");
  Expect.that(mass != null && switch mass {
    case Real(x): Math.abs(x - 1.25) < 1e-9;
    default: false;
  });
  final unicode = findProp(doc, pipe.entityId, "Pset_Custom", "Unicode");
  Expect.equal(unicode == null ? "" : propValueText(unicode), "\ttab\u{1F600}");

  Expect.equal(pipe.quantities.length, 1);
  Expect.that(pipe.quantities[0].quantities.exists(q -> q.kind.match(Weight)
    && Math.abs(q.value - 4.25) < 1e-9));
  Expect.that(pipe.quantities[0].quantities.exists(q -> q.kind.match(Count)
    && Math.abs(q.value - 2.0) < 1e-9));

  Expect.equal(doc.validate().length, 0);
}

@:test function validationDiagnosticsAndMalformedInputErrors():Void {
  // Malformed inputs return Err (never throw).
  Expect.that(IfcReader.parse("").isErr());
  Expect.that(IfcReader.parse("not a step file").isErr());
  Expect.that(IfcReader.parse("ISO-10303-21; HEADER; ENDSEC;").isErr());
  Expect.that(IfcReader.parse("ISO-10303-21; DATA; #1=IFCPROJECT('unterminated; ENDSEC; END-ISO-10303-21;").isErr());
  Expect.that(IfcReader.parse("ISO-10303-21; /* unterminated DATA; ENDSEC; END-ISO-10303-21;").isErr());
  Expect.that(IfcReader.parse("ISO-10303-21; DATA; #0=IFCWALL(); ENDSEC; END-ISO-10303-21;").isErr());
  Expect.that(IfcReader.parse("ISO-10303-21; DATA; #1=IFCWALL(1,2); ENDSEC; END-ISO-10303-21; extra").isErr());

  // Valid SPF syntax with semantic/validation issues reported via validate().
  final invalid = [
    "ISO-10303-21;",
    "HEADER;",
    "ENDSEC;",
    "DATA;",
    "#1=IFCPROJECT('GUID000000000000000001',$,'P',$,$,$,$,$,#999);",
    "#2=IFCWALL('GUID000000000000000001',$,'DupWall',$,$,$,$,$,.STANDARD.);",
    "#2=IFCWALL('GUID000000000000000002',$,'DupId',$,$,$,$,$,.STANDARD.);",
    "ENDSEC;",
    "END-ISO-10303-21;"
  ].join("\n");

  final doc = IfcReader.parse(invalid).unwrap();
  final issues = doc.validate();
  Expect.that(issues.exists(i -> i.kind.match(MissingHeader) && i.severity.match(Error)));
  Expect.that(issues.exists(i -> i.kind.match(MissingSchema) && i.severity.match(Error)));
  Expect.that(issues.exists(i -> i.kind.match(DuplicateEntityId) && i.entityId == 2));
  Expect.that(issues.exists(i -> i.kind.match(DanglingReference) && i.entityId == 1));
  Expect.that(issues.exists(i -> i.kind.match(DuplicateGlobalId) && i.entityId == 2));
  Expect.that(issues.exists(i -> i.kind.match(UncontainedElement) && i.entityId == 2));
}
