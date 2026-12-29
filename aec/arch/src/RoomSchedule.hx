package materia.arch;

import materia.arch.BuildingSheetInput.ScheduleInput;
import materia.drawing.Sheet.PaperContent;
import materia.drawing.Table;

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
  public final floorFinish:String = "";
  public final skirting:String = "";
  public final ceiling:String = "";
  public final wallFinish:String = "";
  public final wallArea:Float = 0;
}

private class RoomGroup {
  public final name:String;
  public final rows:Array<RoomLine> = [];
  var gross = 0.0;
  var usable = 0.0;
  var perimeter = 0.0;
  var volume = 0.0;
  var wallArea = 0.0;

  public function new(name:String) this.name = name;
  public function add(row:RoomLine):Void {
    rows.push(row);
    gross += row.gross;
    usable += row.usable;
    perimeter += row.perimeter;
    volume += row.volume;
    wallArea += row.wallArea;
  }
  public function total():RoomLine
    return RoomLine("", name + " (" + rows.length + ")", "", "", "", "", gross, usable, perimeter, 0, volume,
      wallArea:);
}

/** One row per spatial identity, including multi-part and wall-defined rooms. */
class RoomSchedule {
  public final lines:Array<RoomLine>;
  public final total:RoomLine;
  public final uses:Array<String>;
  public final count:Int;

  public static function columns():Array<String>
    return ["number", "name", "storey", "use", "gross", "usable", "perimeter", "height", "volume"];

  public static function finishColumns():Array<String>
    return ["number", "name", "storey", "floorFinish", "wallFinish", "wallArea", "skirting", "ceiling", "usable"];

  public static function query(def:ScheduleInput):RoomQuery
    return RoomQuery(level: def.level ?? "", use: def.use, groupBy: def.groupBy == "" ? "storey" : def.groupBy);

  public function new(plan:Plan, q:RoomQuery) {
    function assembly(parts:Null<Array<materia.bim.core.PolygonRoom.PolygonPart>>):String
      return parts == null || parts.length == 0 ? "" : parts[0].assembly?.label ?? "";
    final building = plan.building;
    final all = RoomGroup("Total");
    final groups:Array<RoomGroup> = [];
    final byKey:Map<String, RoomGroup> = [];
    final choices:Array<String> = [];
    function append(row:RoomLine):Void {
      all.add(row);
      if (q.groupBy == "none") return;
      final key = q.groupBy == "use" ? row.use : row.level;
      var group = byKey.get(key);
      if (group == null) {
        group = RoomGroup(q.groupBy == "use" ? row.use : row.storey);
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
      for (room in level.spaces) {
        if (include(room.use)) {
          final floor = plan.roomMeasure(level, room);
          final number = plan.roomNumber(room.id);
          final lining = building.wallFinishes.get(room.id);
          append(RoomLine(room.id, room.label, number == "" ? "#" + room.id : number, level.id, level.label,
            room.use, room.areaM2(), floor.areaM2, floor.perimeterM, height, floor.areaM2 * height,
            assembly(building.floorFinishes.get(room.id)), assembly(building.skirtings.get(room.id)),
            assembly(building.roomCeilings.get(room.id)), lining?.assembly?.label ?? "", (lining?.area ?? 0) / 1e6));
        }
      }
      for (room in level.polygons) {
        if (include("Unspecified")) {
          var perimeter = 0.0;
          var a = room.inner[room.inner.length - 1];
          for (b in room.inner) {
            final dx = b.x - a.x;
            final dy = b.y - a.y;
            perimeter += Math.sqrt(dx * dx + dy * dy);
            a = b;
          }
          final lining = building.wallFinishes.get(room.id);
          append(RoomLine(room.id, room.label, "#" + room.id, level.id, level.label, "Unspecified",
            room.areaM2, room.usableM2, perimeter / 1000, height, room.usableM2 * height,
            assembly(building.floorFinishes.get(room.id)), assembly(building.skirtings.get(room.id)),
            assembly(building.roomCeilings.get(room.id)), lining?.assembly?.label ?? "", (lining?.area ?? 0) / 1e6));
        }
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
    case "wallFinish": "Wall finish";
    case "wallArea": "Net wall (m²)";
    case "floorFinish": "Floor finish";
    case "skirting": "Skirting";
    case "ceiling": "Ceiling";
    case "gross": "Gross (m²)";
    case "usable": "Usable (m²)";
    case "perimeter": "Inside (m)";
    case "height": "Clear (m)";
    case "volume": "Nominal (m³)";
    default: throw Exception('Unknown room column "$key"');
  }

  public static function cell(row:RoomLine, key:String, exact:Bool = false):String {
    function finish(label:String):String return row.id != "" && label == "" ? "Unassigned" : label;
    function value(v:Float):String return '${exact ? v : v.roundTo(3)}';
    return switch key {
      case "number": row.number;
      case "name": row.name;
      case "storey": row.storey;
      case "use": row.use;
      case "wallFinish": finish(row.wallFinish);
      case "wallArea": row.id != "" && row.wallFinish == "" ? "" : value(row.wallArea);
      case "floorFinish": finish(row.floorFinish);
      case "skirting": finish(row.skirting);
      case "ceiling": finish(row.ceiling);
      case "gross": value(row.gross);
      case "usable": value(row.usable);
      case "perimeter": value(row.perimeter);
      case "height": row.id == "" ? "" : value(row.height);
      case "volume": value(row.volume);
      default: throw Exception('Unknown room column "$key"');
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
        values.push((switch key {
          case "name" | "number" | "use" | "storey" | "floorFinish" | "wallFinish" | "skirting" | "ceiling": true;
          default: false;
        }) ? QuantityExport.field(text) : text);
      }
      output.push(values.join(","));
    }
    for (line in lines) append(line);
    append(total);
    return output.join("\r\n") + "\r\n";
  }

  public function layout(title:String, keys:Array<String>):Result<PaperContent, String> {
    final headings = [for (key in keys) heading(key)];
    final rows = [for (row in lines) [for (key in keys) cell(row, key)]];
    final pages = try Table.layout(title, headings, rows, [for (key in keys) cell(total, key)]);
    return Ok(pages[0]);
  }
}
