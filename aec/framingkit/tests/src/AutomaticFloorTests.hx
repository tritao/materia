import framingkit.authoring.SteelLayout;
import framingkit.authoring.SteelLayout.SteelRules;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function source():String return Embed.text("../../examples/automatic-floor.hxon");
function rules():SteelRules return new SteelRules("c2", "c1", "c3", "", true, true, "C90S41");
function layout(text:String, settings:SteelRules):SteelLayout
  return SteelLayout.preview(FramingPipeline.load(text).unwrap(), settings).unwrap();

@:test function automaticDeck():Void {
  final p = layout(source(), rules());
  Expect.equal(p.supports.floors.length, 1);
  Expect.equal(p.frame.floors[0].panel.turned, false);
  Expect.equal(p.bearings.length, 18);
  Expect.equal(p.audit.errors, 0);
  Expect.equal(p.audit.reviews, 0);
  Expect.equal(p.audit.steps("a3/bottom-track-end").length > 3, true);
}

function onlyFloor():SteelRules return new SteelRules("", "", "", "20", false, true, "C90S41");

@:test function deckControlsAndScope():Void {
  final opts = onlyFloor().with(floorProfile: "C150S41", joistAxis: "x", joistSpacing: 450);
  final p = layout(source(), opts);
  Expect.equal(p.walls.length, 0);
  Expect.equal(p.supports.floors.length, 1);
  Expect.equal(p.members, p.frame.floors[0].schedule.length);
  Expect.equal(p.cuts.exists("C150S41"), true);
  Expect.equal(p.frame.floors[0].panel.turned, true);
  Expect.equal(p.frame.floors[0].panel.joistSpacing, 450);
  Expect.equal(p.base.levels[1].slabs.length, 0);
  Expect.equal(p.accept(p.base, opts.with(joistSpacing: 300)).isErr(), true);
  final saved = p.accept(p.base, opts).unwrap().binding.document.source;
  Expect.equal(FramingPipeline.load(saved).unwrap().levels[1].slabs[0].thickness, 150);
  Expect.equal(SteelLayout.preview(p.base, opts.with(level: "10")).isErr(), true);
  Expect.equal(SteelLayout.preview(p.base, opts.with(joistAxis: "z")).isErr(), true);
  Expect.equal(SteelLayout.preview(p.base, opts.with(joistSpacing: 10)).isErr(), true);
  final off = layout(source(), rules().with(autoBase: false));
  Expect.equal(off.frame.bearings.length, 0);
  Expect.equal(off.frame.anchors.length, 0);
  Expect.equal(off.supports.floors.length, 1);
}

@:test function supportedAxisBeforeShortest():Void {
  final text = source().replace('face = "north"', 'face = "north" bearing = "no"');
  final p = layout(text, rules());
  Expect.equal(p.frame.floors[0].panel.turned, true);
  Expect.equal(p.bearings.length, 14);
  final manual = layout(text, rules().with(joistAxis: "y"));
  Expect.equal(manual.bearings.length, 0);
  Expect.equal(manual.supports.reviews.exists(r -> r.reason.contains("end rim")), true);
}

function stripFixings(text:String):String {
  final out:Array<String> = [];
  var skip = false;
  for (line in text.split("\n")) {
    if (line.contains("frameFixing")) {
      if (!line.contains("}")) skip = true;
      continue;
    }
    if (skip) {
      if (line.contains("}")) skip = false;
      continue;
    }
    out.push(line);
  }
  return out.join("\n");
}

@:test function beamFloor():Void {
  final text = stripFixings(Embed.text("../../examples/beam-bearings.hxon")
    .replace('floorProfile = "C90S41"', '').replace('joistAxis = "x"', ''));
  final p = layout(text, onlyFloor());
  Expect.equal(p.frame.floors[0].panel.turned, true);
  Expect.equal(p.bearings.filter(b -> b.beam()).length, 8);
  Expect.equal(p.audit.errors, 0);
  Expect.equal(p.audit.findings.exists(f -> f.code == "BEAM_SUPPORT"), true);
  Expect.equal(p.audit.route("slab-a2/rim/start").length, 0);
}

@:test function slabAndOpening():Void {
  final slab = source().replace("elevation = 3000mm\n    height = 3000mm",
    "elevation = 3000mm\n    height = 3000mm\n    slab = 200mm");
  final preserve = layout(slab, onlyFloor());
  Expect.equal(preserve.supports.floors.length, 0);
  Expect.equal(preserve.accept(preserve.base, preserve.rules).isErr(), true);
  final opening = Embed.text("../../examples/automatic-storeys.hxon").replace('    partition "Spine"',
    '    floorVoid "Void" #d5 { x = 1200mm y = 800mm width = 1400mm depth = 900mm }\n    partition "Spine"');
  final p = layout(opening, onlyFloor().with(joistAxis: "x", joistSpacing: 400, replaceFloors: true));
  Expect.equal(p.supports.floors.length, 4);
  Expect.equal(p.audit.errors, 0);
  Expect.equal(p.frame.floors.exists(r -> !r.panel.turned || r.panel.frameCuts.length != 1), false);
  Expect.equal(p.frame.floors.exists(r -> r.schedule.exists(e -> e.member.component.label.startsWith("Trimmer"))),
    true);
  Expect.equal(p.frame.floors
    .exists(r -> r.schedule.exists(e -> e.member.component.label.startsWith("Opening header"))), true);
  Expect.equal(p.accept(p.base, p.rules).isOk(), true);
}

@:test function preserveAuthoredFloors():Void {
  final opts = onlyFloor().with(replaceFloors: true);
  final fixed = Embed.text("../../examples/beam-bearings.hxon");
  final formula = source().replace('elevation = 3000mm\n    height = 3000mm',
    'elevation = 3000mm\n    height = 3000mm\n    slab = 100mm + 80mm');
  for (input in [fixed, formula]) {
    final p = layout(input, opts);
    Expect.equal(p.supports.floors.length, 0);
    Expect.equal(p.supports.reviews.length, 1);
    Expect.equal(p.candidate.binding.document.source, input);
    Expect.equal(p.accept(p.base, opts).isErr(), true);
  }
  final prior = layout(source(), rules());
  final again = SteelLayout.preview(prior.candidate, opts).unwrap();
  Expect.equal(again.bearings.length, 0);
  Expect.equal(again.candidate.binding.document.source, prior.candidate.binding.document.source);
}

@:test function manualSupportLineLimitsDirection():Void {
  final text = Embed.text("../../examples/automatic-storeys.hxon").replace('    partition "Spine"',
    '    floorSupport "Bearing" #e7 { y = 1950mm }\n    partition "Spine"');
  final opts = onlyFloor().with(replaceFloors: true);
  final p = layout(text, opts);
  Expect.equal(p.supports.floors.length, 2);
  Expect.equal(p.frame.floors.exists(r -> r.panel.turned), false);
  final bad = layout(text, opts.with(joistAxis: "x"));
  Expect.equal(bad.supports.floors.length, 0);
  Expect.equal(bad.candidate.binding.document.source, text);
}
