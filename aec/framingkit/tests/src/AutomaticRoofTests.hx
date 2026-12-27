import framingkit.authoring.FramingPipeline;
import framingkit.authoring.SteelLayout;
import framingkit.authoring.SteelLayout.SteelRules;
import std.test.Expect;

function source():String return Embed.text("../../examples/automatic-roof.hxon");
function settings():SteelRules return new SteelRules("c2", "c1", "c3", "", true, true, "C90S41", roofPattern: "WARREN");
function onlyRoof():SteelRules return new SteelRules("", "", "", roofPattern: "WARREN");
function layout(text:String,
    rules:SteelRules):SteelLayout return SteelLayout.preview(FramingPipeline.load(text).unwrap(),
  rules).unwrap();

@:test function connectedGable():Void {
  final p = layout(source(), settings());
  Expect.equal(p.supports.roofs.length, 1);
  Expect.equal(p.frame.cassettes.length, 2);
  Expect.equal(p.audit.errors, 0);
  Expect.equal(p.audit.reviews, 0);
  for (unit in p.frame.cassettes) {
    final seat = unit.bearings[0];
    Expect.equal(seat.stations.length > 0, true);
    Expect.equal(seat.stations.length, seat.tieStations.length);
    // The U153 track extends 1.5 mm beyond each side of the C150 studs.
    final tie = unit.rivets.find(r -> r.id.endsWith("/wall")) ?? throw new Exception("Missing tie pin");
    final pt = unit.point(tie.x, tie.y, tie.z - unit.roof.spec.thickness);
    final offset = ((pt.x - seat.wall.x) * unit.y.x + (pt.y - seat.wall.y) * unit.y.y) / unit.normal.z;
    Expect.equal(Math.abs(offset + 76.5) < 0.001, true);
    for (entry in unit.schedule) {
      final key = unit.id + "/" + entry.member.component.id;
      final path = p.audit.steps(key);
      Expect.equal(path.exists(s -> s.to.startsWith("slab-d2/")), true);
      Expect.equal(path.exists(s -> s.fastener == ""), false);
      Expect.equal(p.anchors.exists(a -> a.concrete() && a.id == path[path.length - 1].fastener), true);
    }
  }
  Expect.equal(p.accept(p.base, p.rules.with(cassetteSpacing: 450)).isErr(), true);
  Expect.equal(p.accept(p.base, p.rules.with(roofPattern: "HOWE")).isErr(), true);
  Expect.equal(p.accept(p.base, p.rules).isOk(), true);
}

@:test function roofOnly():Void {
  final text = Embed.text("../../examples/roof-to-foundation.hxon")
    .replace('cassettePattern = "WARREN"', '').replace('cassetteSpacing = 600mm', '');
  final opts = onlyRoof();
  final p = layout(text, opts);
  Expect.equal(p.supports.roofs.length, 1);
  Expect.equal(p.members, p.frame.cassettes[0].schedule.length + p.frame.cassettes[1].schedule.length);
  Expect.equal(p.walls.length, 0);
  final accepted = p.accept(p.base, opts).unwrap();
  final again = SteelLayout.preview(accepted, opts.with(roofPattern: "PRATT")).unwrap();
  Expect.equal(again.supports.roofs.length, 0);
  Expect.equal(again.candidate == accepted, true);
  Expect.equal(again.accept(accepted, again.rules).isErr(), true);
  for (input in [
    text.replace('steelBase = "floor"', ''),
    text.replace('face = "south"\n    assembly = "e1"\n    steelBase = "floor"', 'face = "south"\n    assembly = "e1"'),
    text.replace('face = "south"', 'face = "south"\n    bearing = "no"'),
    text.replace('overhang = 200mm', 'overhang = 200mm\n    cassetteSpacing = 300mm + 300mm')
  ]) {
    final skipped = layout(input, opts);
    Expect.equal(skipped.supports.reviews.length, 1);
    Expect.equal(skipped.candidate == skipped.base, true);
  }
  for (bad in [opts.with(roofPattern: "UNKNOWN"), opts.with(cassetteSpacing: 1)])
    Expect.equal(SteelLayout.preview(p.base, bad).isErr(), true);
}

@:test function roofScopeAndSteelReturns():Void {
  final p = layout(source().replace("5200mm", "5400mm"), settings());
  Expect.equal(p.supports.roofs.length, 1);
  Expect.equal(p.audit.errors, 0);
  Expect.equal(p.audit.reviews, 0);
  for (unit in p.frame.cassettes) {
    final bearing = unit.bearings[0];
    Expect.equal(bearing.stations.length, 10);
    Expect.equal(bearing.tieStations.length, 10);
    Expect.equal(Math.abs(bearing.start - 284) < 0.001, true);
    Expect.equal(Math.abs(bearing.end - 5837) < 0.001, true);
    for (x in bearing.stations) Expect.equal(x >= bearing.start && x + 40 <= bearing.end, true);
  }
  Expect.equal(p.supports.floors.length, 1);
  Expect.equal(p.accept(p.base, p.rules).isOk(), true);
  Expect.equal(SteelLayout.preview(p.base, onlyRoof().with(level: "10")).isErr(), true);
}

@:test function monoRoofBothAxesAndSigns():Void {
  final text = Embed.text("../../examples/mono-roof.hxon")
    .replace('cassettePattern = "WARREN"', '').replace('cassetteSpacing = 600mm', '');
  for (axis in ["x", "y"]) {
    for (pitch in [20, -20]) {
      final input = text.replace("pitch = 20", "pitch = " + pitch);
      final p = layout(axis == "x" ? input : input.replace('ridge = "x"', 'ridge = "y"')
        .replace("south", "west").replace("north", "east"), onlyRoof());
      Expect.equal(p.supports.roofs.length, 1);
      Expect.equal(p.frame.cassettes.length, 1);
      Expect.equal(p.audit.errors + p.audit.reviews, 0);
      final u = p.frame.cassettes[0];
      Expect.equal(u.normal.z > 0 && u.y.z > 0, true);
      Expect.equal(u.neighbor, 0);
      Expect.equal(u.bearings.length, 2);
      Expect.equal(u.schedule.exists(e -> e.member.panel == "ridge"), false);
      Expect.equal(u.rivets.exists(r -> r.id.contains("/seam/")), false);
      Expect.equal(u.panels.exists(panel -> Math.abs(panel.y + panel.width - u.width) < 0.001), true);
      for (b in u.bearings) {
        Expect.equal(b.high, b.wall.id == (pitch > 0 ? "a3" : "a2"));
        Expect.equal(b.tieStations.length, b.stations.length);
        final run = p.frame.walls.find(w -> w.wall.id == b.wall.id) ?? throw new Exception("Missing support");
        final top = run.schedule.find(e -> e.member.role == "top-track") ?? throw new Exception("Missing track");
        final point = b.section.points[0];
        final foot = u.point(b.stations[0], point.y, point.z - u.roof.spec.thickness);
        Expect.equal(Math.abs(foot.z - run.storey.elevation - top.member.elevation) < 0.001, true);
        Expect.equal(top.member.elevation > run.storey.clearHeight, b.high);
      }
      for (e in u.schedule) Expect.equal(p.audit.steps(u.id + "/" + e.member.component.id).length > 0, true);
    }
  }
  for (id in ["a2", "a3"]) {
    final missing = layout(text.replace('#' + id + ' {\n    owner = "a1"',
      '#' + id + ' {\n    owner = "a1"\n    bearing = "no"'), onlyRoof());
    Expect.equal(missing.supports.roofs.length, 0);
    Expect.equal(missing.supports.reviews.length, 1);
  }
}

@:test function automaticMonoHeads():Void {
  final p = layout(Embed.text("../../examples/automatic-mono.hxon"), settings());
  Expect.equal(p.supports.roofs.length, 1);
  Expect.equal(p.audit.errors + p.audit.reviews, 0);
  final heads = p.frame.walls.filter(w -> w.schedule.exists(e -> e.member.trackSlope != 0));
  Expect.equal(heads.length, 2);
  Expect.equal(p.accept(p.base, p.rules).isOk(), true);
}

@:test function monoRequiresIndependentEaves():Void {
  final text = Embed.text("../../examples/mono-roof.hxon")
    .replace('cassettePattern = "WARREN"', '').replace('cassetteSpacing = 600mm', '');
  for (face in ["south", "north"]) {
    final wall = 'face = "' + face + '"';
    for (replacement in [wall, wall + '\n    assembly = "e1"']) {
      final skipped = layout(text.replace(wall + '\n    assembly = "e1"\n    steelBase = "floor"', replacement),
        onlyRoof());
      Expect.equal(skipped.supports.roofs.length, 0);
      Expect.equal(skipped.supports.reviews.length, 1);
      Expect.equal(skipped.candidate == skipped.base, true);
    }
  }
}

@:test function monoOverhangRows():Void {
  final text = Embed.text("../../examples/mono-roof.hxon").replace("overhang = 200mm", "overhang = 900mm");
  final frame = new framingkit.ResolvedFraming(FramingPipeline.load(text).unwrap().building);
  final unit = frame.cassettes[0];
  for (tail in ["tail1", "high-tail1"])
    Expect.equal(unit.schedule.exists(e -> e.member.panel == "lattice/" + tail), true);
  final audit = new framingkit.ConnectionAudit(frame);
  Expect.equal(audit.errors + audit.reviews, 0);
}
