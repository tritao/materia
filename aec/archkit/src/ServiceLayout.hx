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
      || group == "water" && (system == "hot" || system == "cold")
      || group == "air-conditioning" && (system == "refrigerant" || system == "condensate");

  /** The colour of the system, as 0xRRGGBB. */
  public function color():Int return switch system {
    case "electrical": 0x6534a0;
    case "telecom": 0x8a6400;
    case "cold": 0x1167ae;
    case "hot": 0xc73d26;
    case "waste": 0x784327;
    case "rain": 0x3b6f8f;
    case "refrigerant": 0xb0489a;
    case "condensate": 0x2f8fa8;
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

private typedef OwnedPoint = {
  final input:ServicePointInput;
  final parentLevel:Null<String>;
  final parentSpace:Null<String>;
  final parentWall:Null<String>;
}

/**
 * Finds where the service points are. A point stands on the plan grid, at a fixture, on a wall, in a space, or at a distance
 * from another point. All but the first follow what they refer to.
 */
private class ServicePoints {
  final plan:Plan;
  final inputs:Map<String, OwnedPoint> = [];
  final order:Array<String> = [];
  final found:Map<String, ServicePoint> = [];
  final open:Array<String> = [];
  /** What is above each point, which is the ceiling of the room in front for a point inside a wall. */
  final overhead:Map<String, Float> = [];

  public function new(plan:Plan) this.plan = plan;

  public function resolve():Result<{byId:Map<String, ServicePoint>, order:Array<String>}, String> {
    final value = plan.binding.value;
    function register(p:ServicePointInput, parentLevel:Null<String>, parentSpace:Null<String>,
        parentWall:Null<String>):Result<Void, String> {
      final id = try Plan.identity(p.header);
      inputs.set(id, {input: p, parentLevel: parentLevel, parentSpace: parentSpace, parentWall: parentWall});
      order.push(id);
      return Ok();
    }
    for (p in value.servicePoint) try register(p, null, null, null);
    for (w in value.wall) {
      final wId = try Plan.identity(w.header);
      final physical = w.span != "" ? WallIdentity.generated(w.owner, w.face, w.neighbor ?? "", w.span) : wId;
      for (p in w.servicePoint) try register(p, null, null, physical);
    }
    for (l in value.level) {
      final lId = try Plan.identity(l.header);
      for (s in l.space) {
        final sId = try Plan.identity(s.header);
        for (p in s.servicePoint) try register(p, lId, sId, null);
      }
    }
    for (id in order) _ = try point(id);
    return Ok({byId: found, order: order});
  }

  function point(id:String):Result<ServicePoint, String> {
    final known = found.get(id);
    if (known != null) return Ok(known);
    final owned = inputs.get(id);
    if (owned == null) return Err('Unknown service point #$id');
    final p = owned.input;
    if (open.contains(id)) return Err('Service point #$id follows itself');
    open.push(id);
    if (owned.parentWall != null && p.wall != null && p.wall != owned.parentWall)
      return Err('Service point #$id wall conflicts with its parent wall #${owned.parentWall}');
    if (owned.parentSpace != null && p.space != null && p.space != owned.parentSpace)
      return Err('Service point #$id space conflicts with its parent space #${owned.parentSpace}');
    if (owned.parentLevel != null && p.level != null && p.level != owned.parentLevel)
      return Err('Service point #$id level conflicts with its parent level #${owned.parentLevel}');
    final effLevel = p.level ?? owned.parentLevel;
    final effWall = p.wall ?? owned.parentWall;
    final effSpace = p.space ?? (p.from == null && p.fixture == null ? owned.parentSpace : null);
    try check(p, id, effWall, effSpace);
    final from = p.from;
    final result = try (from != null ? offset(p, id, from)
      : p.face != "" ? onSpaceFace(p, id, effSpace ?? "")
      : effWall != null ? onWall(p, id, effWall, effSpace)
      : effSpace != null ? inSpace(p, id, effSpace)
      : onGrid(p, id, effLevel));
    if (effLevel != null && effLevel != result.level)
      return Err('Service point #$id is on level #${result.level}, not #$effLevel');
    _ = open.pop();
    found.set(id, result);
    return Ok(result);
  }

  /** Each way to place a point has its own fields. One that would have no effect is an error. */
  static function check(p:ServicePointInput, id:String, effWall:Null<String>,
      effSpace:Null<String>):Result<Void, String> {
    final onFace = p.face != "";
    if (onFace && (effWall != null || p.from != null || p.fixture != null || effSpace == null))
      return Err('face on service point #$id requires a space without wall, from or fixture');
    // With a wall, the space only names the side.
    final anchors = [p.fixture, p.from, effWall ?? effSpace].filter(key -> key != null);
    if (anchors.length > 1) return Err('Service point #$id has more than one anchor');
    function only(names:Array<String>, fields:Array<Null<Quantity>>, allowed:Bool, needs:String):Result<Void, String> {
      if (!allowed) for (i in 0...fields.length) if (fields[i] != null)
        return Err('${names[i]} on service point #$id needs $needs');
      return Ok();
    }
    final hasWall = effWall != null || onFace;
    final grid = p.from == null && !hasWall && effSpace == null;
    try only(["along", "fromEnd", "offset"], [p.along, p.fromEnd, p.offset], hasWall, "a wall");
    if (p.along != null && p.fromEnd != null) return Err('Service point #$id has both along and fromEnd');
    try only(["dx", "dy", "dz"], [p.dx, p.dy, p.dz], p.from != null, "from");
    try only(["z"], [p.z], grid, "the level. Use height, drop or dz");
    try only(["height"], [p.height], !grid, "a wall, space or from");
    if ((hasWall || p.from != null) && (p.x.amount != 0 || p.y.amount != 0))
      return Err('x and y on service point #$id need a level, fixture or space');
    final heights = [p.z, p.height, p.drop, p.dz].count(value -> value != null);
    if (p.from != null && heights > 1) return Err('Service point #$id needs only one of dz, height and drop');
    if (p.from == null && heights != 1)
      return Err('Service point #$id needs one of ${grid ? "z" : "height"} and drop');
    return Ok();
  }

  static function length(value:Null<Quantity>, id:String):Result<Int, String>
    return value == null ? Ok(0) : Plan.mm(value, id);

  function placed(p:ServicePointInput, id:String, level:String, x:Float, y:Float, z:Float):ServicePoint
    return new ServicePoint(p.device, p.circuit, p.header.labels[0], id, level, p.fixture ?? "", x, y, z,
      p.joint ?? "");

  /** The height of a point: up from its storey, or down from what is above `x` and `y`. With nothing there, `above` counts. */
  function elevation(p:ServicePointInput, id:String, level:Storey, x:Float, y:Float,
      ?above:Float):Result<Float, String> {
    final top = covering(level, x, y) ?? above ?? level.elevation * 1.0 + level.clearHeight;
    overhead.set(id, top);
    final drop = p.drop;
    if (drop != null) return Ok(top - (try Plan.mm(drop, id)));
    return Ok(level.elevation * 1.0 + (try length(p.z ?? p.height, id)));
  }

  function onGrid(p:ServicePointInput, id:String, effLevel:Null<String>):Result<ServicePoint, String> {
    final level = plan.levels.find(l -> l.id == effLevel);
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
    final origin = try point(from), x = origin.x + (try length(p.dx, id)), y = origin.y + (try length(p.dy, id));
    final level = plan.levels.find(l -> l.id == origin.level);
    if (level == null) return Err('Unknown level for service point #$id');
    final z = try elevation(p, id, level, x, y, overhead.get(from));
    return Ok(placed(p, id, level.id, x, y,
      p.height != null || p.drop != null ? z : origin.z + (try length(p.dz, id))));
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

  function onSpaceFace(p:ServicePointInput, id:String, spaceId:String):Result<ServicePoint, String> {
    final along = p.along == null ? null : try Plan.mm(p.along, id);
    final fromEnd = p.fromEnd == null ? null : try Plan.mm(p.fromEnd, id);
    final hosted = try WallFace.onSpaceFace(plan.levels, spaceId, p.face, along, fromEnd, 0, id);
    final offset = try length(p.offset, id);
    final wf = WallFace.of(hosted.wall);
    if (hosted.along < 0 || hosted.along > wf.length)
      return Err('Service point #$id is beyond the end of wall #${hosted.wall.id}');
    final side = hosted.wall.owner == spaceId ? wf.side : -wf.side;
    final q = wf.at(hosted.along, side, offset);
    final front = wf.at(hosted.along, side, 1), probe = offset > 0 ? q : front;
    return Ok(placed(p, id, hosted.level.id, q.x, q.y,
      try elevation(p, id, hosted.level, probe.x, probe.y, covering(hosted.level, front.x, front.y))));
  }

  function onWall(p:ServicePointInput, id:String, wall:String, effSpace:Null<String>):Result<ServicePoint, String> {
    final offset = try length(p.offset, id), back = p.fromEnd;
    for (level in plan.levels) {
      final face = face(level, wall);
      if (face == null) continue;
      final along = back == null ? (try length(p.along, id)) * 1.0 : face.length - (try Plan.mm(back, id));
      if (along < 0 || along > face.length) return Err('Service point #$id is beyond the end of wall #$wall');
      var side = face.side;
      if (effSpace != null) {
        final sides = [1, -1].filter(s -> {
          final q = face.at(along, s, 1);
          return roomAt(level, q.x, q.y) == effSpace;
        });
        if (sides.length != 1) return Err('Wall #$wall has no face to space #$effSpace at service point #$id');
        side = sides[0];
      }
      final q = face.at(along, side, offset);
      // On the face or inside the wall, the ceiling is the one of the room in front.
      final front = face.at(along, side, 1), probe = offset > 0 ? q : front;
      return Ok(placed(p, id, level.id, q.x, q.y,
        try elevation(p, id, level, probe.x, probe.y, covering(level, front.x, front.y))));
    }
    return Err('Unknown wall #$wall for service point #$id');
  }

  function face(level:Storey, id:String):Null<WallFace> {
    final wall = level.walls.find(w -> w.id == id || plan.wallBlock(w.id)?.id == id);
    if (wall != null) return WallFace.of(wall);
    for (room in level.polygons) for (part in room.parts) if (!part.floor && part.start.id == id)
      return new WallFace(part.start.x, part.start.y, part.ux(), part.uy(), part.length(), part.depth / 2,
      part.depth / 2, PolygonRoom.area(room.corners) > 0 ? 1 : -1);
    return null;
  }

  /** The lowest flat ceiling or beam above a point of a storey, if there is one. */
  function covering(level:Storey, x:Float, y:Float):Null<Float> {
    final storey = level.elevation * 1.0 + level.clearHeight;
    var z = Math.POSITIVE_INFINITY;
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
    return z == Math.POSITIVE_INFINITY ? null : Math.min(z, storey);
  }
}

class ServiceLayout {
  public static function resolve(plan:Plan):Result<Array<ServiceSegment>, String>
    return routes(plan).map(found -> found.segments);

  /** The runs with every point, also the ones that no run uses yet. */
  public static function routes(plan:Plan):Result<ServiceRoutes, String> {
    final input = plan.binding.value;
    final resolved = try new ServicePoints(plan).resolve();
    final points = resolved.byId;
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
          if (["waste", "rain", "condensate"].contains(run.system) && p.z >= prior.z) {
            final afterFirst = run.system.indexAfter(run.system.startIndex());
            final label = run.system.slice(run.system.startIndex(), afterFirst).toUpperCase()
              + run.system.slice(afterFirst);
            return Err('$label run #$id must descend towards its outlet');
          }
          result.push(segment);
        }
        prior = p;
      }
    }
    _ = try ElectricalLayout.validate(points, systems, result);
    try boxes(plan, points);
    final placed:Array<ServicePoint> = [];
    for (id in resolved.order) {
      final point = points.get(id);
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
  public static function segments(plan:Plan):Array<ServiceSegment> return switch resolve(plan) {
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
