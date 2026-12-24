package archkit;

import archkit.BuildingInput.ServicePointInput;
import bimkit.core.PolygonRoom;
import bimkit.core.Storey;
import std.schema.Quantity;
import std.text.Format;

struct ServicePoint {
  public final device:String;
  public final circuit:String;
  public final label:String;
  public final id:String;
  public final level:String;
  public final fixture:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  /** The device in whose box this one is wired. Without it, the cable runs unbroken to the board or cabinet. */
  public final joint:String;
}

/** Coordination envelopes. A segment never authorizes a machining operation. */
struct ServiceSegment {
  public final id:String;
  public final label:String;
  public final system:String;
  public final diameter:Int;
  public final index:Int;
  public final a:ServicePoint;
  public final b:ServicePoint;

  public function length():Float {
    final x = b.x - a.x, y = b.y - a.y, z = b.z - a.z;
    return Math.sqrt(x * x + y * y + z * z);
  }

  public function vertical():Bool return a.x == b.x && a.y == b.y;

  public function visible(group:String):Bool
    return group == "all" || group == system || group == "waste-extract" && (system == "waste" || system == "extract")
      || group == "water" && (system == "hot" || system == "cold");

  /** The colour of the system, as 0xRRGGBB. */
  public function color():Int return switch system {
    case "electrical": 0x6534a0;
    case "telecom": 0x8a6400;
    case "cold": 0x1167ae;
    case "hot": 0xc73d26;
    case "waste": 0x784327;
    case "rain": 0x3b6f8f;
    default: 0x008471;
  }

  public function ink():String return "#" + Format.hex(color(), 6).toLowerCase();
}

/** Every service point and run of a plan, in the order of the file. */
struct ServiceRoutes {
  public final points:Array<ServicePoint>;
  public final segments:Array<ServiceSegment>;

  /** A segment at the point, or null for a point without a run. All the runs at one point have the same system. */
  public function at(point:ServicePoint):Null<ServiceSegment>
    return segments.find(s -> s.a.id == point.id || s.b.id == point.id);
}

/**
 * Finds where the service points are. A point stands on the plan grid, at a fixture, on a wall, in a space, or at a distance
 * from another point. All but the first follow what they refer to.
 */
private class ServicePoints {
  final plan:Plan;
  final inputs:Map<String, ServicePointInput> = [];
  final found:Map<String, ServicePoint> = [];
  final open:Array<String> = [];

  public function new(plan:Plan) this.plan = plan;

  public function resolve():Result<Map<String, ServicePoint>, String> {
    final points = plan.binding.value.servicePoint;
    for (p in points) inputs.set(try Plan.identity(p.header), p);
    for (p in points) _ = try point(try Plan.identity(p.header));
    return Ok(found);
  }

  function point(id:String):Result<ServicePoint, String> {
    final known = found.get(id);
    if (known != null) return Ok(known);
    final p = inputs.get(id);
    if (p == null) return Err('Unknown service point #$id');
    if (open.contains(id)) return Err('Service point #$id follows itself');
    open.push(id);
    try check(p, id);
    final from = p.from, wall = p.wall, space = p.space;
    final result = try (from != null ? offset(p, id, from) : wall != null ? onWall(p, id, wall) : space != null
      ? inSpace(p, id, space) : onGrid(p, id));
    if (p.level != null && p.level != result.level)
      return Err('Service point #$id is on level #${result.level}, not #${p.level}');
    _ = open.pop();
    found.set(id, result);
    return Ok(result);
  }

  /** Each way to place a point has its own fields. One that would have no effect is an error. */
  static function check(p:ServicePointInput, id:String):Result<Void, String> {
    // With a wall, the space only names the side.
    final anchors = [p.fixture, p.from, p.wall ?? p.space].filter(key -> key != null);
    if (anchors.length > 1) return Err('Service point #$id has more than one anchor');
    function only(names:Array<String>, fields:Array<Null<Quantity>>, allowed:Bool, needs:String):Result<Void, String> {
      if (!allowed) for (i in 0...fields.length) if (fields[i] != null)
        return Err('${names[i]} on service point #$id needs $needs');
      return Ok();
    }
    final grid = p.from == null && p.wall == null && p.space == null;
    try only(["along", "offset"], [p.along, p.offset], p.wall != null, "a wall");
    try only(["dx", "dy", "dz"], [p.dx, p.dy, p.dz], p.from != null, "from");
    try only(["z"], [p.z], grid, "the level. Use height, drop or dz");
    try only(["height"], [p.height], p.wall != null || p.space != null, "a wall or space");
    try only(["drop"], [p.drop], p.from == null, "a level, wall or space");
    if ((p.wall != null || p.from != null) && (p.x.amount != 0 || p.y.amount != 0))
      return Err('x and y on service point #$id need a level, fixture or space');
    final heights = [p.z, p.height, p.drop].count(value -> value != null);
    if (p.from == null && heights != 1)
      return Err('Service point #$id needs one of ${grid ? "z" : "height"} and drop');
    return Ok();
  }

  static function length(value:Null<Quantity>, id:String):Result<Int, String>
    return value == null ? Ok(0) : Plan.mm(value, id);

  function placed(p:ServicePointInput, id:String, level:String, x:Float, y:Float, z:Float):ServicePoint
    return new ServicePoint(p.device, p.circuit, p.header.labels[0], id, level, p.fixture ?? "", x, y, z,
      p.joint ?? "");

  /** The height of a point: up from its storey, or down from what is above `x` and `y`. */
  function elevation(p:ServicePointInput, id:String, level:Storey, x:Float, y:Float):Result<Float, String> {
    final drop = p.drop;
    if (drop != null) return Ok(soffit(level, x, y) - (try Plan.mm(drop, id)));
    return Ok(level.elevation * 1.0 + (try length(p.z ?? p.height, id)));
  }

  function onGrid(p:ServicePointInput, id:String):Result<ServicePoint, String> {
    final level = plan.levels.find(l -> l.id == p.level);
    if (level == null) return Err('Unknown level for service point #$id');
    var x:Float = try Plan.mm(p.x, id), y:Float = try Plan.mm(p.y, id);
    if (p.fixture != null) {
      final items =
        [for (room in level.spaces) for (item in room.furniture) if (item.bounds.id == p.fixture) item.bounds];
      if (items.length != 1) return Err('Unknown fixture #${p.fixture} for service point #$id');
      final b = items[0];
      x += b.x + b.width / 2;
      y += b.y + b.depth / 2;
    }
    return Ok(placed(p, id, level.id, x, y, try elevation(p, id, level, x, y)));
  }

  function offset(p:ServicePointInput, id:String, from:String):Result<ServicePoint, String> {
    final origin = try point(from);
    return Ok(placed(p, id, origin.level, origin.x + (try length(p.dx, id)), origin.y + (try length(p.dy, id)),
      origin.z + (try length(p.dz, id))));
  }

  function inSpace(p:ServicePointInput, id:String, space:String):Result<ServicePoint, String> {
    for (level in plan.levels) for (room in level.spaces) if (room.id == space) {
      // Like furniture, a point is measured from the corner of the primary rectangle.
      final x = room.parts[0].x * 1.0 + (try Plan.mm(p.x, id)), y = room.parts[0].y * 1.0 + (try Plan.mm(p.y, id));
      return Ok(placed(p, id, level.id, x, y, try elevation(p, id, level, x, y)));
    }
    for (level in plan.levels) for (room in level.polygons) if (room.id == space) {
      // The corner of the box around the room, which is the corner of the room itself when it is a rectangle.
      final west = room.corners.fold(Math.POSITIVE_INFINITY, (low, corner) -> Math.min(low, corner.x));
      final south = room.corners.fold(Math.POSITIVE_INFINITY, (low, corner) -> Math.min(low, corner.y));
      final x = west + (try Plan.mm(p.x, id)), y = south + (try Plan.mm(p.y, id));
      // The box is larger than the room. A point can still be in one of its walls.
      if (!PolygonRoom.contains(room.outer, x, y))
        return Err('Service point #$id is outside space #$space. Its x and y are from the south-west corner of the box around the room');
      return Ok(placed(p, id, level.id, x, y, try elevation(p, id, level, x, y)));
    }
    return Err('Unknown space #$space for service point #$id');
  }

  /** The room at a point, up to the centrelines of its walls. */
  static function roomAt(level:Storey, x:Float, y:Float):Null<String>
    return PlanDrawing.room(level, x, y)?.id ?? level.polygons.find(r -> PolygonRoom.contains(r.corners, x, y))?.id;

  function onWall(p:ServicePointInput, id:String, wall:String):Result<ServicePoint, String> {
    final along = try length(p.along, id), offset = try length(p.offset, id);
    for (level in plan.levels) {
      final face = face(level, wall);
      if (face == null) continue;
      if (along < 0 || along > face.length) return Err('Service point #$id is beyond the end of wall #$wall');
      var side = face.side;
      if (p.space != null) {
        final sides = [1, -1].filter(s -> {
          final q = face.at(along, s, 1);
          return roomAt(level, q.x, q.y) == p.space;
        });
        if (sides.length != 1) return Err('Wall #$wall has no face to space #${p.space} at service point #$id');
        side = sides[0];
      }
      final q = face.at(along, side, offset);
      // On the face itself, the ceiling is the one of the room in front.
      final probe = offset == 0 ? face.at(along, side, 1) : q;
      return Ok(placed(p, id, level.id, q.x, q.y, try elevation(p, id, level, probe.x, probe.y)));
    }
    return Err('Unknown wall #$wall for service point #$id');
  }

  function face(level:Storey, id:String):Null<WallFace> {
    final wall = level.walls.find(w -> w.id == id || plan.wallBlock(w.id)?.id == id);
    if (wall != null) {
      // Without a room to choose, the face is the one to the owner, or the interior one of an independent wall.
      final positive = wall.owner == "" ? !wall.exteriorPositive : wall.face == "east" || wall.face == "south";
      return new WallFace(wall.x, wall.y, wall.vertical ? 0 : 1, wall.vertical ? 1 : 0, wall.length,
        wall.faceDepth(true), wall.faceDepth(false), positive ? 1 : -1);
    }
    for (room in level.polygons) for (part in room.parts) if (!part.floor && part.start.id == id)
      return new WallFace(part.start.x, part.start.y, part.ux(), part.uy(), part.length(), part.depth / 2,
      part.depth / 2, PolygonRoom.area(room.corners) > 0 ? 1 : -1);
    return null;
  }

  /** The lowest flat ceiling or beam above a point of a storey. */
  function soffit(level:Storey, x:Float, y:Float):Float {
    var z = level.elevation * 1.0 + level.clearHeight;
    for (panel in level.ceilings) {
      final p = panel.part;
      if (x >= p.x && x <= p.east() && y >= p.y && y <= p.north())
        z = Math.min(z, panel.base(level.elevation) - (panel.ceiling?.board() ?? 0));
    }
    final rooms = [for (s in level.spaces) s.id].concat([for (r in level.polygons) r.id]);
    for (room in rooms) for (part in plan.building.roomCeilings.get(room) ?? [])
      if (PolygonRoom.contains(part.path, x, y)) z = Math.min(z, part.bottom);
    for (beam in plan.building.beams) if (beam.spec.level == level.id && x >= beam.left && x <= beam.left + beam.sizeX()
      && y >= beam.south && y <= beam.south + beam.sizeY()) z = Math.min(z, beam.bottom);
    return z;
  }
}

/** A straight wall from its start, with its two faces. The positive one is on the left. */
private struct WallFace {
  public final x:Float;
  public final y:Float;
  public final ux:Float;
  public final uy:Float;
  public final length:Float;
  public final positive:Float;
  public final negative:Float;
  /** The face that offsets are measured from by default, 1 or -1. */
  public final side:Int;

  public function at(along:Float, side:Int, offset:Float):{x:Float, y:Float} {
    final v = side > 0 ? positive + offset : -negative - offset;
    return {x: x + ux * along - uy * v, y: y + uy * along + ux * v};
  }
}

class ServiceLayout {
  public static function resolve(plan:Plan):Result<Array<ServiceSegment>, String>
    return routes(plan).map(found -> found.segments);

  /** The runs with every point, also the ones that no run uses yet. */
  public static function routes(plan:Plan):Result<ServiceRoutes, String> {
    final input = plan.binding.value;
    final points = try new ServicePoints(plan).resolve();
    final result:Array<ServiceSegment> = [];
    final systems:Map<String, String> = [];
    final edges:Map<String, Bool> = [];
    for (run in input.serviceRun) {
      final id = try Plan.identity(run.header);
      final diameter = try Plan.mm(run.diameter, id, true);
      if (run.path.length < 2) return Err('Service run #$id needs two or more points');
      var prior:Null<ServicePoint> = null;
      for (i in 0...run.path.length) {
        final key = run.path[i], p = points.get(key);
        if (p == null) return Err('Unknown service point #$key on #$id');
        if (systems.exists(key)
          && systems.get(key) != run.system) return Err('Different systems share service point #$key');
        systems.set(key, run.system);
        if (prior != null) {
          final edge = prior.id < key ? prior.id + "/" + key : key + "/" + prior.id;
          if (edges.exists(edge)) return Err('Repeated service segment on #$id');
          edges.set(edge, true);
          final segment = new ServiceSegment(id, run.header.labels[0], run.system, diameter, i, prior, p);
          if (p.level != prior.level || segment.length() == 0) return Err('Invalid service span on #$id');
          if ((run.system == "waste" || run.system == "rain") && p.z >= prior.z)
            return Err('${run.system == "waste" ? "Waste" : "Rain"} run #$id must descend towards its outlet');
          result.push(segment);
        }
        prior = p;
      }
    }
    _ = try ElectricalLayout.validate(points, systems, result);
    try boxes(plan, points);
    final placed:Array<ServicePoint> = [];
    for (p in input.servicePoint) {
      final point = points.get(p.header.id ?? "");
      if (point != null) placed.push(point);
    }
    return Ok(new ServiceRoutes(placed, result));
  }

  /** A box belongs to the board or cabinet inside it. */
  static function boxes(plan:Plan, points:Map<String, ServicePoint>):Result<Void, String> {
    for (box in plan.building.serviceBoxes) {
      final wanted = box.spaces > 0 ? "board" : "cabinet";
      final held = [for (p in points) if (p.level == box.level && box.holds(p.x, p.y, p.z)
        && p.device == wanted) p];
      if (held.length != 1) return Err('Service box #${box.id} must hold the $wanted');
    }
    return Ok();
  }

  /** Whether a run lies inside a hollow skirting, which then replaces its conduit. */
  public static function inSkirting(building:bimkit.core.Building, s:ServiceSegment):Bool {
    if (s.a.z != s.b.z) return false;
    final hollow = [for (parts in building.skirtings) for (p in parts) if (p.depth >= s.diameter && s.a.z > p.bottom
      && s.a.z < p.bottom + p.height) p];
    final steps = Math.ceil(s.length() / 50);
    for (i in 0...steps + 1) {
      final x = s.a.x + (s.b.x - s.a.x) * i / steps, y = s.a.y + (s.b.y - s.a.y) * i / steps;
      if (!hollow.exists(p -> PolygonRoom.contains(p.path, x, y))) return false;
    }
    return true;
  }

  /** The segments of a plan already accepted by `resolve`, so a failure here is a bug. */
  internal static function segments(plan:Plan):Array<ServiceSegment> return switch resolve(plan) {
    case Ok(found): found;
    case Err(error): throw new Exception('Invalid services in a resolved plan: $error');
  };

  public static function csv(plan:Plan):String {
    final rows =
      ["run,segment,name,system,diameter_mm,level,start,end,start_fixture,end_fixture,x1_mm,y1_mm,z1_mm,x2_mm,y2_mm,z2_mm,length_mm"];
    final text = QuantityExport.field;
    for (r in segments(plan)) {
      final a = r.a, b = r.b;
      final fields = [
        text(r.id),
        '${r.index}',
        text(r.label),
        text(r.system),
        '${r.diameter}',
        text(a.level),
        text(a.id),
        text(b.id),
        text(a.fixture),
        text(b.fixture)
      ];
      for (v in [a.x, a.y, a.z, b.x, b.y, b.z, r.length()]) fields.push('${v}');
      rows.push(fields.join(","));
    }
    return rows.join("\r\n") + "\r\n";
  }
}
