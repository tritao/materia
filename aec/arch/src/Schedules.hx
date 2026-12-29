package materia.arch;

import materia.arch.BuildingSheetInput.ScheduleInput;
import materia.bim.core.QuantityQuery.ElementCategory;
import materia.bim.core.QuantityQuery;
import std.bytes.Bytes;
import std.expression.Value;
import std.json.Json;

/** Named schedules persist a query and column order. Quantities always come from the current building. */
class Schedules {
  public static function columns(s:ScheduleInput):Array<String> {
    if (OpeningSchedule.supports(s.type)) {
      return OpeningSchedule.displayColumns(OpeningSchedule.fromDefinition(s),
        s.columns);
    }
    if (s.columns.length > 0) return s.columns;
    if (s.type == "materials" && s.category == "skirting") return ["name", "skirting", "volume", "mass"];
    return defaults(s.type);
  }

  static function defaults(type:String):Array<String> {
    if (OpeningSchedule.supports(type)) return OpeningSchedule.columns(type);
    return type == "rooms" ? RoomSchedule.columns() : [
      "name",
      "elements",
      "area",
      "projected",
      "surface",
      "volume",
      "mass"
    ];
  }

  static function quote(value:String):String return Json.print(Text(value));

  public static function find(plan:Plan, id:String):Null<ScheduleInput>
    return plan.binding.value.schedule.find(s -> s.header.id == id);

  public static function query(s:ScheduleInput):QuantityQuery {
    final category:Null<ElementCategory> = switch s.category {
      case "wall": Walls;
      case "roof": Roofs;
      case "deck": Decks;
      case "skirting": Skirting;
      case "ceiling": Ceilings;
      case "finish": Finishes;
      case "wallfinish": WallFinishes;
      case "slab": Slabs;
      case "foundation": Foundations;
      default: null;
    }
    return QuantityQuery(level: s.level ?? "", category:, assembly: s.assembly, material: s.material);
  }

  internal static function validate(plan:Plan):Result<Plan, String> {
    final names:Map<String, Bool> = [];
    for (s in plan.binding.value.schedule) {
      final id = try Plan.identity(s.header);
      final name = s.header.labels[0].trim().toLowerCase();
      if (names.exists(name)) return Err('Duplicate schedule name on #$id');
      names.set(name, true);
      if (s.columns.length == 0 && plan.binding.document.byId(id)?.field("columns") != null)
        return Err('Empty columns on schedule #$id');
      if (OpeningSchedule.supports(s.type)) {
        if (s.category != "" || s.assembly != "" || s.material != "" || s.use != ""
          || (switch s.groupBy {
            case "" | "storey" | "size" | "type" | "summary" | "none": false;
            default: true;
          })) {
          return Err('Invalid opening filters or grouping on schedule #$id');
        }
      } else if (s.type == "rooms") {
        if (s.category != "" || s.assembly != "" || s.material != ""
          || (switch s.groupBy {
            case "" | "storey" | "use" | "none": false;
            default: true;
          })) {
          return Err('Invalid room filters or grouping on schedule #$id');
        }
      } else {
        if (s.use != ""
          || (s.groupBy != "" && s.groupBy != "material")) {
          return Err('Unsupported use or grouping on schedule #$id');
        }
        if (s.material != "" && !["project:", "catalog:", "layer:",
          "plain:"].exists(p -> s.material.startsWith(p) && s.material != p)) {
          return Err('Expected a scoped material key on schedule #$id');
        }
      }
      final keys = columns(s);
      final allowed = defaults(s.type);
      if (OpeningSchedule.supports(s.type)) allowed.push("quantity");
      if (s.type == "windows") allowed.push("hinge");
      if (s.type == "rooms") {
        for (key in RoomSchedule.finishColumns()) {
          if (!allowed.contains(key)) allowed.push(key);
        }
      }
      if (s.type == "materials") {
        for (column in ["length", "skirting", "raftEdge"]) allowed.push(column);
      }
      if (!keys.contains("name")) return Err('Schedule #$id needs a name column');
      final seen:Map<String, Bool> = [];
      for (column in keys) {
        if (seen.exists(column) || !allowed.contains(column))
          return Err('Unknown or repeated column "$column" on schedule #$id');
        seen.set(column, true);
      }
    }
    return Ok(plan);
  }

  static function filters(q:QuantityQuery):Array<{name:String, value:String}> return [
    {name: "level", value: q.level}, {
      name: "category",
      value: q.category == null ? "" : '${q.category}'.toLowerCase()
    },
    {name: "assembly", value: q.assembly}, {name: "material", value: q.material}
  ];

  static function roomFilters(q:RoomSchedule.RoomQuery):Array<{name:String, value:String}> return [
    {
      name: "level",
      value: q.level
    }, {
      name: "use",
      value: q.use
    }, {
      name: "groupBy",
      value: q.groupBy
    }
  ];

  public static function saveRooms(plan:Plan, id:String, title:String, q:RoomSchedule.RoomQuery,
      finishes:Bool = false):Result<Plan, String> {
    final next = roomFilters(q);
    if (id == "") {
      var fields = '  type = "rooms"\n';
      if (finishes) {
        fields += '  columns = [' + [for (key in RoomSchedule.finishColumns()) quote(key)].join(", ")
          + ']\n';
      }
      for (f in next) {
        if (f.value != "") fields += '  ${f.name} = ${quote(f.value)}\n';
      }
      return insert(plan, title, fields);
    }
    final original = find(plan, id);
    if (original == null || original.type != "rooms") return Err("Missing room schedule");
    return edit(plan, id, title, original, roomFilters(RoomSchedule.query(original)), next);
  }

  public static function saveOpenings(plan:Plan, id:String, title:String,
      q:OpeningSchedule.OpeningQuery):Result<Plan, String> {
    if (!OpeningSchedule.supports(q.type)) return Err("Choose doors or windows");
    function fields(query:OpeningSchedule.OpeningQuery)
      return [{name: "level", value: query.level}, {name: "groupBy", value: query.groupBy}];
    final next = fields(q);
    if (id == "") {
      var text = '  type = ${quote(q.type)}\n';
      for (f in next) {
        if (f.value != "") text += '  ${f.name} = ${quote(f.value)}\n';
      }
      return insert(plan, title, text);
    }
    final original = find(plan, id);
    if (original == null || original.type != q.type) return Err("Missing opening schedule");
    return edit(plan, id, title, original, fields(OpeningSchedule.fromDefinition(original)), next);
  }

  static function insert(plan:Plan, title:String, fields:String):Result<Plan, String> {
    final id = Authoring.allocator(plan)();
    final text = 'schedule ${quote(title.trim())} #$id {\n$fields}';
    return plan.resolveBinding(try plan.binding.restructure([Insert(plan.binding.document.roots[0], text)]));
  }

  public static function create(plan:Plan, title:String, q:QuantityQuery):Result<Plan, String> {
    var fields = '  type = "materials"\n';
    for (f in filters(q)) {
      if (f.value != "") fields += '  ${f.name} = ${quote(f.value)}\n';
    }
    return insert(plan, title, fields);
  }

  public static function duplicate(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "schedule") return Err("Missing schedule");
    final bytes = Bytes.ofString(plan.binding.document.source);
    var fields = "";
    for (f in block.fields) fields += '  ${f.name} = ' + bytes.getString(f.start, f.end - f.start) + "\n";
    final base = block.labels[0].trim() + " copy";
    var title = base;
    var n = 2;
    while (plan.binding.value.schedule.exists(s -> s.header.labels[0].trim().toLowerCase() == title.toLowerCase()))
      title = base + " " + n++;
    return insert(plan, title, fields);
  }

  public static function update(plan:Plan, id:String, title:String, q:QuantityQuery):Result<Plan, String> {
    final original = find(plan, id);
    if (original == null || original.type != "materials") return Err("Missing material schedule");
    return edit(plan, id, title, original, filters(query(original)), filters(q));
  }

  static function edit(plan:Plan, id:String, title:String, original:ScheduleInput,
      previous:Array<{name:String, value:String}>, next:Array<{name:String, value:String}>):Result<Plan, String> {
    var doc = plan.binding.document;
    for (i in 0...next.length) {
      final change = next[i];
      if (change.value == previous[i].value) continue;
      final block = doc.byId(id);
      if (block == null) return Err("Missing schedule");
      final field = block.field(change.name);
      if (field != null) {
        switch field.expression {
          case Text(_), Reference(_), Nil:
          default: return Err('Edit the ${change.name} expression in HXON');
        }
      }
      doc = try Plan.setText(doc, block, change.name, change.value);
    }
    final binding = doc == plan.binding.document ? plan.binding : try Plan.bindSource(doc.source);
    if (title.trim() == original.header.labels[0]) {
      return binding == plan.binding
        ? Ok(plan) : plan.resolveBinding(binding);
    }
    final target = binding.document.byId(id);
    if (target == null) return Err("Missing schedule");
    return plan.resolveBinding(try binding.restructure([Rename(target, 0, title.trim())]));
  }

  public static function remove(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "schedule") return Err("Missing schedule");
    for (sheet in plan.binding.value.sheet) {
      if (sheet.viewport.exists(v -> v.view == id))
        return Err('Remove the schedule from sheet ${sheet.number} first');
    }
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
  }
}
