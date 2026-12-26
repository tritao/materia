import geokit.SurveyFrame;
import std.test.Expect;
import terrainkit.Earthworks;
import terrainkit.Earthworks.Excavation;
import terrainkit.Earthworks.PolygonPit;
import terrainkit.GradeFootprint;
import terrainkit.Parcel;
import terrainkit.Terrain;
import terrainkit.Terrain.SurveyPoint;
import terrainkit.Terrain.Vertex;

function rectRing(w:Float, s:Float, e:Float, n:Float):Array<Vertex> return [
  new Vertex(w, s, 0),
  new Vertex(e, s, 0),
  new Vertex(e, n, 0),
  new Vertex(w, n, 0)
];

function rotatedRectRing(cx:Float, cy:Float, w:Float, d:Float, deg:Float):Array<Vertex> {
  final rad = deg * Math.PI / 180.0;
  final c = Math.cos(rad), s = Math.sin(rad);
  final hw = w / 2, hd = d / 2;
  return [
    for (pt in [[-hw, -hd], [hw, -hd], [hw, hd], [-hw, hd]])
      new Vertex(cx + pt[0] * c - pt[1] * s, cy + pt[0] * s + pt[1] * c, 0)
  ];
}

function flatPlot():Terrain
  return Terrain.create("flat", new SurveyFrame(0, 0, 0, 0), [
    new SurveyPoint("p0", "SW", 0, 0, 1000),
    new SurveyPoint("p1", "SE", 20000, 0, 1000),
    new SurveyPoint("p2", "NE", 20000, 20000, 1000),
    new SurveyPoint("p3", "NW", 0, 20000, 1000)
  ], 500).unwrap();

@:test function polygonContainmentAndSeparation():Void {
  final a = new GradeFootprint([rectRing(0, 0, 4000, 4000)]);
  final touching = new GradeFootprint([rectRing(4000, 0, 8000, 4000)]);
  final spaced = new GradeFootprint([rectRing(7000, 0, 11000, 4000)]);
  final overlap = new GradeFootprint([rectRing(3000, 1000, 7000, 5000)]);

  Expect.that(a.overlaps(touching));
  Expect.that(!a.overlapsInterior(touching));
  Expect.that(Math.abs(a.distanceTo(touching)) < 1e-6);

  Expect.that(!a.overlaps(spaced));
  Expect.that(!a.overlapsInterior(spaced));
  Expect.that(Math.abs(a.distanceTo(spaced) - 3000.0) < 1e-6);

  Expect.that(a.overlaps(overlap));
  Expect.that(a.overlapsInterior(overlap));
  Expect.that(Math.abs(a.distanceTo(overlap)) < 1e-6);

  // Identical polygons share interior area.
  final same = new GradeFootprint([rectRing(0, 0, 4000, 4000)]);
  Expect.that(a.overlapsInterior(same));
  Expect.that(a.containsFootprint(same));

  // Diagonal separation between two rectangles: 3m in X and 4m in Y => 5m.
  final diag = new GradeFootprint([rectRing(7000, 8000, 10000, 11000)]);
  Expect.that(Math.abs(a.distanceTo(diag) - 5000.0) < 1e-6);
}

@:test function parcelSetbackChecks():Void {
  // 20m x 16m plot: south 4m, east 3m, north 2m, west 3m => buildable [3..17] x [4..14].
  final parcel = Parcel.create(rectRing(0, 0, 20000, 16000), [4000.0, 3000.0, 2000.0, 3000.0]).unwrap();

  final okBox = new GradeFootprint([rectRing(5000, 5000, 15000, 13000)]);
  final okCheck = parcel.checkFootprint(okBox);
  Expect.that(okCheck.compliant());
  Expect.that(Math.abs(okCheck.minBoundaryClearanceMm - 3000.0) < 1e-5);
  Expect.that(Math.abs(okCheck.minSetbackMarginMm - 1000.0) < 1e-5);
  Expect.equal(okCheck.edgeClearances.length, 4);
  Expect.that(Math.abs(okCheck.edgeClearances[0].actualMm - 5000.0) < 1e-5);
  Expect.that(Math.abs(okCheck.edgeClearances[0].marginMm - 1000.0) < 1e-5);

  // Encroaches west setback by 1m (x = 2000, required 3000), still inside boundary.
  final westFail = new GradeFootprint([rectRing(2000, 5000, 10000, 12000)]);
  final westCheck = parcel.checkFootprint(westFail);
  Expect.that(westCheck.insideBoundary);
  Expect.that(!westCheck.insideBuildable);
  Expect.that(!westCheck.compliant());
  Expect.that(!westCheck.edgeClearances[3].compliant);
  Expect.that(Math.abs(westCheck.edgeClearances[3].marginMm + 1000.0) < 1e-5);

  // Extends 500mm outside south boundary.
  final outBox = new GradeFootprint([rectRing(5000, -500, 10000, 8000)]);
  final outCheck = parcel.checkFootprint(outBox);
  Expect.that(!outCheck.insideBoundary);
  Expect.that(!outCheck.insideBuildable);
  Expect.that(outCheck.minBoundaryClearanceMm < -499.0);
}

@:test function mergedPolygonPitEarthworks():Void {
  final site = flatPlot();
  // Two 4m x 4m squares rotated 45 deg, overlapping around (10000, 10000), dug to z = 0 (1m deep).
  final pA = new PolygonPit(new GradeFootprint([rotatedRectRing(9000, 10000, 4000, 4000, 45)]), 0);
  final pB = new PolygonPit(new GradeFootprint([rotatedRectRing(11000, 10000, 4000, 4000, 45)]), 0);

  final aloneA = Earthworks.create(site, [], null, null, null, null, null, null, [pA]).unwrap();
  final aloneB = Earthworks.create(site, [], null, null, null, null, null, null, [pB]).unwrap();
  final merged = Earthworks.create(site, [], null, null, null, null, null, null, [pA, pB]).unwrap();

  Expect.that(Math.abs(aloneA.excavationAreaM2 - 16.0) < 1e-6);
  Expect.that(Math.abs(aloneB.excavationAreaM2 - 16.0) < 1e-6);
  Expect.that(Math.abs(aloneA.cutM3 - 16.0) < 1e-6);
  Expect.that(merged.outsideM2 < 1e-6);
  // Merged area and volume must be strictly less than naive sum (32) and greater than one pit (16).
  Expect.that(merged.excavationAreaM2 > 20.0 && merged.excavationAreaM2 < 31.0);
  Expect.that(Math.abs(merged.cutM3 - merged.excavationAreaM2) < 1e-5);

  // Axis-aligned deeper pit overlapping a polygonal pit: deeper bottom wins in overlap.
  final deep = new Excavation(8000, 9000, 12000, 11000, -500);
  final combo = Earthworks.create(site, [deep], null, null, null, null, null, null, [pA]).unwrap();
  Expect.that(combo.outsideM2 < 1e-6);
  final deepAlone = Earthworks.create(site, [deep], null).unwrap();
  Expect.that(combo.cutM3 > Math.max(aloneA.cutM3, deepAlone.cutM3));
  Expect.that(combo.cutM3 < aloneA.cutM3 + deepAlone.cutM3);
}
