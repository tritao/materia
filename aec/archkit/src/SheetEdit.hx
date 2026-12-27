package archkit;

import std.bytes.Bytes;
import std.document.Field;
import std.expression.Value;
import std.json.Json;

/** Each operation returns one validated snapshot. IDs are independent of sheet numbers. */
class SheetEdit {
  static function quote(s:String):String return Json.print(Text(s));

  public static function create(plan:Plan, ?copy:String):Result<Plan, String> {
    final pages = plan.binding.value.sheet;
    final original = pages.find(s -> s.header.id == copy);
    if (copy != null && original == null) return Err("Missing source sheet");
    final allocate = Authoring.allocator(plan);
    final id = allocate();
    var n = 101;
    while (pages.exists(s -> s.number.trim() == "A" + n)) n++;
    final title = original == null ? "New sheet" : original.header.labels[0] + " copy";
    var source = 'sheet ${quote(title)} #$id {\n  number = "A$n"\n';
    if (original != null) {
      final bytes = Bytes.ofString(plan.binding.document.source);
      // Preserve authored expressions on the copy, with fresh identities for every viewport.
      function fields(key:String, names:Array<String>):String {
        final block = plan.binding.document.byId(key);
        if (block == null) return "";
        var text = "";
        for (name in names) {
          final field = block.field(name);
          if (field != null) text += ' $name = ' + bytes.getString(field.start, field.end - field.start);
        }
        return text;
      }
      final settings = fields(original.header.id ?? "", [
        "paper",
        "portrait",
        "discipline",
        "drawnBy",
        "checkedBy",
        "status"
      ]);
      if (settings != "") source += " " + settings + "\n";
      for (v in original.viewport) {
        final values = fields(v.header.id ?? "", [
          "view",
          "scale",
          "x",
          "y",
          "dimensions",
          "pinnedDimensions",
          "services",
          "cropLeft",
          "cropBottom",
          "cropWidth",
          "cropHeight"
        ]);
        source += '  viewport ${quote(v.header.labels[0])} #${allocate()} {$values }\n';
      }
    }
    return plan.resolveBinding(try plan.binding.restructure([Insert(plan.binding.document.roots[0], source + "}")]));
  }

  public static function update(plan:Plan, id:String, number:String, title:String, paper:String,
      portrait:Bool, ?details:drawingkit.Sheet.SheetDetails):Result<Plan, String> {
    final sheet = plan.binding.value.sheet.find(s -> s.header.id == id);
    final block = plan.binding.document.byId(id);
    if (sheet == null || block == null) return Err("Missing sheet");
    final edits:Array<{field:Field, value:Value}> = [];
    final serial = block.field("number");
    if (serial == null) return Err("Missing sheet number");
    if (number.trim() != sheet.number) edits.push({field: serial, value: Text(number.trim())});
    var extra = "";
    if (details != null) {
      for (item in [
        {name: "drawnBy", existing: sheet.drawnBy, input: details.drawnBy},
        {name: "checkedBy", existing: sheet.checkedBy, input: details.checkedBy},
        {name: "status", existing: sheet.status, input: details.status}
      ]) {
        final value = item.input.trim();
        if (value == item.existing) continue;
        final fieldName = item.name;
        final field = block.field(fieldName);
        if (field == null) extra += ' $fieldName = ' + quote(value);
        else if (field.expression is Text(_)) edits.push({field: field, value: Text(value)});
        else return Err('Edit the $fieldName formula in Code');
      }
    }
    if (paper != sheet.paper) {
      final field = block.field("paper");
      if (field == null) extra += ' paper = ${quote(paper)}';
      else edits.push({field: field, value: Text(paper)});
    }
    if (portrait != sheet.portrait) {
      final field = block.field("portrait");
      if (field == null) extra += ' portrait = $portrait';
      else edits.push({field: field, value: Boolean(portrait)});
    }
    var next = try plan.binding.edit(edits);
    if (title.trim() != sheet.header.labels[0]) {
      final target = next.document.byId(id);
      if (target == null) return Err("Missing sheet");
      next = try next.restructure([Rename(target, 0, title.trim())]);
    }
    if (extra == "") return next == plan.binding ? Ok(plan) : plan.resolveBinding(next);
    // Defaults have no token to edit. Insert after the required number in the updated snapshot.
    final anchor = next.document.byId(id)?.field("number");
    if (anchor == null) return Err("Missing sheet number");
    final bytes = Bytes.ofString(next.document.source);
    return plan.reload(bytes.getString(0, anchor.end) + extra + bytes.getString(anchor.end, bytes.length - anchor.end));
  }

  public static function revise(plan:Plan, id:String, code:String, date:String,
      description:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "sheet") return Err("Select a sheet");
    if (code.trim() == "") return Err("Enter a revision code");
    final key = Authoring.allocator(plan)();
    final source =
      'revision ${quote(code.trim())} #$key { date = ${quote(date.trim())} description = ${quote(description.trim())} }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(block, source)]));
  }

  public static function remove(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || (block.kind != "sheet" && block.kind != "viewport")) return Err("Missing sheet or viewport");
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
  }

  public static function rescale(plan:Plan, id:String, scale:Int):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    final field = block?.field("scale");
    if (block == null || block.kind != "viewport" || field == null) return Err("Missing viewport scale");
    return plan.resolveBinding(try plan.binding.edit([{field: field, value: Number(scale, "")}]));
  }

  public static function pinnedDimensions(plan:Plan, id:String, enabled:Bool):Result<Plan, String> {
    for (sheet in plan.binding.value.sheet) {
      for (v in sheet.viewport) {
        if (v.header.id == id) {
          if (!plan.levels.exists(l -> l.id == v.view)) return Err("Select a floor plan viewport");
          if (v.pinnedDimensions == enabled) return Ok(plan);
          return Authoring.option(plan, id, "pinnedDimensions", Boolean(enabled));
        }
      }
    }
    return Err("Select a viewport");
  }

  public static function dimensions(plan:Plan, id:String, enabled:Bool):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "viewport") return Err("Select a viewport");
    final field = block.field("dimensions");
    if (field != null) return plan.resolveBinding(try plan.binding.edit([{field: field, value: Boolean(enabled)}]));
    if (!enabled) return Ok(plan);
    final anchor = block.field("scale");
    if (anchor == null) return Err("Missing scale");
    final bytes = Bytes.ofString(plan.binding.document.source);
    return plan.reload(bytes.getString(0, anchor.end) + " dimensions = true" + bytes.getString(anchor.end,
      bytes.length - anchor.end));
  }

  public static function place(plan:Plan, id:String, view:String, scale:Int):Result<Plan, String> {
    final sheet = plan.binding.document.byId(id);
    final target = plan.binding.document.byId(view);
    final special = view == Sheets.registerView || view == Sheets.roofPlanView;
    if (sheet == null || sheet.kind != "sheet" || (target == null && !special))
      return Err("Missing sheet or view");
    final title = target != null ? target.labels[0] : view == Sheets.roofPlanView ? "Roof plan" : "Drawing register";
    final table = Sheets.isTable(plan, view);
    if (table) scale = 1;
    final key = Authoring.allocator(plan)();
    final option = plan.levels.exists(l -> l.id == view) ? " dimensions = true" : "";
    final text =
      'viewport ${quote(title)} #$key { view = ${quote(view)} scale = $scale$option x = 12mm y = 12mm }';
    final inserted = try plan.resolveBinding(try plan.binding.restructure([Insert(sheet, text)]));
    final page = try Sheets.compose(inserted, id);
    final item = page.views.pop();
    if (item == null || item.id != key) return Err("Missing new viewport");
    final position = page.available(item.width, item.height);
    if (position == null && view == Sheets.registerView)
      return Err("No room for the drawing register. Place it on a new sheet or choose larger paper.");
    if (position == null && table) return Err("No room for this schedule. Move other views or choose a larger sheet.");
    if (position == null) return Err("No room at this scale. Choose a smaller drawing or larger paper.");
    return Sheets.move(inserted, key, position.x, position.y);
  }
}
