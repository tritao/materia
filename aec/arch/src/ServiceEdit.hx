package materia.arch;

import materia.arch.ServiceLayout.ResolvedServicePoint;
import materia.arch.ServiceLayout.ServicePoint;
import materia.bim.core.Storey;
import std.document.Block;
import std.document.StructureEdit;
import std.expression.Value;
import std.json.Json;
import std.schema.Binding;

private typedef Shift = {
  final name:String;
  final delta:Float;
}

/** Where the items and the commas of a path are in its text, as byte offsets. Comma `i` follows item `i`. */
private typedef PathLayout = {
  final starts:Array<Int>;
  final ends:Array<Int>;
  final commas:Array<Int>;
}

/** A corner of a new route: a point that is already in the plan, or a new one at a height above the storey. */
private typedef Corner = {
  final x:Int;
  final y:Int;
  final joined:Null<ServicePoint>;
}

/**
 * Edits service points and runs as authored HXON. Every edit returns a plan that `ServiceLayout` accepts, or the reason
 * that it does not. Heights are in millimetres above the floor of the storey.
 */
class ServiceEdit {
  /** The fall of a new drain, as a fraction of its length in plan. */
  static inline final FALL = 0.01;

  /** The usual outside diameter of a new pipe, duct or conduit. */
  public static function defaultDiameterMm(system:String):Int return switch system {
    case "waste": 110;
    case "extract": 125;
    case "refrigerant": 16;
    case "rain": 75;
    default: 20;
  }

  /** Whether water runs down the system by itself, so each point must be lower than the one before. */
  public static function falls(system:String):Bool return switch system {
    case "waste" | "rain" | "condensate": true;
    default: false;
  }

  /** The device that feeds every route of the system, or an empty text when the system needs none. */
  public static function source(system:String):String return switch system {
    case "electrical": "board";
    case "telecom": "cabinet";
    default: "";
  }

  /** The device that ends a new route: a spare box until it has a circuit, or a data outlet. */
  static function terminal(system:String):String return switch system {
    case "electrical": "spare";
    case "telecom": "outlet";
    default: "";
  }

  static function systemName(system:String):String return switch system {
    case "cold": "Cold water";
    case "hot": "Hot water";
    case "waste": "Waste";
    case "extract": "Extract";
    case "refrigerant": "Refrigerant";
    case "condensate": "Condensate";
    case "electrical": "Electrical";
    case "telecom": "Telecom";
    case "rain": "Rainwater";
    default: "Service";
  }

  public static function addPoint(plan:Plan, levelId:String, xMm:Int, yMm:Int, zMm:Int,
      ?label:String):Result<{
        plan:Plan,
        id:String
      }, String> {
    _ = try storey(plan, levelId);
    final id = Authoring.allocator(plan)();
    final text = pointText(id, name(label, "Service point"), levelId, xMm, yMm, zMm);
    return Ok({plan: try insert(plan, [text]), id: id});
  }

  /**
   * Moves a point to a place on the plan grid, and to a height when `zMm` is given. A point at a fixture, in a space or
   * at a distance from another point keeps following it. A point on a wall slides along that wall.
   */
  public static function movePoint(plan:Plan, pointId:String, xMm:Int, yMm:Int, ?zMm:Int):Result<Plan, String> {
    final block = plan.binding.document.byId(pointId);
    if (block == null || block.kind != "servicePoint") return Err("Select a service point");
    final resolved = (try ServiceLayout.authoredPoints(plan)).find(p -> p.point.id == pointId);
    if (resolved == null) return Err("Select a service point");
    final at = resolved.point;
    final shifts:Array<Shift> = [];
    if (onWall(block, resolved)) {
      final wall = plan.levels.find(l -> l.id == at.level)?.walls?.find(w -> w.id == resolved.wallId);
      if (wall == null) return Err("Change the place of this point on its wall in the Inspector");
      final along = wall.vertical ? yMm - at.y : xMm - at.x;
      if (block.field("fromEnd") == null) shifts.push({name: "along", delta: along});
      else shifts.push({name: "fromEnd", delta: -along});
    } else {
      final relative = block.field("from") != null;
      shifts.push({name: relative ? "dx" : "x", delta: xMm - at.x});
      shifts.push({name: relative ? "dy" : "y", delta: yMm - at.y});
    }
    if (zMm != null) {
      final level = try storey(plan, at.level);
      final rise = level.elevation * 1.0 + zMm - at.z;
      if (block.field("drop") != null) shifts.push({name: "drop", delta: -rise});
      else shifts.push({name: ["z", "height"].find(key -> block.field(key) != null) ?? "dz", delta: rise});
    }
    return shift(plan, pointId, shifts);
  }

  static function onWall(block:Block, point:ResolvedServicePoint):Bool
    return point.wallId != null || block.field("wall") != null || block.field("face") != null
      || block.field("along") != null || block.field("fromEnd") != null;

  /** Adds each distance to its length field. A field that is not there yet starts at zero. */
  static function shift(plan:Plan, id:String, shifts:Array<Shift>):Result<Plan, String> {
    var binding = plan.binding;
    final moved = shifts.filter(s -> Math.fround(s.delta) != 0);
    if (moved.length == 0) return Ok(plan);
    for (s in moved) {
      final block = try blockOf(binding, id);
      final field = block.field(s.name);
      if (field == null) {
        binding = try setText(binding, block, s.name, "0mm");
      }
      else {
        switch field.expression {
          case Decimal(_, _), Negative(Decimal(_, _)):
          default: return Err("Edit the formula in Source");
        }
      }
    }
    // One edit for all the fields, since the point can be invalid between two of them.
    final block = try blockOf(binding, id);
    final edits:Array<{field:std.document.Field, value:Value}> = [];
    for (s in moved) {
      final field = block.field(s.name);
      if (field == null) return Err('Missing ${s.name} on service point #$id');
      final before = try literal(field);
      edits.push({field: field, value: Number(Math.fround(before + s.delta), "length")});
    }
    return plan.edited(try binding.edit(edits));
  }

  /** The millimetres of a length that is a literal, such as `-1.2m`. */
  static function literal(field:std.document.Field):Result<Float, String> {
    function read(spelling:String, suffix:String):Result<Float, String> {
      final amount = try Float.parse(spelling).mapErr(_ -> 'Invalid ${field.name}');
      return switch suffix {
        case "mm": Ok(amount);
        case "cm": Ok(amount * 10);
        case "m": Ok(amount * 1000);
        default: Err('Invalid unit of ${field.name}');
      };
    }
    return switch field.expression {
      case Decimal(spelling, suffix): read(spelling, suffix);
      case Negative(Decimal(spelling, suffix)): read(spelling, suffix).map(amount -> -amount);
      default: Err("Edit the formula in Source");
    };
  }

  /** Connects points that are already in the plan, from the source or the highest one to the last. */
  public static function addRun(plan:Plan, system:String, diameterMm:Int, pathPointIds:Array<String>,
      ?label:String):Result<{
        plan:Plan,
        id:String
      }, String> {
    if (diameterMm <= 0) return Err("Enter a positive diameter in mm");
    if (pathPointIds.length < 2) return Err("Choose two or more points");
    for (id in pathPointIds) {
      if (plan.binding.document.byId(id)?.kind != "servicePoint") return Err('Unknown service point #$id');
    }
    final id = Authoring.allocator(plan)();
    final text = runText(id, name(label, systemName(system)), system, diameterMm, pathPointIds);
    return Ok({plan: try insert(plan, [text]), id: id});
  }

  /**
   * Draws a route through `waypoints` in one edit. Its first and last points are those already in the plan when they are
   * at the same place on the storey and can take the system; the others are new, at `zMm`. A drain starts at `zMm` and
   * falls 1 in 100.
   *
   * Power and telecom need a source and a device at each end. A route starts at the board or cabinet of the plan, or at
   * a point that it feeds, and makes one when the plan has none. Its new end is a spare box, or a data outlet.
   *
   * `pointIds` is the whole path, with the points that were already there.
   */
  public static function addPolylineRun(plan:Plan, levelId:String, system:String, diameterMm:Int, zMm:Int,
      waypoints:Array<{x:Int, y:Int}>, ?label:String):Result<{
        plan:Plan,
        runId:String,
        pointIds:Array<String>
      }, String> {
    final level = try storey(plan, levelId);
    if (diameterMm <= 0) return Err("Enter a positive diameter in mm");
    final places:Array<{x:Int, y:Int}> = [];
    for (p in waypoints) {
      final last = places.length == 0 ? null : places[places.length - 1];
      if (last == null || last.x != p.x || last.y != p.y) places.push(p);
    }
    if (places.length < 2) return Err("Choose two or more places for the route");
    final routes = try ServiceLayout.routes(plan);
    final height = level.elevation + zMm;
    final last = places.length - 1;
    final root = source(system);
    final sourced = root == "" || routes.points.exists(p -> p.device == root);
    final corners:Array<Corner> = [for (i in 0...places.length) {
      x: places[i].x,
      y: places[i].y,
      joined: i == last || (i == 0 && sourced) ? existing(routes, levelId, system, places[i], height) : null
    }];
    if (root != "" && sourced && corners[0].joined == null)
      return Err('Start at the $root or at a point that it already feeds');
    final heights = elevations(corners, height, falls(system));
    final next = Authoring.allocator(plan);
    final title = name(label, systemName(system));
    final texts:Array<String> = [];
    final ids:Array<String> = [];
    for (i in 0...corners.length) {
      final corner = corners[i];
      final joined = corner.joined;
      if (joined != null) {
        ids.push(joined.id);
        continue;
      }
      final id = next();
      final device = if (i == 0 && root != "") root else if (i == last) terminal(system) else "";
      texts.push(pointText(id, '$title ${i + 1}', levelId, corner.x, corner.y, heights[i] - level.elevation, device));
      ids.push(id);
    }
    final runId = next();
    texts.push(runText(runId, title, system, diameterMm, ids));
    return Ok({plan: try insert(plan, texts), runId: runId, pointIds: ids});
  }

  /** The point of a storey at a place that a route of `system` can start or end at. A riser gives the nearest one. */
  static function existing(routes:ServiceLayout.ServiceRoutes, levelId:String, system:String, place:{x:Int, y:Int},
      height:Int):Null<ServicePoint> {
    var best:Null<ServicePoint> = null;
    for (p in routes.points) {
      if (p.level != levelId || Math.round(p.x) != place.x || Math.round(p.y) != place.y) continue;
      final used = routes.at(p);
      if (used != null && used.system != system) continue;
      if (best == null || Math.abs(p.z - height) < Math.abs(best.z - height)) best = p;
    }
    return best;
  }

  /** Building heights of the corners. A drain falls evenly, at least 1 mm to each corner. */
  static function elevations(corners:Array<Corner>, height:Int, falling:Bool):Array<Int> {
    final heights = [for (c in corners) Math.round(c.joined?.z ?? height * 1.0)];
    if (!falling) return heights;
    final along = [0.0];
    for (i in 1...corners.length) {
      final dx = corners[i].x * 1.0 - corners[i - 1].x;
      final dy = corners[i].y * 1.0 - corners[i - 1].y;
      along.push(along[i - 1] + Math.sqrt(dx * dx + dy * dy));
    }
    final last = corners.length - 1;
    final total = along[last];
    final drop = corners[last].joined == null ? total * FALL : heights[0] * 1.0 - heights[last];
    for (i in 1...corners.length) {
      if (corners[i].joined == null)
        heights[i] = Math.round(heights[0] - drop * along[i] / total).min(heights[i - 1] - 1);
    }
    return heights;
  }

  /**
   * Bends a run at a new point between `path[afterIndex]` and the next one. The point takes the height of the run where
   * it is.
   */
  public static function insertWaypoint(plan:Plan, runId:String, afterIndex:Int, xMm:Int,
      yMm:Int):Result<{
        plan:Plan,
        pointId:String
      }, String> {
    final run = plan.binding.value.serviceRun.find(r -> r.header.id == runId);
    if (run == null) return Err("Select a service run");
    if (afterIndex < 0 || afterIndex + 1 >= run.path.length) return Err("Choose a segment of the run");
    final points = (try ServiceLayout.routes(plan)).points;
    final a = points.find(p -> p.id == run.path[afterIndex]);
    final b = points.find(p -> p.id == run.path[afterIndex + 1]);
    if (a == null || b == null) return Err("Choose a segment of the run");
    final level = try storey(plan, a.level);
    final before = distance(a, xMm, yMm);
    final whole = before + distance(b, xMm, yMm);
    var z = Math.round(a.z + (b.z - a.z) * (whole == 0 ? 0.5 : before / whole));
    if (falls(run.system)) {
      if (a.z - b.z < 2) return Err("This drain falls too little here for another point");
      z = z.clamp(Math.floor(b.z) + 1, Math.ceil(a.z) - 1);
    }
    final id = Authoring.allocator(plan)();
    final text = pointText(id, '${run.header.labels[0]} bend', a.level, xMm, yMm, z - level.elevation);
    final added = try plan.binding.restructure([Insert(plan.binding.document.roots[0], text)]);
    final block = try blockOf(added, runId);
    final field = block.field("path");
    if (field == null) return Err("Edit the path in Source");
    final path = try splice(field, afterIndex, id);
    return Ok({plan: try plan.resolveBinding(try setText(added, block, "path", path), plan.idHighWater), pointId: id});
  }

  static function distance(p:ServicePoint, x:Int, y:Int):Float
    return Math.sqrt((p.x - x) * (p.x - x) + (p.y - y) * (p.y - y));

  /** Whether the items of a path are written one by one, each the ID of a point or a reference to it. */
  static function pathItems(field:std.document.Field):Result<std.collections.ReadonlyArray<std.expression.Expression>, String> {
    return switch field.expression {
      case Items(values):
        for (value in values) {
          if (!value.match(Text(_) | Reference(_))) return Err("Edit the formula in Source");
        }
        Ok(values);
      default: Err("Edit the formula in Source");
    };
  }

  /** Finds the items and commas of a path that `pathItems` accepts, past its strings and comments. */
  static function pathLayout(bytes:std.bytes.Bytes):PathLayout {
    final starts:Array<Int> = [];
    final ends:Array<Int> = [];
    final commas:Array<Int> = [];
    var at = 0;
    while (at < bytes.length) {
      final from = at;
      final c = bytes.get(at++);
      final following = at < bytes.length ? bytes.get(at) : -1;
      if (c == '"'.code) {
        while (at < bytes.length && bytes.get(at) != '"'.code) at += bytes.get(at) == "\\".code ? 2 : 1;
        starts.push(from);
        ends.push(++at);
      } else if (c == "#".code) {
        while (at < bytes.length && !endsReference(bytes.get(at))) at++;
        starts.push(from);
        ends.push(at);
      } else if (c == "/".code && following == "/".code) {
        while (at < bytes.length && bytes.get(at) != "\n".code) at++;
      } else if (c == "/".code && following == "*".code) {
        at++;
        while (at + 1 < bytes.length && (bytes.get(at) != "*".code || bytes.get(at + 1) != "/".code)) at++;
        at += 2;
      } else if (c == ",".code) commas.push(from);
    }
    return {starts: starts, ends: ends, commas: commas};
  }

  static function endsReference(c:Int):Bool
    return blank(c) || c == "\n".code || c == ",".code || c == "]".code || c == "/".code;

  static function blank(c:Int):Bool return c == " ".code || c == "\t".code || c == "\r".code;

  /** The text of a path with `id` after an item, so that the other items keep their layout and comments. */
  static function splice(field:std.document.Field, afterIndex:Int, id:String):Result<String, String> {
    final values = try pathItems(field);
    final bytes = std.bytes.Bytes.ofString(field.text());
    final commas = pathLayout(bytes).commas;
    if (afterIndex >= commas.length) return Err("Edit the path in Source");
    final at = commas[afterIndex] + 1;
    final item = values[afterIndex].match(Reference(_)) ? "#" + id : quote(id);
    return Ok(bytes.getString(0, at) + ' $item,' + bytes.getString(at, bytes.length - at));
  }

  /**
   * The text of a path without one item and its comma, so that the other items keep their layout and comments. A line
   * that held only the item goes with it.
   */
  static function cut(text:String, index:Int):Result<String, String> {
    final bytes = std.bytes.Bytes.ofString(text);
    final layout = pathLayout(bytes);
    if (index >= layout.starts.length) return Err("Edit the path in Source");
    var from = layout.starts[index];
    var to = layout.ends[index];
    // The comma after the item goes with it. The last item takes the comma before it.
    final after = index < layout.commas.length;
    final comma = layout.commas[after ? index : index - 1];
    var commaEnd = comma + 1;
    if (after) {
      while (commaEnd < bytes.length && blank(bytes.get(commaEnd))) commaEnd++;
      if (comma == to) to = commaEnd;
    } else {
      while (from > commaEnd && blank(bytes.get(from - 1))) from--;
      if (from == commaEnd) from = comma;
    }
    var first = from;
    while (first > 0 && blank(bytes.get(first - 1))) first--;
    var last = to;
    while (last < bytes.length && blank(bytes.get(last))) last++;
    if (first > 0 && bytes.get(first - 1) == "\n".code && last < bytes.length && bytes.get(last) == "\n".code) {
      from = first;
      to = last + 1;
    }
    var kept = "";
    var start = 0;
    // The comma is a separate piece only when a comment or a line break parts it from the item.
    final separate = comma < from || comma >= to;
    final pieces = [{from: from, to: to}];
    if (separate) pieces.insert(after ? 1 : 0, {from: comma, to: commaEnd});
    for (piece in pieces) {
      kept += bytes.getString(start, piece.from - start);
      start = piece.to;
    }
    return Ok(kept + bytes.getString(start, bytes.length - start));
  }

  /**
   * Takes a point out of the path of a run, which keeps at least two points. The point itself goes in the same edit
   * when no other run, circuit, pipe or point uses it.
   */
  public static function removeWaypoint(plan:Plan, runId:String, pointId:String):Result<Plan, String> {
    final input = plan.binding.value;
    final run = input.serviceRun.find(r -> r.header.id == runId);
    if (run == null) return Err("Select a service run");
    if (!run.path.contains(pointId)) return Err("Select a point of this run");
    if (run.path.count(id -> id != pointId) < 2)
      return Err("A service run needs at least two points; delete the run instead");
    final block = try blockOf(plan.binding, runId);
    final field = block.field("path");
    if (field == null) return Err("Edit the path in Source");
    _ = try pathItems(field);
    var path = field.text();
    // A closed route can pass through the point twice. Later items go first, so earlier ones keep their places.
    var index = run.path.length;
    while (index-- > 0) {
      if (run.path[index] == pointId) path = try cut(path, index);
    }
    var binding = try setText(plan.binding, block, "path", path);
    final shared = input.serviceRun.exists(r -> r.header.id != runId && r.path.contains(pointId));
    if (!shared && dependent(input, pointId) == null) {
      binding = try binding.restructure([Delete(try blockOf(binding, pointId))]);
    }
    return plan.resolveBinding(binding, plan.idHighWater);
  }

  /**
   * Deletes a point. One that a single run passes through leaves its path as with `removeWaypoint`; one that anything
   * else needs stays, with the reason.
   */
  public static function removePointOrWaypoint(plan:Plan, pointId:String):Result<Plan, String> {
    final input = plan.binding.value;
    final runs = input.serviceRun.filter(r -> r.path.contains(pointId));
    if (runs.length == 0) return removePoint(plan, pointId);
    if (runs.length > 1) {
      final names = runs.map(r -> r.header.labels[0]).join(", ");
      return Err('The runs $names pass through this point. Remove all but one of them first');
    }
    final run = runs[0];
    if (run.path.count(id -> id != pointId) < 2)
      return Err('The run ${run.header.labels[0]} needs this point. Remove the run first');
    final reason = dependent(input, pointId);
    if (reason != null) return Err(reason);
    return removeWaypoint(plan, try Plan.identity(run.header), pointId);
  }

  /** Removes a run and leaves its points, which can hold devices and other runs. */
  public static function removeRun(plan:Plan, runId:String):Result<Plan, String>
    return remove(plan, runId, "serviceRun", "Select a service run");

  /** Removes a point that no run, circuit, pipe or other point needs. */
  public static function removePoint(plan:Plan, pointId:String):Result<Plan, String> {
    final input = plan.binding.value;
    for (run in input.serviceRun) {
      if (run.path.contains(pointId))
        return Err('The run ${run.header.labels[0]} passes through this point. Remove the run first');
    }
    final reason = dependent(input, pointId);
    if (reason != null) return Err(reason);
    return remove(plan, pointId, "servicePoint", "Select a service point");
  }

  /** Why a circuit, pipe or other point needs this point, or null when none does. */
  static function dependent(input:BuildingInput, pointId:String):Null<String> {
    final circuits = input.mepCircuit.concat([for (l in input.level) for (c in l.mepCircuit) c]);
    for (c in circuits) {
      if (c.source == pointId || c.targets.contains(pointId))
        return 'The circuit ${c.header.labels[0]} uses this point. Remove the circuit first';
    }
    final pipes = input.mepPipe.concat([for (l in input.level) for (p in l.mepPipe) p]);
    for (p in pipes) {
      if (p.from == pointId || p.to == pointId)
        return 'The pipe ${p.header.labels[0]} uses this point. Remove the pipe first';
    }
    final points = input.servicePoint.concat([for (w in input.wall) for (p in w.servicePoint) p])
      .concat([for (l in input.level) for (s in l.space) for (p in s.servicePoint) p]);
    for (p in points) {
      if (p.from == pointId || p.joint == pointId)
        return 'The point ${p.header.labels[0]} follows this point. Remove it first';
    }
    return null;
  }

  static function remove(plan:Plan, id:String, kind:String, missing:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != kind) return Err(missing);
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]), plan.idHighWater);
  }

  static function storey(plan:Plan, id:String):Result<Storey, String> {
    final level = plan.levels.find(l -> l.id == id);
    return level == null ? Err("Select a storey") : Ok(level);
  }

  static function insert(plan:Plan, texts:Array<String>):Result<Plan, String> {
    final root = plan.binding.document.roots[0];
    return plan.resolveBinding(try plan.binding.restructure([for (text in texts) Insert(root, text)]),
      plan.idHighWater);
  }

  static function blockOf(binding:Binding<BuildingInput>, id:String):Result<Block, String> {
    final block = binding.document.byId(id);
    return block == null ? Err("Select the object again") : Ok(block);
  }

  static function setText(binding:Binding<BuildingInput>, block:Block, field:String,
      text:String):Result<Binding<BuildingInput>, String>
    return switch binding.document.setField(block, field, text) {
      case Ok(next): binding.rebind(next);
      case Err(problem): Err(problem.describe(binding.document.source));
    };

  static function quote(text:String):String return Json.print(Text(text));

  static function name(label:Null<String>, fallback:String):String {
    final typed = label?.trim() ?? "";
    return typed == "" ? fallback : typed;
  }

  static function pointText(id:String, label:String, level:String, x:Int, y:Int, z:Int, device:String = ""):String {
    final kind = device == "" ? "" : '  device = ${quote(device)}\n';
    return 'servicePoint ${quote(label)} #$id {\n$kind  level = ${quote(level)}\n  x = ${x}mm\n  y = ${y}mm\n  z = ${z}mm\n}';
  }

  /** On one line where it fits, as HXON formats it. */
  static function runText(id:String, label:String, system:String, diameter:Int, path:Array<String>):String {
    final header = 'serviceRun ${quote(label)} #$id {';
    final fields = [
      'system = ${quote(system)}',
      'diameter = ${diameter}mm',
      'path = [' + [for (key in path) quote(key)].join(", ") + "]"
    ];
    final line = '$header ${fields.join(" ")} }';
    return line.byteLength() <= 98 ? line : '$header\n  ${fields.join("\n  ")}\n}';
  }
}
