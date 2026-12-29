package materia.arch;

import materia.bim.core.QuantitySchedule.QuantitySummary;
import std.fs.Files;

class QuantityExport {
  public static function field(value:String):String {
    // Treat names and IDs as text even in spreadsheet applications.
    final clean = value.trim();
    final prefix = ["=", "+", "-", "@"].exists(c -> clean.startsWith(c)) ? "'" : "";
    return '"' + prefix + value.replace('"', '""') + '"';
  }

  public static function csv(summary:QuantitySummary, ?columns:Array<String>):String {
    final keys = columns ?? ["name", "elements", "area", "projected", "surface", "volume", "mass"];
    if (columns == null) {
      if (summary.total.raftEdgeM > 0) keys.insert(2, "raftEdge");
      if (summary.total.skirtingM > 0) keys.insert(2, "skirting");
    }
    final header = ["Key", "Material ID"];
    for (key in keys) {
      header.push(switch key {
        case "name": "Name";
        case "elements": "Elements";
        case "area": "Net layer area (m2)";
        case "length": "Length (m)";
        case "skirting": "Skirting (m)";
        case "raftEdge": "Raft edge layers (m)";
        case "projected": "Roof projected (m2)";
        case "surface": "Roof surface (m2)";
        case "volume": "Volume (m3)";
        case "mass": "Mass (kg)";
        default: throw Exception('Unknown schedule column "$key"');
      });
    }
    header.push("Status");
    final lines = [header.join(",")];
    for (row in summary.rows) {
      final values = [field(row.key), field(row.material)];
      for (key in keys) {
        values.push(switch key {
          case "name": field(row.name);
          case "elements": '${row.elements.length}';
          case "area": '${row.netLayerM2}';
          case "length": '${row.lengthM}';
          case "skirting": '${row.skirtingM}';
          case "raftEdge": '${row.raftEdgeM}';
          case "projected": '${row.roofProjectedM2}';
          case "surface": '${row.roofSurfaceM2}';
          case "volume": '${row.volumeM3}';
          case "mass": row.complete ? '${row.knownKg}' : "";
          default: throw Exception('Unknown schedule column "$key"');
        });
      }
      values.push(if (row.material == "") "Unlinked" else if (row.complete) "OK" else "Unknown density");
      lines.push(values.join(","));
    }
    return lines.join("\r\n") + "\r\n";
  }

  public static function write(summary:QuantitySummary, path:String, ?columns:Array<String>):Result<Void, String>
    return save(path, csv(summary, columns));

  public static function save(path:String, content:String):Result<Void, String> {
    if (!path.toLowerCase().endsWith(".csv")) return Err("Choose a CSV filename");
    return switch Files.writeAtomicText(path, content) {
      case Ok(): Ok();
      case Err(e): Err('Cannot save CSV: $e');
    }
  }
}
