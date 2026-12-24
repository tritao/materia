import archkit.Plan;
import archkit.Survey;
import std.test.Expect;

@:test function surveyTerrain():Void {
  final plan = Plan.load(Embed.text("../../examples/hillside.hxon")).unwrap();
  final site = plan.building.terrain ?? throw new Exception("Missing terrain");
  Expect.equal(site.faces.length, 8);
  Expect.equal(site.elevationAt(4000, 2500) ?? 0.0, 100000.0);
  Expect.that(site.elevationAt(-99999, 0) == null && site.contours.length > 0);
  final moved = plan.setLength("e7", "datum", 101600).unwrap();
  final after = moved.building.terrain ?? throw new Exception("Missing terrain");
  Expect.equal(after.vertices[4].z, -1600.0);
  Expect.equal(after.points[4].elevation, 100000.0);
  Expect.equal(after.points[4].northing, 4500006000.0);
  final added = Survey.add(moved, 2300, 1200).unwrap();
  final edited = added.building.terrain ?? throw new Exception("Missing terrain");
  Expect.equal(edited.points.length, 10);
  Expect.that(Survey.remove(added, edited.points[9].id).isOk());
}

@:test function surveyImport():Void {
  final plan = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final csv = Embed.text("../../examples/hillside.csv");
  final imported = Survey.importText(plan, csv).unwrap();
  final site = imported.building.terrain ?? throw new Exception("Missing terrain");
  Expect.equal(site.vertices[4].x, 4000.0);
  Expect.equal(site.vertices[4].y, 2500.0);
  Expect.equal(site.points[4].northing, 4500006000.0);
  final again = Survey.importText(imported, csv).unwrap();
  Expect.that(Plan.load(again.binding.document.source).isOk());
  Expect.equal(again.building.terrain?.id ?? "", site.id);
  final replacement = Survey.importText(again, csv.replace("SW,", "Corner,").replace("100.8", "101.2")).unwrap();
  final revised = replacement.building.terrain ?? throw new Exception("Missing survey");
  Expect.that(revised.points.exists(p -> p.label == "Corner") && !revised.points.exists(p -> p.label == "SW"));
  Expect.that(revised.points.exists(p -> p.id == site.points[5].id && p.elevation == 101200));
  Expect.equal(revised.frame.datum, site.frame.datum);
  final cut = new bimkit.core.Orthographic(again.building, Cut(true, 2500));
  Expect.that(cut.ground.length > 0 && cut.left <= -3000 && cut.right >= 11000);
  final flat = Survey.flat(plan).unwrap();
  final ground = flat.building.terrain ?? throw new Exception("Missing site");
  Expect.equal(ground.contours.length, 0);
  Expect.that(Survey.remove(flat, ground.id).unwrap().building.terrain == null);
  final xyz = Survey.importText(plan, "0 0 0\n10 0 1\n0 10 2").unwrap();
  final tri = xyz.building.terrain ?? throw new Exception("Missing terrain");
  Expect.equal(tri.faces.length, 1);
  Expect.equal(tri.elevationAt(1000, -500) ?? 0.0, 600.0);
  Expect.that(Survey.importText(plan, "0 0 0\n0 0 1\n0 2 3").isErr());
  Expect.that(Survey.importText(plan, "0 0 0\n1 1 1\n2 2 3").isErr());
  Expect.that(Survey.importText(plan, "0 0 0\n1 0 1m\n0 2 3").isErr());
}

@:test function surveyReview():Void {
  final plan = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final text =
    "Code;North;ID;Height;East\nBM;22000;A;1000;8000\nG;22000;B;1001;9000\nG;24000;C;1002;8000\nG;24000;D;1003;8000";
  final review = archkit.SurveyImport.read(plan, text, "survey.csv").unwrap();
  review.units = "mm";
  review.crs = "EPSG:3763";
  review.anchor = "A";
  review.refresh();
  Expect.that(review.candidate == null && plan.building.terrain == null);
  review.skipDuplicates = true;
  review.refresh();
  final next = review.candidate ?? throw new Exception(review.error);
  Expect.equal(review.skipped, 1);
  final terrain = next.building.terrain ?? throw new Exception("Missing survey");
  Expect.equal(terrain.frame.easting, 8000.0);
  Expect.equal(terrain.vertices[2].y, 2000.0);
  Expect.equal(terrain.vertices[1].z, 1.0);
  Expect.equal(next.binding.value.terrain[0].crs, "EPSG:3763");
  Expect.equal(next.binding.value.terrain[0].surveyPoint[0].code, "BM");
  review.axis = "C";
  final turned = Survey.prepare(review).unwrap().building.terrain ?? throw new Exception("Missing rotated terrain");
  Expect.equal(turned.frame.degrees, 90.0);
  Expect.equal(Math.round(turned.vertices[2].x), 2000);
  Expect.equal(Math.round(turned.vertices[1].y), -1000);
  Expect.equal(Math.round(turned.frame.north(2000, 0)), 24000);
  final again = archkit.SurveyImport.read(next, text.replace("BM", "Control"), "survey.csv").unwrap();
  again.skipDuplicates = true;
  again.units = "mm";
  final replaced = Survey.prepare(again).unwrap();
  Expect.equal(replaced.binding.value.terrain[0].surveyPoint[0].code, "Control");
  again.crs = "";
  Expect.that(Survey.prepare(again).isErr());
  again.crs = "EPSG:3763";
  again.mapping[1] = again.mapping[2];
  Expect.that(Survey.prepare(again).isErr());
}

@:test function civilSurveyFormats():Void {
  final plan = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final xml =
    '<LandXML><Surfaces><Surface><Definition><Pnts><P id="1">20 10 1</P><P id="2">20 12 1</P><P id="3">22 12 3</P><P id="4">22 10 1</P></Pnts><Faces><F>1 2 4</F><F>2 4 3</F></Faces></Definition></Surface></Surfaces></LandXML>';
  final data = archkit.SurveyImport.read(plan, xml, "surface.xml").unwrap();
  data.anchor = "1";
  final site = Survey.prepare(data).unwrap();
  final copy = Plan.load(site.binding.document.source).unwrap();
  final land = copy.building.terrain ?? throw new Exception("Missing surface");
  Expect.equal(land.frame.easting, 10000.0);
  Expect.equal(land.frame.northing, 20000.0);
  Expect.equal(land.elevationAt(1000, 1000) ?? 0.0, 1000.0);
  Expect.equal(land.faces.length, 2);
  data.faces[0] = "99";
  Expect.that(Survey.prepare(data).isErr());
  final dxf = "0\nSECTION\n2\nENTITIES\n" + [for (i in 0...3) '0\nPOINT\n5\nA$i\n8\nGROUND\n10\n' + (i == 1 ? 10 : 0)
    + '\n20\n' + (i == 2 ? 10 : 0) + '\n30\n2\n'].join("") + "0\nENDSEC\n0\nEOF";
  final spots = archkit.SurveyImport.read(plan, dxf, "survey.DXF").unwrap();
  spots.units = "ft";
  final imported = Survey.prepare(spots).unwrap().binding.value.terrain[0];
  Expect.equal(imported.surveyPoint[0].code, "GROUND");
  Expect.equal(imported.surveyPoint[1].easting.amount, 3048.0);
}

@:test function surveyControlPlacement():Void {
  final plan = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final source = Embed.text("../../examples/control.csv");
  final data = archkit.SurveyImport.read(plan, source, "control.csv").unwrap();
  data.anchor = "Origin";
  data.axis = "Axis";
  data.refresh();
  final preview = data.candidate ?? throw new Exception(data.error);
  Expect.that(plan.building.terrain == null);
  final projected = Plan.load(preview.binding.document.source).unwrap();
  final ground = projected.building.terrain ?? throw new Exception("Missing terrain");
  Expect.that(Math.abs(ground.vertices[1].x - 10000) < 0.001 && Math.abs(ground.vertices[1].y) < 0.001);
  Expect.equal(ground.vertices[1].z, 400.0);
  final added = Survey.add(projected, 2000, 1000).unwrap();
  final point = added.binding.value.terrain[0].surveyPoint[6];
  Expect.equal(point.easting.amount, 50001000.0);
  Expect.equal(point.northing.amount, 100002000.0);
  final replacement = archkit.SurveyImport.read(projected, source.replace("101.2", "101.3"), "control.csv").unwrap();
  final changed = Survey.prepare(replacement).unwrap().building.terrain ?? throw new Exception("Missing replacement");
  Expect.equal(changed.frame.degrees, ground.frame.degrees);
  Expect.equal(changed.vertices[0].z, 100.0);
  Expect.equal(replacement.status, "0 added · 1 changed · 0 removed · 0 skipped");
}
