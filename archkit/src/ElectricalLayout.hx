package archkit;

import archkit.ServiceLayout.ServicePoint;
import archkit.ServiceLayout.ServiceSegment;

/** Directed containment tree. Several circuit groups may use a common route. */
class ElectricalLayout {
  public static function tag(p:ServicePoint):String return switch p.device {
    case "board": "DB";
    case "light": "L" + p.circuit;
    case "switch": "S" + p.circuit;
    case "socket": "P" + p.circuit;
    default: "A" + p.circuit;
  }

  internal static function validate(points:Map<String, ServicePoint>, systems:Map<String, String>,
      segments:Array<ServiceSegment>):Result<Bool, String> {
    final parent:Map<String, String> = [];
    final branches:Map<String, Bool> = [];
    for (s in segments) if (s.system == "electrical") {
      if (parent.exists(s.b.id)) return Err('Multiple electrical feeds to #${s.b.id}');
      parent.set(s.b.id, s.a.id);
      branches.set(s.a.id, true);
    }
    var board = "";
    for (p in points) {
      final id = p.id;
      if (systems.get(id) != "electrical") {
        if (p.device != "" || p.circuit != "") return Err('Device #$id needs an electrical route');
        continue;
      }
      switch p.device {
        case "board":
          if (board != "" || parent.exists(id) || p.circuit != "") return Err('Invalid distribution board #$id');
          board = id;
        case "socket", "light", "switch", "appliance":
          if (p.circuit.trim() == "" || branches.exists(id)) return Err('Expected circuit and terminal at #$id');
        case "":
          if (p.circuit != "" || !branches.exists(id)) return Err('Unterminated electrical route at #$id');
        default: return Err('Unknown electrical device #$id');
      }
    }
    final reached:Map<String, Bool> = [];
    if (board != "") reached.set(board, true);
    for (p in points) if (systems.get(p.id) == "electrical") {
      final path:Array<String> = [];
      var id = p.id;
      while (!reached.exists(id)) {
        final next = parent.get(id);
        if (next == null || path.contains(id)) return Err('No path to distribution board from #${p.id}');
        path.push(id);
        id = next;
      }
      for (key in path) reached.set(key, true);
    }
    return Ok(true);
  }

  public static function csv(plan:Plan):String {
    final rows = ["point,tag,device,circuit,name,level,fixture,x_mm,y_mm,z_mm"];
    final seen:Map<String, Bool> = [];
    for (s in ServiceLayout.resolve(plan).unwrap()) for (p in [s.a, s.b]) {
      if (p.device == "" || seen.exists(p.id)) continue;
      seen.set(p.id, true);
      final fields =
        [for (v in [p.id, tag(p), p.device, p.circuit, p.label, p.level, p.fixture]) QuantityExport.field(v)];
      for (v in [p.x, p.y, p.z]) fields.push('${v}');
      rows.push(fields.join(","));
    }
    return rows.join("\r\n") + "\r\n";
  }
}
