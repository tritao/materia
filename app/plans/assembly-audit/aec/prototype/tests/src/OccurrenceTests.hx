import PhysicalView.Piece;
import materia.arch.Plan;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.building.HousingFitout;
import materia.cabinetry.BaseCabinets;
import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.WallSheathing;
import std.test.Expect;

final houseKitchen = Embed.text("../../../../../../../aec/framing/examples/housing-t2.hxon");
final kitchen = Embed.text("../../../../../../../aec/cabinetry/examples/kitchen.hxon");
final panels = Embed.text("../../../../../../../aec/framing/examples/panel-break.hxon");
final systems = Embed.text("../../../../../../../aec/framing/examples/wall-systems.hxon");

function load(source:String):Plan return Plan.load(source).unwrap();

function swap(source:String, from:String, to:String):String {
  Expect.that(source.contains(from));
  return source.replace(from, to);
}

function verticalWall(source:String, length:String):String
  return swap(swap(source, "endX = " + length, "endX = 0mm"), "endY = 0mm", "endY = " + length);

function cabinets(plan:Plan):Array<Piece> {
  final storey = plan.levels[0];
  final wall = storey.walls[0];
  return [for (p in BaseCabinets.parts(wall, storey)) PhysicalView.cabinet(p, wall, storey)];
}

function leftEdge(plan:Plan, cabinet:String):Float {
  final storey = plan.levels[0];
  final left = BaseCabinets.parts(storey.walls[0], storey).find(p -> p.component.id == cabinet + "/left")
    ?? throw Exception("Missing left side");
  return left.component.along;
}

function runView(plan:Plan):AssemblyDefinition {
  final storey = plan.levels[0];
  return PhysicalView.cabinetRun("kitchen", storey.walls[0], storey, cabinets(plan), c -> leftEdge(plan, c));
}

function wallView(frame:ResolvedFraming, unresolved:Array<String>):AssemblyDefinition
  return PhysicalView.walls("framing", [for (run in frame.walls)
    {wall: run.wall, storey: run.storey, pieces: PhysicalView.framing(run, unresolved)}]);

function find(view:AssemblyDefinition, id:String):AssemblyComponentOccurrence
  return view.occurrences.find(o -> o.id == id) ?? throw Exception("Missing " + id);

function close(a:Float, b:Float):Bool return Math.abs(a - b) < 1e-6;

function at(frame:AssemblyFrame, point:Array<Float>):Bool
  return close(frame.x, point[0]) && close(frame.y, point[1]) && close(frame.z, point[2]);

/** Quoted CSV fields never contain line breaks in these fixtures. */
function rows(csv:String):Array<Array<String>> return [for (line in csv.trim().split("\n").slice(1)) {
  final fields:Array<String> = [];
  var field = "";
  var quoted = false;
  for (i in 0...line.length) {
    final c = line.charAt(i);
    if (c == '"') quoted = !quoted;
    else if (c == "," && !quoted) {
      fields.push(field);
      field = "";
    } else {
      field += c;
    }
  }
  fields.push(field);
  fields;
}];

@:test function cabinetsShareOneDefinitionAndMatchTheViewport():Void {
  for (vertical in [false, true]) {
    final source = vertical ? verticalWall(kitchen, "3200mm") : kitchen;
    final plan = load(source);
    final storey = plan.levels[0];
    final wall = storey.walls[0];
    Expect.equal(wall.vertical, vertical);
    final nested = runView(plan);
    final flat = AssemblyDefinitionFlattener.flatten(nested);
    AssemblyDefinitionCodec.validate(flat);
    final parts = BaseCabinets.parts(wall, storey);
    Expect.equal(flat.occurrences.length, 24);
    for (p in parts) {
      final id = p.component.id;
      final cut = id.lastIndexOf("/");
      final world = find(flat, '10|a1/${PhysicalView.segment(id.substr(0, cut))}/${id.substr(cut + 1)}').initialPose;
      Expect.that(at(world, PhysicalView.viewportCentre(wall, storey, p.component)));
    }
    final table = nested.assemblies ?? throw Exception("Missing assemblies");
    final run = table.find(a -> a.id == "run") ?? throw Exception("Missing run");
    final unit = table.find(a -> a.id == "cabinet") ?? throw Exception("Missing cabinet");
    Expect.equal(run.occurrences.length, 4);
    Expect.equal(unit.occurrences.length, 6);
    Expect.equal(unit.definitions.length, 4);
    // The flat view repeats every definition under each instance path, so sharing must be read before flattening.
    Expect.equal(flat.definitions.length, 16);
    final a = find(flat, "10|a1/c1|cabinet|1/left").initialPose;
    final b = find(flat, "10|a1/c1|cabinet|2/left").initialPose;
    println('cabinet ${vertical ? "vertical" : "horizontal"}: cabinet 1 left world=(${a.x}, ${a.y}, ${a.z}), cabinet 2 left world=(${b.x}, ${b.y}, ${b.z})');
  }
}

@:test function cabinetCutListRowsAreInstances():Void {
  final plan = load(kitchen);
  final lines:Map<String, Int> = [];
  final list = rows(BaseCabinets.cutList(plan.building));
  for (r in list) {
    final key = r.slice(3).join("/");
    lines.set(key, (lines.get(key) ?? 0) + 1);
  }
  final keys = [for (key in lines.keys()) key];
  keys.sort((a, b) -> std.Comparison.compare(a, b));
  println('cabinet BOM: ${list.length} rows, ${keys.length} lines: '
    + [for (k in keys) '$k x${lines.get(k)}'].join(", "));
  Expect.equal(list.length, 24);
  Expect.equal(keys.length, 4);
  Expect.equal(PhysicalView.distinct(cabinets(plan)).length, 4);
}

@:test function cabinetIdsFollowSlotsAcrossEdits():Void {
  final plan = load(kitchen);
  final before = cabinets(plan);
  final moved = cabinets(plan.setLength("c1", "along", 500).unwrap());
  for (i in 0...before.length) {
    Expect.equal(moved[i].key(), before[i].key());
    Expect.that(close(moved[i].local.x - before[i].local.x, 250));
  }
  final longer = cabinets(load(swap(swap(kitchen, "count = 4", "count = 5"), "along = 250mm", "along = 100mm")));
  Expect.equal(longer.length, 30);
  for (i in 0...before.length) Expect.equal(longer[i].key(), before[i].key());
}

@:test function oppositeSideIsAReflectionInTheGenerator():Void {
  final near = cabinets(load(kitchen));
  final far = cabinets(load(swap(kitchen, 'side = "positive"', 'side = "negative"')));
  // Turn cabinet 1 half a turn about Z, centred on its own width, to put it on the other side of the wall.
  final turn = AssemblyFrames.fromRotationMatrix(2 * 250 + 600, 0, 0, [-1, 0, 0, 0, -1, 0, 0, 0, 1]);
  final left = AssemblyFrames.compose(turn, near[0].local);
  final farLeft = far.find(p -> p.component == "c1/cabinet/1/left") ?? throw Exception("Missing left");
  final farRight = far.find(p -> p.component == "c1/cabinet/1/right") ?? throw Exception("Missing right");
  Expect.that(at(left, [farRight.local.x, farRight.local.y, farRight.local.z]));
  Expect.that(!at(left, [farLeft.local.x, farLeft.local.y, farLeft.local.z]));
  println('opposite side: turned "left" lands at x=${left.x}, generated right=${farRight.local.x}, generated left=${farLeft.local.x}');
}

@:test function steelRowsLinesAndPartsAreDifferentCounts():Void {
  for (source in [panels, systems]) {
    final plan = load(source);
    final frame = ResolvedFraming(plan.building);
    final unresolved:Array<String> = [];
    final pieces = [for (run in frame.walls) for (p in PhysicalView.framing(run, unresolved)) p];
    Expect.equal(unresolved.length, 0);
    final steel = pieces.filter(p -> p.part.startsWith("channel/"));
    final pins = pieces.filter(p -> p.part.startsWith("rivet/"));
    final takeoff = rows(WallSheathing.takeoff(plan.building, frame));
    function count(material:String):{lines:Int, pieces:Int} {
      final found = takeoff.filter(r -> r[2] == material);
      var sum = 0;
      for (r in found) sum += Int.parse(r[4]).unwrap();
      return {lines: found.length, pieces: sum};
    }
    final steelLines = count("Steel");
    final pinLines = count("Fastener");
    Expect.equal(rows(SteelFraming.cutList(plan.building, frame)).length, steel.length);
    Expect.equal(steelLines.pieces, steel.length);
    Expect.equal(pinLines.pieces, pins.length);
    println('${plan.building.label}: steel ${steelLines.lines} takeoff lines, ${PhysicalView.distinct(steel).length} machined parts, ${steel.length} instances. Rivets ${pinLines.lines} lines, ${PhysicalView.distinct(pins).length} part, ${pins.length} instances');
  }
}

@:test function steelWorldPosesMatchTheViewport():Void {
  final vertical = verticalWall(panels, "7200mm");
  for (source in [panels, systems, vertical]) {
    final frame = ResolvedFraming(load(source).building);
    final flat = AssemblyDefinitionFlattener.flatten(wallView(frame, []));
    AssemblyDefinitionCodec.validate(flat);
    var checked = 0;
    for (run in frame.walls) {
      for (entry in run.schedule) {
        final c = entry.member.component;
        final w = run.wall;
        final section = c.section ?? throw Exception("Missing section");
        final pose = find(flat, '${run.storey.id}|${w.id}/${PhysicalView.segment(c.id)}').initialPose;
        Expect.that(at(pose, PhysicalView.viewportCentre(w, run.storey, c)));
        // The posed nominal box must fill the viewport's axis-aligned box.
        final size = [c.depth, entry.member.length, section.horizontal ? c.height : c.width];
        final box = [0.0, 0.0, 0.0];
        for (i in 0...3) {
          final v = AssemblyFrames.transformVector(pose, i == 0 ? size[0] : 0, i == 1 ? size[1] : 0,
            i == 2 ? size[2] : 0);
          box[0] += Math.abs(v.x);
          box[1] += Math.abs(v.y);
          box[2] += Math.abs(v.z);
        }
        Expect.that(close(box[0], w.vertical ? c.depth : c.width) && close(box[1], w.vertical ? c.width : c.depth)
          && close(box[2], c.height));
        // The box cannot tell an open flange from a web, so compare the web side with the generator's own outline.
        final web = AssemblyFrames.transformVector(pose, 0, 0, -size[2] / 2);
        final side = section.outline(size[2], c.depth)[0][0];
        Expect.that(close(if (section.horizontal) web.z else if (w.vertical) web.y else web.x, side));
        checked++;
      }
    }
    println('steel poses: $checked members match the viewport centre and box and the section side');
  }
}

@:test function memberIdsNeedTheirHost():Void {
  final frame = ResolvedFraming(load(systems).building);
  final local:Map<String, Int> = [];
  final full:Map<String, Bool> = [];
  var marks = 0;
  var total = 0;
  for (run in frame.walls) {
    for (e in run.schedule) {
      total++;
      local.set(e.member.component.id, (local.get(e.member.component.id) ?? 0) + 1);
      full.set(run.storey.id + "/" + run.wall.id + "/" + e.member.component.id, true);
      if (e.member.mark() == "S0") marks++;
    }
  }
  final shared = [for (n in local) if (n > 1) n].length;
  println('member IDs: $total members, ${[for (n in local) n].length} local IDs, $shared used in both walls, mark S0 used $marks times');
  Expect.equal([for (k in full.keys()) k].length, total);
  Expect.that(shared > 0);
  // Raw generator IDs are paths. ProjectKit accepts single segments inside a subassembly.
  final view = wallView(frame, []);
  final entry = view.assemblies?.shift() ?? throw Exception("Missing wall");
  final first = entry.occurrences.find(o -> o.id.contains("|")) ?? throw Exception("Missing path ID");
  final raw = {id: first.id.replace("|", "/"), definition: first.definition, initialPose: first.initialPose};
  final bad:AssemblyDefinition = {
    schemaVersion: view.schemaVersion, id: view.id, definitions: [], joints: [],
    occurrences: [view.occurrences[0]],
    assemblies: [{id: entry.id, definitions: entry.definitions, occurrences: [raw], joints: []}]
  };
  var reason = "";
  try AssemblyDefinitionFlattener.flatten(bad) catch (e:Exception) reason = e.message;
  println('raw ID ${raw.id}: $reason');
  Expect.that(reason.contains("invalid or duplicate occurrence"));
}

/** Component IDs mapped to their size and station, for steel and for boards. */
function slots(plan:Plan, boards:Bool):Map<String, String> {
  final run = ResolvedFraming(plan.building).walls[0];
  final out:Map<String, String> = [];
  if (boards) {
    for (p in run.sheathing) {
      final c = p.component;
      out.set(c.id, '${c.along}/${c.base}/${c.width}/${c.height}/${c.offset}');
    }
  } else {
    for (e in run.schedule) {
      final c = e.member.component;
      out.set(c.id, '${c.along}/${c.base}/${c.width}/${c.height}');
    }
  }
  return out;
}

function compare(label:String, before:Map<String, String>, after:Map<String, String>):{lost:Int, reused:Int} {
  var lost = 0, reused = 0, same = 0, added = 0;
  for (id => value in before) {
    final next = after.get(id);
    if (next == null) lost++;
    else if (next == value) same++;
    else reused++;
  }
  for (id in after.keys()) {
    if (!before.exists(id)) added++;
  }
  println('$label: $same unchanged, $reused same ID with another place or size, $lost lost, $added new');
  return {lost: lost, reused: reused};
}

@:test function generatedIdsNameLayoutSlots():Void {
  final plan = load(panels);
  final door = load(swap(panels, "panelBreak",
    "window \"Second\" #b9 { along = 4800mm width = 600mm height = 1200mm sill = 900mm }\n      panelBreak"));
  final steel = compare("add window, steel", slots(plan, false), slots(door, false));
  final boards = compare("add window, boards", slots(plan, true), slots(door, true));
  Expect.that(steel.lost + steel.reused > 0 && boards.reused > 0);
  final spacing = load(swap(panels, 'assembly = "a0"', 'assembly = "a0" studSpacing = 600mm'));
  compare("spacing 400 to 600, steel", slots(plan, false), slots(spacing, false));
}

@:test function houseCabinetsHaveNoFacing():Void {
  final fit = HousingFitout(load(houseKitchen).building);
  final standard = [for (f in fit.fixtures) if (f.standard()) f];
  var panels = 0;
  for (f in standard) {
    final parts = BaseCabinets.standardParts(f.bounds.id, f.label);
    panels += parts.length;
    // Try each quarter turn about the footprint centre, keeping the cabinet back on the footprint edge.
    var fits = 0;
    for (turn in [[1, 0], [0, 1], [-1, 0], [0, -1]]) {
      var inside = true;
      for (p in parts) {
        for (dx in [0.0, p.component.width]) {
          for (dy in [-0.5, 0.5]) {
            final x = p.component.along + dx - 300;
            final y = p.component.offset + dy * p.component.depth - 300;
            final cx = f.bounds.x + 300 + turn[0] * x - turn[1] * y;
            final cy = f.bounds.y + 300 + turn[1] * x + turn[0] * y;
            inside = inside && f.bounds.contains(cx, cy);
          }
        }
      }
      if (inside) fits++;
    }
    Expect.equal(fits, 4);
  }
  println('house kitchen: ${standard.length} standard cabinets, $panels cut panels, each fits its 600 x 600 footprint in 4 facings');
  Expect.that(standard.length > 0);
}
