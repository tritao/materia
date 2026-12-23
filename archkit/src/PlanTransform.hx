package archkit;

import bimkit.core.Storey;
import bimkit.core.Wall;
import std.bytes.Bytes;
import std.document.Block;
import std.document.StructureEdit;
import std.json.Json;

typedef PlanPoint = {x:Float, y:Float}

/** One storey edit. Each selected object stays rigid through reflection,
    quarter turns, alignment in plan axes and the final translation. */
class PlanTransform {
  public final level:Storey;
  public final ids:Array<String>;
  public final paths:Array<Array<PlanPoint>> = [];
  public final dx:Int;
  public final dy:Int;
  public final mirror:String;
  public final copy:Bool;
  public final turns:Int;
  public final alignment:String;
  final owners:Array<String> = [];
  final shifts:Map<String, PlanPoint> = [];
  var layoutError = "";
  var left = Math.POSITIVE_INFINITY;
  var right = Math.NEGATIVE_INFINITY;
  var bottom = Math.POSITIVE_INFINITY;
  var top = Math.NEGATIVE_INFINITY;
  final changes:Map<String, Map<String, String>> = [];
  final copies:Map<String, String> = [];

  public function new(level:Storey, ids:Array<String>, dx:Int, dy:Int, copy:Bool, mirror:String, turns:Int = 0,
      alignment:String = "") {
    this.level = level;
    this.ids = ids.copy();
    this.dx = dx;
    this.dy = dy;
    this.copy = copy;
    this.mirror = mirror;
    this.turns = ((turns % 4) + 4) % 4;
    this.alignment = alignment;
    outlines(level, id -> ids.contains(id), (id, path) -> {
      owners.push(id);
      paths.push(path);
    });
    for (path in paths) for (p in path) {
      left = Math.min(left, p.x);
      right = Math.max(right, p.x);
      bottom = Math.min(bottom, p.y);
      top = Math.max(top, p.y);
    }
    if (alignment != "" && ids.length > 1) align();
  }

  // Bounds are measured after orientation. All pieces of a room share one shift.
  function align():Void {
    final horizontal = ["left", "centreX", "right", "gapX"].contains(alignment);
    final ranges:Map<String, {low:Float, high:Float}> = [];
    var low = Math.POSITIVE_INFINITY, high = Math.NEGATIVE_INFINITY;
    for (i in 0...paths.length) {
      final id = owners[i];
      for (p in paths[i]) {
        final at = point(p.x, p.y);
        final value = horizontal ? at.x : at.y;
        low = Math.min(low, value);
        high = Math.max(high, value);
        final range = ranges.get(id);
        if (range == null) ranges.set(id, {low: value, high: value});
        else {
          range.low = Math.min(range.low, value);
          range.high = Math.max(range.high, value);
        }
      }
    }
    if (alignment == "gapX" || alignment == "gapY") {
      final order:Array<{id:String, low:Float, high:Float}> = [];
      var space = high - low;
      for (id in ranges.keys()) {
        final range = ranges.get(id);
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
      order.sort((a, b) -> a.low < b.low ? -1 : a.low > b.low ? 1 : a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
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
    for (id in ranges.keys()) {
      final range = ranges.get(id);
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
  internal static function outlines(level:Storey, include:String->Bool, emit:(String, Array<PlanPoint>) -> Void):Void {
    for (s in level.spaces) if (include(s.id)) for (p in s.parts)
      emit(s.id, [{x: p.x, y: p.y}, {x: p.east(), y: p.y}, {x: p.east(), y: p.north()}, {x: p.x, y: p.north()}]);
    for (r in level.polygons) if (include(r.id)) emit(r.id, [for (p in r.corners) {x: p.x, y: p.y}]);
    for (w in level.walls) if (w.independent() && include(w.id))
      emit(w.id, [{x: w.x, y: w.y}, {x: w.endX(), y: w.endY()}]);
  }

  /** Reflect first, then rotate counterclockwise about the bounds centre.
      Round the translation once to keep whole millimetres and rigid distances. */
  public function point(x:Float, y:Float, owner:String = ""):PlanPoint {
    final shift = shifts.get(owner);
    final dx = this.dx + (shift?.x ?? 0);
    final dy = this.dy + (shift?.y ?? 0);
    final u = mirror == "x" ? left + right - x : x;
    final v = mirror == "y" ? bottom + top - y : y;
    final cx = (left + right) / 2, cy = (bottom + top) / 2;
    return switch turns {
      case 1: {x: Math.fround(cx + cy) - v + dx, y: Math.fround(cy - cx) + u + dy};
      case 2: {x: left + right - u + dx, y: bottom + top - v + dy};
      case 3: {x: Math.fround(cx - cy) + v + dx, y: Math.fround(cy + cx) - u + dy};
      default: {x: u + dx, y: v + dy};
    };
  }

  function origin(p:bimkit.core.FootprintPart, owner:String = ""):PlanPoint {
    final a = point(p.x, p.y, owner), b = point(p.east(), p.north(), owner);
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
    for (w in level.walls) if (w.independent() && (w.id == id || w.openings.exists(o -> o.id == id))) return w.id;
    for (r in level.polygons) if (r.id == id
      || r.parts.exists(p -> p.id == id || p.openings.exists(o -> o.id == id))) return r.id;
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
      || w.studOverrides.length > 0)
      return Err("Cannot reorient a wall with cabinet or fabrication details");
    for (o in w.openings) {
      final door = plan.door(o.id);
      if (reverse) {
        put(o.id, "along", (w.length - o.along - o.width) + "mm");
        final hinge = door == null ? o.hinge : door.hinge;
        if (hinge == "start" || hinge == "end") put(o.id, "hinge", quote(hinge == "start" ? "end" : "start"));
      }
      if (door != null && flipSide) {
        put(o.id, "swing", quote(door.swing == "in" ? "out" : "in"));
      }
    }
    return Ok();
  }

  function reserve(block:Block, fresh:Void->String):Void {
    if (block.id != null) copies.set(block.id, fresh());
    for (child in block.children) reserve(child, fresh);
  }

  // Retain authored options and nested features, but allocate occurrence IDs
  // and marks independently. Never bind a copied formula to the original room.
  function clone(block:Block, bytes:Bytes):Result<String, String> {
    final id = block.id ?? "";
    final replacement = copies.get(id);
    var text = block.kind;
    for (label in block.labels) text += " " + quote(label);
    if (replacement != null) text += " #" + replacement;
    text += " {";
    final edits = changes.get(id);
    for (f in block.fields) {
      if (edits != null && edits.exists(f.name)) continue;
      if ((block.kind == "door" || block.kind == "window")
        && ["mark", "tagNumber", "tagX", "tagY"].contains(f.name)) continue;
      if (block.kind == "space" && f.name == "number") continue;
      switch f.expression {
        case Text(_), Boolean(_), Decimal(_, _), Negative(Decimal(_, _)):
        default: return Err('Cannot copy the formula for #$id.' + f.name);
      }
      text += " " + f.name + " = " + bytes.getString(f.start, f.end - f.start);
    }
    if (edits != null) for (key in edits.keys()) text += " " + key + " = " + edits.get(key);
    for (child in block.children) text += "\n  " + (try clone(child, bytes)).replace("\n", "\n  ");
    return Ok(text + (block.children.length == 0 ? " }" : "\n}"));
  }

  public function apply(plan:Plan):Result<Plan, String> {
    final doc = plan.binding.document;
    final parent = doc.byId(level.id);
    if (parent == null
      || !plan.levels.exists(l -> l.id == level.id)) return Err("Select objects on the current storey");
    if (ids.length == 0 || paths.length == 0) return Err("Select rooms or standalone walls");
    if (!["", "x", "y"].contains(mirror)) return Err("Unknown mirror axis");
    final orient = turns != 0 || mirror != "";
    final exchange = turns % 2 == 1;
    if (layoutError != "") return Err(layoutError);
    if (alignment != ""
      && !["left", "centreX", "right", "bottom", "centreY", "top", "gapX", "gapY"].contains(alignment))
      return Err("Unknown alignment");
    if (alignment != "" && ids.length < 2) return Err("Select at least two objects to align");
    if (dx == 0 && dy == 0 && !orient && !shifts.keys().hasNext())
      return Err(alignment == "" ? "Drag the selection or enter an offset" : "Selection already aligned");
    final roots:Array<Block> = [];
    final fresh = Authoring.allocator(plan);
    for (id in ids) {
      final block = doc.byId(id);
      if (block == null || !parent.children.contains(block) || roots.contains(block) || ![
        "space",
        "polygonRoom",
        "partition"
      ].contains(block.kind))
        return Err("Select explicit rooms or standalone walls on this storey");
      roots.push(block);
      if (copy) reserve(block, fresh);
    }
    for (s in level.spaces) if (ids.contains(s.id)) {
      final primary = s.parts[0];
      for (p in s.parts) {
        final at = origin(p, s.id);
        position(p.id, at.x, at.y);
        if (copy || exchange) {
          put(p.id, "width", (exchange ? p.depth : p.width) + "mm");
          put(p.id, "depth", (exchange ? p.width : p.depth) + "mm");
        }
      }
      if (orient) for (item in s.furniture) {
        final b = item.bounds;
        final base = origin(primary), at = origin(b);
        position(b.id, at.x - base.x, at.y - base.y);
        if (exchange) {
          put(b.id, "width", b.depth + "mm");
          put(b.id, "depth", b.width + "mm");
        }
      }
    }
    for (room in level.polygons) if (ids.contains(room.id)) for (p in room.corners) {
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
    for (spec in plan.binding.value.level) if (spec.header.id == level.id) for (p in spec.partition) {
      final id = try Plan.identity(p.header);
      if (!ids.contains(id)) continue;
      final a = point(p.startX.amount, p.startY.amount, id), b = point(p.endX.amount, p.endY.amount, id);
      put(id, "startX", a.x + "mm");
      put(id, "endX", b.x + "mm");
      put(id, "startY", a.y + "mm");
      put(id, "endY", b.y + "mm");
      final w = level.walls.find(w -> w.id == id);
      if (orient && w != null) try orientWall(plan, w, reversed(!w.vertical));
    }
    for (w in plan.binding.value.wall) {
      if (!ids.contains(w.owner) && !ids.contains(w.neighbor)) continue;
      if (w.neighbor != "" && (!ids.contains(w.owner) || !ids.contains(w.neighbor)))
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
      final swap = w.neighbor != "" && (side == "west" || side == "south");
      if (copy || swap) {
        final owner = swap ? w.neighbor : w.owner, other = swap ? w.owner : w.neighbor;
        put(id, "owner", quote(copies.get(owner) ?? owner));
        if (other != "") put(id, "neighbor", quote(copies.get(other) ?? other));
      }
      if (copy && w.span != "") put(id, "span", quote(WallIdentity.remap(w.span, copies)));
      if (!orient) continue;
      if (w.span != "") return Err("Cannot reorient a wall with a partial span override");
      final target = swap ? (side == "west" ? "east" : "north") : side;
      if (target != w.face) put(id, "face", quote(target));
      final resolved = level.walls.find(item -> item.id == id);
      if (resolved != null) {
        try orientWall(plan, resolved, swap);
        if (reversed(vertical)) for (deck in w.deck) put(try Plan.identity(deck.header), "along",
          (resolved.length - deck.along.amount - deck.width.amount) + "mm");
      }
    }
    if (copy) {
      final bytes = Bytes.ofString(doc.source);
      final inserts:Array<StructureEdit> = [];
      for (block in roots) inserts.push(Insert(block.kind == "wall" ? doc.roots[0] : parent, try clone(block, bytes)));
      return OpeningMarks.preserve(plan, try Plan.resolve(try plan.binding.restructure(inserts)));
    }
    // Change all authored literals together, preserving expressions and comments.
    // Re-evaluate driven room coordinates before accepting the rigid motion.
    final literals:Array<{field:std.document.Field, text:String}> = [];
    final missing:Array<{id:String, key:String, text:String}> = [];
    for (id in changes.keys()) {
      final edits = changes.get(id), block = doc.byId(id);
      if (block == null || edits == null) return Err('Missing #$id');
      for (key in edits.keys()) {
        final field = block.field(key);
        final text = edits.get(key) ?? "";
        if (field == null) {
          if ((key != "x" && key != "y") || text != "0mm") missing.push({id: id, key: key, text: text});
          continue;
        }
        switch field.expression {
          case Text(_), Decimal(_, _), Negative(Decimal(_, _)): literals.push({field: field, text: text});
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
    final result = try Plan.load(next.source);
    final after = result.levels.find(l -> l.id == level.id);
    if (after == null) return Err("Missing transformed level");
    for (room in level.spaces) if (!plan.followsWalls(room.id)) {
      final updated = after.spaces.find(s -> s.id == room.id);
      if (updated == null) return Err("Missing transformed room");
      final selected = ids.contains(room.id);
      for (p in room.parts) {
        final q = updated.parts.find(part -> part.id == p.id);
        final at = selected ? origin(p, room.id) : {x: p.x * 1.0, y: p.y * 1.0};
        final rotate = selected && exchange;
        if (q == null || q.x != at.x || q.y != at.y || q.width != (rotate ? p.depth : p.width)
          || q.depth != (rotate ? p.width : p.depth))
          return Err("Check the placement formulas for " + room.label + " or select the linked rooms together");
      }
    }
    return OpeningMarks.preserve(plan, result);
  }
}
