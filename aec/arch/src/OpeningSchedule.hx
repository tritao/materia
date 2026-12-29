package materia.arch;

import materia.arch.BuildingSheetInput.ScheduleInput;
import materia.drawing.Sheet.PaperContent;
import materia.drawing.Table;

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
  public final quantity:Int = 1;
  public final references:String = "";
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
  public function total(showCount:Bool = true):OpeningLine return OpeningLine("",
    showCount ? title + " (" + rows.length + ")" : title, area,
    quantity: rows.length);

  public function summary():OpeningLine {
    final first = rows[0];
    function distinct(values:Array<String>):String {
      final result:Array<String> = [];
      for (value in values) {
        if (!result.contains(value)) result.push(value);
      }
      return result.join(", ");
    }
    return OpeningLine("", distinct([for (r in rows) r.name]), area,
      storey: distinct([for (r in rows) r.storey]), wall: distinct([for (r in rows) r.wall]),
      width: first.width, height: first.height, sill: first.sill, operation: first.operation,
      hinge: first.hinge, swing: first.swing, specification: first.specification,
      tag: [for (r in rows) r.tag].join(", "), quantity: rows.length,
      references: [for (r in rows) r.id].join(", "));
  }
}

class OpeningSchedule {
  public final lines:Array<OpeningLine>;
  public final count:Int;
  public final total:OpeningLine;
  public final query:OpeningQuery;

  public static function supports(type:String):Bool return type == "doors" || type == "windows";

  public static function fromDefinition(def:ScheduleInput):OpeningQuery
    return OpeningQuery(def.type, def.level ?? "", def.groupBy == "" ? "storey" : def.groupBy);

  public static function columns(type:String):Array<String> {
    final keys = ["tag", "name", "type", "storey", "wall", "width", "height", "operation"];
    if (type == "doors") {
      keys.push("hinge");
      keys.push("swing");
    } else {
      keys.push("sill");
    }
    keys.push("area");
    return keys;
  }

  public static function displayColumns(q:OpeningQuery, ?custom:Array<String>):Array<String> {
    final keys = custom != null && custom.length > 0 ? custom.copy() : columns(q.type);
    if (q.groupBy == "summary") {
      if (custom == null || custom.length == 0) {
        keys.remove("storey");
        keys.remove("wall");
        if (q.type == "windows") keys.insert(keys.indexOf("sill"), "hinge");
      }
      if (!keys.contains("quantity")) keys.insert(0, "quantity");
    }
    return keys;
  }

  public function new(plan:Plan, q:OpeningQuery) {
    query = q;
    final all = OpeningGroup("Total");
    final groups:Array<OpeningGroup> = [];
    final byKey:Map<String, OpeningGroup> = [];
    for (level in plan.levels) {
      if (q.level != "" && q.level != level.id) continue;
      for (wall in level.openingHosts()) {
        for (o in wall.openings) {
          if (o.kind + "s" != q.type) continue;
          final door = plan.door(o.id);
          final operation = if (o.operation != "") o.operation else if (door == null) "fixed" else "single";
          final hinge = if (o.hinged()) o.hinge else if (door != null && operation == "single") door.hinge else "";
          final swing = door == null || operation == "sliding" ? "" : door.swing;
          final block = plan.binding.document.byId(o.id);
          final type = block == null ? "" : OpeningTypes.typeId(block);
          final spec = plan.binding.document.byId(type);
          final label = spec == null ? "Individual" : spec.labels[0] + " #" + type;
          final row = OpeningLine(o.id, o.label, o.width * 0.001 * o.height * 0.001,
            level.id, level.label, wall.id, o.width, o.height, o.sill, operation, hinge, swing, label,
            plan.openingTag(o.id));
          all.add(row);
          if (q.groupBy == "none") continue;
          final size = o.width + " x " + o.height;
          final key = switch q.groupBy {
            case "summary": '$type/$size/${o.sill}/$operation/$hinge/$swing';
            case "type": type;
            case "size": size;
            default: level.id;
          }
          var group = byKey.get(key);
          if (group == null) {
            group = OpeningGroup(if (q.groupBy == "type") label else if (q.groupBy == "size") size else level.label);
            byKey.set(key, group);
            groups.push(group);
          }
          group.add(row);
        }
      }
    }
    final grouped:Array<OpeningLine> = [];
    for (group in groups) {
      if (q.groupBy == "summary") {
        grouped.push(group.summary());
        continue;
      }
      for (row in group.rows) grouped.push(row);
      grouped.push(group.total());
    }
    lines = q.groupBy == "none" ? all.rows : grouped;
    count = all.rows.length;
    total = all.total(q.groupBy != "summary");
  }

  public static function heading(key:String):String return switch key {
    case "quantity": "Qty";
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
    default: throw Exception('Unknown opening column "$key"');
  }

  public static function cell(row:OpeningLine, key:String):String {
    if (key == "quantity") return '${row.quantity}';
    if (row.id == "" && row.references == "" && key != "name" && key != "area") return "";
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
      case "area": '${row.area.roundTo(6)}';
      default: throw Exception('Unknown opening column "$key"');
    }
  }

  /** One quotation row per resolved insert, including individual type overrides.
      Heights are relative to the storey datum. These are design openings. */
  public static function supplierCsv(plan:Plan):String {
    final rows =
      ["tag,id,type_id,type,location,storey,wall,face,kind,operation,hinge,swing,width_mm,height_mm,base_mm,head_mm,cut_base_mm,frame_width_mm,frame_depth_mm,exterior_reveal_mm,frame,panel,panel_mm,panels,threshold,threshold_mm,sill_mm,sill_projection_mm,shade_projection_mm,shade_thickness_mm"];
    final text = QuantityExport.field;
    for (level in plan.levels) {
      function append(id:String, face:String, depth:Float, o:materia.bim.core.Opening):Void {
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
        ]) {
          fields.push('${v}');
        }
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
        ]) {
          fields.push('${v}');
        }
        rows.push(fields.join(","));
      }
      for (w in level.walls) {
        for (o in w.openings) append(w.id, w.face, w.assembly.thickness, o);
      }
      for (room in level.polygons) {
        for (p in room.parts) {
          if (!p.floor) {
            for (o in p.openings) append(p.start.id, "", p.depth, o);
          }
        }
      }
    }
    return rows.join("\r\n") + "\r\n";
  }

  public function csv(keys:Array<String>):String {
    final header = [query.groupBy == "summary" ? "Opening IDs" : "Opening ID"];
    for (key in keys) header.push(heading(key));
    final output = [header.join(",")];
    function append(row:OpeningLine):Void {
      final values = [QuantityExport.field(row.references == "" ? row.id : row.references)];
      for (key in keys) {
        final value = cell(row, key);
        values.push((switch key {
          case "quantity" | "width" | "height" | "sill" | "area": true;
          default: false;
        })
          ? value : QuantityExport.field(value));
      }
      output.push(values.join(","));
    }
    for (row in lines) append(row);
    append(total);
    return output.join("\r\n") + "\r\n";
  }

  public function layout(title:String, keys:Array<String>):Result<PaperContent, String> {
    final rows = [for (row in lines) [for (key in keys) cell(row, key)]];
    final pages = try Table.layout(title, [for (key in keys) heading(key)], rows, [for (key in keys) cell(total, key)],
      compact: keys.contains("tag"));
    return Ok(pages[0]);
  }
}
