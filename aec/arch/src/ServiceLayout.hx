package materia.arch;

import materia.arch.BuildingMepInput.MepCircuitInput;
import materia.arch.BuildingMepInput.MepPipeInput;
import materia.arch.BuildingMepInput.ServicePointInput;
import materia.bim.core.PolygonRoom;
import materia.bim.core.Storey;
import std.schema.Quantity;
import std.text.Format;

/** Authored service point resolved to building coordinates together with its hosting metadata. */
struct ResolvedServicePoint {
  public final point:ServicePoint;
  public final wallId:Null<String>;
  public final wallSide:Int;
  public final wallAlong:Float;
  public final wallOffset:Float;
  public final spaceId:Null<String>;
}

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
    final x = b.x - a.x;
    final y = b.y - a.y;
    final z = b.z - a.z;
    return Math.sqrt(x * x + y * y + z * z);
  }

  public function vertical():Bool return a.x == b.x && a.y == b.y;

  public function visible(group:String):Bool
    return group == "all" || group == system || (group == "waste-extract" && (system == "waste" || system == "extract"))
      || (group == "water" && (system == "hot" || system == "cold"))
      || (group == "air-conditioning" && (system == "refrigerant" || system == "condensate"));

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
  final details:Map<String, ResolvedServicePoint> = [];
  final open:Array<String> = [];
  /** What is above each point, which is the ceiling of the room in front for a point inside a wall. */
  final overhead:Map<String, Float> = [];

  public function new(plan:Plan) this.plan = plan;

  public function resolve():Result<{
    byId:Map<String, ServicePoint>,
    details:Map<String, ResolvedServicePoint>,
    order:Array<String>
  }, String> {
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
    return Ok({byId: found, details: details, order: order});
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
    final effSpace = p.space ?? (if (p.from == null && p.fixture == null) owned.parentSpace else null);
    try check(p, id, effWall, effSpace);
    final from = p.from;
    final resolved = try (if (from != null) offset(p, id, from) else if (p.face != "") onSpaceFace(p, id,
      effSpace ?? "") else if (effWall != null) onWall(p, id, effWall, effSpace) else if (effSpace != null) inSpace(p,
      id, effSpace) else onGrid(p, id, effLevel));
    final result = resolved.point;
    if (effLevel != null && effLevel != result.level)
      return Err('Service point #$id is on level #${result.level}, not #$effLevel');
    _ = open.pop();
    found.set(id, result);
    details.set(id, resolved);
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
      if (!allowed) {
        for (i in 0...fields.length) {
          if (fields[i] != null)
            return Err('${names[i]} on service point #$id needs $needs');
        }
      }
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
    return ServicePoint(p.device, p.circuit, p.header.labels[0], id, level, p.fixture ?? "", x, y, z,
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

  function onGrid(p:ServicePointInput, id:String, effLevel:Null<String>):Result<ResolvedServicePoint, String> {
    final level = plan.levels.find(l -> l.id == effLevel);
    if (level == null) return Err('Unknown level for service point #$id');
    var x:Float = try Plan.mm(p.x, id);
    var y:Float = try Plan.mm(p.y, id);
    if (p.fixture != null) {
      final items =
        [for (room in level.spaces) for (item in room.furniture) if (item.bounds.id == p.fixture) item.bounds];
      if (items.length != 1) return Err('Unknown fixture #${p.fixture} for service point #$id');
      final b = items[0];
      x += b.x + b.width / 2;
      y += b.y + b.depth / 2;
    }
    final pt = placed(p, id, level.id, x, y, try elevation(p, id, level, x, y));
    return Ok(ResolvedServicePoint(pt, null, 0, 0.0, 0.0, roomAt(level, x, y)));
  }

  function offset(p:ServicePointInput, id:String, from:String):Result<ResolvedServicePoint, String> {
    final origin = try point(from);
    final x = origin.x + (try length(p.dx, id));
    final y = origin.y + (try length(p.dy, id));
    final level = plan.levels.find(l -> l.id == origin.level);
    if (level == null) return Err('Unknown level for service point #$id');
    final z = try elevation(p, id, level, x, y, overhead.get(from));
    final pt = placed(p, id, level.id, x, y,
      p.height != null || p.drop != null ? z : origin.z + (try length(p.dz, id)));
    return Ok(ResolvedServicePoint(pt, null, 0, 0.0, 0.0, roomAt(level, x, y)));
  }

  function inSpace(p:ServicePointInput, id:String, space:String):Result<ResolvedServicePoint, String> {
    for (level in plan.levels) {
      for (room in level.spaces) {
        if (room.id == space) {
          // Like furniture, a point is measured from the corner of the primary rectangle.
          final x = room.parts[0].x * 1.0 + (try Plan.mm(p.x, id));
          final y = room.parts[0].y * 1.0 + (try Plan.mm(p.y, id));
          final pt = placed(p, id, level.id, x, y, try elevation(p, id, level, x, y));
          return Ok(ResolvedServicePoint(pt, null, 0, 0.0, 0.0, space));
        }
      }
    }
    for (level in plan.levels) {
      for (room in level.polygons) {
        if (room.id == space) {
          // The corner of the box around the room, which is the corner of the room itself when it is a rectangle.
          final west = room.corners.fold(Math.POSITIVE_INFINITY, (low, corner) -> Math.min(low, corner.x));
          final south = room.corners.fold(Math.POSITIVE_INFINITY, (low, corner) -> Math.min(low, corner.y));
          final x = west + (try Plan.mm(p.x, id));
          final y = south + (try Plan.mm(p.y, id));
          // The box is larger than the room. A point can still be in one of its walls.
          if (!PolygonRoom.contains(room.outer, x, y))
            return Err('Service point #$id is outside space #$space. Its x and y are from the south-west corner of the box around the room');
          final pt = placed(p, id, level.id, x, y, try elevation(p, id, level, x, y));
          return Ok(ResolvedServicePoint(pt, null, 0, 0.0, 0.0, space));
        }
      }
    }
    return Err('Unknown space #$space for service point #$id');
  }

  /** The room at a point, up to the centrelines of its walls. */
  static function roomAt(level:Storey, x:Float, y:Float):Null<String>
    return PlanDrawing.room(level, x, y)?.id ?? level.polygons.find(r -> PolygonRoom.contains(r.corners, x, y))?.id;

  function onSpaceFace(p:ServicePointInput, id:String, spaceId:String):Result<ResolvedServicePoint, String> {
    final along = p.along == null ? null : try Plan.mm(p.along, id);
    final fromEnd = p.fromEnd == null ? null : try Plan.mm(p.fromEnd, id);
    final hosted = try WallFace.onSpaceFace(plan.levels, spaceId, p.face, along, fromEnd, 0, id);
    final offset = try length(p.offset, id);
    final wf = WallFace.of(hosted.wall);
    if (hosted.along < 0 || hosted.along > wf.length)
      return Err('Service point #$id is beyond the end of wall #${hosted.wall.id}');
    final side = hosted.wall.owner == spaceId ? wf.side : -wf.side;
    final q = wf.at(hosted.along, side, offset);
    final front = wf.at(hosted.along, side, 1);
    final probe = offset > 0 ? q : front;
    final pt = placed(p, id, hosted.level.id, q.x, q.y,
      try elevation(p, id, hosted.level, probe.x, probe.y, covering(hosted.level, front.x, front.y)));
    return Ok(ResolvedServicePoint(pt, hosted.wall.id, side, hosted.along * 1.0, offset * 1.0, spaceId));
  }

  function onWall(p:ServicePointInput, id:String, wall:String,
      effSpace:Null<String>):Result<ResolvedServicePoint, String> {
    final offset = try length(p.offset, id);
    final back = p.fromEnd;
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
      final front = face.at(along, side, 1);
      final probe = offset > 0 ? q : front;
      final pt = placed(p, id, level.id, q.x, q.y,
        try elevation(p, id, level, probe.x, probe.y, covering(level, front.x, front.y)));
      final straight = level.walls.find(w -> w.id == wall || plan.wallBlock(w.id)?.id == wall);
      final detectedSpace = effSpace ?? roomAt(level, front.x, front.y);
      return Ok(ResolvedServicePoint(pt, straight?.id, straight == null ? 0 : side, straight == null ? 0.0 : along,
        straight == null ? 0.0 : offset * 1.0, detectedSpace));
    }
    return Err('Unknown wall #$wall for service point #$id');
  }

  function face(level:Storey, id:String):Null<WallFace> {
    final wall = level.walls.find(w -> w.id == id || plan.wallBlock(w.id)?.id == id);
    if (wall != null) return WallFace.of(wall);
    for (room in level.polygons) {
      for (part in room.parts) {
        if (!part.floor && part.start.id == id) {
          return WallFace(part.start.x, part.start.y, part.ux(), part.uy(), part.length(), part.depth / 2,
            part.depth / 2, PolygonRoom.area(room.corners) > 0 ? 1 : -1);
        }
      }
    }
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
    for (room in rooms) {
      for (part in plan.building.roomCeilings.get(room) ?? []) {
        if (PolygonRoom.contains(part.path, x, y)) z = Math.min(z, part.bottom);
      }
    }
    for (beam in plan.building.beams) {
      if (beam.spec.level == level.id && x >= beam.left && x <= beam.left + beam.sizeX()
        && y >= beam.south && y <= beam.south + beam.sizeY()) {
        z = Math.min(z, beam.bottom);
      }
    }
    return z == Math.POSITIVE_INFINITY ? null : Math.min(z, storey);
  }
}

class ServiceLayout {
  public static function resolve(plan:Plan, ?framing:FramingExtension):Result<Array<ServiceSegment>, String>
    return routes(plan, framing).map(found -> found.segments);

  /** Resolve authored `servicePoint` blocks with wall/space hosting metadata without running MEP intent routing. */
  public static function authoredPoints(plan:Plan):Result<Array<ResolvedServicePoint>, String> {
    final resolved = try ServicePoints(plan).resolve();
    final out:Array<ResolvedServicePoint> = [];
    for (id in resolved.order) {
      final item = resolved.details.get(id);
      if (item != null) out.push(item);
    }
    return Ok(out);
  }

  /** The runs with every point, also the ones that no run uses yet. */
  public static function routes(plan:Plan, ?framing:FramingExtension):Result<ServiceRoutes, String> {
    final ext = framing ?? plan.framing;
    final cached = plan.cachedServiceRoutes;
    if (cached != null && plan.cachedServiceExt == ext) return Ok(cached);

    final input = plan.binding.value;
    final resolved = try ServicePoints(plan).resolve();
    final points = resolved.byId;
    final order = resolved.order.copy();
    final result:Array<ServiceSegment> = [];
    final systems:Map<String, String> = [];
    final edges:Map<String, Bool> = [];
    final runIds:Map<String, Bool> = [];

    function appendSegment(runId:String, label:String, system:String, diameter:Int, index:Int, prior:ServicePoint,
        p:ServicePoint):Result<Void, String> {
      final edge = prior.id < p.id ? prior.id + "/" + p.id : p.id + "/" + prior.id;
      if (edges.exists(edge)) return Err('Repeated service segment on #$runId');
      edges.set(edge, true);
      final segment = ServiceSegment(runId, label, system, diameter, index, prior, p);
      if ((p.level != prior.level && !segment.vertical()) || segment.length() == 0)
        return Err('Invalid service span on #$runId');
      if ((switch system {
        case "waste" | "rain" | "condensate": true;
        default: false;
      }) && p.z >= prior.z) {
        final afterFirst = system.indexAfter(system.startIndex());
        final name = system.slice(system.startIndex(), afterFirst).toUpperCase() + system.slice(afterFirst);
        return Err('$name run #$runId must descend towards its outlet');
      }
      result.push(segment);
      return Ok();
    }

    function registerSystem(key:String, system:String):Result<Void, String> {
      if (systems.exists(key) && systems.get(key) != system)
        return Err('Different systems share service point #$key');
      systems.set(key, system);
      return Ok();
    }

    for (run in input.serviceRun) {
      final id = try Plan.identity(run.header);
      if (runIds.exists(id)) return Err('Duplicate service run #$id');
      runIds.set(id, true);
      final diameter = try Plan.mm(run.diameter, id, true);
      if (run.path.length < 2) return Err('Service run #$id needs two or more points');
      var prior:Null<ServicePoint> = null;
      for (i in 0...run.path.length) {
        final key = run.path[i];
        final p = points.get(key);
        if (p == null) return Err('Unknown service point #$key on #$id');
        try registerSystem(key, run.system);
        if (prior != null) try appendSegment(id, run.header.labels[0], run.system, diameter, i, prior, p);
        prior = p;
      }
    }

    final circuits:Array<{input:MepCircuitInput, level:Null<String>}> = [
      for (c in input.mepCircuit) {input: c, level: null}
    ];
    final pipes:Array<{input:MepPipeInput, level:Null<String>}> = [for (p in input.mepPipe) {input: p, level: null}];
    for (lvl in input.level) {
      final lvlId = try Plan.identity(lvl.header);
      for (c in lvl.mepCircuit) circuits.push({input: c, level: lvlId});
      for (p in lvl.mepPipe) pipes.push({input: p, level: lvlId});
    }

    if (circuits.length > 0 || pipes.length > 0) {
      try validateMepIntent(circuits, pipes, points, runIds);
      // Inherit `circuit` code from declarative `mepCircuit` blocks onto target devices that omit `circuit`.
      for (entry in circuits) {
        final c = entry.input;
        if (c.circuit == "") continue;
        for (tid in c.targets) {
          final dst = points.get(tid);
          if (dst != null && dst.circuit == "" && dst.device != "board" && dst.device != "spare") {
            points.set(tid, ServicePoint(dst.device, c.circuit, dst.label, dst.id, dst.level, dst.fixture, dst.x,
              dst.y, dst.z, dst.joint));
          }
        }
      }
      if (ext != null) {
        final derived = try ext.routeMepIntent(plan);
        for (spec in derived) {
          if (spec.points.length < 2) return Err('Derived service run #${spec.id} needs two or more points');
          if (spec.diameter <= 0) return Err('Derived service run #${spec.id} diameter must be positive');
          var prior:Null<ServicePoint> = null;
          for (i in 0...spec.points.length) {
            final raw = spec.points[i];
            final existing = points.get(raw.id);
            final pt = existing ?? raw;
            if (existing == null) {
              points.set(pt.id, pt);
              order.push(pt.id);
            }
            try registerSystem(pt.id, spec.system);
            if (prior != null) try appendSegment(spec.id, spec.label, spec.system, spec.diameter, i, prior, pt);
            prior = pt;
          }
        }
      } else {
        // Logical 2-point fallback when running pure materia.arch without a framing/routing extension registered.
        for (entry in circuits) {
          final c = entry.input;
          final id = try Plan.identity(c.header);
          final diameter = try Plan.mm(c.diameter, id, true);
          final src = points.get(c.source);
          if (src == null) return Err('Unknown source service point #${c.source} on #$id');
          try registerSystem(src.id, c.system);
          for (k in 0...c.targets.length) {
            final tid = c.targets[k];
            final dst = points.get(tid);
            if (dst == null) return Err('Unknown target service point #$tid on #$id');
            try registerSystem(dst.id, c.system);
            final runId = c.targets.length == 1 ? id : '${id}_${k + 1}';
            try appendSegment(runId, c.header.labels[0], c.system, diameter, 1, src, dst);
          }
        }
        for (entry in pipes) {
          final p = entry.input;
          final id = try Plan.identity(p.header);
          final diameter = try Plan.mm(p.diameter, id, true);
          final src = points.get(p.from);
          final dst = points.get(p.to);
          if (src == null) return Err('Unknown start service point #${p.from} on #$id');
          if (dst == null) return Err('Unknown end service point #${p.to} on #$id');
          try registerSystem(src.id, p.system);
          try registerSystem(dst.id, p.system);
          try appendSegment(id, p.header.labels[0], p.system, diameter, 1, src, dst);
        }
      }
    }

    _ = try ElectricalLayout.validate(points, systems, result);
    try boxes(plan, points);
    final placed:Array<ServicePoint> = [];
    for (id in order) {
      final point = points.get(id);
      if (point != null) placed.push(point);
    }
    final built = ServiceRoutes(placed, result);
    plan.cachedServiceRoutes = built;
    plan.cachedServiceExt = ext;
    return Ok(built);
  }

  static function validateMepIntent(circuits:Array<{input:MepCircuitInput, level:Null<String>}>,
      pipes:Array<{input:MepPipeInput, level:Null<String>}>, points:Map<String, ServicePoint>,
      runIds:Map<String, Bool>):Result<Void, String> {
    for (entry in circuits) {
      final c = entry.input;
      final id = try Plan.identity(c.header);
      if (runIds.exists(id)) return Err('Duplicate service run or circuit #$id');
      runIds.set(id, true);
      _ = try Plan.mm(c.diameter, id, true);
      if (c.skirtingHeight != null) _ = try Plan.mm(c.skirtingHeight, '#$id.skirtingHeight');
      if (c.loftDrop != null) _ = try Plan.mm(c.loftDrop, '#$id.loftDrop');
      if (c.girderClearance != null) _ = try Plan.mm(c.girderClearance, '#$id.girderClearance');
      if (c.maxPoints < 0) return Err('Circuit #$id maxPoints must not be negative');
      if (c.targets.length == 0) return Err('Circuit #$id requires at least one target');
      if (c.maxPoints > 0 && c.targets.length > c.maxPoints)
        return Err('Circuit #$id has ${c.targets.length} targets, exceeding maxPoints=${c.maxPoints}');
      final src = points.get(c.source);
      if (src == null) return Err('Unknown source service point #${c.source} on circuit #$id');
      if (entry.level != null && src.level != entry.level)
        return Err('Circuit #$id source #${src.id} is on level #${src.level}, not #${entry.level}');
      for (tid in c.targets) {
        final dst = points.get(tid);
        if (dst == null) return Err('Unknown target service point #$tid on circuit #$id');
        if (dst.level != src.level)
          return Err('Circuit #$id target #$tid is on level #${dst.level}, expected #${src.level}');
        if (entry.level != null && dst.level != entry.level)
          return Err('Circuit #$id target #$tid is on level #${dst.level}, not #${entry.level}');
        if (c.circuit != "" && dst.circuit != "" && dst.circuit != c.circuit)
          return Err('Circuit #$id target #$tid circuit "${dst.circuit}" conflicts with "${c.circuit}"');
      }
    }
    for (entry in pipes) {
      final p = entry.input;
      final id = try Plan.identity(p.header);
      if (runIds.exists(id)) return Err('Duplicate service run or pipe #$id');
      runIds.set(id, true);
      _ = try Plan.mm(p.diameter, id, true);
      if (p.loftDrop != null) _ = try Plan.mm(p.loftDrop, '#$id.loftDrop');
      if (p.underSlabDepth != null) _ = try Plan.mm(p.underSlabDepth, '#$id.underSlabDepth');
      if (p.minSlope < 0) return Err('Pipe #$id minSlope must not be negative');
      final src = points.get(p.from);
      if (src == null) return Err('Unknown start service point #${p.from} on pipe #$id');
      final dst = points.get(p.to);
      if (dst == null) return Err('Unknown end service point #${p.to} on pipe #$id');
      if (src.level != dst.level)
        return Err('Pipe #$id spans levels #${src.level} and #${dst.level}');
      if (entry.level != null && src.level != entry.level)
        return Err('Pipe #$id is on level #${src.level}, not #${entry.level}');
      if ((switch p.system {
        case "waste" | "condensate": true;
        default: false;
      }) && dst.z >= src.z) {
        final afterFirst = p.system.indexAfter(p.system.startIndex());
        final name = p.system.slice(p.system.startIndex(), afterFirst).toUpperCase() + p.system.slice(afterFirst);
        return Err('$name pipe #$id must descend towards its outlet');
      }
    }
    return Ok();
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
  public static function inSkirting(building:materia.bim.core.Building, s:ServiceSegment):Bool {
    if (s.a.z != s.b.z) return false;
    final hollow = [for (parts in building.skirtings) for (p in parts) if (p.depth >= s.diameter && s.a.z > p.bottom
      && s.a.z < p.bottom + p.height) p];
    final steps = Math.ceil(s.length() / 50);
    for (i in 0...steps + 1) {
      final x = s.a.x + (s.b.x - s.a.x) * i / steps;
      final y = s.a.y + (s.b.y - s.a.y) * i / steps;
      if (!hollow.exists(p -> PolygonRoom.contains(p.path, x, y))) return false;
    }
    return true;
  }

  /** The segments of a plan already accepted by `resolve`, so a failure here is a bug. */
  public static function segments(plan:Plan, ?framing:FramingExtension):Array<ServiceSegment>
    return switch resolve(plan, framing) {
      case Ok(found): found;
      case Err(error): throw Exception('Invalid services in a resolved plan: $error');
    };

  public static function csv(plan:Plan, ?framing:FramingExtension):String {
    final rows =
      ["run,segment,name,system,diameter_mm,level,start,end,start_fixture,end_fixture,x1_mm,y1_mm,z1_mm,x2_mm,y2_mm,z2_mm,length_mm"];
    final text = QuantityExport.field;
    for (r in segments(plan, framing)) {
      final a = r.a;
      final b = r.b;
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
