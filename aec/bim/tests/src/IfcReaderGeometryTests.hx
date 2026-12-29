import materia.bim.IfcExporter;
import materia.bim.IfcReader;
import materia.bim.IfcGeometry.IfcPoint3;
import materia.bim.IfcReader.IfcDocument;
import materia.bim.IfcReaderGeometry;
import materia.bim.IfcReaderGeometry.IfcGeometrySummary;
import materia.bim.IfcReaderGeometry.IfcMeshProvider;
import materia.bim.IfcReaderGeometry.IfcTriangleMesh;
import materia.bim.core.Assembly;
import materia.bim.core.Beam.BeamSpec;
import materia.bim.core.Building;
import materia.bim.core.Column;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.PadFooting.PadSpec;
import materia.bim.core.Roof.RoofSpec;
import materia.bim.core.Slab;
import materia.bim.core.Space;
import materia.bim.core.Stair.RailingSpec;
import materia.bim.core.Stair.StairSpec;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import std.test.Expect;

function geometryBuilding():Building {
  final ext = Assembly("ext", "Exterior Wall", 200, [Layer("block", "Concrete Block", 200)]);
  final covering = Assembly("roof", "Roof", 240, [Layer("tile", "Tile", 240)]);
  final lower = Space("s1", "Hall", "living", {x: 0, y: 0, width: 8000, depth: 6000});
  final upper = Space("s2", "Upper Hall", "living", {x: 0, y: 0, width: 8000, depth: 6000});
  final door = Opening("door-1", "Main Door", "door", 900, 900, 2100, 0, 55);
  final window = Opening("win-1", "South Window", "window", 5000, 1200, 1400, 900, 80);
  final ground = Storey("g", "Ground", 0, 3200, 3000, [lower], [], [Slab("slab-g", lower, 200)], [
    Wall("w-s", "South", "s1", "south", "", ext, 0, 0, false, 8000, [door, window], 0, 0)
  ]);
  final top = Storey("u", "Upper", 3200, 3000, 3000, [upper], [], [Slab("slab-u", upper, 200)], []);
  final c1 = Column("c1", "Column 1", ground, top, {x: 2000, y: 3000, width: 300, depth: 300},
    PadSpec(1200, 1200, 400));
  final c2 = Column("c2", "Column 2", ground, top, {x: 6000, y: 3000, width: 300, depth: 300},
    PadSpec(1200, 1200, 400));
  return Building.create("geometry", "Geometry House", [ground, top], {
    members: [c1, c2],
    spans: [BeamSpec("b1", "Main Beam", "g", "c1", "c2", 300, 400)],
    covers: [RoofSpec("r1", "Hip Roof", "u", "hip", "x", 30, 240, 300, assembly: covering)],
    flights: [
      StairSpec("st1", "Main Stair", "g", "u", 1000, 1000, "east", 3600, 1000, 16, 2100, "straight", 0, 0, 40, 0,
        1000, 0, false, RailingSpec.preset("none", "match", "none", false))
    ]
  }).unwrap();
}

/** A document of one product, `#10`, with the shape representation `#40` of the item `#50`. */
function productDocument(lines:Array<String>, type:String = "IFCWALL",
    unit:String = "#3=IFCSIUNIT(*,.LENGTHUNIT.,$,.METRE.);"):IfcDocument {
  return IfcReader.parse([
    "ISO-10303-21;",
    "HEADER;",
    "FILE_DESCRIPTION((''),'2;1');",
    "FILE_NAME('t.ifc','',(''),(''),'','','');",
    "FILE_SCHEMA(('IFC4'));",
    "ENDSEC;",
    "DATA;",
    "#1=IFCPROJECT('p',$,'P',$,$,$,$,$,#2);",
    "#2=IFCUNITASSIGNMENT((#3));",
    unit,
    '#10=$type(\'e\',$$,\'Element\',$$,$$,#20,#30,$$,$$);',
    "#30=IFCPRODUCTDEFINITIONSHAPE($,$,(#40));",
    "#40=IFCSHAPEREPRESENTATION($,'Body','Any',(#50));"
  ].concat(lines).concat([
    "ENDSEC;",
    "END-ISO-10303-21;"
  ]).join("\n")).unwrap();
}

function near(actual:Float, expected:Float):Void
  Expect.that((actual - expected).abs() < 1e-6, 'expected $expected, got $actual');

function expectBounds(s:IfcGeometrySummary, low:Array<Float>, high:Array<Float>):Void {
  final actual = [s.minX, s.minY, s.minZ, s.maxX, s.maxY, s.maxZ];
  final expected = low.concat(high);
  for (i in 0...6) near(actual[i], expected[i]);
}

/** Volume by the divergence theorem: positive only when the faces of a closed mesh point outwards. */
function volume(mesh:IfcTriangleMesh):Float {
  final p = mesh.positions;
  var total = 0.0;
  for (t in 0...(mesh.indices.length / 3).toInt()) {
    final a = mesh.indices[t * 3] * 3;
    final b = mesh.indices[t * 3 + 1] * 3;
    final c = mesh.indices[t * 3 + 2] * 3;
    total += p[a] * (p[b + 1] * p[c + 2] - p[b + 2] * p[c + 1]) - p[a + 1] * (p[b] * p[c + 2] - p[b + 2] * p[c])
      + p[a + 2] * (p[b] * p[c + 1] - p[b + 1] * p[c]);
  }
  return total / 6.0;
}

@:test function exportedBuildingBecomesMeshesInMetres():Void {
  final doc = IfcReader.parse(IfcExporter.exportBuilding(geometryBuilding()).unwrap()).unwrap();
  final summary = IfcReaderGeometry.extract(doc);
  Expect.equal(summary.skippedEntityCount, 0);
  var triangles = 0;
  for (mesh in summary.meshes) {
    Expect.that(mesh.indices.length > 0 && mesh.indices.length % 3 == 0 && mesh.positions.length % 3 == 0);
    Expect.that(mesh.positions.all(v -> v.isFinite()));
    final count = (mesh.positions.length / 3).toInt();
    Expect.that(mesh.indices.all(i -> i >= 0 && i < count));
    Expect.that(volume(mesh) > 0, mesh.entityType + " " + mesh.name + " is inside out");
    triangles += (mesh.indices.length / 3).toInt();
  }
  Expect.equal(summary.totalTriangles, triangles);

  for (type in [
    "IFCWALL",
    "IFCSLAB",
    "IFCROOF",
    "IFCDOOR",
    "IFCWINDOW",
    "IFCCOLUMN",
    "IFCBEAM",
    "IFCSTAIR",
    "IFCFOOTING"
  ]) {
    Expect.that(summary.meshes.exists(m -> m.entityType == type), "no mesh for " + type);
  }
  Expect.that(!summary.meshes.exists(m -> m.entityType == "IFCOPENINGELEMENT" || m.entityType == "IFCSPACE"));

  // 8 m x 6 m in plan; the roof has 0.3 m overhangs and is above the 6.2 m wall plate.
  near(summary.minX, -0.3);
  near(summary.maxX, 8.3);
  near(summary.minY, -0.3);
  near(summary.maxY, 6.3);
  Expect.that(summary.minZ < 0 && summary.maxZ > 6.2 && summary.maxZ < 12);

  for (mesh in summary.meshes) {
    if (mesh.entityType == "IFCWINDOW") {
      Expect.that(mesh.opacity < 1);
      Expect.equal(mesh.storeyName ?? "", "Ground");
      near(volume(mesh), 1.2 * 0.2 * 1.4);
    }
    if (mesh.entityType == "IFCWALL") near(volume(mesh), 0.2 * (8.0 * 3.0 - 0.9 * 2.1 - 1.2 * 1.4));
  }
}

@:test function providerCanBeReplaced():Void {
  final doc = productDocument([]);
  final empty = IfcReaderGeometry.extract(doc);
  Expect.equal(empty.meshes.length, 0);
  Expect.equal(empty.skippedEntityCount, 1);
  Expect.equal(empty.maxX, 0.0);
  Expect.equal(IfcReaderGeometry.extract(doc, FixedProvider()).skippedEntityCount, 42);
}

@:test function placementsUnitsAndConcaveProfile():Void {
  // An L of 3 m2, extruded 2 m along the local Z, which the placements turn to world X.
  final lines = [
    "#20=IFCLOCALPLACEMENT(#21,#22);",
    "#21=IFCLOCALPLACEMENT($,#23);",
    "#22=IFCAXIS2PLACEMENT3D(#24,#25,#26);",
    "#23=IFCAXIS2PLACEMENT3D(#27,$,$);",
    "#24=IFCCARTESIANPOINT((0.,0.,1000.));",
    "#25=IFCDIRECTION((1.,0.,0.));",
    "#26=IFCDIRECTION((0.,1.,0.));",
    "#27=IFCCARTESIANPOINT((5000.,0.,0.));",
    "#50=IFCEXTRUDEDAREASOLID(#51,$,#52,2000.);",
    "#51=IFCARBITRARYCLOSEDPROFILEDEF(.AREA.,$,#53);",
    "#52=IFCDIRECTION((0.,0.,1.));",
    "#53=IFCINDEXEDPOLYCURVE(#54,(IFCLINEINDEX((1,2,3,4)),IFCLINEINDEX((4,5,6,1))),.F.);",
    "#54=IFCCARTESIANPOINTLIST2D(((0.,0.),(2000.,0.),(2000.,1000.),(1000.,1000.),(1000.,2000.),(0.,2000.)));"
  ];
  final milli = IfcReaderGeometry.extract(productDocument(lines, "IFCSLAB",
    "#3=IFCSIUNIT(*,.LENGTHUNIT.,.MILLI.,.METRE.);"));
  expectBounds(milli, [5, 0, 1], [7, 2, 3]);
  near(volume(milli.meshes[0]), 6.0);
  Expect.equal(milli.totalTriangles, 2 * 4 + 6 * 2);
  final centi = IfcReaderGeometry.extract(productDocument(lines, "IFCSLAB",
    "#3=IFCSIUNIT(*,.LENGTHUNIT.,.CENTI.,.METRE.);"));
  expectBounds(centi, [50, 0, 10], [70, 20, 30]);
  final feet = IfcReaderGeometry.extract(productDocument(lines.concat([
    "#4=IFCMEASUREWITHUNIT(IFCLENGTHMEASURE(0.3048),#5);",
    "#5=IFCSIUNIT(*,.LENGTHUNIT.,$,.METRE.);"
  ]), "IFCSLAB", "#3=IFCCONVERSIONBASEDUNIT(*,.LENGTHUNIT.,'FOOT',#4);"));
  near(feet.maxX, 7000 * 0.3048);
}

@:test function circleAndDownwardExtrusion():Void {
  final summary = IfcReaderGeometry.extract(productDocument([
    "#50=IFCEXTRUDEDAREASOLID(#51,#53,#52,3.);",
    "#51=IFCCIRCLEPROFILEDEF(.AREA.,$,$,0.5);",
    "#52=IFCDIRECTION((0.,0.,-1.));",
    "#53=IFCAXIS2PLACEMENT3D(#54,$,$);",
    "#54=IFCCARTESIANPOINT((1.,2.,3.));"
  ], "IFCPIPESEGMENT"));
  expectBounds(summary, [0.5, 1.5, 0], [1.5, 2.5, 3]);
  // A regular 12-gon of radius r has the area 3 r2.
  near(volume(summary.meshes[0]), 0.75 * 3.0);
}

@:test function arcSegmentsFollowTheCircle():Void {
  final summary = IfcReaderGeometry.extract(productDocument([
    "#50=IFCEXTRUDEDAREASOLID(#51,$,#52,1.);",
    "#51=IFCARBITRARYCLOSEDPROFILEDEF(.AREA.,$,#53);",
    "#52=IFCDIRECTION((0.,0.,1.));",
    "#53=IFCINDEXEDPOLYCURVE(#54,(IFCARCINDEX((1,2,3)),IFCLINEINDEX((3,1))),.F.);",
    "#54=IFCCARTESIANPOINTLIST2D(((1.,0.),(0.,1.),(-1.,0.)));"
  ]));
  expectBounds(summary, [-1, 0, 0], [1, 1, 1]);
  near(volume(summary.meshes[0]), 1.5);
}

@:test function triangulatedAndPolygonalFaceSets():Void {
  final points = "#51=IFCCARTESIANPOINTLIST3D(((0.,0.,0.),(1.,0.,0.),(0.,1.,0.),(0.,0.,1.)));";
  final triangles = IfcReaderGeometry.extract(productDocument([
    "#50=IFCTRIANGULATEDFACESET(#51,$,.T.,((1,3,2),(1,2,4),(2,3,4),(3,1,4),(1,2,9)),$);", points
  ]));
  // The face with the index 9 is out of range.
  Expect.equal(triangles.totalTriangles, 4);
  near(volume(triangles.meshes[0]), 1.0 / 6.0);

  // A cube of quads.
  final cube = IfcReaderGeometry.extract(productDocument([
    "#50=IFCPOLYGONALFACESET(#51,.T.,(#61,#62,#63,#64,#65,#66),$);",
    "#51=IFCCARTESIANPOINTLIST3D(((0.,0.,0.),(1.,0.,0.),(1.,1.,0.),(0.,1.,0.),(0.,0.,1.),(1.,0.,1.),(1.,1.,1.),(0.,1.,1.)));",
    "#61=IFCINDEXEDPOLYGONALFACE((1,4,3,2));",
    "#62=IFCINDEXEDPOLYGONALFACE((5,6,7,8));",
    "#63=IFCINDEXEDPOLYGONALFACE((1,2,6,5));",
    "#64=IFCINDEXEDPOLYGONALFACE((2,3,7,6));",
    "#65=IFCINDEXEDPOLYGONALFACE((3,4,8,7));",
    "#66=IFCINDEXEDPOLYGONALFACE((4,1,5,8));"
  ]));
  Expect.equal(cube.totalTriangles, 12);
  near(volume(cube.meshes[0]), 1.0);
}

@:test function mappedItemScalesMovesAndMirrors():Void {
  final lines = [
    "#50=IFCMAPPEDITEM(#60,#70);",
    "#60=IFCREPRESENTATIONMAP(#61,#62);",
    "#61=IFCAXIS2PLACEMENT3D(#63,$,$);",
    "#62=IFCSHAPEREPRESENTATION($,'Body','SweptSolid',(#64));",
    "#63=IFCCARTESIANPOINT((0.,0.,0.));",
    "#64=IFCEXTRUDEDAREASOLID(#65,$,#66,1.);",
    "#65=IFCRECTANGLEPROFILEDEF(.AREA.,$,$,2.,4.);",
    "#66=IFCDIRECTION((0.,0.,1.));",
    "#71=IFCCARTESIANPOINT((10.,0.,0.));",
    "#72=IFCDIRECTION((0.,-1.,0.));"
  ];
  final moved = IfcReaderGeometry.extract(productDocument(lines.concat([
    "#70=IFCCARTESIANTRANSFORMATIONOPERATOR3D($,$,#71,2.,$);"
  ]), "IFCFURNITURE"));
  expectBounds(moved, [8, -4, 0], [12, 4, 2]);
  final mirrored = IfcReaderGeometry.extract(productDocument(lines.concat([
    "#70=IFCCARTESIANTRANSFORMATIONOPERATOR3DNONUNIFORM($,#72,#71,1.,$,2.,3.);"
  ]), "IFCFURNITURE"));
  expectBounds(mirrored, [9, -4, 0], [11, 4, 3]);
  near(volume(mirrored.meshes[0]), 2.0 * 8.0 * 3.0);
}

@:test function facetedBrepTriangulatesItsLoops():Void {
  final corners = ["0.,0.,0.", "1.,0.,0.", "1.,1.,0.", "0.,1.,0.", "0.,0.,2.", "1.,0.,2.", "1.,1.,2.", "0.,1.,2."];
  final lines = [for (i in 0...8) '#${100 + i}=IFCCARTESIANPOINT((${corners[i]}));'];
  // The last loop is clockwise from outside and marked as reversed.
  final loops = [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 7, 4, 0]];
  final faces:Array<String> = [];
  for (i in 0...loops.length) {
    final sense = i == loops.length - 1 ? ".F." : ".T.";
    lines.push('#${200 + i}=IFCPOLYLOOP((${[for (c in loops[i]) "#" + (100 + c)].join(",")}));');
    lines.push('#${300 + i}=IFCFACEOUTERBOUND(#${200 + i},$sense);');
    lines.push('#${400 + i}=IFCFACE((#${300 + i}));');
    faces.push("#" + (400 + i));
  }
  lines.push("#50=IFCFACETEDBREP(#51);");
  lines.push('#51=IFCCLOSEDSHELL((${faces.join(",")}));');
  final summary = IfcReaderGeometry.extract(productDocument(lines));
  expectBounds(summary, [0, 0, 0], [1, 1, 2]);
  Expect.equal(summary.totalTriangles, 12);
  near(volume(summary.meshes[0]), 2.0);
}

@:test function cyclicFilesEnd():Void {
  final summary = IfcReaderGeometry.extract(productDocument([
    "#20=IFCLOCALPLACEMENT(#20,$);",
    "#50=IFCMAPPEDITEM(#60,$);",
    "#60=IFCREPRESENTATIONMAP($,#40);"
  ]));
  Expect.equal(summary.meshes.length, 0);
  Expect.equal(summary.skippedEntityCount, 1);
}

private class FixedProvider implements IfcMeshProvider {
  public function new() {}
  public function extract(_doc:IfcDocument):IfcGeometrySummary
    return IfcGeometrySummary([], 0, 42, IfcPoint3.zero(), IfcPoint3.zero());
}
