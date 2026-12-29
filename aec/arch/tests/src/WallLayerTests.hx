import materia.arch.Authoring;
import materia.arch.Plan;
import materia.bim.core.Orthographic;
import materia.bim.core.WallLayer;
import std.test.Expect;

@:test function layeredCornersAndReveals():Void {
  final plan = Plan.load(Embed.text("../../examples/layered-roof.hxon").replace('exterior = "e0"',
    'exterior = "e2"')).unwrap();
  final level = plan.levels[0];
  for (w in level.walls) {
    final parts = WallLayer.ordered(w);
    final outer = parts.find(p -> p.layer.id == "e3");
    if (outer == null) throw Exception("Missing outside layer");
    final expected = switch w.face {
      case "north": w.top() - 50;
      case "south": w.bottom();
      case "east": w.right() - 50;
      default: w.left();
    };
    Expect.equal(outer.low(w), expected);
    Expect.equal(w.span(), w.vertical ? 4800.0 : 8200.0);
    final head = materia.bim.core.Roof.headFor(plan.building, w);
    var total = 0.0;
    for (part in parts) total += part.volume(w, level.clearHeight, head);
    var area = w.span() * level.clearHeight;
    for (o in w.openings) area -= 1.0 * o.width * o.height;
    Expect.that(Math.abs(total - area * 200 - (head?.volume ?? 0.0)) < 0.01);
  }
  final door = Orthographic(plan.building, Cut(false, 1200));
  final window = Orthographic(plan.building, Cut(false, 4000));
  for (depth in [-80, 0, 95]) {
    Expect.that(door.pick(depth, 1000) != "b1");
    Expect.equal(door.pick(depth, 2500) ?? "", "b1");
    Expect.that(window.pick(depth, 1400) != "b1");
    Expect.equal(window.pick(depth, 500) ?? "", "b1");
  }
  final bands = window.faces.filter(f -> f.id == "b1" && f.bottom == 0);
  Expect.equal(bands.length, 3);
  Expect.equal(bands[0].layer?.id ?? "", "e3");
}

@:test function layeredTee():Void {
  final blank = Plan.load(Embed.text("../../examples/empty.hxon").replace('layer "Interior" #e11 { thickness = 120mm }',
    'layer "A" #e11 { thickness = 40mm } layer "B" #e12 { thickness = 80mm }')).unwrap();
  final main = Authoring.wall(blank, "10", {x: 0, y: 0, ex: 6000, ey: 0}, "e1").unwrap();
  final tee = Authoring.wall(main, "10", {x: 3200, y: 0, ex: 3200, ey: -2500}, "e1").unwrap();
  for (w in tee.levels[0].walls) {
    Expect.equal(w.span(), w.vertical ? 2440.0 : 6000.0);
    for (part in WallLayer.ordered(w))
      Expect.equal(part.volume(w, 3000, null), w.span() * 3000 * part.layer.thickness);
  }
}

@:test function recessedOpenings():Void {
  final source = Embed.text("../../examples/openings.hxon");
  final studio = Plan.load(source).unwrap();
  final entry = studio.levels[0].walls[0];
  final door = entry.openings[0];
  final window = entry.openings[1];
  Expect.that(entry.assembly.thickness == 300 && door.frameStart(300) == 200);
  Expect.that(window.frameStart(300) == 75 && window.frameCentre(300) == -35);
  Expect.that(window.cutArea() == 3000 * 1645 + 3300 * 180);
  final cut = Orthographic(studio.building, Cut(false, 3900));
  Expect.that(cut.pick(-35, 1000) == "d2" && cut.pick(40, 1000) == null);
  Expect.that(cut.pick(-190, 580) == "d2" && cut.pick(145, 2300) == "d2");
  Expect.that(cut.pick(145, 2450) == "c1" && cut.pick(-140, 540) == "c1");
  final bearing = Orthographic(studio.building, Cut(false, 2300));
  Expect.that(bearing.pick(0, 2250) == "d2" && bearing.pick(0, 2100) == "c1");
  final inside = Orthographic(studio.building, Cut(true, 100));
  Expect.that(inside.pick(3900, 1000) == null && inside.pick(3900, 570) == "d2");
  final changed = Authoring.openingOption(studio, "d2", "framePosition", Text("interior")).unwrap();
  Expect.that(changed.levels[0].walls[0].openings[1].frameStart(300) == 220);
  for (bad in [
    source.replace("setback = 75mm", "setback = 230mm"),
    source.replace("sillThickness = 45mm", "sillThickness = 650mm"),
    source.replace("lintelBearing = 150mm", "lintelBearing = 350mm"),
    source.replace("lintelHeight = 180mm", "lintelHeight = 1m")
  ]) {
    Expect.that(Plan.load(bad).isErr());
  }
}

@:test function doorCasingsAndThresholds():Void {
  final source = Embed.text("../../examples/openings.hxon");
  final studio = Plan.load(source).unwrap();
  final opening = studio.levels[0].walls[0].openings[0];
  final trim = opening.trim;
  if (trim == null) throw Exception("Missing door trim");
  Expect.that(trim.casing(opening, 300).length == 12);
  final cut = Orthographic(studio.building, Cut(false, 950));
  Expect.that(cut.pick(50, -10) == "d1" && cut.pick(50, -25) == "slab-a1");
  Expect.that(cut.pick(-160, 2240) == "d1" && cut.pick(160, 2240) == "d1");
  final recess = Authoring.openingOption(studio, "d1", "threshold", Text("recessed")).unwrap();
  final lowered = Orthographic(recess.building, Cut(false, 950));
  Expect.that(lowered.pick(50, -4) == null && lowered.pick(50, -12) == "d1");
  Expect.that(lowered.pick(50, -30) == "slab-a1");
  final reset = Authoring.openingOption(recess, "d1", "threshold", Text("none")).unwrap();
  Expect.that(Orthographic(reset.building, Cut(false, 950)).pick(50, -4) == "slab-a1");
  Expect.that(Plan.load(source.replace("thresholdThickness = 20mm", "thresholdThickness = 200mm")).isErr());
  Expect.that(Plan.load(source.replace('exteriorCasing = "stepped"', 'exteriorCasing = "unknown"')).isErr());
  final adjacent = source.replace("lintelHeight = 140mm", "").replace("lintelBearing = 120mm", "")
    .replace("lintelHeight = 180mm", "").replace("lintelBearing = 150mm", "");
  Expect.that(Plan.load(adjacent.replace("along = 2400mm", "along = 2073mm")).isOk());
  Expect.that(Plan.load(adjacent.replace("along = 2400mm", "along = 2072mm")).isErr());
  Expect.that(Plan.load(source.replace('casingWidth = 85mm', 'casingWidth = 800mm')).isErr());
}
