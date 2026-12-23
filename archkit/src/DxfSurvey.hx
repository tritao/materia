package archkit;

import archkit.BuildingInput.DxfImportInput;
import std.json.Json;

class DxfLayer {
  public final name:String;
  public var role:String;
  public var points = 0;
  public var lines = 0;

  public function new(name:String, role:String) {
    this.name = name;
    this.role = role;
  }
}

/** Model-space survey entities. Keep raw rows so a mapping change can
    rebuild the candidate without touching the source file or the plan. */
class DxfSurvey {
  public static final roles = ["ignore", "points", "boundary", "breaklines", "contours"];
  public final file:String;
  public final layers:Array<DxfLayer> = [];
  final names:Map<String, DxfLayer> = [];
  final spots:Array<{layer:DxfLayer, row:Array<String>, line:Int}> = [];
  final paths:Array<{layer:DxfLayer, flags:Int, vertices:Array<Array<String>>}> = [];

  public static function validate(recipe:DxfImportInput):Result<Bool, String> {
    _ = try Plan.identity(recipe.header);
    if (!["m", "mm", "cm", "ft"].contains(recipe.units)) return Err("Choose DXF units m, mm, cm or ft");
    final seen:Map<String, Bool> = [];
    for (entry in recipe.dxfLayer) {
      final name = entry.header.labels[0].trim().toUpperCase();
      if (name == "" || seen.exists(name)) return Err("Use unique DXF layer names");
      if (!roles.contains(entry.role)) return Err("Unknown DXF layer role " + entry.role);
      seen.set(name, true);
    }
    return Ok(true);
  }

  public function new(path:String, recipe:Null<DxfImportInput>) {
    file = path.replace("\\", "/").split("/").pop() ?? "";
    if (recipe != null) for (entry in recipe.dxfLayer)
      layer(entry.header.labels[0], entry.role);
  }

  function layer(name:String, role:String):DxfLayer {
    final key = name.trim().toUpperCase();
    final known = names.get(key);
    if (known != null) return known;
    final item = new DxfLayer(name, role);
    names.set(key, item);
    layers.push(item);
    return item;
  }

  public function parse(text:String, reuse:Bool):Result<Bool, String> {
    final list = text.trim().split("\n");
    if (list.length % 2 != 0) return Err("Expected ASCII DXF group pairs");
    var section = "", kind = "", start = 0;
    var fields:Map<String, String> = [];
    var active:Null<DxfLayer> = null;
    var vertices:Array<Array<String>> = [];
    function row(id:String, code:String):Array<String> return [
      fields.get("5") ?? id,
      fields.get("10") ?? "",
      fields.get("20") ?? "",
      fields.get("30") ?? "",
      code
    ];
    for (i in 0...(list.length / 2).toInt()) {
      final key = list[2 * i].trim(), value = list[2 * i + 1].trim();
      if (key == "0") {
        if (active != null) {
          if (kind == "SEQEND") active = null;
          else if (kind == "VERTEX") vertices.push(row("V" + start, active.name));
          else return Err("Incomplete DXF survey polyline");
        } else if (section == "ENTITIES" && fields.get("67") != "1" && (kind == "POINT" || kind == "POLYLINE")) {
          final name = fields.get("8") ?? "0";
          final role = switch name.toUpperCase() {
            case "BOUNDARY": "boundary";
            case "BREAKLINE": "breaklines";
            default: "ignore";
          };
          final item = layer(name, reuse || kind == "POINT" ? "ignore" : role);
          if (kind == "POINT") {
            if (!reuse && item.role == "ignore") item.role = "points";
            item.points++;
            spots.push({layer: item, row: row("P" + (spots.length + 1), name), line: start});
          } else {
            if (!reuse && role != "ignore") item.role = role;
            item.lines++;
            active = item;
            vertices = [];
            paths.push({layer: item, flags: Int.parse(fields.get("70") ?? "0").unwrapOr(0), vertices: vertices});
          }
        }
        kind = value;
        if (kind == "ENDSEC") section = "";
        start = 2 * i + 1;
        fields = [];
      } else if (kind == "SECTION" && key == "2") section = value;
      else fields.set(key, value);
    }
    if (active != null || kind != "EOF") return Err("Incomplete ASCII DXF");
    if (spots.length + paths.length == 0) return Err("No model-space POINT or POLYLINE entities found");
    return Ok(true);
  }

  public function map(data:SurveyImport):Result<Bool, String> {
    for (item in layers) {
      if (!roles.contains(item.role)) return Err("Unknown DXF layer role " + item.role);
      if (item.role == "ignore") continue;
      if ((item.role == "points" ? item.points : item.lines) == 0)
        return Err("Missing matching entities on " + item.name + ". Remap or ignore this layer.");
    }
    for (spot in spots) if (spot.layer.role == "points") {
      if (spot.row.contains("")) return Err("Missing DXF point coordinates at line " + spot.line);
      if (data.rows.length >= 2000) return Err("Import at most 2000 survey points");
      data.rows.push(spot.row);
      data.lines.push(spot.line);
    }
    for (path in paths) {
      final role = path.layer.role;
      if (role == "ignore" || role == "points") continue;
      final closed = (path.flags & 1) != 0;
      if ((path.flags & 94) != 8 || (role == "boundary" && !closed) || (role == "breaklines" && closed))
        return Err("Use a closed 3D boundary, open 3D breaklines or 3D contours on " + path.layer.name);
      final vertices = path.vertices.copy();
      if (vertices.length < (closed ? 3 : 2)) return Err("Incomplete polyline on " + path.layer.name);
      if (role == "contours") {
        final height = try Survey.decimal(vertices[0][3], 1);
        for (v in vertices) if ((try Survey.decimal(v[3], 1)) != height)
          return Err("Contour changes elevation on " + path.layer.name + ". Choose breaklines instead.");
        if (closed) vertices.push(vertices[0]);
      }
      data.paths.push({outer: role == "boundary", hole: false, vertices: vertices});
    }
    return Ok(true);
  }

  public static function setRole(plan:Plan, id:String, name:String, role:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "importDXF") return Err("Select a DXF source");
    final entry = block.children.find(c -> c.kind == "dxfLayer" && c.labels[0] == name);
    final field = entry?.field("role");
    if (field == null || !roles.contains(role)) return Err("Select a DXF layer role");
    switch field.expression {
      case Text(_):
      default: return Err("Edit the role formula in Code");
    }
    return plan.edited(try plan.binding.edit([{field: field, value: Text(role)}]));
  }

  public function declaration(data:SurveyImport, id:String):String {
    final entries = [for (item in layers) "  dxfLayer " + Json.print(Text(item.name)) + " { role = "
      + Json.print(Text(item.role)) + " }"];
    return "importDXF " + Json.print(Text(file)) + " #" + id + " {\n  units = " + Json.print(Text(data.units))
      + " skipDuplicates = " + data.skipDuplicates
      + (data.boundary.length > 0 ? " mappedBoundary = true" : "")
      + (data.breaklines.length > 0 ? " mappedBreaklines = true" : "") + "\n" + entries.join("\n") + "\n}";
  }
}
