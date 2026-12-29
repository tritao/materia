package materia.arch;

import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceLayout.ServiceSegment;

/** One unbroken cable to a device, from the device it is joined at or from the board or cabinet. */
struct CableTrace {
  public final system:String;
  public final device:ServicePoint;
  public final from:ServicePoint;
  /** Along the route, without spare cable. */
  public final length:Float;
}

/** Directed containment trees for power and telecom. Several circuit groups may use a common power route. */
class ElectricalLayout {
  public static function tag(p:ServicePoint):String return switch p.device {
    case "board": "DB";
    case "light": "L" + p.circuit;
    case "switch": "S" + p.circuit;
    case "socket": "P" + p.circuit;
    case "cabinet": "TC";
    case "outlet": "D";
    case "main-outlet": "MD";
    case "street-entry", "roof-entry": "TE";
    case "outdoor-unit": "OU";
    case "spare": "SB";
    default: "A" + p.circuit;
  }

  internal static function validate(points:Map<String, ServicePoint>, systems:Map<String, String>,
      segments:Array<ServiceSegment>):Result<Bool, String> {
    for (p in points) {
      if (p.device == "outdoor-unit") {
        final ends = segments.filter(s -> s.a.id == p.id || s.b.id == p.id);
        if (p.circuit != "" || ends.length == 0 || ends.exists(s -> s.system != "refrigerant" || s.a.id == p.id))
          return Err('Outdoor unit #${p.id} must end a refrigerant run and takes no circuit');
      } else if ((p.device != "" || p.circuit != "")
        && (switch systems.get(p.id) ?? "" {
          case "electrical" | "telecom": false;
          default: true;
        })) {
        return Err('Device #${p.id} needs an electrical or telecom route');
      }
    }
    _ = try tree("electrical", "board", ["socket", "light", "switch", "appliance"], true, points, systems, segments);
    try joints(points);
    return tree("telecom", "cabinet", ["outlet", "main-outlet", "street-entry", "roof-entry"], false, points, systems,
      segments);
  }

  static function joints(points:Map<String, ServicePoint>):Result<Void, String> {
    for (p in points) {
      if (p.joint != "") {
        if (p.circuit == "") return Err('Only a device on a circuit can be joined at another, not #${p.id}');
        final seen = [p.id];
        var at = p;
        while (at.joint != "") {
          final next = points.get(at.joint);
          if (next == null || next.device == "" || next.circuit != p.circuit)
            return Err('#${at.id} must be joined at a device of circuit ${p.circuit}');
          if (seen.contains(next.id)) return Err('#${p.id} is joined in a loop');
          seen.push(next.id);
          at = next;
        }
      }
    }
    return Ok();
  }

  static function tree(system:String, root:String, terminals:Array<String>, circuits:Bool,
      points:Map<String, ServicePoint>, systems:Map<String, String>,
      segments:Array<ServiceSegment>):Result<Bool, String> {
    final parent:Map<String, String> = [];
    final branches:Map<String, Bool> = [];
    for (s in segments) {
      if (s.system == system) {
        if (parent.exists(s.b.id)) return Err('Multiple $system feeds to #${s.b.id}');
        parent.set(s.b.id, s.a.id);
        branches.set(s.a.id, true);
      }
    }
    var source = "";
    for (p in points) {
      if (systems.get(p.id) == system) {
        final id = p.id;
        if (p.device == root) {
          if (source != "" || parent.exists(id) || p.circuit != "") return Err('Invalid $system $root #$id');
          source = id;
        } else if (terminals.contains(p.device)) {
          if ((p.circuit.trim() != "") != circuits || branches.exists(id)) {
            return Err(circuits
              ? 'Expected circuit and terminal at #$id' : 'Expected a terminal without circuit at #$id');
          }
        } else if (p.device == "spare" && circuits) {
          if (p.circuit != "") return Err('Spare box #$id takes no circuit');
        } else if (p.device != "") return Err('Unknown $system device #$id');
        // Only an empty conduit from a spare box may end without a device.
        else if (p.circuit != "" || (!branches.exists(id) && !fromSpare(id, parent, points)))
          return Err('Unterminated $system route at #$id');
      }
    }
    final reached:Map<String, Bool> = [];
    if (source != "") reached.set(source, true);
    for (p in points) {
      if (systems.get(p.id) == system) {
        final path:Array<String> = [];
        var id = p.id;
        while (!reached.exists(id)) {
          final next = parent.get(id);
          if (next == null || path.contains(id)) return Err('No path to the $system $root from #${p.id}');
          path.push(id);
          id = next;
        }
        for (key in path) reached.set(key, true);
      }
    }
    return Ok(true);
  }

  /** Whether the nearest device before a point is a spare box. */
  static function fromSpare(id:String, parent:Map<String, String>, points:Map<String, ServicePoint>):Bool {
    final seen:Array<String> = [];
    var at = parent.get(id);
    while (at != null && !seen.contains(at)) {
      final device = points.get(at)?.device ?? "";
      if (device != "") return device == "spare";
      seen.push(at);
      at = parent.get(at);
    }
    return false;
  }

  public static function cables(plan:Plan):Array<CableTrace> {
    final feeds:Map<String, ServiceSegment> = [];
    final runs = ServiceLayout.segments(plan).filter(s -> s.system == "electrical" || s.system == "telecom");
    for (s in runs) feeds.set(s.b.id, s);
    final result:Array<CableTrace> = [];
    for (s in runs) {
      final device = s.b;
      if (device.device == "" || device.device == "spare") continue;
      final up = tracePath(feeds, device);
      if (device.joint == "") {
        result.push(CableTrace(s.system, device, up[up.length - 1].a, traceMetres(up)));
        continue;
      }
      final joint = runs.find(c -> c.b.id == device.joint)?.b
        ?? throw Exception('Missing joint of #${device.id}');
      final other = tracePath(feeds, joint);
      // Both routes lead to the board. The cable leaves out the part they share.
      while (up.length > 0 && other.length > 0 && up[up.length - 1].b.id == other[other.length - 1].b.id) {
        _ = up.pop();
        _ = other.pop();
      }
      result.push(CableTrace(s.system, device, joint, traceMetres(up) + traceMetres(other)));
    }
    return result;
  }

  static function traceMetres(path:Array<ServiceSegment>):Float {
    var sum = 0.0;
    for (s in path) sum += s.length() / 1000;
    return sum;
  }

  /** The segments from a point back to the board or cabinet. */
  static function tracePath(feeds:Map<String, ServiceSegment>, from:ServicePoint):Array<ServiceSegment> {
    final result:Array<ServiceSegment> = [];
    var feed = feeds.get(from.id);
    while (feed != null) {
      result.push(feed);
      feed = feeds.get(feed.a.id);
    }
    return result;
  }

  public static function csv(plan:Plan):String {
    final rows = ["point,tag,device,circuit,name,level,fixture,x_mm,y_mm,z_mm"];
    final seen:Map<String, Bool> = [];
    for (s in ServiceLayout.segments(plan)) {
      for (p in [s.a, s.b]) {
        if (p.device == "" || seen.exists(p.id)) continue;
        seen.set(p.id, true);
        final fields =
          [for (v in [p.id, tag(p), p.device, p.circuit, p.label, p.level, p.fixture]) QuantityExport.field(v)];
        for (v in [p.x, p.y, p.z]) fields.push('${v}');
        rows.push(fields.join(","));
      }
    }
    return rows.join("\r\n") + "\r\n";
  }
}
