import materia.arch.Plan;
import materia.arch.Survey;
import materia.terrain.Terrain;
import std.test.Expect;

function measured(plan:Plan):Terrain return plan.building.terrain ?? throw Exception("Missing survey");

function linePlan(text:String):Plan {
  return Survey.importText(Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap(), text).unwrap();
}

@:test function plotBoundary():Void {
  final plan = linePlan("A 0 0 0\nB 10 0 0\nC 10 4 0\nD 4 4 0\nE 4 10 0\nF 0 10 0\nG 10 10 0");
  final ids = [for (p in measured(plan).points) p.id];
  final plot = Survey.setPath(plan, -1, ids.slice(0, 6)).unwrap();
  final site = measured(plot);
  Expect.equal(site.areaM2, 64.0);
  Expect.equal(site.points.length, 7);
  Expect.that(site.elevationAt(7000, 5500) == null);
  Expect.that(site.elevationAt(1000, 5500) != null);
  final level = materia.terrain.Earthworks.create(site, [], 1000).unwrap();
  Expect.that(Math.abs(level.fillM3 - 64) < 1e-8);
  final cut = materia.bim.core.Orthographic(plot.building, Cut(true, 5500));
  Expect.that(cut.ground.length > 0 && !cut.ground.exists(s -> s.u > 3000 || s.endU > 3000));
  Expect.that(Survey.remove(plot, ids[0]).isErr());
  Expect.that(Survey.setPath(plot, 0, [ids[3], ids[6]]).isErr());
  final cleared = Survey.setPath(plot, -1, []).unwrap();
  Expect.equal(measured(cleared).areaM2, 100.0);
  final reversed = ids.slice(0, 6);
  reversed.reverse();
  Expect.equal(measured(Survey.setPath(plot, -1, reversed).unwrap()).areaM2, 64.0);
  Expect.that(Survey.setPath(plan, -1, [ids[0], ids[6], ids[1], ids[5]]).isErr());
  Expect.that(Survey.setPath(plan, -1, [ids[0], ids[1], ids[0], ids[5]]).isErr());
}

@:test function enforceBreaklines():Void {
  final text = "A 0 0 0\nB 10 0 2\nC 10 10 0\nD 0 10 2";
  final plan = linePlan(text);
  final ids = [for (p in measured(plan).points) p.id];
  final valley = Survey.setPath(plan, 0, [ids[0], ids[2]]).unwrap();
  final ridge = Survey.setPath(valley, 0, [ids[1], ids[3]]).unwrap();
  Expect.equal(measured(valley).elevationAt(4000, 2500) ?? -1.0, 0.0);
  Expect.equal(measured(ridge).elevationAt(4000, 2500) ?? -1.0, 2000.0);
  Expect.that(Survey.setPath(ridge, 1, [ids[0], ids[2]]).isErr());
  Expect.that(Survey.setPath(ridge, 1, [ids[3], ids[1]]).isErr());
  final changed = Survey.importText(ridge, "D 0 10 4\nB 10 0 2\nA 0 0 0\nC 10 10 0").unwrap();
  Expect.equal(measured(changed).elevationAt(4000, 2500) ?? -1.0, 3000.0);
  Expect.that(Survey.importText(changed, text.replace("B 10", "X 10")).isErr());
  final shared = Survey.importText(ridge, text + "\nE 5 5 3").unwrap();
  final crossed = Survey.setPath(shared, 1, [ids[0], ids[2]]).unwrap();
  Expect.equal(measured(crossed).breaklines[0].length, 3);
  Expect.equal(measured(crossed).breaklines[1].length, 3);
  Expect.equal(measured(crossed).elevationAt(4000, 2500) ?? -1.0, 3000.0);
  final removed = Survey.setPath(crossed, 0, []).unwrap();
  Expect.equal(measured(removed).breaklines.length, 1);
}

@:test function ridgePlot():Void {
  final plan = Plan.load(Embed.text("../../examples/ridge-plot.hxon")).unwrap();
  final site = measured(plan);
  Expect.equal(site.boundary.length, 10);
  Expect.equal(site.areaM2, 157.0);
  Expect.equal(site.breaklines[0].length, 4);
  Expect.that(site.elevationAt(11000, 8500) == null);
  final again = measured(Plan.load(plan.binding.document.source).unwrap());
  Expect.equal(again.areaM2, site.areaM2);
  for (face in site.faces) {
    final a = site.vertices[face.a];
    final b = site.vertices[face.b];
    final c = site.vertices[face.c];
    Expect.that((b.x - a.x) * (c.y - a.y) > (b.y - a.y) * (c.x - a.x));
  }
}

@:test function civilLinework():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  function vertex(x:Int, y:Int):String return '0\nVERTEX\n70\n32\n10\n$x\n20\n$y\n30\n0\n';
  final dxf = "0\nSECTION\n2\nENTITIES\n0\nPOLYLINE\n8\nBOUNDARY\n70\n9\n"
    + vertex(0, 0) + vertex(6, 0) + vertex(6, 4) + vertex(0, 4) + "0\nSEQEND\n0\nPOLYLINE\n8\nBREAKLINE\n70\n8\n"
    + vertex(0, 0) + vertex(6, 4) + "0\nSEQEND\n0\nENDSEC\n0\nEOF";
  final data = materia.arch.SurveyImport.read(building, dxf, "survey.dxf").unwrap();
  final imported = Survey.prepare(data).unwrap();
  final site = measured(imported);
  Expect.equal(site.areaM2, 24.0);
  Expect.equal(site.points.length, 4);
  Expect.equal(site.breaklines.length, 1);
  Expect.equal(site.boundary.length, 4);
  final xml = '<LandXML><Surfaces><Surface><SourceData>'
    + '<Boundaries><Boundary bndType="outer"><PntList3D>0 0 0 0 6 0 4 6 0 4 0 0 0 0 0</PntList3D></Boundary></Boundaries>'
    + '<Breaklines><Breakline><PntList3D>0 0 0 4 6 0</PntList3D></Breakline></Breaklines></SourceData>'
    + '<Definition><Pnts><P id="A">0 0 0</P><P id="B">0 6 0</P><P id="C">4 6 0</P><P id="D">4 0 0</P></Pnts>'
    + '<Faces><F>A B C</F><F>A C D</F></Faces></Definition></Surface></Surfaces></LandXML>';
  final land = materia.arch.SurveyImport.read(building, xml, "surface.xml").unwrap();
  final constrained = Survey.prepare(land).unwrap();
  final fixed = measured(constrained);
  Expect.equal(fixed.areaM2, 24.0);
  Expect.equal(fixed.boundary.length, 4);
  Expect.equal(fixed.breaklines[0].length, 2);
  Expect.that(Survey.setPath(constrained, 0, [fixed.points[1].id, fixed.points[3].id]).isErr());
  Expect.that(materia.arch.SurveyImport.read(building, xml.replace("outer", "unsupported"), "surface.xml").isErr());
}

@:test function longSurveyEdges():Void {
  // Cross several rows of survey triangles, then preserve the first line
  // while recovering a second, non-intersecting diagonal.
  final rows = [for (y in 0...6) for (x in 0...8) 'P${x}_$y $x $y ' + ((x + y) % 3)];
  final base = linePlan(rows.join("\n"));
  final points = measured(base).points;
  final first = Survey.setPath(base, 0, [points[0].id, points[31].id]).unwrap();
  final second = Survey.setPath(first, 1, [points[16].id, points[47].id]).unwrap();
  final site = measured(second);
  Expect.equal(site.areaM2, 35.0);
  for (line in site.breaklines) {
    final a = line[0];
    final b = line[1];
    Expect.that(site.faces.exists(f -> [f.a, f.b, f.c].contains(a) && [f.a, f.b, f.c].contains(b)));
  }
  final clockwise = [points[0].id, points[40].id, points[47].id, points[7].id];
  final plot = measured(Survey.setPath(second, -1, clockwise).unwrap());
  Expect.equal(plot.areaM2, 35.0);
  Expect.equal(plot.boundary.length, 24);
}

@:test function dxfRecipe():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final text = Embed.text("../../examples/mapped-survey.dxf");
  final data = materia.arch.SurveyImport.read(building, text, "/private/site.dxf").unwrap();
  final layers = (data.drawing ?? throw Exception("No DXF")).layers;
  data.units = "cm";
  for (item in layers) {
    item.role = switch item.name {
      case "LIMIT": "boundary";
      case "LEVELS": "contours";
      case "MARKS": "points";
      default: "ignore";
    };
  }
  final mapped = Survey.prepare(data).unwrap();
  final site = measured(mapped);
  Expect.equal(site.areaM2, 24.0);
  Expect.equal(site.points.length, 7);
  Expect.equal(site.breaklines.length, 1);
  final pin = site.points[0];
  final pinned = Survey.benchmark(mapped, pin.id, true).unwrap();
  final source = pinned.binding.document.source;
  Expect.that(!source.contains("/private/"));
  final offline = Plan.load(source).unwrap();
  final recipe = offline.binding.value.terrain[0].importDXF[0];
  Expect.equal(recipe.header.labels[0], "site.dxf");
  Expect.equal(recipe.units, "cm");
  Expect.equal(recipe.dxfLayer.length, 4);
  final changed = text.replace("MARKS", "marks").replace("150\n20\n100\n30\n10", "151\n20\n100\n30\n12");
  final review = materia.arch.SurveyImport.read(offline, changed, "site.dxf").unwrap();
  final revised = Survey.prepare(review).unwrap();
  Expect.equal(review.warnings.length, 1);
  Expect.that(review.warnings[0].contains("E 10 mm") && review.warnings[0].contains("Z 20 mm"));
  Expect.equal(measured(revised).points[0].id, pin.id);
  Expect.equal(measured(offline).points[0].elevation, 100.0);
  Expect.equal(measured(revised).points[0].elevation, 120.0);
  Expect.equal(revised.binding.value.terrain[0].importDXF.length, 1);
  final id = recipe.header.id ?? "";
  final edited = materia.arch.DxfSurvey.setRole(revised, id, "LEVELS", "ignore").unwrap();
  Expect.equal(measured(edited).breaklines.length, 1);
  final remap = materia.arch.SurveyImport.read(edited, text, "site.dxf").unwrap();
  final reduced = Survey.prepare(remap).unwrap();
  Expect.equal(measured(reduced).breaklines.length, 0);
  Expect.equal(measured(reduced).points.length, 5);
  Expect.that(Survey.benchmark(reduced, pin.id, false).unwrap().binding.value.terrain[0].benchmark.length == 0);
  final missing = materia.arch.SurveyImport.read(offline, text.replace("MARKS", "OTHER"), "site.dxf").unwrap();
  missing.refresh();
  Expect.that(missing.candidate == null && missing.error.contains("MARKS"));
  Expect.that(Plan.load(source.replace('role = "points"', 'role = "unknown"')).isErr());
}

@:test function dxfBenchmark():Void {
  final plan = Plan.load(Embed.text("../../examples/mapped-survey.hxon")).unwrap();
  final text = Embed.text("../../examples/mapped-survey.dxf");
  final same = materia.arch.SurveyImport.read(plan, text, "mapped-survey.dxf").unwrap();
  same.refresh();
  Expect.that(same.candidate != null && same.warnings.length == 0 && same.status.contains("0 changed"));
  final missing = materia.arch.SurveyImport.read(plan, text.replace("A1", "A3"), "mapped-survey.dxf").unwrap();
  missing.refresh();
  Expect.that(missing.candidate != null && missing.warnings[0].contains("A1 is missing"));
  final nonlevel = materia.arch.SurveyImport.read(plan, text.replace("200\n30\n0\n0\nSEQEND", "200\n30\n5\n0\nSEQEND"),
    "mapped-survey.dxf").unwrap();
  nonlevel.refresh();
  Expect.that(nonlevel.candidate == null && nonlevel.error.contains("Contour changes elevation"));
  final table = materia.arch.SurveyImport.read(plan, "A1 1.5 1 0.1\nB 3 0 0\nC 0 3 0", "site.csv").unwrap();
  final other = Survey.prepare(table).unwrap();
  Expect.equal(other.binding.value.terrain[0].importDXF.length, 0);
  Expect.equal(other.binding.value.terrain[0].benchmark.length, 1);
}

@:test function landSurfaceSelection():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final xml = Embed.text("../../examples/surfaces.landxml");
  final review = materia.arch.SurveyImport.read(building, xml, "/private/surfaces.landxml").unwrap();
  Expect.equal(review.surfaces.length, 2);
  Expect.equal(review.surfaces[1].count, 4);
  Expect.equal(review.surfaces[1].range, "101 … 102");
  review.refresh();
  Expect.that(review.candidate == null);
  review.chooseSurface("Existing");
  review.anchor = "1";
  final first = Survey.prepare(review).unwrap();
  final copy = Plan.load(first.binding.document.source).unwrap();
  final saved = copy.binding.value.terrain[0].importLandXML[0];
  Expect.equal(saved.header.labels[0], "surfaces.landxml");
  Expect.equal(saved.surface, "Existing");
  final site = measured(copy);
  Expect.equal(site.areaM2, 96.0);
  Expect.equal(site.faces.length, 8);
  Expect.equal(site.meshLimits.length, 8);
  Expect.equal(review.hidden, 2);
  Expect.that(site.elevationAt(5000, 5000) == null);
  Expect.that(!site.section(true, 5000).exists(s -> Math.min(s.a.x, s.b.x) < 5000 && Math.max(s.a.x, s.b.x) > 5000));
  Expect.that(Math.abs(materia.terrain.Earthworks.create(site, [], 1000).unwrap().fillM3 - 96) < 1e-8);
  final again = materia.arch.SurveyImport.read(copy, xml, "surfaces.landxml").unwrap();
  Expect.equal(again.surface?.name ?? "", "Existing");
  again.chooseSurface("Proposed");
  Expect.equal(again.hidden, 0);
  final changed = Survey.prepare(again).unwrap();
  Expect.equal(measured(changed).areaM2, 100.0);
  Expect.equal(measured(changed).points[0].id, site.points[0].id);
  Expect.equal(changed.binding.value.terrain[0].importLandXML[0].surface, "Proposed");
  Expect.equal(materia.arch.SurveyImport.read(changed, xml, "surfaces.landxml").unwrap().rows.length, 4);
  final missing = materia.arch.SurveyImport.read(copy, xml.replace("Existing", "Renamed"), "surfaces.landxml").unwrap();
  missing.refresh();
  Expect.that(missing.candidate == null && missing.error.contains("Existing"));
  missing.chooseSurface("Renamed");
  missing.refresh();
  Expect.that(missing.candidate != null);
  final hidden = materia.arch.SurveyImport.read(building, xml.replace("<F>", "<F i=\"1\">"),
    "surfaces.landxml").unwrap();
  hidden.chooseSurface("Existing");
  hidden.refresh();
  Expect.that(hidden.candidate == null && hidden.error.contains("no visible triangles"));
  Expect.that(materia.arch.SurveyImport.read(building, xml.replace("Existing", "Proposed"),
    "surfaces.landxml").isErr());
}

@:test function landSurfaceExclusions():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxon")).unwrap();
  final ring =
    '<SourceData><Boundaries><Boundary bndType="hide"><PntList3D>4 4 100 4 6 100 6 6 100 6 4 100 4 4 100</PntList3D></Boundary></Boundaries></SourceData>';
  final xml = Embed.text("../../examples/surfaces.landxml").replace('name="Existing">',
    'name="Existing">' + ring).replace(' i="1"', '');
  final review = materia.arch.SurveyImport.read(building, xml, "multi.xml").unwrap();
  review.chooseSurface("Existing");
  final first = Survey.prepare(review).unwrap();
  Expect.equal(measured(Plan.load(first.binding.document.source).unwrap()).areaM2, 96.0);
  final site = measured(first);
  final ids = [for (i in site.exclusions[0]) site.points[i].id];
  final reduced = Survey.setPath(first, 0, ids.slice(0, 3), true).unwrap();
  Expect.equal(measured(reduced).areaM2, 98.0);
  Expect.that(Survey.setPath(first, 0, ids.slice(1), true).isErr());
  final restored = Survey.setPath(first, 0, [], true).unwrap();
  Expect.equal(measured(restored).areaM2, 100.0);
  Expect.equal(restored.binding.value.terrain[0].faces, first.binding.value.terrain[0].faces);
  final next = materia.arch.SurveyImport.read(first, xml, "multi.xml").unwrap();
  next.chooseSurface("Proposed");
  final updated = Survey.prepare(next).unwrap();
  Expect.equal(updated.binding.value.terrain[0].surveyExclusions, "");
  Expect.equal(measured(updated).areaM2, 100.0);
}

@:test function drawSurveyHoles():Void {
  final base =
    linePlan("A 0 0 0\nB 10 0 0\nC 10 10 0\nD 0 10 0\nE 2 2 0\nF 4 2 0\nG 4 4 0\nH 2 4 0\nI 6 6 0\nJ 8 6 0\nK 8 8 0");
  final ids = [for (p in measured(base).points) p.id];
  final plot = Survey.setPath(base, -1, ids.slice(0, 4)).unwrap();
  final one = Survey.setPath(plot, 0, ids.slice(4, 8), true).unwrap();
  final two = Survey.setPath(one, 1, ids.slice(8), true).unwrap();
  final copy = Plan.load(two.binding.document.source).unwrap();
  final site = measured(copy);
  function sample(t:Terrain, e:Float, n:Float):Null<Float>
    return t.elevationAt(t.frame.x(e, n), t.frame.y(e, n));
  Expect.equal(site.areaM2, 94.0);
  Expect.equal(site.exclusions.length, 2);
  Expect.equal(site.boundary.length, 4);
  Expect.equal(site.breaklines.length, 0);
  Expect.that(sample(site, 3000, 3000) == null);
  Expect.that(sample(site, 7500, 6500) == null);
  Expect.that(Math.abs(materia.terrain.Earthworks.create(site, [], 1000).unwrap().fillM3 - 94) < 1e-8);
  final remaining = measured(Survey.setPath(copy, 0, [], true).unwrap());
  Expect.equal(remaining.areaM2, 98.0);
  Expect.that(sample(remaining, 3000, 3000) != null);
  Expect.that(sample(remaining, 7500, 6500) == null);
  Expect.that(Survey.setPath(plot, 0, ids.slice(4, 6), true).isErr());
  Expect.that(Survey.setPath(plot, 0, [ids[4], ids[6], ids[5], ids[7]], true).isErr());
  Expect.that(Survey.setPath(one, 1, ids.slice(4, 8), true).isErr());
  Expect.that(Survey.setPath(one, -1, [], true).isErr());
}

@:test function landReimport():Void {
  final plan = Plan.load(Embed.text("../../examples/land-surfaces.hxon")).unwrap();
  final xml = Embed.text("../../examples/surfaces.landxml");
  final same = materia.arch.SurveyImport.read(plan, xml, "surfaces.landxml").unwrap();
  same.refresh();
  Expect.that(same.candidate != null && same.status.contains("0 changed"));
  final orphan = xml.replace('<P id="1">0 0 100</P>', '<P id="1">0 0 100</P><P id="9">5 5 100</P>')
    .replace('<F i="1">5 6 7</F>', '<F i="1">5 6 9</F>');
  final filtered = materia.arch.SurveyImport.read(plan, orphan, "surfaces.landxml").unwrap();
  Expect.equal(measured(Survey.prepare(filtered).unwrap()).points.length, 8);
  final reordered = xml.replace("Existing", "Second").replace("Proposed", "Existing");
  final restore = materia.arch.SurveyImport.read(plan, reordered, "surfaces.landxml").unwrap();
  Expect.equal(restore.rows.length, 4);
  final dxf = Plan.load(Embed.text("../../examples/mapped-survey.hxon")).unwrap();
  final switched = materia.arch.SurveyImport.read(dxf, xml, "surfaces.landxml").unwrap();
  switched.chooseSurface("Existing");
  final updated = Survey.prepare(switched).unwrap().binding.value.terrain[0];
  Expect.equal(updated.importDXF.length, 0);
  Expect.equal(updated.importLandXML.length, 1);
  Expect.equal(updated.siteBoundary, "");
  Expect.equal(updated.breaklines, "");
}

@:test function independentSurveyControls():Void {
  final plan = Plan.load(Embed.text("../../examples/land-surfaces.hxon")).unwrap();
  final source = plan.binding.document.source;
  final data = materia.arch.SurveyImport.read(plan, Embed.text("../../examples/land-controls.csv"), "check.csv",
    true).unwrap();
  data.refresh();
  final report = data.check ?? throw Exception(data.error);
  Expect.equal(report.covered, 3);
  Expect.equal(report.samples.length, 5);
  Expect.equal(report.worst, 1);
  Expect.equal(report.maximum ?? -1, 45.0);
  Expect.that(Math.abs((report.meanAbsolute ?? -1) - 65 / 3) < 1e-6);
  Expect.equal(report.samples[0].delta ?? 0, 20.0);
  Expect.equal(report.samples[1].delta ?? 0, -45.0);
  Expect.that(report.samples[3].delta == null && report.samples[4].delta == null);
  Expect.that(data.candidate == null && Survey.prepare(data).isErr());
  Expect.equal(source, plan.binding.document.source);
  data.mapping[2] = data.mapping[1];
  data.refresh();
  Expect.that(data.check == null && data.error != "");
  final gap = materia.arch.SurveyImport.read(plan, "5 5 100", "single.xyz", true).unwrap();
  gap.refresh();
  final none = gap.check ?? throw Exception(gap.error);
  Expect.that(none.maximum == null && none.meanAbsolute == null && none.worst == -1);
  Expect.that(materia.arch.SurveyImport.read(plan, "5 5 100", "single.xyz").isErr());
  final duplicate = materia.arch.SurveyImport.read(plan, "A 1 1 100\nB 1 1 101", "check.txt", true).unwrap();
  duplicate.refresh();
  Expect.that(duplicate.check == null && duplicate.error.contains("Duplicate"));
}

@:test function slopingSurveyControls():Void {
  final plan = linePlan("A 0 0 100\nB 10 0 110\nC 0 10 100");
  final moved = Survey.place(plan, 1200, -560, 36, 101000).unwrap();
  final data = materia.arch.SurveyImport.read(moved, "north,id,z,east\n1000,P1,101975,2000", "check.csv",
    true).unwrap();
  data.units = "mm";
  data.refresh();
  final report = data.check ?? throw Exception(data.error);
  Expect.that(Math.abs((report.samples[0].delta ?? 0) - 25) < 1e-6);
  Expect.equal(report.samples[0].label, "P1");
}
