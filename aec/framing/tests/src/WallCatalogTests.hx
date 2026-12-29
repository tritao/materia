import materia.framing.ResolvedFraming;
import materia.framing.SteelAssembly;
import materia.framing.SteelRoofHead;
import materia.framing.WallSheathing;
import materia.framing.authoring.FramingPipeline;
import std.test.Expect;

function closeTo(a:Float, b:Float):Void {
  if (Math.abs(a - b) > 0.00001) throw Exception('Expected $b, got $a');
}

@:test function catalogPreservesCavityAndOpeningDimensions():Void {
  final frame =
    ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/wall-catalog.hxon")).unwrap().building);
  Expect.equal(SteelAssembly.names().length, 7);
  final widths = [186.7, 114.5, 114.7, 115.0, 140.0];
  for (i in 0...5) {
    final run = frame.walls[i];
    final assembly = run.wall.assembly;
    closeTo(assembly.thickness, widths[i]);
    final wool = i >= 1 && i <= 3;
    final membrane = i == 0 || i == 2;
    Expect.equal(assembly.cavity != null, wool);
    var barrierArea = 0.0;
    var woolArea = 0.0;
    final ids:Map<String, Bool> = [];
    for (p in run.sheathing) {
      final c = p.component;
      Expect.equal(ids.exists(c.id), false);
      ids.set(c.id, true);
      if (p.material == "Polyethylene") {
        closeTo(Math.abs(c.offset), 45.1);
        closeTo(p.thickness, 0.2);
        barrierArea += p.area();
      }
      if (p.face != "cavity") continue;
      woolArea += p.area();
      closeTo(c.depth, 80);
      Expect.equal(c.width <= 600 && c.height <= 2400, true);
      Expect.equal(c.along + c.width <= 1200 || c.along >= 2100 || c.base + c.height <= 900 || c.base >= 2100, true);
      for (e in run.schedule) {
        final m = e.member.component;
        if (Math.min(m.along + m.width, c.along + c.width) > Math.max(m.along, c.along) + 0.00001
          && Math.min(m.base + m.height, c.base + c.height) > Math.max(m.base, c.base) + 0.00001) {
          throw Exception('Infill overlaps ${m.id}');
        }
      }
    }
    closeTo(barrierArea, membrane ? 3600 * 3000 - 900 * 1200 : 0);
    Expect.equal(woolArea > 0, wool);
    final reveals = run.sheathing.filter(p -> p.face == "opening");
    Expect.equal(reveals.length, i == 4 ? 8 : 4);
    if (i == 4) {
      for (p in reveals) closeTo(p.thickness, 12.5);
    }
  }
  final csv = WallSheathing.takeoff(frame.building, frame);
  Expect.equal(csv.contains("Rock wool,80 mm"), true);
  Expect.equal(csv.contains("Polyethylene,0.2 mm"), true);
}

@:test function gableCutsAtRidgeAndPreservesNetFaceArea():Void {
  final frame =
    ResolvedFraming(FramingPipeline.load(Embed.text("../../examples/gable-wool.hxon")).unwrap().building);
  final run = frame.walls[0];
  final head = SteelRoofHead.resolve(frame.building, run.wall, run.storey) ?? throw Exception("Missing roof head");
  final span = run.wall.span();
  final ridge = head.ridge ?? throw Exception("Missing ridge");
  final gross = (head.start + head.ridgeHeight) * ridge / 2 + (head.at(span) + head.ridgeHeight) * (span - ridge) / 2;
  var area = 0.0;
  for (p in run.sheathing) {
    final c = p.component;
    if (p.material == "Polyethylene") area += p.area();
    if (p.face == "cap") continue;
    for (pt in p.outline()) {
      final x = c.along + c.width / 2 + pt[0];
      Expect.equal(c.base + c.height / 2 + pt[1] <= head.at(x) + 0.00001, true);
    }
  }
  closeTo(area, gross - 1200 * 1200);
  Expect.equal(run.sheathing.exists(p -> p.face == "cavity" && p.rise != 0), true);
}

@:test function cavityCutsFollowBlocking():Void {
  final source = Embed.text("../../examples/wall-blocking.hxon")
    .replace('wallContribution = "lgs-90"', 'steelAssembly = "InteriorGypsumBothSidesWithRockWool80"')
    .replace('layer "Steel core" #e11 { thickness = 90mm }', '')
    .replace('steelBrace = "rising"', '');
  final frame = ResolvedFraming(FramingPipeline.load(source).unwrap().building);
  for (run in frame.walls) {
    final wool = run.sheathing.filter(p -> p.face == "cavity");
    Expect.equal(wool.length > 0, true);
    final blocks = run.schedule.filter(e -> e.member.role == "blocking" || e.member.role == "block-clip");
    Expect.equal(blocks.length > 0, true);
    for (p in wool) {
      for (e in blocks) {
        final c = p.component;
        final m = e.member.component;
        if (Math.min(m.along + m.width, c.along + c.width) > Math.max(m.along, c.along) + 0.00001
          && Math.min(m.base + m.height, c.base + c.height) > Math.max(m.base, c.base) + 0.00001) {
          throw Exception('Wool overlaps ${m.id}');
        }
      }
    }
  }
}
