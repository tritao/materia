import materia.arch.Authoring;
import materia.arch.Plan;
import materia.arch.PlanDrawing;
import materia.bim.core.Orthographic;
import materia.bim.core.QuantityQuery;
import materia.bim.core.QuantitySchedule;
import std.test.Expect;

function nearDeck(value:Float, expected:Float):Void {
  if (!value.isFinite() || Math.abs(value - expected) > 1e-7) throw Exception('Expected $expected, got $value');
}

@:test function outdoorDecks():Void {
  final plan = Plan.load(Embed.text("../../examples/balcony.hxon")).unwrap();
  final ground = plan.levels[0];
  final upper = plan.levels[1];
  final terrace = ground.decks[0];
  final balcony = upper.decks[0];
  nearDeck(terrace.areaM2(), 15);
  nearDeck(ground.areaM2(), 24);
  nearDeck(terrace.top, -40);
  nearDeck(terrace.north, -120);
  nearDeck(terrace.south, -3120);
  Expect.equal(terrace.parts.length, 2);
  Expect.equal(balcony.parts.length, 5);
  nearDeck(balcony.guardLength, 6600);
  nearDeck(balcony.parts[0].bottom, 2770);
  nearDeck(balcony.parts[1].bottom, 2950);
  nearDeck(balcony.parts[2].bottom, 3000);
  Expect.equal(PlanDrawing.element(upper, 2500, -800, 1) ?? "", "c2");
  Expect.equal(PlanDrawing.bounds(plan.levels).south, -3120);
  final cut = Orthographic(plan.building, Cut(false, 3000));
  Expect.equal(cut.pick(-1000, 2980) ?? "", "c2:derived:surface");
  Expect.equal(cut.pick(-1660, 3500) ?? "", "c2:derived:guard-front");
  final total = QuantitySchedule(plan.building).summarize(QuantityQuery(category: Decks)).total;
  nearDeck(total.volumeM3, (15 + 3.6 * 1.6) * 0.23 + 6.6 * 0.1 * 1.1);
  final copy = Authoring.storey(plan, "20", true).unwrap();
  nearDeck(copy.levels[2].decks[0].top, 6000);
  final removed = Authoring.remove(plan, "c2").unwrap();
  Expect.equal(removed.levels[1].decks.length, 0);
}

@:test function deckAuthoring():Void {
  final source = Embed.text("../../examples/room-finishes.hxon");
  final plan = Plan.load(source).unwrap();
  final w = plan.levels[0].walls.find(w -> w.owner == "a1" && w.face == "west") ?? throw Exception("Missing host");
  final next = Authoring.deck(plan, w.id, "balcony", 2000).unwrap();
  final deck = next.levels[0].decks[0];
  nearDeck(deck.top, 90);
  nearDeck(deck.east, -120);
  nearDeck(deck.west, -1620);
  final terrace = Authoring.deckOption(next, deck.id, "kind", Text("terrace")).unwrap();
  Expect.equal(terrace.levels[0].decks[0].parts.length, 1);
  Expect.that(Authoring.deckOption(next, deck.id, "width", Number(9000, "length")).isErr());
  Expect.that(Authoring.deckOption(next, deck.id, "guardThickness", Number(1600, "length")).isErr());
  Expect.that(Authoring.deck(next, w.id, "terrace", 2000).isErr());
  Expect.that(Authoring.deck(plan, "c1", "balcony", 2000).isErr());
}

@:test function deckProjectionAndFinishes():Void {
  final source = Embed.text("../../examples/balcony.hxon");
  final north = Plan.load(source.replace('face = "south"', 'face = "north"')).unwrap();
  nearDeck(north.levels[1].decks[0].south, 4120);
  nearDeck(north.levels[1].decks[0].north, 5720);
  final east = Plan.load(source.replace('owner = "a2"\n    face = "south"', 'owner = "a2"\n    face = "east"')
    .replace("along = 1200mm\n      width = 3600mm", "along = 200mm\n      width = 3600mm")
    .replace('door "Balcony access" #d2 {\n      along = 2m',
    'door "Balcony access" #d2 {\n      along = 1m')).unwrap();
  nearDeck(east.levels[1].decks[0].west, 6120);
  nearDeck(east.levels[1].decks[0].east, 7720);
  final bare = Authoring.deckOption(north, "c2", "surface", Text("")).unwrap();
  nearDeck(bare.levels[1].decks[0].parts[0].bottom, 2820);
  final changed = Authoring.deckOption(bare, "c2", "drop", Number(60, "length")).unwrap();
  nearDeck(changed.levels[1].decks[0].top, 2940);
  Expect.that(Authoring.deckOption(changed, "c2", "surface", Text("bad")).isErr());
  Expect.that(Authoring.deckOption(changed, "c2", "along", Number(1990, "length")).isErr());
  Expect.that(materia.arch.Preview.svg(changed).contains("<title>Balcony / Front guard</title>"));
}

@:test function balconyRailings():Void {
  final plan = Plan.load(Embed.text("../../examples/balcony.hxon")).unwrap();
  final glass = Authoring.deckOption(plan, "c2", "guard", Text("glass")).unwrap();
  final metal = Authoring.deckOption(glass, "c2", "guard", Text("metal")).unwrap();
  for (model in [glass, metal]) {
    final deck = model.levels[1].decks[0];
    final pieces = deck.parts;
    nearDeck(deck.guardLength, 6720);
    Expect.equal(deck.planParts().length, 5);
    Expect.equal(pieces.count(p -> p.id.contains(":guard-post-")), 9);
    for (i in 0...pieces.length) {
      final a = pieces[i];
      Expect.that(a.volume() > 0 && a.bottom + a.height <= deck.top + 1100);
      for (j in 0...i) {
        final b = pieces[j];
        Expect.that(a.bottom >= b.bottom + b.height || b.bottom >= a.bottom + a.height
          || a.path[0].x >= b.path[2].x - 1e-6 || b.path[0].x >= a.path[2].x - 1e-6
          || a.path[0].y >= b.path[2].y - 1e-6 || b.path[0].y >= a.path[2].y - 1e-6);
      }
    }
  }
  final rows = QuantitySchedule(glass.building).summarize(QuantityQuery(category: Decks)).rows;
  final panes = [for (row in rows) if (row.name == "Guard glass") row][0] ?? throw Exception("Missing guard glass");
  Expect.equal(panes.elements.length, 8);
  nearDeck(panes.netLayerM2, 6.28 * 0.995);
  nearDeck(panes.volumeM3, 6.28 * 0.995 * 0.012);
  Expect.that(metal.levels[1].decks[0].parts.exists(p -> p.id.contains(":guard-bar-")));
  Expect.that(!metal.levels[1].decks[0].parts.exists(p -> p.id.contains(":guard-glass-")));
  final closer = Authoring.deckOption(glass, "c2", "postSpacing", Number(600, "length")).unwrap();
  final copy = Authoring.storey(closer, "20", true).unwrap();
  Expect.equal(copy.levels[2].decks[0].parts.count(p -> p.id.contains(":guard-glass-")), 12);
  Expect.that(Authoring.deckOption(glass, "c2", "postSpacing", Number(1, "length")).isErr());
  Expect.that(Authoring.deckOption(metal, "c2", "guardHeight", Number(90, "length")).isErr());
  Expect.equal(Authoring.deckOption(metal, "c2", "guard", Text("open")).unwrap().levels[1].decks[0].parts.length, 2);
}
