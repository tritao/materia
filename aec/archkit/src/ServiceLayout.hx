package archkit;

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

  public function ink():String return switch system {
    case "electrical": "#6534a0";
    case "telecom": "#8a6400";
    case "cold": "#1167ae";
    case "hot": "#c73d26";
    case "waste": "#784327";
    case "rain": "#3b6f8f";
    default: "#008471";
  }
}

class ServiceLayout {
  public static function resolve(plan:Plan):Result<Array<ServiceSegment>, String> {
    final input = plan.binding.value;
    final points:Map<String, ServicePoint> = [];
    for (p in input.servicePoint) {
      final id = try Plan.identity(p.header);
      final level = plan.levels.find(l -> l.id == p.level);
      if (level == null) return Err('Unknown level for service point #$id');
      var x:Float = try Plan.mm(p.x, id), y:Float = try Plan.mm(p.y, id);
      if (p.fixture != "") {
        final items =
          [for (room in level.spaces) for (item in room.furniture) if (item.bounds.id == p.fixture) item.bounds];
        if (items.length != 1) return Err('Unknown fixture #${p.fixture} for service point #$id');
        final b = items[0];
        x += b.x + b.width / 2;
        y += b.y + b.depth / 2;
      }
      final z = try Plan.mm(p.z, id);
      points.set(id, new ServicePoint(p.device, p.circuit, p.header.labels[0], id, p.level, p.fixture, x, y,
        level.elevation * 1.0 + z));
    }
    final result:Array<ServiceSegment> = [];
    final systems:Map<String, String> = [];
    final edges:Map<String, Bool> = [];
    for (run in input.serviceRun) {
      final id = try Plan.identity(run.header);
      final diameter = try Plan.mm(run.diameter, id, true);
      if (!["hot", "cold", "waste", "extract", "electrical", "telecom", "rain"].contains(run.system))
        return Err('Unknown system for #$id');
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
    return Ok(result);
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
