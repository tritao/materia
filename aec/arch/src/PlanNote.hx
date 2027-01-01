package materia.arch;

import materia.bim.core.Storey;
import std.document.StructureEdit;
import std.json.Json;

/** A target is resolved on the note's own floor. Free leaders keep an absolute tip. */
struct NoteAnchor {
  public final x:Float;
  public final y:Float;
  public final target:String;
  public final along:Int;

  static function attached(level:Storey, id:String, along:Int):Null<NoteAnchor> {
    for (wall in level.walls) {
      final cut = wall.openings.find(o -> o.id == id);
      if (wall.id != id && cut == null) continue;
      final distance = cut == null ? Math.max(0, Math.min(wall.length, along)) : cut.along + cut.width / 2;
      return NoteAnchor(wall.x + (wall.vertical ? 0 : distance), wall.y + (wall.vertical ? distance : 0), id,
        along);
    }
    return null;
  }

  public static function pick(level:Storey, x:Int, y:Int, tolerance:Float):NoteAnchor {
    final id = PlanDrawing.element(level, x, y, tolerance);
    if (id != null) {
      final wall = level.walls.find(w -> w.id == id);
      final along = if (wall == null) 0 else if (wall.vertical) y - wall.y else x - wall.x;
      final hit = attached(level, id, along);
      if (hit != null) return hit;
    }
    return NoteAnchor(x, y, "", 0);
  }

  public static function resolve(level:Storey, note:materia.arch.BuildingRoomInput.NoteInput):Null<NoteAnchor> {
    if (note.target != "") return attached(level, note.target, Math.round(note.along.amount));
    return note.leader ? NoteAnchor(note.tipX.amount, note.tipY.amount, "", 0) : null;
  }
}

struct PlanNote {
  public final id:String;
  public final text:String;
  public final x:Float;
  public final y:Float;
  public final tip:Null<NoteAnchor>;
  public final elbow:Bool;

  /** The landing follows the text, with the bend outside its box in display units. */
  public function bendX(cx:Float, ax:Float, size:Float):Float
    return cx + (ax < cx ? -1 : 1) * (width(size) / 2 + size);

  public function width(size:Float):Float return size * (1.0 + text.codePointCount() * 0.66);

  internal static function validate(plan:Plan):Result<Bool, String> {
    for (level in plan.binding.value.level) {
      for (note in level.note) {
        final id = try Plan.identity(note.header);
        if (note.header.labels[0].contains("\n")
          || note.header.labels[0].contains("\r")) {
          return Err("Use a single line per plan note");
        }
        _ = try Plan.mm(note.x, '#$id.x');
        _ = try Plan.mm(note.y, '#$id.y');
        _ = try Plan.mm(note.along, '#$id.along');
        _ = try Plan.mm(note.tipX, '#$id.tipX');
        _ = try Plan.mm(note.tipY, '#$id.tipY');
      }
    }
    return Ok(true);
  }

  public static function list(plan:Plan, level:Storey):Array<PlanNote> {
    final notes:Array<PlanNote> = [];
    for (input in plan.binding.value.level) {
      if (input.header.id == level.id) {
        for (n in input.note) {
          notes.push(PlanNote(n.header.id ?? "", n.header.labels[0], n.x.amount, n.y.amount,
            NoteAnchor.resolve(level, n), n.elbow));
        }
      }
    }
    return notes;
  }

  public static function add(plan:Plan, floor:String, text:String, x:Int, y:Int, ?tip:NoteAnchor,
      elbow:Bool = false):Result<Plan, String> {
    final parent = plan.binding.document.byId(floor);
    if (parent == null || parent.kind != "level") return Err("Missing storey");
    if (text.trim() == "") return Err("Enter note text first");
    final id = Authoring.allocator(plan)();
    final extra = if (tip == null) "" else if (tip.target == "") ' leader = true tipX = ${tip.x}mm tipY = ${tip.y}mm'
      else ' target = ${Json.print(Text(tip.target))} along = ${tip.along}mm';
    final bend = tip != null && elbow ? " elbow = true" : "";
    final source = 'note ${Json.print(Text(text.trim()))} #$id { x = ${x}mm y = ${y}mm$extra$bend }';
    return Plan.resolve(try plan.binding.restructure([Insert(parent, source)]), plan.idHighWater, plan.framing,
      plan.extensions);
  }

  /** Keep label and coordinate expressions intact. Rebind once after all edits. */
  public static function leader(plan:Plan, id:String, tip:Null<NoteAnchor>, elbow:Bool,
      styleOnly:Bool = false):Result<Plan, String> {
    var doc = plan.binding.document;
    final fields:Array<{name:String, value:String}> = [{name: "elbow", value: elbow && tip != null ? "true" : ""}];
    if (!styleOnly) {
      final free = tip != null && tip.target == "";
      fields.push({name: "target", value: tip != null && !free ? Json.print(Text(tip.target)) : ""});
      fields.push({name: "along", value: tip != null && !free && tip.along != 0 ? tip.along + "mm" : ""});
      fields.push({name: "leader", value: free ? "true" : ""});
      fields.push({name: "tipX", value: tip != null && free ? Math.round(tip.x) + "mm" : ""});
      fields.push({name: "tipY", value: tip != null && free ? Math.round(tip.y) + "mm" : ""});
    }
    for (change in fields) {
      final block = doc.byId(id);
      if (block == null || block.kind != "note") return Err("Select a note");
      final old = block.field(change.name);
      if (old == null && change.value == "") continue;
      if (old != null) {
        switch old.expression {
          case Text(_), Boolean(_), Decimal(_, _), Negative(Decimal(_, _)):
          default: return Err("Edit the leader formula in Code");
        }
      }
      doc = switch ((change.value == ""
        && old != null) ? doc.removeField(old) : doc.setField(block, change.name, change.value)) {
          case Ok(next): next;
          case Err(problem): return Err(problem.message);
        }
    }
    return Plan.resolve(try plan.binding.rebind(doc), plan.idHighWater, plan.framing, plan.extensions);
  }

  public static function rename(plan:Plan, id:String, text:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "note") return Err("Select a note");
    if (text.trim() == "") return Err("Enter note text first");
    return Plan.resolve(try plan.binding.restructure([Rename(block, 0, text.trim())]), plan.idHighWater, plan.framing,
      plan.extensions);
  }

  public static function move(plan:Plan, id:String, x:Int, y:Int):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "note") return Err("Select a note");
    final a = block.field("x");
    final b = block.field("y");
    if (a == null || b == null) return Err("Missing note position");
    for (field in [a, b]) {
      switch field.expression {
        case Decimal(_, _), Negative(Decimal(_, _)):
        default: return Err("Edit the note position formula in Code");
      }
    }
    return plan.resolveBinding(try plan.binding.edit([
      {field: a, value: Number(x, "length")},
      {field: b, value: Number(y, "length")}
    ]), plan.idHighWater);
  }

  public static function remove(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "note") return Err("Select a note");
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]), plan.idHighWater);
  }
}
