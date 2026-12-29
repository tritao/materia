package materia.arch;

import materia.arch.BuildingSheetInput.ScheduleInput;
import materia.bim.core.QuantitySchedule.QuantityRow;
import materia.bim.core.QuantitySchedule.QuantitySummary;
import materia.drawing.Sheet.PaperContent;
import materia.drawing.Table;

/** Convert a resolved schedule to paper content without crossing into editor state. */
class ScheduleTable {
  static function number(value:Float):String return '${value.roundTo(3)}';

  public static function layout(def:ScheduleInput, result:QuantitySummary):Result<PaperContent, String> {
    final columns = Schedules.columns(def);
    final headings = [for (column in columns) switch column {
      case "name": "Material";
      case "elements": "Elements";
      case "area": "Net (m²)";
      case "length": "Length (m)";
      case "skirting": "Skirting (m)";
      case "raftEdge": "Raft edge layers (m)";
      case "projected": "Roof plan (m²)";
      case "surface": "Roof face (m²)";
      case "volume": "Volume (m³)";
      case "mass": "Mass (kg)";
      default: return Err('Unknown table column "$column"');
    }];
    function cells(row:QuantityRow, name:String, total:Bool):Array<String> {
      final values:Array<String> = [];
      for (column in columns) {
        values.push(switch column {
          case "name": name;
          case "elements": '${row.elements.length}';
          case "area": number(row.netLayerM2);
          case "length": number(row.lengthM);
          case "skirting": number(row.skirtingM);
          case "raftEdge": number(row.raftEdgeM);
          case "projected": number(row.roofProjectedM2);
          case "surface": number(row.roofSurfaceM2);
          case "volume": number(row.volumeM3);
          case "mass": if (row.complete) number(row.knownKg) else if (total) number(row.knownKg)
            + " known" else "Unknown";
          default: "";
        });
      }
      return values;
    }
    final rows:Array<Array<String>> = [];
    for (row in result.rows) {
      final label = row.material == "" ? row.name + " (unlinked)" : row.name;
      rows.push(cells(row, label, false));
    }
    final total = result.total;
    final caption = if (rows.length == 0) "No matches" else if (total.complete) "Total" else "Partial mass";
    final pages = try Table.layout(def.header.labels[0], headings, rows, cells(total, caption, true));
    return Ok(pages[0]);
  }
}
