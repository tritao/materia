package materia.arch;

import materia.arch.BuildingSheetInput.SheetInput;
import materia.bim.core.Boundary.Face;
import materia.drawing.Sheet;
import std.collections.ReadonlyArray;
import std.document.StructureEdit;
import std.json.Json;

/** A view that needs a place on a new sheet. */
private struct SetView {
  public final id:String;
  public final title:String;
  public final dimensions:Bool;
}

/** Paper size and scale tried together. A `single` format is used only when it holds every view on one sheet. */
private struct SetFormat {
  public final paper:String;
  public final scale:Int;
  public final single:Bool;
}

/** Whole paper millimetres that contain one view with its caption and dimensions. */
private struct SetSize {
  public final width:Int;
  public final height:Int;
}

private struct SetPlace {
  public final view:SetView;
  public final x:Int;
  public final y:Int;
}

private struct SetLayout {
  public final format:SetFormat;
  public final pages:Array<Array<SetPlace>>;
}

private class SetRow {
  public final items:Array<Int> = [];
  public var width = 0;
  public var height = 0;

  public function new() {}
}

/** Lays out the standard sheets of a building: every floor plan, the four elevations and the sections. */
class DrawingSet {
  static inline final GAP = 10;
  static inline final LEFT = 12;
  static inline final TOP = 12;
  /** Paper kept clear on the right, and under the views for the title block. */
  static inline final RIGHT = 12;
  static inline final BOTTOM = 33;

  static final FORMATS:ReadonlyArray<SetFormat> = [
    SetFormat("A3", 50, true),
    SetFormat("A3", 100, false),
    SetFormat("A3", 200, false),
    SetFormat("A1", 200, false),
    SetFormat("A1", 500, false),
    SetFormat("A1", 1000, false),
    SetFormat("A1", 2000, false),
    SetFormat("A1", 5000, false)
  ];

  static final TABLE_FORMATS:ReadonlyArray<SetFormat> = [
    SetFormat("A3", 1, true),
    SetFormat("A2", 1, true),
    SetFormat("A1", 1, true),
    SetFormat("A0", 1, true),
    SetFormat("A3", 1, false),
    SetFormat("A2", 1, false),
    SetFormat("A1", 1, false),
    SetFormat("A0", 1, false)
  ];

  static function quote(s:String):String return Json.print(Text(s));

  /**
   * Adds the missing elevations, a section when there is none, and sheets for the views that no sheet shows yet.
   * Sheets with views are kept. Untouched blank sheets are replaced, so they do not print as empty pages.
   */
  public static function create(plan:Plan):Result<Plan, String> {
    if (!plan.levels.exists(l -> l.spaces.length > 0 || l.polygons.length > 0))
      return Err("Draw at least one room before creating a drawing set");
    final root = plan.binding.document.roots[0];
    final sheets = plan.binding.value.sheet;
    final shown:Map<String, Bool> = [];
    for (s in sheets) {
      for (v in s.viewport) {
        if (v.services == "" && !SectionDetail.cropped(v)) shown.set(v.view, true);
      }
    }

    final plans = [for (l in plan.levels) if (!shown.exists(l.id)) SetView(l.id, l.label, true)];
    final fronts:Array<SetView> = [];
    final added:Array<StructureEdit> = [];
    final fresh = Authoring.allocator(plan);
    final elevations = NamedElevation.list(plan);
    // Going round the building puts a long and a short side next to each other.
    for (side in [South, East, North, West]) {
      final facing = elevations.filter(e -> e.side == side);
      if (facing.exists(e -> shown.exists(e.id))) continue;
      var id:String;
      var name:String;
      if (facing.length > 0) {
        id = facing[0].id;
        name = facing[0].name;
      } else {
        id = fresh();
        name = freeName(NamedElevation.title(side), elevations);
        added.push(Insert(root,
          'elevation ${quote(name)} #$id { from = ${quote(NamedElevation.title(side).toLowerCase())} }'));
      }
      fronts.push(SetView(id, name.toLowerCase().contains("elevation") ? name : name + " elevation", false));
    }
    final sections = NamedSection.list(plan);
    if (sections.length == 0) {
      final cut = middle(plan, fresh());
      sections.push(cut);
      added.push(Insert(root,
        'section ${quote(cut.name)} #${cut.id} { plane = "${cut.alongX ? "xz" : "yz"}" offset = ${cut.offset}mm }'));
    }
    final cuts = [for (s in sections) if (!shown.exists(s.id))
      SetView(s.id, s.name.toLowerCase().contains("section") ? s.name : "Section " + s.name, false)];
    if (plans.length + fronts.length + cuts.length == 0)
      return Err("Every floor plan, elevation and section is already on a sheet");

    final binding = try plan.binding.restructure(added);
    final groups = [plans, fronts.concat(cuts)];
    final layouts = try arrange(binding, groups, plan.framing);
    final blank = sheets.filter(untouched);
    final numbers = [for (s in sheets) if (!untouched(s)) s.number.trim()];
    final titles = [
      "Floor plans",
      if (fronts.length == 0) "Sections" else if (cuts.length == 0) "Elevations" else if (cuts.length == 1)
        "Elevations & section" else "Elevations & sections"
    ];
    final edits:Array<StructureEdit> = [];
    for (s in blank) {
      final block = binding.document.byId(s.header.id ?? "");
      if (block != null) edits.push(Delete(block));
    }
    // Blank sheets are still in this document, so a new block never takes over the ID of a deleted one.
    final next = Authoring.reserve(binding.document);
    for (i in 0...groups.length) {
      final layout = layouts[i];
      if (layout == null) continue;
      var serial = i == 0 ? 101 : 201;
      for (j in 0...layout.pages.length) {
        while (numbers.contains("A" + serial)) serial++;
        numbers.push("A" + serial);
        edits.push(Insert(binding.document.roots[0],
          sheetText(next(), next, j == 0 ? titles[i] : '${titles[i]} (${j + 1})',
          "A" + serial, layout.format, layout.pages[j])));
      }
    }
    return plan.resolveBinding(try binding.restructure(edits));
  }

  /**
   * Builds a complete, generic delivery drawing set for any N-storey building:
   * one dedicated floor plan sheet per storey (with dimensions), roof plan (when roofs exist),
   * four cardinal elevations, longitudinal and cross sections, and multi-storey room, door,
   * and window schedules grouped by storey. Existing user sheets are preserved.
   */
  public static function createDeliverySet(plan:Plan):Result<Plan, String> {
    if (!plan.levels.exists(l -> l.spaces.length > 0 || l.polygons.length > 0 || l.walls.length > 0))
      return Err("Draw at least one room before creating a drawing set");
    final root = plan.binding.document.roots[0];
    final sheets = plan.binding.value.sheet;
    final shown:Map<String, Bool> = [];
    for (s in sheets) {
      for (v in s.viewport) {
        if (v.services == "" && !SectionDetail.cropped(v)) shown.set(v.view, true);
      }
    }

    final added:Array<StructureEdit> = [];
    final fresh = Authoring.allocator(plan);
    final groups:Array<Array<SetView>> = [];
    final titles:Array<String> = [];
    final baseSerials:Array<Int> = [];
    final tableFlags:Array<Bool> = [];

    // 1. Dedicated floor plan sheet per storey (A101, A102, ...).
    for (l in plan.levels) {
      if (shown.exists(l.id)) continue;
      if (l.spaces.length == 0 && l.polygons.length == 0 && l.walls.length == 0) continue;
      final lower = l.label.toLowerCase();
      final sheetTitle = if (lower.contains("plan")) l.label else if (lower.contains("floor")) l.label
        + " plan" else l.label + " floor plan";
      groups.push([SetView(l.id, l.label, true)]);
      titles.push(sheetTitle);
      baseSerials.push(101);
      tableFlags.push(false);
    }

    // 2. Dedicated roof plan sheet when the building has roofs.
    if (plan.building.roofs.length > 0 && !shown.exists(Sheets.roofPlanView)) {
      groups.push([SetView(Sheets.roofPlanView, "Roof plan", false)]);
      titles.push("Roof plan");
      baseSerials.push(151);
      tableFlags.push(false);
    }

    // 3. Cardinal elevations (A201, ...).
    final fronts:Array<SetView> = [];
    final elevations = NamedElevation.list(plan);
    for (side in [South, East, North, West]) {
      final facing = elevations.filter(e -> e.side == side);
      if (facing.exists(e -> shown.exists(e.id))) continue;
      var id:String;
      var name:String;
      if (facing.length > 0) {
        id = facing[0].id;
        name = facing[0].name;
      } else {
        id = fresh();
        name = freeName(NamedElevation.title(side), elevations);
        added.push(Insert(root,
          'elevation ${quote(name)} #$id { from = ${quote(NamedElevation.title(side).toLowerCase())} }'));
      }
      fronts.push(SetView(id, name.toLowerCase().contains("elevation") ? name : name + " elevation", false));
    }
    if (fronts.length > 0) {
      groups.push(fronts);
      titles.push("Elevations");
      baseSerials.push(201);
      tableFlags.push(false);
    }

    // 4. Longitudinal & cross sections (A301, ...).
    final sections = NamedSection.list(plan);
    if (sections.length == 0) {
      final cutA = middle(plan, fresh());
      sections.push(cutA);
      added.push(Insert(root,
        'section ${quote(cutA.name)} #${cutA.id} { plane = "${cutA.alongX ? "xz" : "yz"}" offset = ${cutA.offset}mm }'));
      if (plan.levels.length > 1 || plan.building.roofs.length > 0) {
        final cutB = crossMiddle(plan, fresh(), !cutA.alongX, "B");
        sections.push(cutB);
        added.push(Insert(root,
          'section ${quote(cutB.name)} #${cutB.id} { plane = "${cutB.alongX ? "xz" : "yz"}" offset = ${cutB.offset}mm }'));
      }
    }
    final cuts = [for (s in sections) if (!shown.exists(s.id))
      SetView(s.id, s.name.toLowerCase().contains("section") ? s.name : "Section " + s.name, false)];
    if (cuts.length > 0) {
      groups.push(cuts);
      titles.push(cuts.length == 1 ? "Section" : "Sections");
      baseSerials.push(301);
      tableFlags.push(false);
    }

    // 5. Complete building-wide Room, Door, and Window schedules grouped by storey (A501, ...).
    final hasRooms = plan.levels.exists(l -> l.spaces.length > 0 || l.polygons.length > 0);
    var hasDoors = false;
    var hasWindows = false;
    for (l in plan.levels) {
      for (w in l.openingHosts()) {
        for (o in w.openings) {
          if (o.kind == "door") hasDoors = true;
          else if (o.kind == "window") hasWindows = true;
        }
      }
    }
    final usedScheduleNames:Map<String, Bool> = [];
    for (s in plan.binding.value.schedule) usedScheduleNames.set(s.header.labels[0].trim().toLowerCase(), true);
    function ensureSchedule(type:String, baseTitle:String):SetView {
      final existing = plan.binding.value.schedule.find(s -> s.type == type && (s.level ?? "") == "");
      if (existing != null) return SetView(existing.header.id ?? "", existing.header.labels[0], false);
      var title = baseTitle;
      var suffix = 2;
      while (usedScheduleNames.exists(title.toLowerCase())) title = '$baseTitle ${suffix++}';
      usedScheduleNames.set(title.toLowerCase(), true);
      final id = fresh();
      added.push(Insert(root, 'schedule ${quote(title)} #$id {\n  type = ${quote(type)}\n  groupBy = "storey"\n}'));
      return SetView(id, title, false);
    }
    if (hasRooms) {
      final roomView = ensureSchedule("rooms", "Room schedule");
      if (!shown.exists(roomView.id)) {
        groups.push([roomView]);
        titles.push("Room schedule");
        baseSerials.push(501);
        tableFlags.push(true);
      }
    }
    if (hasDoors) {
      final doorView = ensureSchedule("doors", "Door schedule");
      if (!shown.exists(doorView.id)) {
        groups.push([doorView]);
        titles.push("Door schedule");
        baseSerials.push(501);
        tableFlags.push(true);
      }
    }
    if (hasWindows) {
      final windowView = ensureSchedule("windows", "Window schedule");
      if (!shown.exists(windowView.id)) {
        groups.push([windowView]);
        titles.push("Window schedule");
        baseSerials.push(501);
        tableFlags.push(true);
      }
    }

    if (groups.length == 0) return Ok(plan);

    final binding = added.length == 0 ? plan.binding : try plan.binding.restructure(added);
    final layouts = try arrangeMixed(binding, groups, tableFlags, plan.framing);
    final blank = sheets.filter(untouched);
    final numbers = [for (s in sheets) if (!untouched(s)) s.number.trim()];
    final edits:Array<StructureEdit> = [];
    for (s in blank) {
      final block = binding.document.byId(s.header.id ?? "");
      if (block != null) edits.push(Delete(block));
    }
    final next = Authoring.reserve(binding.document);
    for (i in 0...groups.length) {
      final layout = layouts[i];
      if (layout == null) continue;
      var serial = baseSerials[i];
      for (j in 0...layout.pages.length) {
        while (numbers.contains("A" + serial)) serial++;
        numbers.push("A" + serial);
        edits.push(Insert(binding.document.roots[0],
          sheetText(next(), next, j == 0 ? titles[i] : '${titles[i]} (${j + 1})',
          "A" + serial, layout.format, layout.pages[j])));
      }
    }
    return plan.resolveBinding(try binding.restructure(edits));
  }

  static function crossMiddle(plan:Plan, id:String, alongX:Bool, name:String):NamedSection {
    final b = PlanDrawing.bounds(plan.levels, null, false);
    final low = alongX ? b.south : b.west;
    final high = alongX ? b.north : b.east;
    final centre = low + ((high - low) >> 1);
    function blocked(at:Int):Bool
      return plan.levels.exists(l -> l.walls.exists(w -> w.vertical != alongX
        && (alongX ? w.bottom() <= at && at <= w.top() : w.left() <= at && at <= w.right())));
    var offset = centre;
    for (step in 0...Math.floor((high - low) / 400)) {
      if (!blocked(centre + step * 100)) {
        offset = centre + step * 100;
        break;
      }
      if (!blocked(centre - step * 100)) {
        offset = centre - step * 100;
        break;
      }
    }
    return NamedSection(id, name, alongX, offset);
  }

  /** One layout for each group, supporting both scaled drawing groups and 1:1 schedule table groups. */
  static function arrangeMixed(binding:std.schema.Binding<BuildingInput>, groups:Array<Array<SetView>>,
      tableFlags:Array<Bool>, ?framing:FramingExtension):Result<Array<Null<SetLayout>>, String> {
    final fresh = Authoring.reserve(binding.document);
    final trials:Array<StructureEdit> = [];
    final keys:Map<String, String> = [];
    for (i in 0...groups.length) {
      final fmts = tableFlags[i] ? TABLE_FORMATS : FORMATS;
      for (format in fmts) {
        final key = '$i/${format.scale}';
        if (groups[i].length == 0 || keys.exists(key)) continue;
        final id = fresh();
        keys.set(key, id);
        trials.push(Insert(binding.document.roots[0],
          sheetText(id, fresh, "Trial", "trial " + id, format, [for (v in groups[i]) SetPlace(v, LEFT, TOP)])));
      }
    }
    final measured = try Plan.resolve(try binding.restructure(trials), 0, framing);
    final result:Array<Null<SetLayout>> = [];
    for (i in 0...groups.length) {
      var layout:Null<SetLayout> = null;
      final fmts = tableFlags[i] ? TABLE_FORMATS : FORMATS;
      for (format in fmts) {
        final key = keys.get('$i/${format.scale}');
        if (key == null) break;
        final trial = try Sheets.compose(measured, key);
        final sizes = [for (v in trial.views) SetSize(Math.ceil(v.width), Math.ceil(v.height))];
        final paper = try Sheet.size(format.paper);
        final pages = pack(groups[i], sizes, paper.w - LEFT - RIGHT, paper.h - TOP - BOTTOM);
        if (pages == null || (format.single && pages.length > 1)) continue;
        layout = SetLayout(format, pages);
        break;
      }
      if (layout == null && groups[i].length > 0) return Err("The building is too large for a drawing set on A1 paper");
      result.push(layout);
    }
    return Ok(result);
  }

  /** A sheet as the New sheet command leaves it. A renamed one is the user's, even without views. */
  static function untouched(sheet:SheetInput):Bool
    return sheet.viewport.length == 0 && sheet.header.labels[0] == "New sheet";

  static function freeName(name:String, used:Array<NamedElevation>):String {
    var result = name;
    var n = 2;
    while (used.exists(e -> e.name.trim() == result)) result = '$name ${n++}';
    return result;
  }

  /**
   * A cut through the middle of the building along its longer side. It steps aside from a wall that runs in the
   * cutting plane, because that would show as one solid block. The short name fits the cutting line on the plans.
   */
  static function middle(plan:Plan, id:String):NamedSection {
    final b = PlanDrawing.bounds(plan.levels, null, false);
    final alongX = b.east - b.west >= b.north - b.south;
    final low = alongX ? b.south : b.west;
    final high = alongX ? b.north : b.east;
    final centre = low + ((high - low) >> 1);
    function blocked(at:Int):Bool
      return plan.levels.exists(l -> l.walls.exists(w -> w.vertical != alongX
        && (alongX ? w.bottom() <= at && at <= w.top() : w.left() <= at && at <= w.right())));
    var offset = centre;
    for (step in 0...Math.floor((high - low) / 400)) {
      if (!blocked(centre + step * 100)) {
        offset = centre + step * 100;
        break;
      }
      if (!blocked(centre - step * 100)) {
        offset = centre - step * 100;
        break;
      }
    }
    return NamedSection(id, "A", alongX, offset);
  }

  static function sheetText(id:String, fresh:() -> String, title:String, number:String, format:SetFormat,
      places:Array<SetPlace>):String {
    var text = 'sheet ${quote(title)} #$id {\n  number = ${quote(number)}\n';
    if (format.paper != "A3") text += '  paper = ${quote(format.paper)}\n';
    for (p in places) {
      final option = p.view.dimensions ? " dimensions = true" : "";
      text += '  viewport ${quote(p.view.title)} #${fresh()} { view = ${quote(p.view.id)} scale = ${format.scale}'
        + '$option x = ${p.x}mm y = ${p.y}mm }\n';
    }
    return text + "}";
  }

  /** One layout for each group, null for a group without views. Trial sheets measure the views as they will print. */
  static function arrange(binding:std.schema.Binding<BuildingInput>, groups:Array<Array<SetView>>,
      ?framing:FramingExtension):Result<Array<Null<SetLayout>>, String> {
    final fresh = Authoring.reserve(binding.document);
    final trials:Array<StructureEdit> = [];
    final keys:Map<String, String> = [];
    for (i in 0...groups.length) {
      for (format in FORMATS) {
        final key = '$i/${format.scale}';
        if (groups[i].length == 0 || keys.exists(key)) continue;
        final id = fresh();
        keys.set(key, id);
        trials.push(Insert(binding.document.roots[0],
          sheetText(id, fresh, "Trial", "trial " + id, format, [for (v in groups[i]) SetPlace(v, LEFT, TOP)])));
      }
    }
    final measured = try Plan.resolve(try binding.restructure(trials), 0, framing);
    final result:Array<Null<SetLayout>> = [];
    for (i in 0...groups.length) {
      var layout:Null<SetLayout> = null;
      for (format in FORMATS) {
        final key = keys.get('$i/${format.scale}');
        if (key == null) break;
        final trial = try Sheets.compose(measured, key);
        final sizes = [for (v in trial.views) SetSize(Math.ceil(v.width), Math.ceil(v.height))];
        final paper = try Sheet.size(format.paper);
        final pages = pack(groups[i], sizes, paper.w - LEFT - RIGHT, paper.h - TOP - BOTTOM);
        if (pages == null || (format.single && pages.length > 1)) continue;
        layout = SetLayout(format, pages);
        break;
      }
      if (layout == null && groups[i].length > 0) return Err("The building is too large for a drawing set on A1 paper");
      result.push(layout);
    }
    return Ok(result);
  }

  /** Fills rows, then pages, in order. Captions in a row line up, and each page is centred. Null when a view is too big. */
  static function pack(views:Array<SetView>, sizes:Array<SetSize>, width:Int,
      height:Int):Null<Array<Array<SetPlace>>> {
    final pages:Array<Array<SetRow>> = [];
    var row = SetRow();
    var used = 0;
    for (i in 0...views.length) {
      final size = sizes[i];
      if (size.width > width || size.height > height) return null;
      final beside = row.items.length > 0 && row.width + GAP + size.width <= width;
      final taller = row.height.max(size.height);
      if (beside && used + taller <= height) {
        row.width += GAP + size.width;
        row.height = taller;
      } else {
        used += row.height + GAP;
        row = SetRow();
        row.width = size.width;
        row.height = size.height;
        if (pages.length == 0 || used + size.height > height) {
          pages.push([]);
          used = 0;
        }
        pages[pages.length - 1].push(row);
      }
      row.items.push(i);
    }
    return [for (rows in pages) {
      var wide = 0;
      var tall = (rows.length - 1) * GAP;
      for (r in rows) {
        wide = wide.max(r.width);
        tall += r.height;
      }
      final places:Array<SetPlace> = [];
      var y = TOP + ((height - tall) >> 1);
      for (r in rows) {
        var x = LEFT + ((width - wide) >> 1);
        for (i in r.items) {
          places.push(SetPlace(views[i], x, y + r.height - sizes[i].height));
          x += sizes[i].width + GAP;
        }
        y += r.height + GAP;
      }
      places;
    }];
  }
}
