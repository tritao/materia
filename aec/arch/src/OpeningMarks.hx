package materia.arch;

import materia.arch.BuildingOpeningInput.DoorInput;
import materia.arch.BuildingOpeningInput.WindowInput;
import materia.bim.core.Building;
import std.bytes.Bytes;
import std.text.StringBuilder;

private typedef Annotation = {mark:String, number:Int, x:Float, y:Float}
private typedef Change = {id:String, name:String, value:String}

/** Display marks belong to individual occurrences, never their shared type. */
class OpeningMarks {
  public final labels = Map<String, String>();
  final numbers = Map<String, Int>();
  final data = Map<String, Annotation>();
  public private(set) var problem:String = "";

  static function label(prefix:String, n:Int):String return prefix + (n < 10 ? "0" : "") + n;

  public function new(building:Building, input:BuildingInput) {
    function read(doors:Array<DoorInput>, windows:Array<WindowInput>):Void {
      for (d in doors) {
        data.set(d.header.id ?? "", {
          mark: d.mark.trim(),
          number: d.tagNumber,
          x: d.tagX.amount,
          y: d.tagY.amount
        });
      }
      for (w in windows) {
        data.set(w.header.id ?? "", {
          mark: w.mark.trim(),
          number: w.tagNumber,
          x: w.tagX.amount,
          y: w.tagY.amount
        });
      }
    }
    for (l in input.level) {
      for (r in l.polygonRoom) {
        for (c in r.corner) read(c.door, c.window);
      }
    }
    for (w in input.wall) read(w.door, w.window);
    for (l in input.level) {
      for (w in l.partition) read(w.door, w.window);
      for (s in l.space) read(s.door, s.window);
    }
    final used = Map<String, String>();
    for (l in building.storeys) {
      for (wall in l.openingHosts()) {
        for (o in wall.openings) {
          final a = data.get(o.id);
          if (a == null) continue;
          if (a.number < 0 || a.mark.codePointCount() > 16 || a.mark.contains("\n") || a.mark.contains("\r")
            || !Math.isFinite(a.x) || !Math.isFinite(a.y) || Math.abs(a.x) > 10000000 || Math.abs(a.y) > 10000000) {
            problem = 'Invalid opening mark or position on #${o.id}';
            return;
          }
          if (a.mark == "" && a.number == 0) continue;
          final text = a.mark != "" ? a.mark : label(o.kind == "door" ? "D" : "W", a.number);
          final key = text.toUpperCase();
          if (used.exists(key)) {
            problem = 'Duplicate opening mark "$text" on #${used.get(key)} and #${o.id}';
            return;
          }
          used.set(key, o.id);
          labels.set(o.id, text);
          if (a.mark == "") numbers.set(o.id, a.number);
        }
      }
    }
    final next = ["D" => 1, "W" => 1];
    for (l in building.storeys) {
      for (wall in l.openingHosts()) {
        for (o in wall.openings) {
          if (labels.exists(o.id)) continue;
          final prefix = o.kind == "door" ? "D" : "W";
          var n = next.get(prefix) ?? 1;
          while (used.exists(label(prefix, n))) n++;
          next.set(prefix, n + 1);
          labels.set(o.id, label(prefix, n));
          numbers.set(o.id, n);
          used.set(label(prefix, n), o.id);
        }
      }
    }
  }

  public function x(id:String):Float return data.get(id)?.x ?? 0.0;
  public function y(id:String):Float return data.get(id)?.y ?? 0.0;
  public function moved(id:String):Bool return x(id) != 0 || y(id) != 0;

  // Preserve source formatting and commit the complete batch in one validation.
  static function write(plan:Plan, changes:Array<Change>):Result<Plan, String> {
    if (changes.length == 0) return Ok(plan);
    final doc = plan.binding.document;
    final patches:Array<{start:Int, end:Int, text:String}> = [];
    for (c in changes) {
      final block = doc.byId(c.id);
      if (block == null || block.fields.length == 0) return Err("Missing opening");
      final field = block.field(c.name);
      if (field == null) {
        final at = block.fields[block.fields.length - 1].end;
        patches.push({start: at, end: at, text: " " + c.name + " = " + c.value});
      } else {
        switch field.expression {
          case Text(_) if (c.name == "mark"):
          case Decimal(_, _), Negative(Decimal(_, _)):
          default: return Err('Edit the ${c.name} expression in Code');
        }
        patches.push({start: field.start, end: field.end, text: c.value});
      }
    }
    patches.sort((a, b) -> std.Comparison.compare(a.start, b.start));
    final bytes = Bytes.ofString(doc.source);
    final out = StringBuilder();
    var pos = 0;
    for (p in patches) {
      out.append(bytes.getString(pos, p.start - pos));
      out.append(p.text);
      pos = p.end;
    }
    out.append(bytes.getString(pos, bytes.length - pos));
    return plan.resolveBinding(try plan.binding.rebindSource(out.toString()), plan.idHighWater);
  }

  public static function customize(plan:Plan, id:String, value:String):Result<Plan, String> {
    final a = plan.marks.data.get(id);
    if (a == null) return Err("Select an opening");
    final key = value.trim().toUpperCase();
    for (other in plan.marks.labels.keys()) {
      if (other != id && plan.openingTag(other).toUpperCase() == key)
        return Err('Duplicate opening mark "$key" on #$other');
    }
    final changes:Array<Change> = [{id: id, name: "mark", value: std.json.Json.print(Text(value.trim()))}];
    // A previous automatic number may already belong to another instance.
    if (a.number != 0) changes.push({id: id, name: "tagNumber", value: "0"});
    return preserve(plan, try write(plan, changes));
  }

  public static function move(plan:Plan, id:String, x:Int, y:Int):Result<Plan, String> {
    if (!plan.marks.data.exists(id)) return Err("Select an opening");
    return write(plan, [{id: id, name: "tagX", value: x + "mm"}, {id: id, name: "tagY", value: y + "mm"}]);
  }

  public static function preserve(base:Plan, plan:Plan):Result<Plan, String> {
    final old = base.marks;
    final now = plan.marks;
    var changed = false;
    for (id in old.labels.keys()) {
      if (!now.labels.exists(id)) changed = true;
    }
    for (id in now.labels.keys()) {
      if (!old.labels.exists(id)
        || old.data.get(id)?.mark != now.data.get(id)?.mark) {
        changed = true;
      }
    }
    if (!changed) return Ok(plan);
    return assign(plan, base, "");
  }

  public static function renumber(plan:Plan, level:String):Result<Plan, String> {
    if (!plan.levels.exists(l -> l.id == level)) return Err("Select a storey");
    return assign(plan, plan, level);
  }

  static function assign(plan:Plan, base:Plan, level:String):Result<Plan, String> {
    final used = Map<String, Bool>();
    final changes:Array<Change> = [];
    for (l in plan.levels) {
      for (w in l.openingHosts()) {
        for (o in w.openings) {
          final a = plan.marks.data.get(o.id);
          if (a == null) continue;
          if (a.mark != "" || (level == "" && a.number != 0)) used.set(plan.openingTag(o.id).toUpperCase(), true);
        }
      }
    }
    final next = ["D" => 1, "W" => 1];
    // Reserve surviving marks first, then allocate gaps to new occurrences.
    for (pass in 0...2) {
      for (l in plan.levels) {
        for (w in l.openingHosts()) {
          for (o in w.openings) {
            final a = plan.marks.data.get(o.id);
            if (a == null || a.mark != "" || (level == "" && a.number != 0)) continue;
            final prefix = o.kind == "door" ? "D" : "W";
            final previous = base.marks.numbers.get(o.id) ?? 0;
            final keep = l.id != level && previous > 0;
            if (keep != (pass == 0)) continue;
            var n = keep ? previous : (next.get(prefix) ?? 1);
            while (used.exists(label(prefix, n))) n++;
            used.set(label(prefix, n), true);
            if (!keep) next.set(prefix, n + 1);
            if (a.number != n) changes.push({id: o.id, name: "tagNumber", value: '${n}'});
          }
        }
      }
    }
    return write(plan, changes);
  }
}
