import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

@:test function ceilingToFoundation():Void {
  final source = Embed.text("../../examples/frame-bearings.hxon");
  final frame = new ResolvedFraming(FramingPipeline.load(source).unwrap().building);
  Expect.equal(frame.bearings.length, 14);
  Expect.equal(frame.bearings.filter(a -> a.hanger() && a.drop == 320).length, 6);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.reviews, 0);
  final path = audit.route("c1/rim/start");
  Expect.equal(path[0].startsWith("slab-a2/joist/"), true);
  Expect.equal(path.exists(id -> id.endsWith("/top-track")), true);
  Expect.equal(path[path.length - 1], "slab-a1");
  for (page in framingkit.FabricationSheets.pages(frame.building, frame)) Expect.equal(page.problem(), "");
  Expect.equal(audit.findings.exists(f -> f.code == "ANCHORED_PATH" && f.host == "c1"), true);
  final loose =
    new ResolvedFraming(FramingPipeline.load(source.replace('steelBase = "foundation"',
    'steelBase = "none"')).unwrap().building);
  Expect.equal(new ConnectionAudit(loose).findings.exists(f -> f.host == "c1" && f.code == "NO_FOUNDATION_PATH"), true);
  frame.bearings.splice(0, 1);
  final broken = new ConnectionAudit(frame);
  Expect.equal(broken.findings.exists(f -> f.code == "MISSING_BEARING"), true);
  Expect.equal(broken.findings.exists(f -> f.code == "CEILING_SUPPORT"), true);
  for (bad in [
    source.replace('target = "b1"', 'target = "b2"'),
    source.replace('rim = "start"', 'rim = "end"'),
    source.replace('x = 600mm', 'x = 675mm'),
    source.replace('target = "slab-a2"', 'target = "slab-a1"')
  ])
    Expect.equal(FramingPipeline.load(bad).isErr(), true);
}

@:test function drilledBeamIsNotAFoundation():Void {
  final source = Embed.text("../../examples/beam-bearings.hxon");
  final frame = new ResolvedFraming(FramingPipeline.load(source).unwrap().building);
  Expect.equal(frame.bearings.length, 8);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.findings.filter(f -> f.code == "BEAM_SUPPORT").length, 2);
  Expect.equal(audit.findings.exists(f -> f.code == "ANCHORED_PATH"), false);
  Expect.equal(FramingPipeline.load(source.replace("depth = 400mm\n  }\n  beam", "depth = 90mm\n  }\n  beam")).isErr(),
    true);
}

@:test function verifyBothConcreteEnds():Void {
  final source = Embed.text("../../examples/beam-to-pad.hxon");
  final frame = new ResolvedFraming(FramingPipeline.load(source).unwrap().building);
  Expect.equal(frame.dowels.length, 32);
  final sheets = framingkit.FabricationSheets.pages(frame.building, frame);
  Expect.equal(sheets.length, 4);
  for (page in sheets) Expect.equal(page.problem(), "");
  Expect.equal(framingkit.WallSheathing.takeoff(frame.building, frame).contains("Concrete dowel 16 x 200 mm,8,"), true);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.errors, 0);
  Expect.equal(audit.reviews, 0);
  Expect.equal(audit.route("slab-a2/rim/start").join("/"), "b1/c1/c1:derived:pad");
  Expect.equal(audit.findings.filter(f -> f.code == "BEAM_END").length, 4);
  final i = frame.dowels.map(p -> p.id).indexOf("c2/dowel/pad/1");
  final pin = frame.dowels[i];
  frame.dowels[i] = pin.with(z: pin.z + 1);
  final broken = new ConnectionAudit(frame);
  Expect.equal(broken.errors, 1);
  Expect.equal(broken.findings.exists(f -> f.code == "BEAM_SUPPORT" && f.member == "rim/start"), true);
  frame.dowels[i] = pin;
  frame.dowels.splice(0, 1);
  Expect.equal(new ConnectionAudit(frame).errors, 1);
  Expect.equal(FramingPipeline.load(source.replace("padFootings = true", "padFootings = false")).isErr(), true);
  Expect.equal(FramingPipeline.load(source.replace("padFootings = true", "padFootings = true slab = 100mm")).isErr(),
    true);
}

@:test function pedestalDepthAndDuplicateHardware():Void {
  final source = Embed.text("../../examples/beam-to-pad.hxon").replace('base = "10"',
    'pedestalHeight = 250mm base = "10"');
  final frame = new ResolvedFraming(FramingPipeline.load(source).unwrap().building);
  Expect.equal(frame.building.pads[0].parts.length, 2);
  Expect.equal(new ConnectionAudit(frame).reviews, 0);
  frame.dowels.push(frame.dowels[0]);
  final audit = new ConnectionAudit(frame);
  Expect.equal(audit.findings.exists(f -> f.code == "DOWEL_PATTERN"), true);
  Expect.equal(audit.findings.exists(f -> f.code == "BEAM_SUPPORT"), true);
  Expect.equal(FramingPipeline.load(source.replace("250mm", "100mm")).isErr(), true);
  Expect.equal(FramingPipeline.load(source.replace("depth = 400mm", "depth = 230mm")).isErr(), true);
}
