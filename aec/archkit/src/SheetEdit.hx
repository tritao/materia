package archkit;

import std.bytes.Bytes;
import std.document.Field;
import std.expression.Value;
import std.json.Json;

typedef AssocDimSpec = {
  final viewId:String;
  final x1ModelMm:Float;
  final y1ModelMm:Float;
  final x2ModelMm:Float;
  final y2ModelMm:Float;
  final ?offsetMm:Float;
}

typedef DetailCalloutSpec = {
  final parentViewId:String;
  final cxModelMm:Float;
  final cyModelMm:Float;
  final ?radiusModelMm:Float;
  final ?magnification:Float;
  final ?label:String;
}

typedef SectionCutSpec = {
  final viewId:String;
  final x1ModelMm:Float;
  final y1ModelMm:Float;
  final x2ModelMm:Float;
  final y2ModelMm:Float;
  final ?lookX:Float;
  final ?lookY:Float;
  final ?label:String;
}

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
      final idMap = Map<String, String>();
      for (v in original.viewport) {
        final oldId = v.header.id ?? "";
        final newId = allocate();
        idMap.set(oldId, newId);
        final values = fields(oldId, [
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
        source += '  viewport ${quote(v.header.labels[0])} #$newId {$values }\n';
      }
      for (d in original.detail) {
        final oldId = d.header.id ?? "";
        final newId = allocate();
        idMap.set(oldId, newId);
        final mappedParent = idMap.get(d.parent) ?? d.parent;
        final values = fields(oldId, ["cx", "cy", "r", "mag", "dx", "dy"]);
        source += '  detail ${quote(d.header.labels[0])} #$newId { parent = ${quote(mappedParent)}$values }\n';
      }
      for (c in original.sectionCut) {
        final oldId = c.header.id ?? "";
        final mappedView = idMap.get(c.view) ?? c.view;
        final values = fields(oldId, ["x1", "y1", "x2", "y2", "lookX", "lookY"]);
        source += '  section_cut ${quote(c.header.labels[0])} #${allocate()} { view = ${quote(mappedView)}$values }\n';
      }
      for (a in original.assocDim) {
        final oldId = a.header.id ?? "";
        final oldView = a.header.labels[0].trim();
        final mappedView = idMap.get(oldView) ?? oldView;
        final values = fields(oldId, ["x1", "y1", "x2", "y2", "offset"]);
        source += '  assoc_dim ${quote(mappedView)} #${allocate()} {$values }\n';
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
    if (block == null
      || (block.kind != "sheet" && block.kind != "viewport" && block.kind != "detail" && block.kind != "assoc_dim"
      && block.kind != "section_cut")) {
      return Err("Missing sheet or viewport");
    }
    final deletes:Array<std.document.StructureEdit> = [Delete(block)];
    if (block.kind == "viewport" || block.kind == "detail") {
      final removedIds = [id => true];
      for (sheet in plan.binding.value.sheet) {
        for (d in sheet.detail) {
          if (d.parent == id) {
            final did = d.header.id;
            if (did != null) {
              removedIds.set(did, true);
              final child = plan.binding.document.byId(did);
              if (child != null) deletes.push(Delete(child));
            }
          }
        }
        for (c in sheet.sectionCut) {
          if (c.view == id) {
            final cid = c.header.id;
            final child = cid == null ? null : plan.binding.document.byId(cid);
            if (child != null) deletes.push(Delete(child));
          }
        }
        for (a in sheet.assocDim) {
          if (removedIds.exists(a.header.labels[0].trim())) {
            final aid = a.header.id;
            final child = aid == null ? null : plan.binding.document.byId(aid);
            if (child != null) deletes.push(Delete(child));
          }
        }
      }
    }
    return plan.resolveBinding(try plan.binding.restructure(deletes));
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
    final title = if (target != null) target.labels[0] else if (view == Sheets.roofPlanView) "Roof plan"
      else "Drawing register";
    final table = Sheets.isTable(plan, view);
    if (table) scale = 1;
    final key = Authoring.allocator(plan)();
    final option = plan.levels.exists(l -> l.id == view) ? " dimensions = true" : "";
    final text =
      'viewport ${quote(title)} #$key { view = ${quote(view)} scale = $scale$option x = 12mm y = 12mm }';
    final inserted = try plan.resolveBinding(try plan.binding.restructure([Insert(sheet, text)]));
    final page = try Sheets.compose(inserted, id);
    final item = page.viewportById(key);
    if (item == null) return Err("Missing new viewport");
    page.views.remove(item);
    final position = page.available(item.width, item.height);
    if (position == null && view == Sheets.registerView)
      return Err("No room for the drawing register. Place it on a new sheet or choose larger paper.");
    if (position == null && table) return Err("No room for this schedule. Move other views or choose a larger sheet.");
    if (position == null) return Err("No room at this scale. Choose a smaller drawing or larger paper.");
    return Sheets.move(inserted, key, position.x, position.y);
  }

  /** Add a model-space associative linear dimension anchored to `spec.viewId` on `sheetId`. */
  public static function addAssocDim(plan:Plan, sheetId:String, spec:AssocDimSpec):Result<Plan, String> {
    final sheet = plan.binding.document.byId(sheetId);
    if (sheet == null || sheet.kind != "sheet") return Err("Missing sheet");
    final offsetMm = spec.offsetMm ?? 8.0;
    if (!spec.x1ModelMm.isFinite() || !spec.y1ModelMm.isFinite() || !spec.x2ModelMm.isFinite()
      || !spec.y2ModelMm.isFinite() || !offsetMm.isFinite()) {
      return Err("Dimension coordinates must be finite");
    }
    final key = Authoring.allocator(plan)();
    final text = 'assoc_dim ${quote(spec.viewId.trim())} #$key { '
      + 'x1 = ${fmt(spec.x1ModelMm)}mm y1 = ${fmt(spec.y1ModelMm)}mm '
      + 'x2 = ${fmt(spec.x2ModelMm)}mm y2 = ${fmt(spec.y2ModelMm)}mm offset = ${fmt(offsetMm)}mm }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(sheet, text)]));
  }

  /** Add a magnified circular detail callout cropped from `spec.parentViewId` on `sheetId`. */
  public static function addDetailCallout(plan:Plan, sheetId:String, spec:DetailCalloutSpec):Result<Plan, String> {
    final sheet = plan.binding.document.byId(sheetId);
    final def = plan.binding.value.sheet.find(s -> s.header.id == sheetId);
    if (sheet == null || sheet.kind != "sheet" || def == null) return Err("Missing sheet");
    final radiusModelMm = spec.radiusModelMm ?? 1200.0;
    final magnification = spec.magnification ?? 2.5;
    if (!spec.cxModelMm.isFinite() || !spec.cyModelMm.isFinite() || !radiusModelMm.isFinite()
      || !magnification.isFinite()) {
      return Err("Detail parameters must be finite");
    }
    final chosen = nextCalloutLetter([for (d in def.detail) d.header.labels[0]], spec.label);
    final key = Authoring.allocator(plan)();
    final text = 'detail ${quote(chosen)} #$key { '
      + 'parent = ${quote(spec.parentViewId.trim())} cx = ${fmt(spec.cxModelMm)}mm cy = ${fmt(spec.cyModelMm)}mm '
      + 'r = ${fmt(radiusModelMm)}mm mag = ${fmt(magnification)} }';
    final inserted = try plan.resolveBinding(try plan.binding.restructure([Insert(sheet, text)]));
    final page = try Sheets.compose(inserted, sheetId);
    if (page.viewportById(key) == null)
      return Err("No room on the sheet for this detail callout. Move views or choose larger paper.");
    return Ok(inserted);
  }

  /** Add an ISO 128-40 cutting-plane callout on `spec.viewId` inside `sheetId`. */
  public static function addSectionCut(plan:Plan, sheetId:String, spec:SectionCutSpec):Result<Plan, String> {
    final sheet = plan.binding.document.byId(sheetId);
    final def = plan.binding.value.sheet.find(s -> s.header.id == sheetId);
    if (sheet == null || sheet.kind != "sheet" || def == null) return Err("Missing sheet");
    final lookX = spec.lookX ?? 0.0;
    final lookY = spec.lookY ?? 1.0;
    if (!spec.x1ModelMm.isFinite() || !spec.y1ModelMm.isFinite() || !spec.x2ModelMm.isFinite()
      || !spec.y2ModelMm.isFinite() || !lookX.isFinite() || !lookY.isFinite()) {
      return Err("Section cut coordinates must be finite");
    }
    final chosen = nextCalloutLetter([for (c in def.sectionCut) c.header.labels[0]], spec.label);
    final key = Authoring.allocator(plan)();
    final text = 'section_cut ${quote(chosen)} #$key { '
      + 'view = ${quote(spec.viewId.trim())} x1 = ${fmt(spec.x1ModelMm)}mm y1 = ${fmt(spec.y1ModelMm)}mm '
      + 'x2 = ${fmt(spec.x2ModelMm)}mm y2 = ${fmt(spec.y2ModelMm)}mm lookX = ${fmt(lookX)} lookY = ${fmt(lookY)} }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(sheet, text)]));
  }

  /** Remove all `assoc_dim`, `detail`, and `section_cut` annotations from `sheetId`. */
  public static function clearAnnotations(plan:Plan, sheetId:String):Result<Plan, String> {
    final sheet = plan.binding.document.byId(sheetId);
    if (sheet == null || sheet.kind != "sheet") return Err("Missing sheet");
    final deletes:Array<std.document.StructureEdit> = [];
    for (child in sheet.children) {
      if (child.kind == "assoc_dim" || child.kind == "detail" || child.kind == "section_cut") {
        deletes.push(Delete(child));
      }
    }
    if (deletes.length == 0) return Ok(plan);
    return plan.resolveBinding(try plan.binding.restructure(deletes));
  }

  static function nextCalloutLetter(existing:Array<String>, ?explicit:String):String {
    final trimmed = explicit?.trim() ?? "";
    if (trimmed != "") return trimmed;
    final used = Map<String, Bool>();
    for (item in existing) used.set(item.trim().toUpperCase(), true);
    for (i in 0...26) {
      final candidate = String.fromCharCode("A".code + i);
      if (!used.exists(candidate)) return candidate;
    }
    return 'D${existing.length + 1}';
  }

  static function fmt(v:Float):String {
    final r = v.roundTo(2);
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }
}
