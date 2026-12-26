import framingkit.DeckRaftReview;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

@:test function terraceChecksOverlapAndFaceContact():Void {
  final src = Embed.text("../../examples/housing-t2-m3.hxon");
  function check(text:String):String return DeckRaftReview.csv(FramingPipeline.load(text).unwrap().building);
  Expect.that(!check(src).contains("INTERSECTION"));
  Expect.that(FramingPipeline.load(src.replace("wallGap = 76mm", "wallGap = -1mm")).isErr());
  final original = src.replace("raftProjection = 90mm", "raftProjection = 200mm").replace("wallGap = 76mm",
    "wallGap = 0mm")
    .replace("drop = 6mm\n      outwardFall = 48mm\n      jointWidth = 6mm", "drop = 40mm")
    .replace("drop = 6mm\n      outwardFall = 30mm\n      jointWidth = 6mm", "drop = 40mm");
  final current = check(original);
  Expect.that(current.contains("0.011016,INTERSECTION"));
  Expect.that(current.contains("f2:derived:surface") && current.contains(",0,CLEAR"));
  final flush = check(original.replace("raftProjection = 200mm", "raftProjection = 174mm"));
  Expect.that(!flush.contains("INTERSECTION"));
  final touch = check(original.replace('surface = "fa2"\n      drop = 40mm',
    'surface = "fa2"\n      thickness = 60mm\n      drop = 40mm'));
  Expect.that(!touch.contains("INTERSECTION"));
}

@:test function outdoorCoursesSlopeAwayFromBothDoors():Void {
  final src = Embed.text("../../examples/housing-t2-m3.hxon");
  final building = FramingPipeline.load(src).unwrap().building;
  final decks = building.storeys[0].decks;
  Expect.equal(decks.length, 2);
  for (deck in decks) {
    final x = (deck.west + deck.east) / 2;
    final fall = deck.id == "f2" ? 48.0 : 30.0;
    Expect.equal(deck.top, 144.0);
    Expect.equal(deck.parts.length, 6);
    for (p in deck.parts) {
      Expect.equal(p.slopeY, 0.02);
      Expect.equal(p.slopeX, 0.0);
    }
    final surface = deck.parts[1];
    Expect.equal(surface.bottom + surface.height, deck.top - fall);
    final cut = new bimkit.core.Section(building, false, x);
    Expect.equal(cut.pick(deck.south + 1, deck.top - fall - 1) ?? "", surface.id);
    Expect.equal(cut.pick(deck.north - 1, deck.top - 1) ?? "", surface.id);
    Expect.that(cut.pick(deck.south + 1, deck.top - 1) == null);
    Expect.equal(cut.pick(-212, 142) ?? "", deck.id + ":derived:cover");
    Expect.equal(cut.pick(-178, 144) ?? "", deck.id + ":derived:seal");
    Expect.equal(cut.pick(-248, 89) ?? "", deck.id + ":derived:web");
  }
  for (change in ["outwardFall = -5mm", "outwardFall = 0mm", "outwardFall = 2400mm"])
    Expect.that(FramingPipeline.load(src.replace("outwardFall = 48mm", change)).isErr());
  Expect.that(FramingPipeline.load(src.replace("wallGap = 76mm", "wallGap = 20mm")).isErr());
  Expect.that(FramingPipeline.load(src.replace("drop = 6mm", "drop = 40mm")).isErr());
}

@:test function fallFollowsTheHostFace():Void {
  final src = Embed.text("../../../archkit/examples/balcony.hxon");
  for (face in ["south", "north", "east", "west"]) {
    final vertical = face == "east" || face == "west";
    final positive = face == "east" || face == "north";
    final plan = FramingPipeline.load(src.replace("#d1 {\n      along = 2m", "#d1 {\n      along = 1m")
      .replace('owner = "a1"\n    face = "south"', 'owner = "a1"\n    face = "' + face + '"')
      .replace("width = 5m\n      depth = 3m", "width = 3m\n      depth = 3m\n      outwardFall = 60mm")).unwrap();
    final deck = plan.levels[0].decks[0];
    final p = deck.parts[0];
    final b = p.path[2];
    Expect.equal(vertical ? p.slopeY : p.slopeX, 0.0);
    Expect.equal(p.rise(b.x, b.y), positive ? -60.0 : 60.0);
    Expect.equal(p.bottom, positive ? -270.0 : -330.0);
    Expect.equal(p.volume(), 1620000000.0);
  }
}
