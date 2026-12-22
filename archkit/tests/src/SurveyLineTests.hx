import archkit.Plan;
import archkit.Survey;
import terrainkit.Terrain;
import std.test.Expect;

function measured(plan:Plan):Terrain return plan.building.terrain ?? throw new Exception("Missing survey");

function linePlan(text:String):Plan {
  return Survey.importText(Plan.load(Embed.text("../../examples/raft-foundation.hxd")).unwrap(),text).unwrap();
}

@:test function plotBoundary():Void {
  final plan = linePlan("A 0 0 0\nB 10 0 0\nC 10 4 0\nD 4 4 0\nE 4 10 0\nF 0 10 0\nG 10 10 0");
  final ids = [for (p in measured(plan).points) p.id];
  final plot = Survey.setPath(plan,-1,ids.slice(0,6)).unwrap();
  final site = measured(plot);
  Expect.equal(site.areaM2,64.0);
  Expect.equal(site.points.length,7);
  Expect.that(site.elevationAt(7000,5500) == null);
  Expect.that(site.elevationAt(1000,5500) != null);
  final level = terrainkit.Earthworks.create(site,[],1000).unwrap();
  Expect.that(Math.abs(level.fillM3-64) < 1e-8);
  final cut = new bimkit.core.Orthographic(plot.building,Cut(true,5500));
  Expect.that(cut.ground.length > 0 && !cut.ground.exists(s -> s.u > 3000 || s.endU > 3000));
  Expect.that(Survey.remove(plot,ids[0]).isErr());
  Expect.that(Survey.setPath(plot,0,[ids[3],ids[6]]).isErr());
  final cleared = Survey.setPath(plot,-1,[]).unwrap();
  Expect.equal(measured(cleared).areaM2,100.0);
  final reversed = ids.slice(0,6);
  reversed.reverse();
  Expect.equal(measured(Survey.setPath(plot,-1,reversed).unwrap()).areaM2,64.0);
  Expect.that(Survey.setPath(plan,-1,[ids[0],ids[6],ids[1],ids[5]]).isErr());
  Expect.that(Survey.setPath(plan,-1,[ids[0],ids[1],ids[0],ids[5]]).isErr());
}

@:test function enforceBreaklines():Void {
  final text = "A 0 0 0\nB 10 0 2\nC 10 10 0\nD 0 10 2";
  final plan = linePlan(text);
  final ids = [for (p in measured(plan).points) p.id];
  final valley = Survey.setPath(plan,0,[ids[0],ids[2]]).unwrap();
  final ridge = Survey.setPath(valley,0,[ids[1],ids[3]]).unwrap();
  Expect.equal(measured(valley).elevationAt(4000,2500) ?? -1.0,0.0);
  Expect.equal(measured(ridge).elevationAt(4000,2500) ?? -1.0,2000.0);
  Expect.that(Survey.setPath(ridge,1,[ids[0],ids[2]]).isErr());
  Expect.that(Survey.setPath(ridge,1,[ids[3],ids[1]]).isErr());
  final changed = Survey.importText(ridge,"D 0 10 4\nB 10 0 2\nA 0 0 0\nC 10 10 0").unwrap();
  Expect.equal(measured(changed).elevationAt(4000,2500) ?? -1.0,3000.0);
  Expect.that(Survey.importText(changed,text.replace("B 10","X 10")).isErr());
  final shared = Survey.importText(ridge,text+"\nE 5 5 3").unwrap();
  final crossed = Survey.setPath(shared,1,[ids[0],ids[2]]).unwrap();
  Expect.equal(measured(crossed).breaklines[0].length,3);
  Expect.equal(measured(crossed).breaklines[1].length,3);
  Expect.equal(measured(crossed).elevationAt(4000,2500) ?? -1.0,3000.0);
  final removed = Survey.setPath(crossed,0,[]).unwrap();
  Expect.equal(measured(removed).breaklines.length,1);
}

@:test function ridgePlot():Void {
  final plan = Plan.load(Embed.text("../../examples/ridge-plot.hxd")).unwrap();
  final site = measured(plan);
  Expect.equal(site.boundary.length,10);
  Expect.equal(site.areaM2,157.0);
  Expect.equal(site.breaklines[0].length,4);
  Expect.that(site.elevationAt(11000,8500) == null);
  final again = measured(Plan.load(plan.binding.document.source).unwrap());
  Expect.equal(again.areaM2,site.areaM2);
  for (face in site.faces) {
    final a = site.vertices[face.a], b = site.vertices[face.b], c = site.vertices[face.c];
    Expect.that((b.x-a.x)*(c.y-a.y) > (b.y-a.y)*(c.x-a.x));
  }
}

@:test function civilLinework():Void {
  final building = Plan.load(Embed.text("../../examples/raft-foundation.hxd")).unwrap();
  function vertex(x:Int,y:Int):String return '0\nVERTEX\n70\n32\n10\n$x\n20\n$y\n30\n0\n';
  final dxf = "0\nSECTION\n2\nENTITIES\n0\nPOLYLINE\n8\nBOUNDARY\n70\n9\n"
    +vertex(0,0)+vertex(6,0)+vertex(6,4)+vertex(0,4)+"0\nSEQEND\n0\nPOLYLINE\n8\nBREAKLINE\n70\n8\n"
    +vertex(0,0)+vertex(6,4)+"0\nSEQEND\n0\nENDSEC\n0\nEOF";
  final data = archkit.SurveyImport.read(building,dxf,"survey.dxf").unwrap();
  final imported = Survey.prepare(data).unwrap();
  final site = measured(imported);
  Expect.equal(site.areaM2,24.0);
  Expect.equal(site.points.length,4);
  Expect.equal(site.breaklines.length,1);
  Expect.equal(site.boundary.length,4);
  final xml = '<LandXML><Surfaces><Surface><SourceData>'
    + '<Boundaries><Boundary bndType="outer"><PntList3D>0 0 0 0 6 0 4 6 0 4 0 0 0 0 0</PntList3D></Boundary></Boundaries>'
    + '<Breaklines><Breakline><PntList3D>0 0 0 4 6 0</PntList3D></Breakline></Breaklines></SourceData>'
    + '<Definition><Pnts><P id="A">0 0 0</P><P id="B">0 6 0</P><P id="C">4 6 0</P><P id="D">4 0 0</P></Pnts>'
    + '<Faces><F>A B C</F><F>A C D</F></Faces></Definition></Surface></Surfaces></LandXML>';
  final land = archkit.SurveyImport.read(building,xml,"surface.xml").unwrap();
  final constrained = Survey.prepare(land).unwrap();
  final fixed = measured(constrained);
  Expect.equal(fixed.areaM2,24.0);
  Expect.equal(fixed.boundary.length,4);
  Expect.equal(fixed.breaklines[0].length,2);
  Expect.that(Survey.setPath(constrained,0,[fixed.points[1].id,fixed.points[3].id]).isErr());
  Expect.that(archkit.SurveyImport.read(building,xml.replace("outer","hide"),"surface.xml").isErr());
}

@:test function longSurveyEdges():Void {
  // Cross several rows of survey triangles, then preserve the first line
  // while recovering a second, non-intersecting diagonal.
  final rows = [for (y in 0...6) for (x in 0...8) 'P${x}_$y $x $y '+((x+y)%3)];
  final base = linePlan(rows.join("\n"));
  final points = measured(base).points;
  final first = Survey.setPath(base,0,[points[0].id,points[31].id]).unwrap();
  final second = Survey.setPath(first,1,[points[16].id,points[47].id]).unwrap();
  final site = measured(second);
  Expect.equal(site.areaM2,35.0);
  for (line in site.breaklines) {
    final a = line[0], b = line[1];
    Expect.that(site.faces.exists(f -> [f.a,f.b,f.c].contains(a) && [f.a,f.b,f.c].contains(b)));
  }
  final clockwise = [points[0].id,points[40].id,points[47].id,points[7].id];
  final plot = measured(Survey.setPath(second,-1,clockwise).unwrap());
  Expect.equal(plot.areaM2,35.0);
  Expect.equal(plot.boundary.length,24);
}
