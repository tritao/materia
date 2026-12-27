import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import framingkit.SteelFraming;
import framingkit.authoring.FramingPipeline;
import std.test.Expect;

@:test function floorOpeningKeepsFullTrimmersAndPairedWebHoles():Void {
  final source = Embed.text("../../examples/floor-opening.hxon");
  final building = FramingPipeline.load(source).unwrap().building;
  final frame = new ResolvedFraming(building);
  Expect.equal(frame.floors.length, 4);
  var area = 0, headers = 0, sides = 0, pins = 0;
  for (run in frame.floors) {
    final p = run.panel.part;
    Expect.equal(run.panel.turned, true);
    Expect.equal(p.east() <= 1450 || p.x >= 3250 || p.north() <= 1700 || p.y >= 2900, true);
    area += p.width * p.depth;
    for (entry in run.schedule) {
      final m = entry.member;
      if (m.component.label == "Trimmer #d1") {
        sides++;
        Expect.equal(m.length, 4197.0);
      }
      if (m.component.label == "Opening header #d1") headers++;
    }
    pins += run.rivets.count(pin -> pin.secondHost != "");
  }
  Expect.equal(area, 4200 * 3600 - 1800 * 1200);
  Expect.equal(headers, 2);
  Expect.equal(sides, 2);
  Expect.equal(pins, 8);
  Expect.equal(new ConnectionAudit(frame).errors, 0);
  Expect.equal(SteelFraming.machiningSchedule(building).contains("joist_axis,frame_detail"), true);
  final run = frame.floors.find(f -> f.rivets.exists(r -> r.secondHost != "")) ?? throw new Exception("Missing seam");
  final pin = run.rivets.find(r -> r.secondHost != "") ?? throw new Exception("Missing rivet");
  run.rivets.splice(run.rivets.map(r -> r.id).indexOf(pin.id), 1);
  Expect.equal(new ConnectionAudit(frame).errors > 0, true);
  Expect.equal(FramingPipeline.load(source.replace("1450mm", "4450mm")).isErr(), true);
  Expect.equal(FramingPipeline.load(source.replace('"x"', '"z"')).isErr(), true);
}

@:test function ceilingSupportJoinsBothRimsAndTrimmers():Void {
  final source = Embed.text("../../examples/ceiling-opening.hxon");
  final frame = new ResolvedFraming(FramingPipeline.load(source).unwrap().building);
  var rims = 0, sides = 0;
  for (run in frame.floors) {
    if (run.panel.id != "c2") {
      final p = run.panel.part;
      Expect.equal(p.east() <= 2400 || p.x >= 2400, true);
      for (pin in run.rivets) {
        if (pin.secondHost != "") {
          if (pin.dx == 1) sides++;
          if (pin.dy == 1) rims++;
        }
      }
    }
  }
  Expect.equal(rims > 0 && sides > 0, true);
  Expect.equal(new ConnectionAudit(frame).errors, 0);
  Expect.equal(FramingPipeline.load(source.replace("x = 2400mm", "y = 2400mm")).isErr(), true);
}

@:test function rotatedFoundationUsesPlanCoordinates():Void {
  final source = Embed.text("../../examples/floor.hxon").replace("joistSpacing =",
    'joistAxis = "x" floorFoundation = 180mm joistSpacing =');
  final frame = new ResolvedFraming(FramingPipeline.load(source).unwrap().building);
  final run = frame.floors[0];
  Expect.equal(run.foundations.exists(a -> a.x > 1800), true);
  for (a in run.foundations) Expect.equal(a.y >= 60 && a.y <= 1740, true);
  Expect.equal(new ConnectionAudit(frame).errors, 0);
}

@:test function stairRetainsUpperFloorProfile():Void {
  final source = Embed.text("../../../archkit/examples/stair.hxon")
    .replace("elevation = 3m\n    height = 3m\n    slab = 200mm",
    'elevation = 3m\n    height = 3m\n    floorProfile = "C90S41"\n    joistAxis = "x"');
  final frame = new ResolvedFraming(FramingPipeline.load(source).unwrap().building);
  Expect.equal(frame.floors.length, 4);
  for (run in frame.floors) {
    Expect.equal(run.panel.floorProfile, "C90S41");
    Expect.equal(run.panel.turned, true);
    Expect.equal(run.panel.frameCuts.length, 1);
  }
  Expect.equal(new ConnectionAudit(frame).errors, 0);
}

@:test function floorSupportBreaksSpanAndPairsRims():Void {
  final source = Embed.text("../../examples/floor-support.hxon");
  final frame = new ResolvedFraming(FramingPipeline.load(source).unwrap().building);
  Expect.equal(frame.floors.length, 2);
  for (run in frame.floors) Expect.equal(run.panel.span(), 900);
  final pins = frame.floors[1].rivets.filter(r -> r.secondHost == "slab-a1");
  Expect.equal(pins.length, 4);
  Expect.equal(new ConnectionAudit(frame).errors, 0);
  Expect.equal(FramingPipeline.load(source.replace("900mm", "1800mm")).isErr(), true);
}
