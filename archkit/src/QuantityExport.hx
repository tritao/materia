package archkit;

import bimkit.core.QuantitySchedule.QuantitySummary;
import std.fs.Files;

class QuantityExport {
  internal static function field(value:String):String {
    // Treat names and IDs as text even in spreadsheet applications.
    final clean = value.trim();
    final prefix = ["=", "+", "-", "@"].exists(c -> clean.startsWith(c)) ? "'" : "";
    return '"' + prefix + value.replace('"','""') + '"';
  }

  public static function csv(summary:QuantitySummary, ?columns:Array<String>):String {
    final keys = columns ?? ["name","elements","area","projected","surface","volume","mass"];
    if (columns == null && summary.total.lengthM > 0) keys.insert(2,"length");
    final header = ["Key","Material ID"];
    for (key in keys) header.push(switch key {
      case "name": "Name";
      case "elements": "Elements";
      case "area": "Net layer area (m2)";
      case "length": "Skirting (m)";
      case "projected": "Roof projected (m2)";
      case "surface": "Roof surface (m2)";
      case "volume": "Volume (m3)";
      case "mass": "Mass (kg)";
      default: throw new Exception('Unknown schedule column "$key"');
    });
    header.push("Status");
    final lines = [header.join(",")];
    for (row in summary.rows) {
      final values = [field(row.key),field(row.material)];
      for (key in keys) values.push(switch key {
        case "name": field(row.name);
        case "elements": Std.string(row.elements.length);
        case "area": Std.string(row.netLayerM2);
        case "length": Std.string(row.lengthM);
        case "projected": Std.string(row.roofProjectedM2);
        case "surface": Std.string(row.roofSurfaceM2);
        case "volume": Std.string(row.volumeM3);
        case "mass": row.complete ? Std.string(row.knownKg) : "";
        default: throw new Exception('Unknown schedule column "$key"');
      });
      values.push(row.material == "" ? "Unlinked" : row.complete ? "OK" : "Unknown density");
      lines.push(values.join(","));
    }
    return lines.join("\r\n") + "\r\n";
  }

  public static function write(summary:QuantitySummary, path:String, ?columns:Array<String>):Result<Void,String>
    return save(path,csv(summary,columns));

  public static function save(path:String, content:String):Result<Void,String> {
    if (!path.toLowerCase().endsWith(".csv")) return Err("Choose a CSV filename");
    return switch Files.writeAtomicText(path,content) {
      case Ok(): Ok();
      case Err(e): Err('Cannot save CSV: $e');
    }
  }
}
