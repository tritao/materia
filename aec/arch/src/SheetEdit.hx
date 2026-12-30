package materia.arch;

import materia.bim.core.Opening;
import materia.bim.core.Storey;
import materia.drawing.Sheet.PaperContent;
import materia.drawing.Sheet.Viewport;
import materia.drawing.SheetAnnotations;
import materia.drawing.SheetAnnotations.AutoBalloonAnchor;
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

/** A callout balloon in the model millimetres of `viewId`. A blank `item` takes the next free number. */
typedef BalloonSpec = {
  final viewId:String;
  final txModelMm:Float;
  final tyModelMm:Float;
  final lxModelMm:Float;
  final lyModelMm:Float;
  final ?item:String;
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
      for (b in original.sheetBalloon) {
        final oldId = b.header.id ?? "";
        final mappedView = idMap.get(b.view) ?? b.view;
        final values = fields(oldId, ["item", "tx", "ty", "lx", "ly"]);
        source += '  sheetBalloon ${quote(b.header.labels[0])} #${allocate()} { view = ${quote(mappedView)}$values }\n';
      }
    }
    return plan.resolveBinding(try plan.binding.restructure([Insert(plan.binding.document.roots[0], source + "}")]));
  }

  public static function update(plan:Plan, id:String, number:String, title:String, paper:String,
      portrait:Bool, ?details:materia.drawing.Sheet.SheetDetails):Result<Plan, String> {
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
      || (block.kind != "sheet" && block.kind != "viewport" && !isAnnotation(block.kind))) {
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
        for (b in sheet.sheetBalloon) {
          if (removedIds.exists(b.view)) {
            final bid = b.header.id;
            final child = bid == null ? null : plan.binding.document.byId(bid);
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

  /** Add a callout balloon that follows the viewport `spec.viewId` on `sheetId`. */
  public static function addBalloon(plan:Plan, sheetId:String, spec:BalloonSpec):Result<Plan, String> {
    final sheet = plan.binding.document.byId(sheetId);
    final def = plan.binding.value.sheet.find(s -> s.header.id == sheetId);
    if (sheet == null || sheet.kind != "sheet" || def == null) return Err("Missing sheet");
    if (!spec.txModelMm.isFinite() || !spec.tyModelMm.isFinite() || !spec.lxModelMm.isFinite()
      || !spec.lyModelMm.isFinite()) {
      return Err("Balloon coordinates must be finite");
    }
    final viewId = spec.viewId.trim();
    final page = try Sheets.compose(plan, sheetId);
    if (page.viewportById(viewId)?.transform == null) return Err("Place balloons on a scaled view");
    final typed = spec.item?.trim() ?? "";
    final item = typed != "" ? typed : nextBalloonNumber([for (b in def.sheetBalloon) b.item]);
    final text = balloonText(Authoring.allocator(plan)(), viewId, item, {x: spec.txModelMm, y: spec.tyModelMm},
      {x: spec.lxModelMm, y: spec.lyModelMm});
    return plan.resolveBinding(try plan.binding.restructure([Insert(sheet, text)]), plan.idHighWater);
  }

  /**
   * Adds a balloon for every door, window and cabinet run on the storey of the floor plan `viewId`, set around the view
   * clear of each other. Doors and windows take the numbers of their schedule marks. Items that this view already
   * has a balloon for are left as they are, so running it again adds only what is new.
   */
  public static function autoBalloonOpeningsAndCabinets(plan:Plan, sheetId:String,
      viewId:String):Result<Plan, String> {
    final sheet = plan.binding.document.byId(sheetId);
    final def = plan.binding.value.sheet.find(s -> s.header.id == sheetId);
    if (sheet == null || sheet.kind != "sheet" || def == null) return Err("Missing sheet");
    final view = def.viewport.find(v -> v.header.id == viewId);
    final level = view == null ? null : plan.levels.find(l -> l.id == view.view);
    if (level == null) return Err("Select a floor plan viewport");
    final page = try Sheets.compose(plan, sheetId);
    final vp = page.viewportById(viewId);
    if (vp == null || vp.transform == null) return Err("Select a floor plan viewport");

    final targets = tagTargets(plan, level);
    if (targets.length == 0) return Err("This floor plan has no doors, windows or cabinets to tag");
    final present = [for (b in def.sheetBalloon) if (b.view == viewId) b.item.trim().toUpperCase() => true];
    final anchors:Array<AutoBalloonAnchor> = [];
    for (t in targets) {
      if (present.exists(t.item.toUpperCase())) continue;
      final p = vp.modelToPaper(t.x, t.y);
      if (p != null) anchors.push(AutoBalloonAnchor(t.item, p.x, p.y));
    }
    if (anchors.length == 0) return Ok(plan);

    // The layout keeps clear of views, so balloons already on the sheet stand in for small ones.
    for (b in def.sheetBalloon) {
      final head = page.viewportById(b.view)?.modelToPaper(b.lx.amount, b.ly.amount);
      if (head == null) continue;
      page.views.push(Viewport.paper("", head.x - BALLOON_RADIUS, head.y - BALLOON_RADIUS,
        PaperContent(BALLOON_RADIUS * 2.0, BALLOON_RADIUS * 2.0, [])));
    }
    final allocate = Authoring.allocator(plan);
    final inserts:Array<std.document.StructureEdit> = [];
    for (b in SheetAnnotations.layoutAutoBalloons(page, vp, anchors)) {
      final target = vp.paperToModel(b.targetX, b.targetY);
      final head = vp.paperToModel(b.x, b.y);
      if (target == null || head == null) continue;
      inserts.push(Insert(sheet, balloonText(allocate(), viewId, b.itemNumber, target, head)));
    }
    return plan.resolveBinding(try plan.binding.restructure(inserts), plan.idHighWater);
  }

  static final BALLOON_RADIUS = 3.6;

  /** What the floor plan of `level` can be tagged with, at the middle of each item in model millimetres. */
  static function tagTargets(plan:Plan, level:Storey):Array<{item:String, x:Float, y:Float}> {
    final result:Array<{item:String, x:Float, y:Float}> = [];
    for (w in level.walls) {
      for (o in w.openings) {
        final along = o.along + o.width * 0.5;
        result.push({
          item: openingItem(plan, o),
          x: w.x + (w.vertical ? 0.0 : along),
          y: w.y + (w.vertical ? along : 0.0)
        });
      }
    }
    for (room in level.polygons) {
      for (part in room.parts) {
        if (part.floor) continue;
        for (o in part.openings) {
          final p = part.point(o.along + o.width * 0.5, 0.0);
          result.push({item: openingItem(plan, o), x: p.x, y: p.y});
        }
      }
    }
    // Cabinet runs count through the building, as doors and windows do, so no two storeys share a tag.
    var run = 0;
    for (l in plan.levels) {
      for (w in l.walls) {
        for (cabRun in w.allCabinetRuns()) {
          final box = PlanDrawing.cabinetFootprint(w, cabRun);
          run++;
          if (l.id == level.id)
            result.push({item: 'K$run', x: (box.west + box.east) * 0.5, y: (box.south + box.north) * 0.5});
        }
      }
    }
    return result;
  }

  /** The schedule mark of an opening. An automatic one, such as D01, drops its padding to fit the balloon. */
  static function openingItem(plan:Plan, o:Opening):String {
    final mark = plan.openingTag(o.id);
    final prefix = o.kind == "door" ? "D" : "W";
    if (mark.startsWith(prefix + "0")) {
      switch Int.parse(mark.removePrefix(prefix)) {
        case Ok(n) if (n > 0): return '$prefix$n';
        default:
      }
    }
    return mark;
  }

  static function balloonText(id:String, viewId:String, item:String, target:{x:Float, y:Float},
      head:{x:Float, y:Float}):String
    return 'sheetBalloon ${quote(item)} #$id { view = ${quote(viewId)} item = ${quote(item)} '
      + 'tx = ${fmt(target.x)}mm ty = ${fmt(target.y)}mm lx = ${fmt(head.x)}mm ly = ${fmt(head.y)}mm }';

  static function nextBalloonNumber(existing:Array<String>):String {
    var n = 1;
    while (existing.exists(item -> item.trim() == '$n')) n++;
    return '$n';
  }

  /** Set the paper distance between an associative dimension's line and the points it measures. */
  public static function moveAssocDimOffset(plan:Plan, sheetId:String, id:String,
      offsetMm:Float):Result<Plan, String> {
    final item = plan.binding.value.sheet.find(s -> s.header.id == sheetId)?.assocDim?.find(a -> a.header.id == id);
    if (item == null) return Err("Select a dimension on this sheet");
    return setLengths(plan, id, [{name: "offset", from: item.offset.amount, to: offsetMm}]);
  }

  /** Centre a detail callout on another point of its parent view. The enlarged view keeps its place on the sheet. */
  public static function moveDetailCallout(plan:Plan, sheetId:String, id:String, cxModelMm:Float,
      cyModelMm:Float):Result<Plan, String> {
    final item = plan.binding.value.sheet.find(s -> s.header.id == sheetId)?.detail?.find(d -> d.header.id == id);
    if (item == null) return Err("Select a detail callout on this sheet");
    return setLengths(plan, id, [
      {name: "cx", from: item.cx.amount, to: cxModelMm},
      {name: "cy", from: item.cy.amount, to: cyModelMm}
    ]);
  }

  /** Shift a section cut line by a distance in the model millimetres of its view. Its direction does not change. */
  public static function moveSectionCut(plan:Plan, sheetId:String, id:String, dxModelMm:Float,
      dyModelMm:Float):Result<Plan, String> {
    final item = plan.binding.value.sheet.find(s -> s.header.id == sheetId)?.sectionCut?.find(c -> c.header.id == id);
    if (item == null) return Err("Select a section cut on this sheet");
    return setLengths(plan, id, [
      {name: "x1", from: item.x1.amount, to: item.x1.amount + dxModelMm},
      {name: "y1", from: item.y1.amount, to: item.y1.amount + dyModelMm},
      {name: "x2", from: item.x2.amount, to: item.x2.amount + dxModelMm},
      {name: "y2", from: item.y2.amount, to: item.y2.amount + dyModelMm}
    ]);
  }

  /** Put the centre of a balloon on another point, in the model millimetres of its view. Its target stays. */
  public static function moveBalloon(plan:Plan, sheetId:String, id:String, lxModelMm:Float,
      lyModelMm:Float):Result<Plan, String> {
    final item = plan.binding.value.sheet.find(s -> s.header.id == sheetId)?.sheetBalloon?.find(b -> b.header.id == id);
    if (item == null) return Err("Select a balloon on this sheet");
    return setLengths(plan, id, [
      {name: "lx", from: item.lx.amount, to: lxModelMm},
      {name: "ly", from: item.ly.amount, to: lyModelMm}
    ]);
  }

  /** Remove one annotation of `sheetId`. A detail callout takes the dimensions and balloons on its view with it. */
  public static function removeAnnotation(plan:Plan, sheetId:String, id:String):Result<Plan, String> {
    final sheet = plan.binding.document.byId(sheetId);
    if (sheet == null || sheet.kind != "sheet") return Err("Missing sheet");
    if (!sheet.children.exists(c -> c.id == id && isAnnotation(c.kind)))
      return Err("Select an annotation on this sheet");
    return remove(plan, id);
  }

  static function isAnnotation(kind:String):Bool return switch kind {
    case "assoc_dim" | "detail" | "section_cut" | "sheetBalloon": true;
    default: false;
  }

  /** Writes only the lengths that change, as one edit. A formula is kept and refused. */
  static function setLengths(plan:Plan, id:String,
      changes:Array<{name:String, from:Float, to:Float}>):Result<Plan, String> {
    var doc = plan.binding.document;
    for (c in changes) {
      if (!c.to.isFinite()) return Err("Annotation coordinates must be finite");
      if (Math.abs(c.to - c.from) < 0.005) continue;
      final block = doc.byId(id);
      if (block == null) return Err("Missing annotation");
      final field = block.field(c.name);
      if (field != null) {
        switch field.expression {
          case Decimal(_, _), Negative(Decimal(_, _)):
          default: return Err('Annotation #$id has a formula-driven ${c.name}. Edit it in Code');
        }
      }
      doc = try doc.setField(block, c.name, '${fmt(c.to)}mm').mapErr(p -> p.message);
    }
    if (doc == plan.binding.document) return Ok(plan);
    return plan.resolveBinding(try plan.binding.rebind(doc), plan.idHighWater);
  }

  /** Remove every dimension, detail, section cut and balloon from `sheetId`. */
  public static function clearAnnotations(plan:Plan, sheetId:String):Result<Plan, String> {
    final sheet = plan.binding.document.byId(sheetId);
    if (sheet == null || sheet.kind != "sheet") return Err("Missing sheet");
    final deletes:Array<std.document.StructureEdit> = [];
    for (child in sheet.children) {
      if (isAnnotation(child.kind)) deletes.push(Delete(child));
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
