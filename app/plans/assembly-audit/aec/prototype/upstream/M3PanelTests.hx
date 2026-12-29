import PhysicalView.Piece;
import materia.arch.Plan;
import materia.framing.ManufacturingAudit;
import materia.framing.ManufacturingAudit.ShopPart;
import materia.framing.ProductionPlan;
import materia.framing.ProductionPlan.ProductionLimits;
import materia.framing.ResolvedFraming;
import materia.framing.ShopPanels.ShopPanel;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import std.document.DocumentVariant;
import std.test.Expect;

final base = Embed.text("../../../../../../../aec/framing/examples/housing-t2-m3.hxon");
final change = Embed.text("../../../../../../../aec/framing/examples/housing-t2-m3-panels.hxon");

function house(split:Bool):ResolvedFraming return ResolvedFraming(Plan.load(split
  ? DocumentVariant.compose(change, base).unwrap() : base).unwrap().building);

function tally(values:Array<String>):String {
  final counts:Map<String, Int> = [];
  for (v in values) counts.set(v, (counts.get(v) ?? 0) + 1);
  final keys = [for (k in counts.keys()) k];
  keys.sort((a, b) -> std.Comparison.compare(a, b));
  return [for (k in keys) '$k x${counts.get(k)}'].join(", ");
}

@:test function shopPanelsAreGroupsOverWallMembers():Void {
  final frame = house(true);
  final panels = ShopPanel.all(frame).unwrap();
  final signatures:Map<String, Bool> = [];
  var members = 0;
  var straddling = 0;
  var boards = 0;
  var workshop = 0;
  for (p in panels) {
    final own = [for (e in p.run.schedule) if (e.member.panel == "" || e.member.panel == p.id) e];
    // ShopPanel stores a count. Its centre test must agree with the panel recorded on each member.
    Expect.equal(own.length, p.members);
    members += own.length;
    final rows = [for (e in own) {
      final piece = PhysicalView.channel(e, p.run.wall, p.run.storey);
      final c = e.member.component;
      (piece?.part ?? e.member.role + "/" + e.member.profile + "/" + e.member.length)
        + '@${Math.round((c.along - p.start) * 1000)}/${Math.round(c.base * 1000)}/${e.member.flipped}';
    }];
    rows.sort((a, b) -> std.Comparison.compare(a, b));
    signatures.set(rows.join("\n"), true);
  }
  for (run in frame.walls) {
    final seam = run.wall.panelBreak;
    for (s in run.sheathing) {
      boards++;
      if (s.inWorkshop()) workshop++;
      final joint = seam == null ? -1.0 : seam.along - run.wall.startTrim;
      if (seam != null && s.component.along < joint - 0.001 && s.component.along + s.component.width > joint + 0.001) {
        straddling++;
        Expect.equal(s.inWorkshop(), false);
      }
    }
  }
  println('M3 panels: ${panels.length} panels, $members members, ${[for (s in signatures) s].length} distinct steel layouts');
  println('M3 boards: $boards pieces, $workshop in the workshop, $straddling site pieces cross a panel joint');
  // Totals from the checked-in housing-m3-wall-panels.csv register.
  Expect.equal(panels.length, 23);
  Expect.equal(members, 232);
}

@:test function familiesAreDefinitionsAndPiecesAreInstances():Void {
  final frame = house(true);
  final all = ManufacturingAudit.resolve(frame);
  final shop = [for (run in frame.walls) for (e in run.schedule) ShopPart(run.storey.id, run.wall.id, e)];
  final walls = ManufacturingAudit(shop);
  final keys:Map<String, Bool> = [];
  final production = ProductionPlan(all, ProductionLimits());
  var pieces = 0;
  for (b in production.batches) {
    for (p in b.pieces) {
      pieces++;
      Expect.that(!keys.exists(p.key));
      keys.set(p.key, true);
    }
  }
  Expect.equal(pieces, all.members);
  final unresolved:Array<String> = [];
  final steel:Array<Piece> = [];
  for (run in frame.walls) {
    for (e in run.schedule) {
      final piece = PhysicalView.channel(e, run.wall, run.storey);
      if (piece == null) {
        unresolved.push(e.member.role);
      }
      else {
        steel.push(piece);
        Expect.that(keys.exists(piece.key()));
      }
    }
  }
  println('M3 steel: ${all.members} members in ${all.families.length} families. Walls ${walls.members} in ${walls.families.length}');
  println('M3 wall poses: ${steel.length} plain members in ${PhysicalView.distinct(steel).length} parts, ${unresolved.length} need a role rule: ${tally(unresolved)}');
}

@:test function houseSizeAgainstTheAssemblyLimit():Void {
  final frame = house(true);
  final unresolved:Array<String> = [];
  final view = PhysicalView.walls("m3", [for (run in frame.walls)
    {wall: run.wall, storey: run.storey, pieces: PhysicalView.framing(run, unresolved)}]);
  var members = 0;
  var pins = 0;
  var boards = 0;
  for (r in frame.walls) {
    members += r.schedule.length;
    pins += r.rivets.length;
    boards += r.sheathing.length;
  }
  for (f in frame.floors) {
    members += f.schedule.length;
    pins += f.rivets.length;
    boards += f.finishes.length;
  }
  for (c in frame.cassettes) {
    members += c.schedule.length;
    pins += c.rivets.length;
  }
  println('M3 instances: $members members, $pins rivets, $boards boards, ${frame.anchors.length} anchors, limit ${AssemblyDefinitionCodec.MAX_PARTS}');
  final total = members + pins + boards + frame.anchors.length;
  function accepts(count:Int):Bool {
    final whole:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION, id: "house", joints: [],
      definitions: [{id: "piece", connectors: []}],
      occurrences: [for (i in 0...count) {id: "p" + i, definition: "piece", initialPose: AssemblyFrames.identity()}]
    };
    return AssemblyDefinitionCodec.tryValidate(whole).isOk();
  }
  println('M3 whole house: $total occurrences accepted=${accepts(total)}');
  Expect.that(accepts(AssemblyDefinitionCodec.MAX_PARTS) && !accepts(total));
  final flat = AssemblyDefinitionFlattener.flatten(view);
  AssemblyDefinitionCodec.validate(flat);
  var checked = 0;
  for (run in frame.walls) {
    for (e in run.schedule) {
      if (PhysicalView.channel(e, run.wall, run.storey) != null) {
        final id = '${run.storey.id}|${run.wall.id}/${PhysicalView.segment(e.member.component.id)}';
        final pose = flat.occurrences.find(o -> o.id == id)?.initialPose ?? throw Exception("Missing " + id);
        final p = PhysicalView.viewportCentre(run.wall, run.storey, e.member.component);
        Expect.that(Math.abs(pose.x - p[0]) + Math.abs(pose.y - p[1]) + Math.abs(pose.z - p[2]) < 1e-6);
        checked++;
      }
    }
  }
  println('M3 wall view: ${flat.occurrences.length} occurrences, $checked member centres match the viewport');
}

@:test function splittingWallsKeepsMostMemberIds():Void {
  function slots(split:Bool, boards:Bool):Map<String, String> {
    final out:Map<String, String> = [];
    for (run in house(split).walls) {
      if (boards) {
        for (s in run.sheathing) {
          final c = s.component;
          out.set(run.wall.id + "/" + c.id, '${c.along}/${c.base}/${c.width}/${c.height}/${c.offset}');
        }
      }
    } else {
      for (e in run.schedule) {
        final c = e.member.component;
        out.set(run.wall.id + "/" + c.id, '${c.along}/${c.base}/${c.width}/${c.height}');
      }
    }
    return out;
  }
  for (boards in [false, true]) {
    final before = slots(false, boards);
    final after = slots(true, boards);
    var same = 0;
    var reused = 0;
    var lost = 0;
    var added = 0;
    for (id => v in before) {
      if (!after.exists(id)) lost++;
    }
    else if (after.get(id) == v) same++;
    else reused++;
    for (id in after.keys()) {
      if (!before.exists(id)) added++;
    }
    println('M3 split, ${boards ? "boards" : "steel"}: $same unchanged, $reused same ID with another place or size, $lost lost, $added new');
  }
}
