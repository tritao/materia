package archkit;

import archkit.BuildingInput.ScheduleInput;
import drawingkit.Sheet.PaperContent;
import drawingkit.Table;

struct RoomQuery {
  public final level:String = "";
  public final use:String = "";
  public final groupBy:String = "storey";
}

/** Measurements are in metres, square metres and cubic metres. A blank ID
    denotes a subtotal or grand total, never an editable spatial object. */
struct RoomLine {
  public final id:String;
  public final name:String;
  public final number:String;
  public final level:String;
  public final storey:String;
  public final use:String;
  public final gross:Float;
  public final usable:Float;
  public final perimeter:Float;
  public final height:Float;
  public final volume:Float;
}

private class RoomGroup {
  public final name:String;
  public final rows:Array<RoomLine> = [];
  var gross = 0.0;
  var usable = 0.0;
  var perimeter = 0.0;
  var volume = 0.0;

  public function new(name:String) this.name = name;
  public function add(row:RoomLine):Void {
    rows.push(row);
    gross += row.gross;
    usable += row.usable;
    perimeter += row.perimeter;
    volume += row.volume;
  }
  public function total():RoomLine
    return new RoomLine("", name + " (" + rows.length + ")", "", "", "", "", gross, usable, perimeter, 0, volume);
}

/** One row per spatial identity, including multi-part and wall-defined rooms. */
class RoomSchedule {
  public final lines:Array<RoomLine>;
  public final total:RoomLine;
  public final uses:Array<String>;
  public final count:Int;

  public static function columns():Array<String>
    return ["number", "name", "storey", "use", "gross", "usable", "perimeter", "height", "volume"];

  public static function query(def:ScheduleInput):RoomQuery
    return new RoomQuery(level: def.level ?? "", use: def.use, groupBy: def.groupBy == "" ? "storey" : def.groupBy);

  public function new(plan:Plan, q:RoomQuery) {
    final all = new RoomGroup("Total");
    final groups:Array<RoomGroup> = [];
    final byKey:Map<String, RoomGroup> = [];
    final choices:Array<String> = [];
    function append(row:RoomLine):Void {
      all.add(row);
      if (q.groupBy == "none") return;
      final key = q.groupBy == "use" ? row.use : row.level;
      var group = byKey.get(key);
      if (group == null) {
        group = new RoomGroup(q.groupBy == "use" ? row.use : row.storey);
        byKey.set(key, group);
        groups.push(group);
      }
      group.add(row);
    }
    for (level in plan.levels) {
      final height = level.clearHeight / 1000.0;
      function include(use:String):Bool {
        if (!choices.contains(use)) choices.push(use);
        return (q.level == "" || q.level == level.id) && (q.use == "" || q.use == use);
      }
      for (room in level.spaces) if (include(room.use)) {
        final floor = plan.roomMeasure(level, room);
        final number = plan.roomNumber(room.id);
        append(new RoomLine(room.id, room.label, number == "" ? "#" + room.id : number, level.id, level.label,
          room.use, room.areaM2(), floor.areaM2, floor.perimeterM, height, floor.areaM2 * height));
      }
      for (room in level.polygons) if (include("Unspecified")) {
        var perimeter = 0.0;
        var a = room.inner[room.inner.length - 1];
        for (b in room.inner) {
          final dx = b.x - a.x, dy = b.y - a.y;
          perimeter += Math.sqrt(dx * dx + dy * dy);
          a = b;
        }
        append(new RoomLine(room.id, room.label, "#" + room.id, level.id, level.label, "Unspecified",
          room.areaM2, room.usableM2, perimeter / 1000, height, room.usableM2 * height));
      }
    }
    final result:Array<RoomLine> = [];
    for (group in groups) {
      for (row in group.rows) result.push(row);
      result.push(group.total());
    }
    lines = q.groupBy == "none" ? all.rows : result;
    total = all.total();
    count = all.rows.length;
    uses = choices;
  }

  public static function heading(key:String):String return switch key {
    case "number": "Number";
    case "name": "Room";
    case "storey": "Storey";
    case "use": "Use";
    case "gross": "Gross (m²)";
    case "usable": "Usable (m²)";
    case "perimeter": "Inside (m)";
    case "height": "Clear (m)";
    case "volume": "Nominal (m³)";
    default: throw new Exception('Unknown room column "$key"');
  }

  public static function cell(row:RoomLine, key:String, exact:Bool = false):String {
    function value(v:Float):String return '${exact ? v : Math.fround(v*1000)/1000}';
    return switch key {
      case "number": row.number;
      case "name": row.name;
      case "storey": row.storey;
      case "use": row.use;
      case "gross": value(row.gross);
      case "usable": value(row.usable);
      case "perimeter": value(row.perimeter);
      case "height": row.id == "" ? "" : value(row.height);
      case "volume": value(row.volume);
      default: throw new Exception('Unknown room column "$key"');
    }
  }

  public function csv(keys:Array<String>):String {
    final header = ["Room ID"];
    for (key in keys) header.push(heading(key));
    final output = [header.join(",")];
    function append(row:RoomLine):Void {
      final values = [QuantityExport.field(row.id)];
      for (key in keys) {
        final text = cell(row, key, true);
        values.push(["name", "number", "use", "storey"].contains(key) ? QuantityExport.field(text) : text);
      }
      output.push(values.join(","));
    }
    for (line in lines) append(line);
    append(total);
    return output.join("\r\n") + "\r\n";
  }

  public function layout(title:String, keys:Array<String>):Result<PaperContent, String> {
    final headings = [for (key in keys) heading(key)];
    final rows = [for (row in lines)[for (key in keys) cell(row, key)]];
    final pages = try Table.layout(title, headings, rows, [for (key in keys) cell(total, key)]);
    return Ok(pages[0]);
  }
}
