package materia.arch;

import materia.bim.core.Storey;
import materia.bim.core.Wall;
import std.bytes.Bytes;
import std.document.Block;
import std.document.StructureEdit;
import std.json.Json;

typedef PlanPoint = {x:Float, y:Float}

typedef PlanTransformOptions = {
  ?turns:Int,
  ?alignment:String,
  ?total:Int,
  ?plan:Plan
}

/** One storey edit. Each selected object stays rigid through reflection,
    quarter turns, alignment in plan axes and the final translation. */
class PlanTransform {
  public final ids:Array<String>;
  public final paths:Array<Array<PlanPoint>> = [];
  public final turns:Int;
  public final alignment:String;
  public final total:Int;
  public static final MAX_TOTAL = 100;
  var column:Null<materia.bim.core.Column>;
  var host:Null<Wall>;
  var opening:Null<materia.bim.core.Opening>;
  final owners:Array<String> = [];
  final shifts:Map<String, PlanPoint> = [];
  var layoutError = "";
  var left = Math.POSITIVE_INFINITY;
  var right = Math.NEGATIVE_INFINITY;
  var bottom = Math.POSITIVE_INFINITY;
  var top = Math.NEGATIVE_INFINITY;
  final changes:Map<String, Map<String, String>> = [];
  final copies:Map<String, String> = [];
  /** The names of the copied rooms, by the ID of the original. */
  final names:Map<String, String> = [];

  public function new(public final level:Storey, ids:Array<String>, public final dx:Int, public final dy:Int,
      public final copy:Bool, public final mirror:String, ?options:PlanTransformOptions) {
    this.ids = ids.copy();
    final rawTurns = options?.turns ?? 0;
    this.turns = ((rawTurns % 4) + 4) % 4;
    this.alignment = options?.alignment ?? "";
    this.total = options?.total ?? 0;
    final plan = options?.plan;
    if (total != 0 && plan != null && ids.length == 1) {
      final id = ids[0];
      final c = plan.building.columns.find(c -> c.id == id && c.crosses(level));
      if (c != null) {
        column = c;
        final x = c.left();
        final y = c.south();
        paths.push([{x: x, y: y}, {x: x + c.width, y: y}, {x: x + c.width, y: y + c.depth}, {x: x, y: y + c.depth}]);
        owners.push(id);
      }
      for (w in level.walls) {
        for (o in w.openings) {
          if (o.id == id) {
            host = w;
            opening = o;
            final x = w.x + (w.vertical ? 0 : o.along);
            final y = w.y + (w.vertical ? o.along : 0);
            paths.push([{x: x, y: y}, {x: x + (w.vertical ? 0 : o.width), y: y + (w.vertical ? o.width : 0)}]);
            owners.push(id);
          }
        }
      }
    }
    outlines(level, id -> ids.contains(id), (id, path) -> {
      owners.push(id);
      paths.push(path);
    });
    for (path in paths) {
      for (p in path) {
        left = Math.min(left, p.x);
        right = Math.max(right, p.x);
        bottom = Math.min(bottom, p.y);
        top = Math.max(top, p.y);
      }
    }
    if (alignment != "" && ids.length > 1) align();
  }

  // Bounds are measured after orientation. All pieces of a room share one shift.
  function align():Void {
    final horizontal = (switch alignment {
      case "left" | "centreX" | "right" | "gapX": true;
      default: false;
    });
    final ranges:Map<String, {low:Float, high:Float}> = [];
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    for (i in 0...paths.length) {
      final id = owners[i];
      for (p in paths[i]) {
        final at = point(p.x, p.y);
        final value = horizontal ? at.x : at.y;
        low = Math.min(low, value);
        high = Math.max(high, value);
        final range = ranges.get(id);
        if (range == null) ranges.set(id, {low: value, high: value});
        else ranges.set(id, {low: Math.min(range.low, value), high: Math.max(range.high, value)});
      }
    }
    if (alignment == "gapX" || alignment == "gapY") {
      final order:Array<{id:String, low:Float, high:Float}> = [];
      var space = high - low;
      for (id => value in ranges) {
        final range = value;
        if (range == null) continue;
        order.push({id: id, low: range.low, high: range.high});
        space -= range.high - range.low;
      }
      if (order.length < 3) {
        layoutError = "Select at least three objects to distribute";
        return;
      }
      if (space < 0) {
        layoutError = "Move the outer objects farther apart to make room";
        return;
      }
      order.sort((a,
        b) -> if (a.low < b.low) -1 else if (a.low > b.low) 1 else if (a.id < b.id) -1 else if (a.id > b.id) 1 else 0);
      if (order[order.length - 1].high != high) {
        layoutError = "Choose separate outer objects";
        return;
      }
      // Round the accumulated gap, so fractional mm never move the last object.
      var occupied = order[0].high;
      for (i in 1...(order.length - 1)) {
        final item = order[i];
        final delta = occupied + Math.fround(space * i / (order.length - 1)) - item.low;
        if (delta != 0) shifts.set(item.id, horizontal ? {x: delta, y: 0.0} : {x: 0.0, y: delta});
        occupied += item.high - item.low;
      }
      return;
    }
    for (id => value in ranges) {
      final range = value;
      if (range == null) continue;
      final delta = switch alignment {
        case "left", "bottom": low - range.low;
        case "right", "top": high - range.high;
        default: Math.fround((low + high - range.low - range.high) / 2);
      };
      if (delta != 0) shifts.set(id, horizontal ? {x: delta, y: 0.0} : {x: 0.0, y: delta});
    }
  }

  public function pathPoint(index:Int, p:PlanPoint):PlanPoint return point(p.x, p.y, owners[index]);

  /** Room outlines follow wall centrelines. Multipart rooms share one selection ID. */
  internal static function outlines(level:Storey, include:(String) -> Bool,
      emit:(String, Array<PlanPoint>) -> Void):Void {
    for (s in level.spaces) {
      if (include(s.id)) {
        for (p in s.parts)
          emit(s.id, [{x: p.x, y: p.y}, {x: p.east(), y: p.y}, {x: p.east(), y: p.north()}, {x: p.x, y: p.north()}]);
      }
    }
    for (r in level.polygons) {
      if (include(r.id)) emit(r.id, [for (p in r.corners) {x: p.x, y: p.y}]);
    }
    for (w in level.walls) {
      if (w.independent() && include(w.id))
        emit(w.id, [{x: w.x, y: w.y}, {x: w.endX(), y: w.endY()}]);
    }
  }

  /** Reflect first, then rotate counterclockwise about the bounds centre.
      Round the translation once to keep whole millimetres and rigid distances. */
  public function point(x:Float, y:Float, owner:String = ""):PlanPoint {
    final shift = shifts.get(owner);
    final dx = this.dx + (shift?.x ?? 0);
    final dy = this.dy + (shift?.y ?? 0);
    final u = mirror == "x" ? left + right - x : x;
    final v = mirror == "y" ? bottom + top - y : y;
    final cx = (left + right) / 2;
    final cy = (bottom + top) / 2;
    return switch turns {
      case 1: {x: Math.fround(cx + cy) - v + dx, y: Math.fround(cy - cx) + u + dy};
      case 2: {x: left + right - u + dx, y: bottom + top - v + dy};
      case 3: {x: Math.fround(cx - cy) + v + dx, y: Math.fround(cy + cx) - u + dy};
      default: {x: u + dx, y: v + dy};
    };
  }

  function origin(p:materia.bim.core.FootprintPart, owner:String = ""):PlanPoint {
    final a = point(p.x, p.y, owner);
    final b = point(p.east(), p.north(), owner);
    return {x: Math.min(a.x, b.x), y: Math.min(a.y, b.y)};
  }

  function reversed(vertical:Bool):Bool {
    final reflected = mirror == (vertical ? "y" : "x");
    return reflected != (turns == 2 || turns == (vertical ? 1 : 3));
  }

  function face(side:String):String {
    final sides = ["east", "north", "west", "south"];
    final i = sides.indexOf(side);
    final flip = mirror == (i % 2 == 0 ? "x" : "y");
    return sides[(i + turns + (flip ? 2 : 0)) % 4];
  }

  public static function hit(level:Storey, x:Float, y:Float, tolerance:Float):Null<String> {
    final id = PlanDrawing.element(level, x, y, tolerance);
    for (w in level.walls) {
      if (w.independent() && (w.id == id || w.openings.exists(o -> o.id == id))) return w.id;
    }
    for (r in level.polygons) {
      if (r.id == id
        || r.parts.exists(p -> p.id == id || p.openings.exists(o -> o.id == id))) {
        return r.id;
      }
    }
    return PlanDrawing.room(level, x, y)?.id;
  }

  function put(id:String, key:String, value:String):Void {
    var fields = changes.get(id);
    if (fields == null) {
      fields = [];
      changes.set(id, fields);
    }
    fields.set(key, value);
  }

  function position(id:String, u:Float, v:Float):Void {
    put(id, "x", u + "mm");
    put(id, "y", v + "mm");
  }

  static function quote(value:String):String return Json.print(Text(value));

  function orientWall(plan:Plan, w:Wall, flipSide:Bool):Result<Void, String> {
    final reverse = reversed(w.vertical);
    if (w.cabinetRun != null || w.machining != null || w.panelBreak != null || w.backingStuds.length > 0
      || w.studOverrides.length > 0) {
      return Err("Cannot reorient a wall with cabinet or fabrication details");
    }
    for (o in w.openings) {
      final door = plan.door(o.id);
      if (reverse) {
        put(o.id, "along", (w.length - o.along - o.width) + "mm");
        final hinge = door?.hinge ?? o.hinge;
        if (hinge == "start" || hinge == "end") put(o.id, "hinge", quote(hinge == "start" ? "end" : "start"));
      }
      if (door != null && flipSide) {
        put(o.id, "swing", quote(door.swing == "in" ? "out" : "in"));
      }
    }
    return Ok();
  }

  /** The names in use on the storey, in lower case, as the editor shows them. */
  function takenNames(rooms:RoomNames):Map<String, Bool> {
    final taken:Map<String, Bool> = [];
    for (room in level.spaces) {
      taken.set(room.label.trim().toLowerCase(), true);
      taken.set(rooms.label(room).trim().toLowerCase(), true);
    }
    for (room in level.polygons) taken.set(room.label.trim().toLowerCase(), true);
    return taken;
  }

  /** Names the copy of each selected room after its original. `taken` spans the copies of an array. */
  function nameCopies(rooms:RoomNames, taken:Map<String, Bool>):Void {
    function name(id:String, original:String):Void {
      final base = original.trim() + " copy";
      var next = base;
      var n = 2;
      while (taken.exists(next.toLowerCase()))
        next = base + " " + n++;
      taken.set(next.toLowerCase(), true);
      names.set(id, next);
    }
    for (room in level.spaces) {
      if (ids.contains(room.id)) name(room.id, rooms.label(room));
    }
    for (room in level.polygons) {
      if (ids.contains(room.id)) name(room.id, room.label);
    }
  }

  function reserve(block:Block, fresh:() -> String):Void {
    if (block.id != null) copies.set(block.id, fresh());
    for (child in block.children) reserve(child, fresh);
  }

  // Retain authored options and nested features, but allocate occurrence IDs
  // and marks independently. Never bind a copied formula to the original room.
  function clone(block:Block, bytes:Bytes):Result<String, String> {
    final id = block.id ?? "";
    final replacement = copies.get(id);
    var text = block.kind;
    final name = names.get(id);
    for (label in block.labels) text += " " + quote(name ?? label);
    if (replacement != null) text += " #" + replacement;
    text += " {";
    final edits = changes.get(id);
    for (f in block.fields) {
      if (edits != null && edits.exists(f.name)) continue;
      if ((block.kind == "door" || block.kind == "window")
        && (switch f.name {
          case "mark" | "tagNumber" | "tagX" | "tagY": true;
          default: false;
        })) {
        continue;
      }
      if (block.kind == "space" && f.name == "number") continue;
      switch f.expression {
        case Text(_), Reference(_), Boolean(_), Nil, Decimal(_, _), Negative(Decimal(_, _)):
        default: return Err('Cannot copy the formula for #$id.' + f.name);
      }
      text += " " + f.name + " = " + bytes.getString(f.start, f.end - f.start);
    }
    if (edits != null) {
      for (key => value in edits) text += " " + key + " = " + value;
    }
    for (child in block.children) text += "\n  " + (try clone(child, bytes)).replace("\n", "\n  ");
    return Ok(text + (block.children.length == 0 ? " }" : "\n}"));
  }

  public static function feature(plan:Plan, level:Storey, id:String):Bool {
    return plan.building.columns.exists(c -> c.id == id && c.crosses(level))
      || level.walls.exists(w -> w.openings.exists(o -> o.id == id));
  }

  public static function arrayHit(plan:Plan, level:Storey, x:Float, y:Float, tolerance:Float):Null<String> {
    final member = PlanDrawing.column(plan, level, x, y);
    if (member != null) return member;
    final id = PlanDrawing.element(level, x, y, tolerance);
    return id != null && feature(plan, level, id) ? id : hit(level, x, y, tolerance);
  }

  /** Allocate all IDs from one source and resolve the complete array once. */
  public function apply(plan:Plan):Result<Plan, String> {
    final fresh = Authoring.allocator(plan);
    final inserts:Array<StructureEdit> = [];
    if (!copy && total == 0) return write(plan, fresh, inserts);
    if (total != 0 && (!copy || total < 2 || total > MAX_TOTAL))
      return Err("Array count must be between 2 and " + MAX_TOTAL + " including the original");
    if (total != 0 && dx == 0 && dy == 0) return Err("Enter a nonzero step for the array");
    final count = total == 0 ? 2 : total;
    final bytes = Bytes.ofString(plan.binding.document.source);
    final rooms = RoomNames(level);
    final taken = takenNames(rooms);
    for (i in 1...count) {
      if (Math.abs(dx * 1.0 * i) > 2147483647 || Math.abs(dy * 1.0 * i) > 2147483647)
        return Err("Array exceeds the coordinate range");
      final edit = i == 1 ? this : PlanTransform(level, ids, dx * i, dy * i, true, mirror, {
        turns: turns,
        alignment: alignment,
        total: total,
        plan: plan
      });
      edit.nameCopies(rooms, taken);
      try edit.write(plan, fresh, inserts, bytes);
    }
    return OpeningMarks.preserve(plan,
      try plan.resolveBinding(try plan.binding.restructure(inserts), plan.idHighWater));
  }

  function write(plan:Plan, fresh:() -> String, inserts:Array<StructureEdit>, ?source:Bytes):Result<Plan, String> {
    final doc = plan.binding.document;
    final parent = doc.byId(level.id);
    if (parent == null
      || !plan.levels.exists(l -> l.id == level.id)) {
      return Err("Select objects on the current storey");
    }
    if (ids.length == 0 || paths.length == 0) return Err("Select rooms or standalone walls");
    if ((switch mirror {
      case "" | "x" | "y": false;
      default: true;
    })) {
      return Err("Unknown mirror axis");
    }
    final orient = turns != 0 || mirror != "";
    final exchange = turns % 2 == 1;
    if (layoutError != "") return Err(layoutError);
    if (alignment != ""
      && (switch alignment {
        case "left" | "centreX" | "right" | "bottom" | "centreY" | "top" | "gapX" | "gapY": false;
        default: true;
      })) {
      return Err("Unknown alignment");
    }
    if (alignment != "" && ids.length < 2) return Err("Select at least two objects to align");
    if (dx == 0 && dy == 0 && !orient && !shifts.keys().hasNext())
      return Err(alignment == "" ? "Drag the selection or enter an offset" : "Selection already aligned");
    final roots:Array<Block> = [];
    final c = column;
    final hosting = host;
    final cut = opening;
    if (c != null || cut != null) {
      if (orient) return Err("Column and opening arrays use translation only");
      final block = doc.byId(ids[0]);
      if (block == null) return Err("Missing array source");
      reserve(block, fresh);
      var container = doc.roots[0];
      if (c != null) {
        position(c.id, c.x * 1.0 + dx, c.y * 1.0 + dy);
        for (other in plan.building.columns) {
          if (other.bottom < c.bottom + c.height
            && c.bottom < other.bottom + other.height
            && Math.abs(c.x * 1.0 + dx - other.x) < (c.width + other.width) / 2
            && Math.abs(c.y * 1.0 + dy - other.y) < (c.depth + other.depth) / 2) {
            return Err("Array overlaps a column");
          }
        }
      } else if (hosting != null && cut != null) {
        if ((hosting.vertical ? dx : dy) != 0) return Err("Repeat openings along their wall");
        final wall = plan.wallBlock(hosting.id);
        if (wall == null || !wall.children.contains(block)) return Err("Missing opening host");
        container = wall;
        final along = cut.along * 1.0 + (hosting.vertical ? dy : dx);
        if (along < 0 || along + cut.width > hosting.length) return Err("Array extends beyond the wall");
        put(cut.id, "along", along + "mm");
      } else {
        return Err("Missing array host");
      }
      inserts.push(Insert(container, try clone(block, source ?? Bytes.ofString(doc.source))));
      return Ok(plan);
    }
    for (id in ids) {
      final block = doc.byId(id);
      if (block == null || !parent.children.contains(block) || roots.contains(block) || (switch block.kind {
        case "space" | "polygonRoom" | "partition": false;
        default: true;
      })) {
        return Err("Select explicit rooms or standalone walls on this storey");
      }
      roots.push(block);
      if (copy) reserve(block, fresh);
    }
    for (s in level.spaces) {
      if (ids.contains(s.id)) {
        final primary = s.parts[0];
        for (p in s.parts) {
          final at = origin(p, s.id);
          position(p.id, at.x, at.y);
          if (copy || exchange) {
            put(p.id, "width", (exchange ? p.depth : p.width) + "mm");
            put(p.id, "depth", (exchange ? p.width : p.depth) + "mm");
          }
        }
        if (orient) {
          for (item in s.furniture) {
            final b = item.bounds;
            final base = origin(primary);
            final at = origin(b);
            position(b.id, at.x - base.x, at.y - base.y);
            if (exchange) {
              put(b.id, "width", b.depth + "mm");
              put(b.id, "depth", b.width + "mm");
            }
          }
        }
      }
    }
    for (room in level.polygons) {
      if (ids.contains(room.id)) {
        for (p in room.corners) {
          final at = point(p.x, p.y, room.id);
          position(p.id, at.x, at.y);
          if (copy && p.bearingSpans != "") {
            final spans:Array<String> = [];
            for (pair in p.bearingSpans.split(",")) {
              final parts = pair.split(":");
              final peer = copies.get(parts[0]);
              if (peer == null) return Err("Include adjacent rooms with bearing overrides");
              spans.push(peer + ":" + parts[1]);
            }
            put(p.id, "bearingSpans", quote(spans.join(",")));
          }
        }
      }
    }
    for (spec in plan.binding.value.level) {
      if (spec.header.id == level.id) {
        for (p in spec.partition) {
          final id = try Plan.identity(p.header);
          if (!ids.contains(id)) continue;
          final a = point(p.startX.amount, p.startY.amount, id);
          final b = point(p.endX.amount, p.endY.amount, id);
          put(id, "startX", a.x + "mm");
          put(id, "endX", b.x + "mm");
          put(id, "startY", a.y + "mm");
          put(id, "endY", b.y + "mm");
          final w = level.walls.find(w -> w.id == id);
          if (orient && w != null) try orientWall(plan, w, reversed(!w.vertical));
        }
      }
    }
    for (w in plan.binding.value.wall) {
      final neighbor = w.neighbor ?? "";
      if (!ids.contains(w.owner) && !ids.contains(neighbor)) continue;
      if (neighbor != "" && (!ids.contains(w.owner) || !ids.contains(neighbor)))
        return Err("Include both rooms sharing " + w.header.labels[0]);
      final id = try Plan.identity(w.header);
      final block = doc.byId(id);
      if (block == null) return Err("Missing wall definition");
      if (copy) {
        roots.push(block);
        reserve(block, fresh);
      }
      final vertical = w.face == "east" || w.face == "west";
      final side = face(w.face);
      // Shared walls are authored by the room on the west or south.
      final swap = neighbor != "" && (side == "west" || side == "south");
      if (copy || swap) {
        final owner = swap ? neighbor : w.owner;
        final other = swap ? w.owner : neighbor;
        put(id, "owner", quote(copies.get(owner) ?? owner));
        if (other != "") put(id, "neighbor", quote(copies.get(other) ?? other));
      }
      if (copy && w.span != "") put(id, "span", quote(WallIdentity.remap(w.span, copies)));
      if (!orient) continue;
      if (w.span != "") return Err("Cannot reorient a wall with a partial span override");
      final target = if (swap)(if (side == "west") "east" else "north") else side;
      if (target != w.face) put(id, "face", quote(target));
      final resolved = level.walls.find(item -> item.id == id);
      if (resolved != null) {
        try orientWall(plan, resolved, swap);
        if (reversed(vertical)) {
          for (deck in w.deck) {
            put(try Plan.identity(deck.header), "along",
              (resolved.length - deck.along.amount - deck.width.amount) + "mm");
          }
        }
      }
    }
    if (copy) {
      final bytes = source ?? Bytes.ofString(doc.source);
      for (block in roots) inserts.push(Insert(block.kind == "wall" ? doc.roots[0] : parent, try clone(block, bytes)));
      return Ok(plan);
    }
    // Change all authored literals together, preserving expressions and comments.
    // Re-evaluate driven room coordinates before accepting the rigid motion.
    final literals:Array<{field:std.document.Field, text:String}> = [];
    final missing:Array<{id:String, key:String, text:String}> = [];
    for (id => entry in changes) {
      final edits = entry;
      final block = doc.byId(id);
      if (block == null || edits == null) return Err('Missing #$id');
      for (key => value in edits) {
        final field = block.field(key);
        final text = value ?? "";
        if (field == null) {
          if ((key != "x" && key != "y") || text != "0mm") missing.push({id: id, key: key, text: text});
          continue;
        }
        switch field.expression {
          case Text(_), Reference(_), Nil, Decimal(_, _), Negative(Decimal(_, _)): literals.push({
            field: field,
            text: text
          });
          default:
            if ((block.kind != "space" && block.kind != "part") || (key != "x" && key != "y"))
              return Err('Edit the formula for #$id.' + key + " in Code");
        }
      }
    }
    var next = switch doc.edit(literals) {
      case Ok(updated): updated;
      case Err(_): return Err("Cannot write the transform");
    };
    for (item in missing) {
      final block = next.byId(item.id);
      if (block == null) return Err("Missing block #" + item.id);
      next = switch next.setField(block, item.key, item.text) {
        case Ok(updated): updated;
        case Err(_): return Err("Cannot write " + item.key);
      };
    }
    final result = try plan.resolveBinding(try plan.binding.rebind(next), plan.idHighWater);
    final after = result.levels.find(l -> l.id == level.id);
    if (after == null) return Err("Missing transformed level");
    for (room in level.spaces) {
      if (!plan.followsWalls(room.id)) {
        final updated = after.spaces.find(s -> s.id == room.id);
        if (updated == null) return Err("Missing transformed room");
        final selected = ids.contains(room.id);
        for (p in room.parts) {
          final q = updated.parts.find(part -> part.id == p.id);
          final at = selected ? origin(p, room.id) : {x: p.x * 1.0, y: p.y * 1.0};
          final rotate = selected && exchange;
          if (q == null || q.x != at.x || q.y != at.y || q.width != (rotate ? p.depth : p.width)
            || q.depth != (rotate ? p.width : p.depth)) {
            return Err("Check the placement formulas for " + room.label + " or select the linked rooms together");
          }
        }
      }
    }
    return OpeningMarks.preserve(plan, result);
  }
}
