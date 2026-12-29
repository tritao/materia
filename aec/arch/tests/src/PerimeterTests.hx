import materia.arch.Plan;
import materia.bim.core.Perimeter;
import std.test.Expect;

function perimeterLevel(body:String):materia.bim.core.Storey {
  return Plan.load('Building "Site" #1 { level "Ground" #2 { elevation=0m height=3m $body } }').unwrap().levels[0];
}

@:test function perimeterComponents():Void {
  final level =
    perimeterLevel('
    space "A" #a { use="lab" width=4m depth=1m }
    space "B" #b { use="lab" y=1m width=1m depth=2m }
    space "C" #c { use="lab" x=4m y=1m width=1m depth=1m }');
  final paths = level.perimeters().unwrap();
  Expect.equal(paths.length, 2);
  Expect.equal(paths[0].points.length, 6);
  Expect.equal(paths[0].signedArea, 6000000.0);
  Expect.equal(paths[1].signedArea, 1000000.0);
  Expect.that(!paths[0].spans.exists(e -> e.neighbor != null));
  final boundaries = level.boundaries.copy();
  boundaries.reverse();
  final reordered = Perimeter.trace(boundaries).unwrap();
  Expect.equal(reordered[0].signedArea, paths[0].signedArea);
  Expect.that(Perimeter.trace([paths[0].spans[0]]).isErr());
}

@:test function courtyardPerimeter():Void {
  final level =
    perimeterLevel('
    space "A" #a { use="lab" width=5m depth=1m }
    space "B" #b { use="lab" y=3m width=5m depth=1m }
    space "C" #c { use="lab" y=1m width=1m depth=2m }
    space "D" #d { use="lab" x=4m y=1m width=1m depth=2m }');
  final loops = level.perimeters().unwrap();
  Expect.equal(loops.length, 2);
  Expect.equal(loops[0].points.length, 4);
  Expect.equal(loops[0].signedArea, 20000000.0);
  Expect.that(loops[1].courtyard());
  Expect.equal(loops[1].signedArea, -6000000.0);
  final house = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  for (storey in house.levels) {
    final actual = storey.perimeters().unwrap();
    Expect.equal(actual.length, 1);
    Expect.equal(actual[0].points.length, 4);
    Expect.equal(actual[0].signedArea, storey.areaM2() * 1000000);
  }
}
