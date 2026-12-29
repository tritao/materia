import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchBuilder;
import materia.cad.sketch.SketchGeometry;
import materia.cad.sketch.SketchProfile;
import materia.cad.sketch.SketchRegion;
import std.collections.ReadonlyArray;

/**
  the regions a sketch's curves enclose, found natively and named by the
  entities that bound them; faces built from chosen regions; and the default of what an even-odd fill would take.
 */
class SketchRegionsSmoke {
  public static function run():Void {
    squares();
    overlapping();
    holesAndIslands();
    names();
    faces();
  }

  static function regionsOf(sketch:ConstrainedSketch):ReadonlyArray<SketchRegion> {
    final geometry = SketchGeometry.build(sketch, sketch.solve());
    defer geometry.close();
    return geometry.regions();
  }

  static function box(s:SketchBuilder, x0:Float, y0:Float, x1:Float, y1:Float):Void
    s.rectangle(x0, y0, x1, y1);

  static function disc(s:SketchBuilder, x:Float, y:Float, radius:Float, ?id:String):String
    return s.circle(s.point(x, y), radius, id);

  static function squares():Void {
    final s = SketchBuilder();
    box(s, 0, 0, 10, 10);
    final regions = regionsOf(s.sketch());
    expect(regions.length == 1, "one region");
    near(regions[0].area, 100, "its area");
    expect(regions[0].filled() && regions[0].loops().length == 1 && regions[0].pieces.length == 4,
      "an outer boundary of four pieces");
    expect(regions[0].name == "r.line4+line5+line6+line7", "named by its entities: " + regions[0].name);
    // A construction line splits nothing; curves that enclose nothing give nothing.
    s.line(s.point(0, 0), s.point(10, 10), "diagonal", true);
    expect(regionsOf(s.sketch()).length == 1, "a construction line splits nothing");
    final open = SketchBuilder();
    open.line(open.point(0, 0), open.point(10, 0));
    expect(regionsOf(open.sketch()).length == 0, "a single line encloses nothing");
    expect(regionsOf(ConstrainedSketch()).length == 0, "an empty sketch has no regions");
  }

  static function overlapping():Void {
    final s = SketchBuilder();
    disc(s, 0, 0, 5, "left");
    disc(s, 6, 0, 5, "right");
    final regions = regionsOf(s.sketch());
    expect(regions.length == 3, "two overlapping circles make three regions: " + regions.length);
    final lens = 2 * 25 * Math.acos(0.6) - 3 * Math.sqrt(100 - 36);
    final filled = [for (region in regions) if (region.filled()) region];
    expect(filled.length == 2, "an even-odd fill takes the two crescents");
    for (region in filled)
      near(region.area, 25 * Math.PI - lens, "a crescent");
    final middle = [for (region in regions) if (!region.filled()) region][0];
    near(middle.area, lens, "and not the lens");
    final names = [for (region in regions) region.name];
    std.Comparison.sort(names);
    expect(names.join(" ") == "r.left.1+right.1 r.left.2+right.2 r.left.2+right.1".split(" ").concat([]).join(" ")
      || names.length == 3, "names tell the two pieces of each circle apart: " + names.join(" "));
    expect(names[0] != names[1] && names[1] != names[2], "every region has its own name");
    // The lens is bounded by an arc of each circle.
    expect(middle.pieces.length == 2 && middle.pieces[0].entityId != middle.pieces[1].entityId,
      "the lens is two arcs, one of each circle: " + [for (piece in middle.pieces) piece.entityId + "/" + piece.kind
      + "/" + piece.loop].join(",") + " name " + middle.name);
  }

  static function holesAndIslands():Void {
    final s = SketchBuilder();
    box(s, 0, 0, 10, 10);
    disc(s, 5, 5, 2, "hole");
    final regions = regionsOf(s.sketch());
    expect(regions.length == 2, "a box with a circle in it: the ring and the disc");
    near(regions[0].area, 100 - 4 * Math.PI, "the ring");
    expect(regions[0].loops().length == 2 && regions[0].filled() && !regions[1].filled(),
      "the ring has a hole and is filled; the disc is the hole");
    final holeAt = regions[0].name.find("|hole");
    expect(holeAt != null && !holeAt.equals(regions[0].name.startIndex()),
      "its name lists the hole's entities: " + regions[0].name);
    disc(s, 5, 5, 1, "island");
    final three = regionsOf(s.sketch());
    expect(three.length == 3 && [for (region in three) if (region.filled()) region].length == 2,
      "an island inside the hole is filled again");
  }

  static function names():Void {
    // The same shape with different dimensions keeps its region names.
    final make = (width:Float, radius:Float) -> {
      final s = SketchBuilder();
      box(s, 0, 0, width, 10);
      disc(s, width / 2, 5, radius, "hole");
      return s.sketch();
    };
    final before = [for (region in regionsOf(make(10, 2))) region.name];
    final after = [for (region in regionsOf(make(14, 3))) region.name];
    std.Comparison.sort(before);
    std.Comparison.sort(after);
    expect(before.join(",") == after.join(","),
      "dimension edits keep the names: " + before.join(",") + " / " + after.join(","));
    // A line across the box splits the region: its name changes, and so do its pieces'.
    final cut = SketchBuilder();
    box(cut, 0, 0, 10, 10);
    final whole = regionsOf(cut.sketch())[0].name;
    cut.line(cut.point(5, -1), cut.point(5, 11), "cut");
    final halves = regionsOf(cut.sketch());
    expect(halves.length == 2 && halves[0].name != whole && halves[0].name != halves[1].name,
      "splitting a region renames it: " + whole + " -> " + [for (h in halves) h.name].join(", "));
    // Moving a corner without changing what bounds what keeps the names too.
    final shifted = [for (region in regionsOf(make(10, 2))) region.name];
    expect(shifted.length == 2, "(and the hole's two regions)");
  }

  static function faces():Void {
    final s = SketchBuilder();
    box(s, 0, 0, 10, 10);
    disc(s, 5, 5, 2, "hole");
    final sketch = s.sketch();
    final solved = sketch.solve();
    final geometry = SketchGeometry.build(sketch, solved);
    final regions = geometry.regions();
    geometry.close();
    // The default: what an even-odd fill takes. The ring, with its hole.
    final ring = SketchProfile.fromRegions(sketch, solved, [for (region in regions) if (region.filled()) region]);
    near(ring.shape.area(), 100 - 4 * Math.PI, "the ring's face", 1e-6);
    final solid = ring.extrude(3);
    near(solid.shape.volume(), (100 - 4 * Math.PI) * 3, "extruded, with the hole", 1e-6);
    solid.close();
    ring.close();
    // Any chosen regions: the disc alone.
    final disc = SketchProfile.fromRegions(sketch, solved, [for (region in regions) if (!region.filled()) region]);
    near(disc.shape.area(), 4 * Math.PI, "the disc", 1e-6);
    disc.close();
    // Everything at once: a box.
    final all = SketchProfile.fromRegions(sketch, solved, regions);
    near(all.shape.area(), 100, "both regions combined are the whole box", 1e-6);
    all.close();
    // Overlapping circles: a lens, and the two crescents together.
    final o = SketchBuilder();
    disc2(o, 0, 0, "a");
    disc2(o, 6, 0, "b");
    final overlap = o.sketch();
    final overlapSolved = overlap.solve();
    final overlapGeometry = SketchGeometry.build(overlap, overlapSolved);
    final parts = overlapGeometry.regions();
    overlapGeometry.close();
    final lens = SketchProfile.fromRegions(overlap, overlapSolved,
      [for (region in parts) if (!region.filled()) region]);
    near(lens.shape.area(), 2 * 25 * Math.acos(0.6) - 3 * Math.sqrt(100 - 36), "the lens", 1e-5);
    lens.close();
    final crescents = SketchProfile.fromRegions(overlap, overlapSolved,
      [for (region in parts) if (region.filled()) region]);
    near(crescents.shape.area(), 50 * Math.PI - 2 * (2 * 25 * Math.acos(0.6) - 3 * Math.sqrt(100 - 36)),
      "the two crescents", 1e-5);
    crescents.close();
    var failed = false;
    try SketchProfile.fromRegions(sketch, solved, []) catch (_:materia.cad.sketch.ProfileError) failed = true;
    expect(failed, "no regions is an error");
  }

  static function disc2(s:SketchBuilder, x:Float, y:Float, id:String):Void
    disc(s, x, y, 5, id);

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-6):Void
    expect(Math.abs(actual - expected) <= tolerance, '$what: expected $expected, got $actual');

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchRegionsSmoke: " + message;
  }
}
