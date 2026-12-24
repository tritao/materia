package archkit;

import archkit.BuildingInput.ScheduleInput;
import drawingkit.Sheet.PaperContent;
import drawingkit.Table;
import std.expression.Value;

struct OpeningQuery {
  public final type:String;
  public final level:String = "";
  public final groupBy:String = "storey";

  public function same(other:OpeningQuery):Bool
    return type == other.type && level == other.level && groupBy == other.groupBy;
}

/** One physical opening, or a summary when id is empty. Dimensions are millimetres. */
struct OpeningLine {
  public final id:String;
  public final name:String;
  public final area:Float;
  public final level:String = "";
  public final storey:String = "";
  public final wall:String = "";
  public final width:Int = 0;
  public final height:Int = 0;
  public final sill:Int = 0;
  public final operation:String = "";
  public final hinge:String = "";
  public final swing:String = "";
  public final specification:String = "";
  public final tag:String = "";
}

private class OpeningGroup {
  public final rows:Array<OpeningLine> = [];
  final title:String;
  var area = 0.0;

  public function new(title:String) this.title = title;
  public function add(row:OpeningLine):Void {
    rows.push(row);
    area += row.area;
  }
  public function total():OpeningLine return new OpeningLine("", title + " (" + rows.length + ")", area);
}

class OpeningSchedule {
  public final lines:Array<OpeningLine>;
  public final count:Int;
  public final total:OpeningLine;
  public final query:OpeningQuery;

  public static function supports(type:String):Bool return type == "doors" || type == "windows";

  public static function fromDefinition(def:ScheduleInput):OpeningQuery
    return new OpeningQuery(def.type, def.level ?? "", def.groupBy == "" ? "storey" : def.groupBy);

  public static function columns(type:String):Array<String> {
    final keys = ["tag", "name", "type", "storey", "wall", "width", "height", "operation"];
    if (type == "doors") {
      keys.push("hinge");
      keys.push("swing");
    } else keys.push("sill");
    keys.push("area");
    return keys;
  }

  public function new(plan:Plan, q:OpeningQuery) {
    query = q;
    final all = new OpeningGroup("Total");
    final groups:Array<OpeningGroup> = [];
    final byKey:Map<String, OpeningGroup> = [];
    for (level in plan.levels) {
      if (q.level != "" && q.level != level.id) continue;
      for (wall in level.openingHosts()) for (o in wall.openings) {
        if (o.kind + "s" != q.type) continue;
        final door = plan.door(o.id);
        final operation = switch plan.binding.model.resolve(o.kind + ".id_" + o.id + ".operation") {
          case Ok(Text(value)): value;
          default: door == null ? "fixed" : "single";
        }
        final hinge = door == null || operation != "single" ? "" : door.hinge;
        final swing = door == null || operation == "sliding" ? "" : door.swing;
        final block = plan.binding.document.byId(o.id);
        final type = block == null ? "" : OpeningTypes.typeId(block);
        final spec = plan.binding.document.byId(type);
        final label = spec == null ? "Individual" : spec.labels[0] + " #" + type;
        final row = new OpeningLine(o.id, o.label, o.width * 0.001 * o.height * 0.001,
          level.id, level.label, wall.id, o.width, o.height, o.sill, operation, hinge, swing, label,
          plan.openingTag(o.id));
        all.add(row);
        if (q.groupBy == "none") continue;
        final size = o.width + " x " + o.height;
        final key = q.groupBy == "type" ? type : q.groupBy == "size" ? size : level.id;
        var group = byKey.get(key);
        if (group == null) {
          group = new OpeningGroup(q.groupBy == "type" ? label : q.groupBy == "size" ? size : level.label);
          byKey.set(key, group);
          groups.push(group);
        }
        group.add(row);
      }
    }
    final grouped:Array<OpeningLine> = [];
    for (group in groups) {
      for (row in group.rows) grouped.push(row);
      grouped.push(group.total());
    }
    lines = q.groupBy == "none" ? all.rows : grouped;
    count = all.rows.length;
    total = all.total();
  }

  public static function heading(key:String):String return switch key {
    case "tag": "Tag";
    case "name": "Opening";
    case "type": "Type";
    case "storey": "Storey";
    case "wall": "Wall ID";
    case "width": "Width (mm)";
    case "height": "Height (mm)";
    case "sill": "Sill (mm)";
    case "operation": "Operation";
    case "hinge": "Hinge";
    case "swing": "Swing";
    case "area": "Area (m²)";
    default: throw new Exception('Unknown opening column "$key"');
  }

  public static function cell(row:OpeningLine, key:String):String {
    if (row.id == "" && key != "name" && key != "area") return "";
    return switch key {
      case "tag": row.tag;
      case "name": row.name;
      case "type": row.specification;
      case "storey": row.storey;
      case "wall": row.wall;
      case "width": '${row.width}';
      case "height": '${row.height}';
      case "sill": '${row.sill}';
      case "operation": row.operation;
      case "hinge": row.hinge;
      case "swing": row.swing;
      case "area": '${Math.fround(row.area * 1000000) / 1000000}';
      default: throw new Exception('Unknown opening column "$key"');
    }
  }

  /** One quotation row per resolved insert, including individual type overrides.
      Heights are relative to the storey datum. These are design openings. */
  public static function supplierCsv(plan:Plan):String {
    final rows =
      ["tag,id,type_id,type,location,storey,wall,face,kind,operation,hinge,swing,width_mm,height_mm,base_mm,head_mm,cut_base_mm,frame_width_mm,frame_depth_mm,exterior_reveal_mm,frame,panel,panel_mm,panels,threshold,threshold_mm,sill_mm,sill_projection_mm,shade_projection_mm,shade_thickness_mm"];
    final text = QuantityExport.field;
    for (level in plan.levels) {
      function append(id:String, face:String, depth:Float, o:bimkit.core.Opening):Void {
        final block = plan.binding.document.byId(o.id);
        final type = block == null ? "" : OpeningTypes.typeId(block);
        final spec = plan.binding.document.byId(type);
        final door = plan.door(o.id);
        final threshold = o.trim?.threshold ?? "none";
        final fields = [
          text(plan.openingTag(o.id)),
          text(o.id),
          text(type),
          text(spec == null ? "" : spec.labels[0]),
          text(o.label),
          text(level.label),
          text(id),
          text(face),
          text(o.kind),
          text(o.operation),
          text(o.hinged() || o.operation == "single" ? o.hinge : ""),
          text(door == null || o.sliding() ? "" : door.swing)
        ];
        for (v in [
          o.width,
          o.height,
          o.sill,
          o.sill + o.height,
          o.cutBase(),
          o.frame(),
          o.depthIn(depth),
          o.exteriorReveal(depth)
        ])
          fields.push('${v}');
        fields.push(text(o.materials?.frame?.name ?? o.frameFinish));
        fields.push(text(o.materials?.panel?.name ?? ""));
        fields.push('${o.panelDepth(o.depthIn(depth))}');
        fields.push('${o.paneCount()}');
        fields.push(text(threshold));
        for (v in [
          threshold == "none" ? 0 : (o.trim?.thickness ?? 0),
          o.sillThickness,
          o.sillProjection,
          o.shadeProjection,
          o.shadeHeight()
        ])
          fields.push('${v}');
        rows.push(fields.join(","));
      }
      for (w in level.walls) for (o in w.openings) append(w.id, w.face, w.assembly.thickness, o);
      for (room in level.polygons) for (p in room.parts) if (!p.floor)
        for (o in p.openings) append(p.start.id, "", p.depth, o);
    }
    return rows.join("\r\n") + "\r\n";
  }

  public function csv(keys:Array<String>):String {
    final header = ["Opening ID"];
    for (key in keys) header.push(heading(key));
    final output = [header.join(",")];
    function append(row:OpeningLine):Void {
      final values = [QuantityExport.field(row.id)];
      for (key in keys) {
        final value = cell(row, key);
        values.push(["width", "height", "sill", "area"].contains(key) ? value : QuantityExport.field(value));
      }
      output.push(values.join(","));
    }
    for (row in lines) append(row);
    append(total);
    return output.join("\r\n") + "\r\n";
  }

  public function layout(title:String, keys:Array<String>):Result<PaperContent, String> {
    final rows = [for (row in lines)[for (key in keys) cell(row, key)]];
    final pages = try Table.layout(title, [for (key in keys) heading(key)], rows, [for (key in keys) cell(total, key)],
      compact: keys.contains("tag"));
    return Ok(pages[0]);
  }
}
