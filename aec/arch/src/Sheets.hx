package materia.arch;

import materia.arch.BuildingSheetInput.ViewportInput;
import materia.bim.core.Orthographic;
import materia.bim.core.Storey;
import materia.drawing.Sheet;
import materia.drawing.Sheet.DrawingRevision;
import materia.drawing.Sheet.MarkStyle;
import materia.drawing.Sheet.PaperContent;
import materia.drawing.Sheet.SheetDetails;
import materia.drawing.Sheet.TitleBlock;
import materia.drawing.Sheet.Viewport;
import materia.drawing.SheetAnnotations;
import materia.drawing.SheetAnnotations.AssocDimSpec;
import materia.drawing.SheetAnnotations.BalloonSpec;
import materia.drawing.SheetAnnotations.DetailCalloutSpec;
import materia.drawing.SheetAnnotations.SectionCutSpec;
import std.text.Numbers;

/** Resolve stable drawing IDs against one immutable building snapshot. */
class Sheets {
  public static inline final registerView = "drawingRegister";
  public static inline final roofPlanView = "roofPlan";

  public static function isTable(plan:Plan, view:String):Bool
    return view == registerView || Schedules.find(plan, view) != null;

  /** Read metadata directly so a register can include its own sheet without composing it again. */
  static function register(plan:Plan, title:String):Result<PaperContent, String> {
    final rows:Array<Array<String>> = [];
    for (sheet in plan.binding.value.sheet) {
      final revision = sheet.revision.length == 0 ? null : sheet.revision[sheet.revision.length - 1];
      rows.push([
        sheet.number,
        sheet.header.labels[0],
        sheet.status,
        revision == null ? "" : revision.header.labels[0],
        revision?.date ?? ""
      ]);
    }
    final tables = try materia.drawing.Table.layout(title, ["Sheet", "Drawing title", "Status", "Rev", "Date"], rows);
    return Ok(tables[0]);
  }

  internal static function validate(plan:Plan):Result<Plan, String> {
    final numbers = Map<String, Bool>();
    for (sheet in plan.binding.value.sheet) {
      _ = try Plan.identity(sheet.header);
      _ = try Sheet.size(sheet.paper);
      final number = sheet.number.trim();
      if (number == "" || numbers.exists(number)) return Err('Missing or duplicate sheet number "$number"');
      numbers.set(number, true);
      for (text in [sheet.drawnBy, sheet.checkedBy, sheet.status]) {
        if (text.contains("\n") || text.contains("\r")) return Err("Use one line per title block field");
      }
      final codes = Map<String, Bool>();
      var previous = "";
      for (entry in sheet.revision) {
        _ = try Plan.identity(entry.header);
        final code = entry.header.labels[0].trim();
        if (code.contains("\n") || code.contains("\r") || codes.exists(code.toLowerCase()))
          return Err('Use a unique revision code on sheet $number');
        codes.set(code.toLowerCase(), true);
        if (entry.date.codePointCount() != 10 || std.time.DateTime.parseIso(entry.date).isErr())
          return Err("Enter a valid revision date in YYYY-MM-DD format");
        if (entry.date < previous) return Err('Revision $code predates the preceding revision on $number');
        previous = entry.date;
        if (entry.description.trim() == "" || entry.description.contains("\n") || entry.description.contains("\r"))
          return Err("Enter a one-line revision description");
      }
      final viewportIds = Map<String, Bool>();
      for (v in sheet.viewport) {
        final id = try Plan.identity(v.header);
        viewportIds.set(id, true);
        _ = try Plan.mm(v.x, 'Viewport #$id x');
        _ = try Plan.mm(v.y, 'Viewport #$id y');
        if (v.services != "" && !plan.levels.exists(l -> l.id == v.view))
          return Err('Services require a floor plan on viewport #$id');
        if (v.dimensions && !plan.levels.exists(l -> l.id == v.view))
          return Err('Dimension chains require a floor plan on viewport #$id');
        try SectionDetail.validate(v, id, NamedSection.find(plan, v.view) != null);
        if (isTable(plan, v.view)) {
          if (v.scale != 1) return Err('Table viewport #$id uses paper scale 1');
          continue;
        }
        if (v.scale <= 0) return Err('Viewport #$id needs a positive scale denominator');
        if (v.view == roofPlanView) {
          if (plan.building.roofs.length == 0) return Err('Roof plan viewport #$id requires a roof');
          continue;
        }
        if (!plan.levels.exists(l -> l.id == v.view) && NamedSection.find(plan, v.view) == null
          && !plan.building.serviceFrames.exists(f -> f.id == v.view)
          && !plan.building.serviceBoxes.exists(b -> b.id == v.view && b.spaces > 0)
          && NamedElevation.find(plan, v.view) == null) {
          return Err('Viewport #$id references missing view #${v.view}');
        }
      }
      final detailIds = Map<String, Bool>();
      for (d in sheet.detail) {
        final id = try Plan.identity(d.header);
        if (!viewportIds.exists(d.parent))
          return Err('Detail #$id references missing parent viewport #${d.parent}');
        _ = try finiteMm(d.cx, 'Detail #$id cx');
        _ = try finiteMm(d.cy, 'Detail #$id cy');
        final r = try finiteMm(d.r, 'Detail #$id r');
        if (r <= 0.1) return Err('Detail #$id needs a positive radius');
        if (!d.mag.isFinite() || d.mag < 1.2) return Err('Detail #$id magnification must be at least 1.2');
        _ = try finiteMm(d.dx, 'Detail #$id dx');
        _ = try finiteMm(d.dy, 'Detail #$id dy');
        detailIds.set(id, true);
      }
      for (c in sheet.sectionCut) {
        final id = try Plan.identity(c.header);
        if (!viewportIds.exists(c.view))
          return Err('Section cut #$id references missing viewport #${c.view}');
        final x1 = try finiteMm(c.x1, 'Section cut #$id x1');
        final y1 = try finiteMm(c.y1, 'Section cut #$id y1');
        final x2 = try finiteMm(c.x2, 'Section cut #$id x2');
        final y2 = try finiteMm(c.y2, 'Section cut #$id y2');
        final dx = x2 - x1;
        final dy = y2 - y1;
        if (dx * dx + dy * dy <= 1e-4) return Err('Section cut #$id needs distinct endpoints');
        if (!c.lookX.isFinite() || !c.lookY.isFinite())
          return Err('Section cut #$id look direction must be finite');
      }
      for (a in sheet.assocDim) {
        final id = try Plan.identity(a.header);
        final viewId = a.header.labels[0].trim();
        if (!viewportIds.exists(viewId) && !detailIds.exists(viewId))
          return Err('Associative dimension #$id references missing viewport #$viewId');
        _ = try finiteMm(a.x1, 'Associative dimension #$id x1');
        _ = try finiteMm(a.y1, 'Associative dimension #$id y1');
        _ = try finiteMm(a.x2, 'Associative dimension #$id x2');
        _ = try finiteMm(a.y2, 'Associative dimension #$id y2');
        _ = try finiteMm(a.offset, 'Associative dimension #$id offset');
      }
      for (b in sheet.sheetBalloon) {
        final id = try Plan.identity(b.header);
        if (!viewportIds.exists(b.view) && !detailIds.exists(b.view))
          return Err('Balloon #$id references missing viewport #${b.view}');
        if (b.item.trim() == "" || b.item.contains("\n") || b.item.contains("\r"))
          return Err('Balloon #$id needs a one-line item');
        _ = try finiteMm(b.tx, 'Balloon #$id tx');
        _ = try finiteMm(b.ty, 'Balloon #$id ty');
        _ = try finiteMm(b.lx, 'Balloon #$id lx');
        _ = try finiteMm(b.ly, 'Balloon #$id ly');
      }
    }
    return Ok(plan);
  }

  static function finiteMm(q:std.schema.Quantity, key:String):Result<Float, String> {
    final n = q.amount;
    if (q.dimension != "length" || !n.isFinite()) return Err('$key must be a finite length');
    return Ok(n);
  }

  public static function move(plan:Plan, id:String, x:Int, y:Int):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null) return Err('Missing viewport #$id');
    if (block.kind == "detail") {
      var sheetId = "";
      var curDx = 0.0;
      var curDy = 0.0;
      for (s in plan.binding.value.sheet) {
        for (d in s.detail) {
          if (d.header.id == id) {
            sheetId = s.header.id ?? "";
            curDx = d.dx.amount;
            curDy = d.dy.amount;
          }
        }
      }
      if (sheetId == "") return Err('Missing detail #$id');
      final page = try compose(plan, sheetId);
      final cur = page.viewportById(id);
      if (cur == null) return Err('Detail #$id is not placed on sheet');
      final nextDx = Math.round(curDx + (x - cur.x));
      final nextDy = Math.round(curDy + (y - cur.y));
      var doc = plan.binding.document;
      for (entry in [{name: "dx", val: nextDx}, {name: "dy", val: nextDy}]) {
        final existing = block.field(entry.name);
        if (existing != null) {
          switch existing.expression {
            case Decimal(_, _), Negative(Decimal(_, _)):
            default: return Err('Detail #$id has a formula-driven offset');
          }
        }
        final target = doc.byId(id);
        if (target == null) return Err('Missing detail #$id');
        doc = try doc.setField(target, entry.name, '${entry.val}mm').mapErr(p -> p.message);
      }
      return Plan.resolve(try plan.binding.rebind(doc), plan.idHighWater, plan.framing, plan.extensions);
    }
    if (block.kind != "viewport") return Err('Missing viewport #$id');
    final edits:Array<{field:std.document.Field, value:std.expression.Value}> = [];
    for (axis in ["x", "y"]) {
      final field = block.field(axis);
      if (field == null) return Err('Missing viewport $axis');
      switch field.expression {
        case Decimal(_, _), Negative(Decimal(_, _)):
        default: return Err('Viewport #$id has a formula-driven position');
      }
      edits.push({field: field, value: Number(axis == "x" ? x : y, "length")});
    }
    return Plan.resolve(try plan.binding.edit(edits), plan.idHighWater, plan.framing, plan.extensions);
  }

  public static function compose(plan:Plan, id:String, ?block:TitleBlock,
      ?framing:FramingExtension):Result<Sheet, String> {
    final def = plan.binding.value.sheet.find(s -> s.header.id == id);
    if (def == null) return Err('Unknown sheet #$id');
    final latest = def.revision.length == 0 ? null : def.revision[def.revision.length - 1];
    final page = Sheet(id, plan.label, def.header.labels[0], def.number, def.paper, def.portrait, {
      block: block,
      details: SheetDetails(def.drawnBy, def.checkedBy, def.status),
      revision: latest == null ? null : DrawingRevision(latest.header.labels[0], latest.date, latest.description)
    });
    var quantities:Null<materia.bim.core.QuantitySchedule> = null;
    for (v in def.viewport) {
      if (v.view == registerView) {
        final table = try register(plan, v.header.labels[0]);
        page.views.push(Viewport.paper(v.header.id ?? "", v.x.amount, v.y.amount, table));
        continue;
      }
      final schedule = Schedules.find(plan, v.view);
      if (schedule != null && OpeningSchedule.supports(schedule.type)) {
        final openings = OpeningSchedule(plan, OpeningSchedule.fromDefinition(schedule));
        final table = try openings.layout(schedule.header.labels[0], Schedules.columns(schedule));
        page.views.push(Viewport.paper(v.header.id ?? "", v.x.amount, v.y.amount, table));
        continue;
      }
      if (schedule != null && schedule.type == "rooms") {
        final rooms = RoomSchedule(plan, RoomSchedule.query(schedule));
        final table = try rooms.layout(schedule.header.labels[0], Schedules.columns(schedule));
        page.views.push(Viewport.paper(v.header.id ?? "", v.x.amount, v.y.amount, table));
        continue;
      }
      if (schedule != null) {
        final data = quantities ?? materia.bim.core.QuantitySchedule(plan.building);
        quantities = data;
        final result = data.summarize(Schedules.query(schedule));
        final table = try ScheduleTable.layout(schedule, result);
        page.views.push(Viewport.paper(v.header.id ?? "", v.x.amount, v.y.amount, table));
        continue;
      }
      if (v.view == roofPlanView) {
        if (plan.building.roofs.length == 0) return Err('Roof plan viewport #${v.header.id ?? ""} requires a roof');
        page.views.push(roofPlan(plan, v));
        continue;
      }
      final level = plan.levels.find(l -> l.id == v.view);
      if (level != null) {
        page.views.push(floor(plan, level, v));
      }
      else {
        if (framing != null && framing != plan.framing) {
          final overrideView = framing.customViewport(plan, v);
          if (overrideView != null) {
            page.views.push(overrideView);
            continue;
          }
        }
        var customMatched = false;
        for (bext in plan.extensions) {
          final custom = bext.customViewport(plan, v);
          if (custom != null) {
            page.views.push(custom);
            customMatched = true;
            break;
          }
        }
        if (customMatched) continue;
        final board = plan.building.serviceBoxes.exists(b -> b.id == v.view) ? try BoardSchedule.resolve(plan) : null;
        if (board != null) {
          page.views.push(Viewport.paper(v.header.id ?? "", v.x.amount, v.y.amount, try board.layout()));
          continue;
        }
        final cut = NamedSection.find(plan, v.view);
        final front = NamedElevation.find(plan, v.view);
        var drawing:Orthographic;
        if (cut != null) drawing = Orthographic(plan.building, Cut(cut.alongX, cut.offset));
        else if (front != null) drawing = Orthographic(plan.building, Exterior(front.side));
        else return Err('Missing drawing #${v.view}');
        page.views.push(SectionDetail.cropped(v) ? SectionDetail.compose(drawing, v) : vertical(drawing, v,
          plan.dimensions));
      }
    }
    for (cut in def.sectionCut) {
      _ = SheetAnnotations.appendSectionCut(page,
        SectionCutSpec(cut.header.labels[0], cut.view, cut.x1.amount, cut.y1.amount, cut.x2.amount,
        cut.y2.amount, cut.lookX, cut.lookY));
    }
    for (d in def.detail) {
      final detailId = d.header.id ?? "";
      final spec = DetailCalloutSpec(detailId, d.header.labels[0], d.parent, d.cx.amount, d.cy.amount,
        d.r.amount, d.mag);
      final detailVp = SheetAnnotations.buildDetailViewport(page, spec, d.dx.amount, d.dy.amount);
      if (detailVp != null) page.views.push(detailVp);
    }
    for (ad in def.assocDim) {
      final viewId = ad.header.labels[0].trim();
      final vp = page.viewportById(viewId);
      if (vp == null) continue;
      final first = page.marks.length;
      _ = SheetAnnotations.appendAssocDim(page,
        AssocDimSpec(ad.header.id ?? "", viewId, ad.x1.amount, ad.y1.amount, ad.x2.amount, ad.y2.amount,
        ad.offset.amount));
      raise(page, vp, first);
    }
    for (b in def.sheetBalloon) {
      final vp = page.viewportById(b.view);
      final head = vp?.modelToPaper(b.lx.amount, b.ly.amount);
      final target = vp?.modelToPaper(b.tx.amount, b.ty.amount);
      if (vp == null || head == null || target == null) continue;
      final first = page.marks.length;
      SheetAnnotations.appendBalloon(page,
        BalloonSpec(b.header.id ?? "", b.item.trim(), head.x, head.y, target.x, target.y));
      raise(page, vp, first);
    }
    return Ok(page);
  }

  /**
   * Moves the page marks from index `first` on into `vp`. Page marks are painted below every viewport, so the filled
   * rooms and walls of a floor plan would hide an annotation that lies over them.
   */
  static function raise(page:Sheet, vp:Viewport, first:Int):Void {
    for (index in first...page.marks.length) {
      final style = page.markStyles.get(index);
      _ = page.markStyles.remove(index);
      switch page.marks[index] {
        case Line(x, y, endX, endY, ink, stroke):
          vp.addMark(Line(x - vp.x, y - vp.y, endX - vp.x, endY - vp.y, ink, stroke), style);
        case Circle(cx, cy, r, ink, stroke): vp.addMark(Circle(cx - vp.x, cy - vp.y, r, ink, stroke), style);
        case Arc(cx, cy, r, start, sweep, ink, stroke):
          vp.addMark(Arc(cx - vp.x, cy - vp.y, r, start, sweep, ink, stroke), style);
        case Box(x, y, w, h, ink, stroke): vp.addMark(Box(x - vp.x, y - vp.y, w, h, ink, stroke), style);
        case Polygon(points, ink, stroke):
          vp.addMark(Polygon([for (p in points) {x: p.x - vp.x, y: p.y - vp.y}], ink, stroke), style);
        case Label(x, y, text, size, ink): vp.addMark(Label(x - vp.x, y - vp.y, text, size, ink), style);
        case VerticalLabel(x, y, text, size, ink):
          vp.addMark(VerticalLabel(x - vp.x, y - vp.y, text, size, ink), style);
      }
    }
    page.marks.truncate(first);
  }

  // Reserve a shorter bar for narrow viewports to leave room for their names.
  static function planInset(width:Float):Float return width < 72 ? 27.0 : 37.0;

  static function frame(v:ViewportInput, format:DimensionFormat, left:Float, bottom:Float, right:Float, top:Float,
      ?widthSpan:{left:Float, right:Float}):Viewport {
    final view = Viewport(v.header.id ?? "", v.header.labels[0], v.x.amount, v.y.amount, v.scale,
      {left: left, bottom: bottom, right: right, top: top},
      {captionInset: widthSpan == null ? null : planInset});
    final y = view.py(bottom) + 6;
    final start = widthSpan?.left ?? left;
    final finish = widthSpan?.right ?? right;
    final a = view.px(start), b = view.px(finish);
    if (v.services == "" && b - a > 20) {
      SheetDimensions.dimension(view, format, false, [start, finish], {edge: 0, row: y, overall: true, local: true});
    }
    return view;
  }

  static function vertical(drawing:Orthographic, v:ViewportInput, format:DimensionFormat):Viewport {
    final view = frame(v, format, drawing.left, drawing.bottom, drawing.right, drawing.top);
    for (s in drawing.ground) {
      view.marks.push(Line(view.px(s.u), view.py(s.z), view.px(s.endU), view.py(s.endZ),
        "#548044", 0.5));
    }
    for (s in drawing.proposed) {
      view.marks.push(Line(view.px(s.u), view.py(s.z), view.px(s.endU), view.py(s.endZ),
        "#b45b24", 0.6));
    }
    if (drawing.faces.length == 0 && drawing.ground.length == 0) {
      view.label(view.width / 2, view.height / 2,
        "Empty cut", 3, view.width);
    }
    for (f in drawing.faces) {
      final ink = switch f.kind {
        case WallBody: "#f4f1ea";
        case Floor: "#b5c5ce";
        case Cover: f.layerIndex % 2 == 0 ? "#536878" : "#b9cad6";
        case Girder: "#7193a3";
        case Flight, Post, Door: "#c89262";
        case Window: "#a7dae3";
      }
      final outline = f.outline;
      if (outline == null) view.rect(f.left, f.bottom, f.right, f.top, ink);
      else view.marks.push(Polygon([for (p in outline) {x: view.px(p.u), y: view.py(p.z)}], ink, 0.18));
    }
    return view;
  }

  static function floor(plan:Plan, level:Storey, v:ViewportInput):Viewport {
    final ext = PlanDrawing.bounds([level], plan.building.columns);
    var left:Float = ext.west;
    var bottom:Float = ext.south;
    var right:Float = ext.east;
    var top:Float = ext.north;
    for (w in level.walls) {
      left = Math.min(left, w.left());
      right = Math.max(right, w.right());
      bottom = Math.min(bottom, w.bottom());
      top = Math.max(top, w.top());
    }
    final foundation = plan.building.foundation;
    final strips = foundation != null && foundation.spec.level == level.id ? foundation.parts : [];
    final profiles = foundation != null && foundation.spec.level == level.id ? foundation.profiles : [];
    final pads = [for (pad in plan.building.pads) if (pad.column.base == level.id) pad.footprint];
    var minX = left;
    var minY = bottom;
    var maxX = right;
    var maxY = top;
    final raft = plan.building.raft;
    final mat = raft != null && raft.spec.level == level.id ? raft.footprint : [];
    final polygonMat = raft != null && raft.spec.level == level.id ? raft.polygon : null;
    if (polygonMat != null) {
      for (edge in polygonMat.deck.edges) {
        minX = Math.min(minX, edge.a.x);
        maxX = Math.max(maxX, edge.a.x);
        minY = Math.min(minY, edge.a.y);
        maxY = Math.max(maxY, edge.a.y);
      }
    }
    for (path in profiles) {
      for (p in path) {
        minX = Math.min(minX, p.x);
        minY = Math.min(minY, p.y);
        maxX = Math.max(maxX, p.x);
        maxY = Math.max(maxY, p.y);
      }
    }
    for (p in strips.concat(pads).concat(mat)) {
      minX = Math.min(minX, p.west);
      minY = Math.min(minY, p.south);
      maxX = Math.max(maxX, p.east);
      maxY = Math.max(maxY, p.north);
    }
    final site = plan.building.terrain;
    if (site != null && level.id == plan.levels[0].id) {
      minX = Math.min(minX, site.low.x);
      minY = Math.min(minY, site.low.y);
      maxX = Math.max(maxX, site.high.x);
      maxY = Math.max(maxY, site.high.y);
    }
    final routes = v.services == ""
      ? [] : ServiceLayout.segments(plan).filter(r -> r.a.level == level.id && r.visible(v.services));
    for (r in routes) {
      for (p in [r.a, r.b]) {
        minX = Math.min(minX, p.x - 100);
        maxX = Math.max(maxX, p.x + 100);
        minY = Math.min(minY, p.y - 100);
        maxY = Math.max(maxY, p.y + 100);
      }
    }
    final pins = SheetWallDimensions(plan, level, v.scale, v.pinnedDimensions);
    minX = Math.min(minX, pins.west);
    minY = Math.min(minY, pins.south);
    maxX = Math.max(maxX, pins.east);
    maxY = Math.max(maxY, pins.north);
    // Expand the paper envelope without changing the model width dimension.
    final widthSpan = {left: minX, right: maxX};
    final notes = PlanNote.list(plan, level);
    final textSize = 3.0;
    for (note in notes) {
      final half = note.width(textSize) * v.scale / 2;
      minX = Math.min(minX, note.x - half);
      maxX = Math.max(maxX, note.x + half);
      minY = Math.min(minY, note.y - textSize * v.scale);
      maxY = Math.max(maxY, note.y + textSize * v.scale);
      final tip = note.tip;
      if (tip != null) {
        if (note.elbow) {
          final bend = note.bendX(note.x, tip.x, textSize * v.scale);
          minX = Math.min(minX, bend);
          maxX = Math.max(maxX, bend);
        }
        minX = Math.min(minX, tip.x);
        maxX = Math.max(maxX, tip.x);
        minY = Math.min(minY, tip.y);
        maxY = Math.max(maxY, tip.y);
      }
    }
    final markers = v.services == "" ? ElevationMarker.layout(plan, left, bottom, right, top, 3.75 * v.scale) : [];
    for (m in markers) {
      // Deduct the viewport margins from the symbol's paper extent.
      // Leave half a millimetre clear of the width dimension at the bottom.
      final radius = 2.25;
      final tip = 3.75;
      minX = Math.min(minX, m.x + (6 - (m.dx < 0 ? tip : radius)) * v.scale);
      maxX = Math.max(maxX, m.x - (6 - (m.dx > 0 ? tip : radius)) * v.scale);
      minY = Math.min(minY, m.y + (5.5 - (m.dy > 0 ? tip : radius)) * v.scale);
      maxY = Math.max(maxY, m.y - (4 - (m.dy < 0 ? tip : radius)) * v.scale);
    }
    var view:Viewport;
    if (v.dimensions) {
      // A leaf may swing beyond the facade. Enlarge the paper envelope, while
      // keeping the dimension endpoints on the actual building.
      var west = minX;
      var south = minY;
      var east = maxX;
      var north = maxY;
      for (w in level.walls) {
        for (cut in w.openings) {
          if (cut.kind == "door") {
            final side = PlanDrawing.symbol(w, cut, plan).side;
            if (w.vertical) {
              final x = w.x + side * 1.0 * cut.width;
              west = Math.min(west, x);
              east = Math.max(east, x);
            } else {
              final y = w.y - side * 1.0 * cut.width;
              south = Math.min(south, y);
              north = Math.max(north, y);
            }
          }
        }
      }
      // A tag that someone placed by hand does not push the dimensions out.
      final tags = OpeningTag.layout(plan, level, 0, 0, 1.0 / v.scale, 2.0, true).filter(t -> !t.leader);
      final eastRow = SheetDimensions.firstRow([for (t in tags) t.x + t.width / 2 - east / v.scale]);
      final southRow = SheetDimensions.firstRow([for (t in tags) t.y + t.height / 2 + south / v.scale]);
      view = Viewport(v.header.id ?? "", v.header.labels[0], v.x.amount, v.y.amount, v.scale,
        {left: west, bottom: south, right: east, top: north}, {
          extraRight: 22 + eastRow - SheetDimensions.near,
          extraBottom: 16 + southRow - SheetDimensions.near,
          captionInset: planInset
        });
      // Terraces belong on the drawing. The overall figures are for the house, from wall face to wall face.
      if (level.walls.length > 0) {
        final house = PlanDrawing.bounds([level], plan.building.columns, false);
        left = house.west;
        bottom = house.south;
        right = house.east;
        top = house.north;
        for (w in level.walls) {
          left = Math.min(left, w.left());
          bottom = Math.min(bottom, w.bottom());
          right = Math.max(right, w.right());
          top = Math.max(top, w.top());
        }
      }
      SheetDimensions.draw(view, level, {
        left: left,
        bottom: bottom,
        right: right,
        top: top,
        east: east,
        south: south,
        eastRow: eastRow,
        southRow: southRow
      }, plan.dimensions);
    } else if (pins.empty()) view = frame(v, plan.dimensions, minX, minY, maxX, maxY, widthSpan);
    else view = Viewport(v.header.id ?? "", v.header.labels[0], v.x.amount, v.y.amount, v.scale,
      {left: minX, bottom: minY, right: maxX, top: maxY}, {captionInset: planInset});
    final mid = view.height - 5;
    view.marks.push(Polygon(PlanNorth.arrow(PlanNorth.degrees(plan), 4, mid, 3.6), Sheet.accent, 0));
    view.label(10, mid, "N", 3, 5);
    final inset = planInset(view.width);
    final bar = PlanScale.fit(1.0 / v.scale, inset - 17);
    final cx = (13 + inset) / 2;
    view.label(cx, mid - 1.6, bar.label(), 2.5, inset - 14);
    for (i in 0...4) {
      view.marks.push(Box(cx - bar.span / 2 + i * bar.span / 4, mid + 0.9, bar.span / 4, 1.6,
        i % 2 == 0 ? Sheet.dark : "#ffffff", 0.15));
    }
    if (site != null && level.id == plan.levels[0].id) {
      for (s in site.contours)
        view.marks.push(Line(view.px(s.a.x), view.py(s.a.y), view.px(s.b.x), view.py(s.b.y), "#749768", 0.16));
    }
    if (site != null && level.id == plan.levels[0].id) {
      final vertices = site.vertices;
      function surveyLine(indices:Array<Int>, closed:Bool):Void {
        for (i in 0...(closed ? indices.length : indices.length - 1)) {
          final a = vertices[indices[i]];
          final b = vertices[indices[(i + 1) % indices.length]];
          view.marks.push(Line(view.px(a.x), view.py(a.y), view.px(b.x), view.py(b.y), closed ? "#106b66" : "#7d4abc",
            closed ? 0.45 : 0.3));
        }
      }
      surveyLine(site.boundary, true);
      for (s in site.meshLimits)
        view.marks.push(Line(view.px(s.a.x), view.py(s.a.y), view.px(s.b.x), view.py(s.b.y), "#106b66", 0.45));
      for (line in site.breaklines) surveyLine(line, false);
    }
    final work = plan.building.earthworks;
    if (work != null && level.id == plan.levels[0].id) {
      for (s in work.edges)
        view.marks.push(Line(view.px(s.a.x), view.py(s.a.y), view.px(s.b.x), view.py(s.b.y), "#b45b24", 0.3));
    }
    if (work != null && level.id == plan.levels[0].id) {
      for (s in work.wallLines)
        view.marks.push(Line(view.px(s.a.x), view.py(s.a.y), view.px(s.b.x), view.py(s.b.y), "#384453", 0.7));
    }
    for (p in mat) view.rect(p.west, p.south, p.east, p.north, "#dbe1e6", 0);
    for (floor in [true, false]) {
      if (!floor && polygonMat != null) {
        for (ring in polygonMat.deck.rings)
          view.marks.push(Polygon([for (p in ring) {x: view.px(p.x), y: view.py(p.y)}], "#dbe1e6", 0));
        if (polygonMat.rim != null) {
          for (ring in polygonMat.rim.rings)
            view.marks.push(Polygon([for (p in ring) {x: view.px(p.x), y: view.py(p.y)}], "#c6cfd8", 0));
        }
      }
      if (!floor) {
        for (path in profiles)
          view.marks.push(Polygon([for (p in path) {x: view.px(p.x), y: view.py(p.y)}], "#c6cfd8", 0));
      }
      for (polygon in level.polygons) {
        for (part in polygon.parts) {
          if (part.floor == floor) {
            view.marks.push(Polygon([for (p in part.path) {
              x: view.px(p.x),
              y: view.py(p.y)
            }],
              part.floor ? "#f4f7f6" : Sheet.dark, 0));
          }
        }
        if (floor) continue;
        for (part in polygon.parts) {
          for (o in part.openings) {
            function xy(u:Float, sv:Float):{x:Float, y:Float} {
              final p = part.point(o.along + u, sv);
              return {x: view.px(p.x), y: view.py(p.y)};
            }
            function rect(l:Float, r:Float, a:Float, b:Float, color:String):Void
              view.marks.push(Polygon([xy(l, a), xy(r, a), xy(r, b), xy(l, b)], color, 0.1));
            final t = part.depth / 2;
            final d = o.depthIn(part.depth) / 2;
            final c = o.frameCentre(part.depth);
            rect(0, o.width, -t, t, "#ffffff");
            if (o.kind == "window") rect(0, o.width, c - d, c + d, "#a7dae3");
            for (u in o.uprights()) rect(u, u + o.frame(), c - d, c + d, Sheet.dark);
            final side = plan.door(o.id)?.swing == "out" ? -o.inside : o.inside;
            for (dir in o.swings(o.hinge == "end" ? -1 : 1)) {
              final hinge = o.hingeOffset(dir);
              final radius = o.swingRadius();
              final h = xy(hinge, c);
              final open = xy(hinge, c + side * radius);
              final closed = xy(hinge + dir * radius, c);
              addDoorSwing(view, h, open, closed, radius / v.scale);
            }
          }
        }
        final x = view.px(polygon.center.x);
        final y = view.py(polygon.center.y);
        view.label(x, y - 2, polygon.label, 3.2, 40);
        view.label(x, y + 2, Numbers.fixed(polygon.usableM2, 1) + " m²", 2.7, 40, Sheet.accent);
      }
    }
    for (deck in level.decks) {
      for (p in deck.planParts()) {
        final guard = p.id.contains(":derived:guard-");
        view.rect(p.path[0].x, p.path[0].y, p.path[2].x, p.path[2].y, guard ? "#53677a" : "#e4ecec", guard ? 0 : 0.15);
      }
    }
    for (s in level.spaces) {
      for (p in s.parts) view.rect(p.x, p.y, p.east(), p.north(), "#f4f7f6", 0);
    }
    if (raft != null && raft.spec.level == level.id) {
      for (p in raft.edges)
        view.rect(p.west, p.south, p.east, p.north, "#c6cfd8", 0);
    }
    final boxes = NoteBox.layout(notes, view.px, view.py, textSize, 2.4);
    for (s in level.spaces) {
      final p = s.labelPart;
      final x = view.px(p.x + p.width / 2);
      final centre = view.py(p.y + p.depth / 2);
      final limit = p.width / v.scale - 4;
      for (item in s.furniture) {
        final b = item.bounds;
        view.rect(b.x, b.y, b.east(), b.north(), "#e4dbcb", 0.15);
        view.label(view.px(b.x + b.width / 2), view.py(b.y + b.depth / 2), item.label, 2.1, b.width / v.scale - 1);
      }
      if (s.furniture.length == 0 && p.depth / v.scale > 12) {
        final y = NoteBox.clearY(boxes, NoteBox(x, centre, Math.min(limit / 2, 20), 4), view.py(p.north()),
          view.py(p.y), 1);
        view.label(x, y - 2, plan.roomTag(s.id, plan.roomLabel(level, s)), 3.2, limit);
        view.label(x, y + 2, Numbers.fixed(s.areaM2(), 1) + " m²", 2.7, limit, Sheet.accent);
      } else if (s.furniture.length > 0 && p.depth / v.scale > 12 && limit > 6) {
        final obstacles = boxes.copy();
        for (item in s.furniture) {
          final b = item.bounds;
          obstacles.push(NoteBox(view.px(b.x + b.width / 2), view.py(b.y + b.depth / 2),
            b.width / v.scale / 2, b.depth / v.scale / 2));
        }
        final topY = view.py(p.north()) + 2.0;
        final bottomY = view.py(p.y) - 2.0;
        final leftX = view.px(p.x) + 2.0;
        final rightX = view.px(p.east()) - 2.0;
        final roomTitle = plan.roomTag(s.id, plan.roomLabel(level, s));
        final halfW = Math.min(limit / 2, Math.max(8.0, roomTitle.codePointCount() * 0.9));
        final halfH = 3.8;
        final candidatesX = [x, leftX + halfW + 1.0, rightX - halfW - 1.0];
        var placed = false;
        for (candX in candidatesX) {
          if (candX - halfW < leftX || candX + halfW > rightX) continue;
          final candY = NoteBox.clearY(obstacles, NoteBox(candX, centre, halfW, halfH), topY, bottomY, 0.8);
          final clear = candY - halfH >= topY && candY + halfH <= bottomY
            && !obstacles.exists(b -> Math.abs(b.x - candX) < b.halfWidth + halfW + 0.6
            && Math.abs(b.y - candY) < b.halfHeight + halfH + 0.6);
          if (clear) {
            final maxW = Math.min(limit, 2 * Math.min(candX - leftX, rightX - candX));
            view.label(candX, candY - 1.8, roomTitle, 2.8, maxW);
            view.label(candX, candY + 1.8, Numbers.fixed(s.areaM2(), 1) + " m²", 2.4, maxW, Sheet.accent);
            placed = true;
            break;
          }
        }
        if (!placed && p.depth / v.scale > 16) {
          view.label(x, centre - 1.8, roomTitle, 2.6, limit);
          view.label(x, centre + 1.8, Numbers.fixed(s.areaM2(), 1) + " m²", 2.2, limit, Sheet.accent);
        }
      }
    }
    for (p in pads) view.rect(p.west, p.south, p.east, p.north, "#bbc6d0", 0.15);
    for (p in strips) view.rect(p.west, p.south, p.east, p.north, "#c6cfd8", 0);
    if (foundation != null && foundation.spec.level == level.id) {
      for (r in foundation.risers)
        view.marks.push(Line(view.px(r.west), view.py(r.south), view.px(r.east), view.py(r.north), "#465970", 0.3));
    }
    if (level.walls.length == 0) {
      for (edge in level.boundaries) {
        view.marks.push(Line(view.px(edge.x1), view.py(edge.y1), view.px(edge.x2), view.py(edge.y2),
          Sheet.dark, edge.neighbor == null ? 0.45 : 0.2));
      }
    }
    for (w in level.walls) {
      view.rect(w.left(), w.bottom(), w.right(), w.top(), Sheet.dark, 0);
      for (o in w.openings) {
        final start = (w.vertical ? w.y : w.x) * 1.0 + o.along;
        final ink = "#ffffff";
        final depth = o.depthIn(w.assembly.thickness);
        final frameMid = o.frameCentre(w.assembly.thickness);
        final crossCentre = w.vertical ? w.x - frameMid : w.y + frameMid;
        if (w.vertical) view.rect(w.left(), start, w.right(), start + o.width, ink, 0.1);
        else view.rect(start, w.bottom(), start + o.width, w.top(), ink, 0.1);
        if (o.trim != null) {
          o.trim.plan(o, w.assembly.thickness, (u, t, b, d, strip) -> {
            final fill = strip ? "#e4e6e9" : Sheet.dark;
            if (w.vertical) view.rect(w.x - t - d, start + u, w.x - t, start + u + b, fill, 0.1);
            else view.rect(start + u, w.y + t, start + u + b, w.y + t + d, fill, 0.1);
          });
        }
        if (o.kind == "window" && !o.sliding() && !o.hinged()) {
          if (w.vertical) {
            view.rect(crossCentre - depth / 2, start, crossCentre + depth / 2, start + o.width, "#a7dae3",
              0.1);
          }
          else {
            view.rect(start, crossCentre - depth / 2, start + o.width, crossCentre + depth / 2, "#a7dae3", 0.1);
          }
        }
        for (u in o.uprights()) {
          final p = start + u;
          if (w.vertical) view.rect(crossCentre - depth / 2, p, crossCentre + depth / 2, p + o.frame(), Sheet.dark, 0);
          else view.rect(p, crossCentre - depth / 2, p + o.frame(), crossCentre + depth / 2, Sheet.dark, 0);
        }
        if (o.hinged()) {
          o.sashLine(depth, (x, y, u, t) -> {
            view.marks.push(Line(view.px(w.vertical ? crossCentre - y : start + x),
              view.py(w.vertical ? start + x : crossCentre + y),
              view.px(w.vertical ? crossCentre - t : start + u), view.py(w.vertical ? start + u : crossCentre + t),
              Sheet.dark, 0.35));
          });
        }
        if (o.sliding()) {
          for (i in 0...2) {
            final p = start + o.trackStart(i);
            final q = p + o.clearWidth() / 2;
            final cross = crossCentre + (i == 0 ? -0.25 : 0.25) * (w.vertical ? -1 : 1) * depth;
            if (w.vertical) {
              view.marks.push(Line(view.px(cross), view.py(p), view.px(cross), view.py(q), Sheet.dark,
                0.35));
            }
            else {
              view.marks.push(Line(view.px(p), view.py(cross), view.px(q), view.py(cross), Sheet.dark, 0.35));
            }
          }
        }
        final symbol = PlanDrawing.symbol(w, o, plan);
        for (dir in o.swings(symbol.direction)) {
          final hinge = start + o.hingeOffset(dir);
          final x = view.px(w.vertical ? crossCentre : hinge);
          final y = view.py(w.vertical ? hinge : crossCentre);
          final radius = o.swingRadius() / v.scale;
          final openX = x + (w.vertical ? radius * symbol.side : 0.0);
          final openY = y + (w.vertical ? 0.0 : radius * symbol.side);
          final closedX = x + (w.vertical ? 0.0 : radius * dir);
          final closedY = y + (w.vertical ? -radius * dir : 0.0);
          addDoorSwing(view, {x: x, y: y}, {x: openX, y: openY}, {x: closedX, y: closedY}, radius);
        }
      }
    }
    for (s in plan.building.stairs) {
      if (s.visible(level.id)) {
        StairDrawing.lines(s, level.id == s.spec.top, (x, y, u, sv, heavy) -> {
          view.marks.push(Line(view.px(x), view.py(y), view.px(u), view.py(sv), Sheet.dark, heavy ? 0.35 : 0.13));
        });
      }
    }
    for (b in plan.building.beams) {
      if (b.spec.level == level.id)
        view.rect(b.left, b.south, b.left + b.sizeX(), b.south + b.sizeY(), "#7193a3");
    }
    for (c in plan.building.columns) {
      if (c.crosses(level))
        view.rect(c.left(), c.south(), c.left() + c.width, c.south() + c.depth, "#c89262");
    }
    if (v.services == "") {
      for (cut in NamedSection.list(plan)) {
        if (cut.alongX ? cut.offset < bottom || cut.offset > top : cut.offset < left || cut.offset > right) continue;
        final at = cut.alongX ? view.py(cut.offset) : view.px(cut.offset);
        final start = cut.alongX ? view.px(left) : view.py(top);
        final end = cut.alongX ? view.px(right) : view.py(bottom);
        if (start < end) {
          view.addMark(cut.alongX ? Line(start, at, end, at, Sheet.accent, 0.18)
            : Line(at, start, at, end, Sheet.accent, 0.18),
            MarkStyle(dashArray: "3 2", styleName: "section-cut"));
        }
        view.label(cut.alongX ? end + 3 : at, cut.alongX ? at : end + 2, cut.name, 3, 5, Sheet.accent);
      }
    }
    for (tag in OpeningTag.layout(plan, level, view.px(0), view.py(0), 1.0 / v.scale, 2.0, true)) {
      final x = Math.max(tag.width / 2, Math.min(view.width - tag.width / 2, tag.x));
      final y = Math.max(tag.height / 2, Math.min(view.height - 10 - tag.height / 2, tag.y));
      if (tag.leader) view.marks.push(Line(tag.anchorX, tag.anchorY, x, y, Sheet.accent, 0.16));
      view.marks.push(Box(x - tag.width / 2, y - tag.height / 2, tag.width, tag.height, "#ffffff", 0.12));
      view.label(x, y, tag.text, 2.0, tag.width, Sheet.accent);
    }
    pins.draw(view, plan.dimensions);
    for (marker in markers) marker.draw(view);
    for (note in notes) {
      final tip = note.tip;
      if (tip == null) continue;
      final x = view.px(tip.x);
      final y = view.py(tip.y);
      final noteX = view.px(note.x);
      final cy = view.py(note.y);
      final end = note.elbow ? note.bendX(noteX, x, textSize) : noteX;
      view.marks.push(Line(x, y, end, cy, Sheet.accent, 0.22));
      if (note.elbow) view.marks.push(Line(end, cy, noteX, cy, Sheet.accent, 0.22));
      view.addMark(Circle(x, y, 0.75, Sheet.accent, 0), MarkStyle(styleName: "note-dot", fill: Sheet.accent));
    }
    for (note in notes) {
      final x = view.px(note.x);
      final y = view.py(note.y);
      final w = note.width(textSize);
      view.marks.push(Box(x - w / 2, y - 2.4, w, 4.8, "#ffffff", 0));
      view.marks.push(Label(x, y, note.text, textSize, Sheet.dark));
    }
    if (v.services != "") {
      for (f in plan.building.serviceFrames) {
        if (f.level == level.id)
          view.rect(f.x, f.y, f.x + f.width, f.y + f.depth, "#cfdde4", 0.25);
      }
    }
    for (b in plan.building.serviceBoxes) {
      if (b.level == level.id
        && (v.services == "all" || v.services == (b.spaces > 0 ? "electrical" : "telecom"))) {
        view.rect(b.x, b.y, b.x + b.width, b.y + b.depth, "#ffffff", 0.3);
      }
    }
    if ((switch v.services {
      case "electrical" | "telecom" | "all": true;
      default: false;
    })) {
      for (h in CeilingHatch.of(plan)) {
        if (h.level == level.id) view.rect(h.x, h.y, h.x + h.width, h.y + h.depth, "#fff3c4", 0.35);
      }
    }
    for (r in routes) {
      final x = view.px(r.a.x);
      final y = view.py(r.a.y);
      final u = view.px(r.b.x);
      final t = view.py(r.b.y);
      if (x != u || y != t) view.marks.push(Line(x, y, u, t, r.ink(), 0.55));
      else view.marks.push(Box(x - 0.8, y - 0.8, 1.6, 1.6, r.ink(), 0.12));
    }
    final tags:Array<DeviceTag> = [];
    final drawn:Map<String, Bool> = [];
    for (r in routes) {
      for (p in [r.a, r.b]) {
        if (p.device != "" && !drawn.exists(p.id)) {
          drawn.set(p.id, true);
          final color = switch p.device {
            case "light", "switch": "#965100";
            case "cabinet", "outlet", "main-outlet", "street-entry", "roof-entry": r.ink();
            default: "#46207a";
          };
          tags.push(DeviceTag.place(tags, view.px(p.x), view.py(p.y), ElectricalLayout.tag(p), color));
        }
      }
    }
    // Leaders go under every box so none crosses a tag that is already placed.
    for (tag in tags) {
      if (tag.y != tag.anchorY)
        view.marks.push(Line(tag.x, tag.anchorY, tag.x, tag.y, tag.color, 0.2));
    }
    if ((switch v.services {
      case "electrical" | "telecom" | "all": true;
      default: false;
    })) {
      for (h in CeilingHatch.of(plan)) {
        if (h.level == level.id)
          {
          final x = view.px(h.x + h.width / 2);
          final y = view.py(h.y + h.depth / 2);
          view.marks.push(Box(x - 3, y - 1.8, 6, 3.6, "#fff3c4", 0));
          view.label(x, y, h.label, 2.6, 6, "#7a4b00");
        }
      }
    }
    for (tag in tags) {
      view.marks.push(Box(tag.x - DeviceTag.width / 2, tag.y - DeviceTag.height / 2, DeviceTag.width,
        DeviceTag.height, "#ffffff", 0.15));
      view.label(tag.x, tag.y, tag.text, 2.4, DeviceTag.width - 0.5, tag.color);
    }
    return view;
  }

  /** Overhead 2D roof plan showing footprint walls, roof planes, ridge/hip/valley/eave lines, dormers, and penetrations. */
  static function roofPlan(plan:Plan, v:ViewportInput):Viewport {
    final ext = PlanDrawing.bounds(plan.levels, plan.building.columns, false);
    var minX:Float = ext.west;
    var minY:Float = ext.south;
    var maxX:Float = ext.east;
    var maxY:Float = ext.north;
    for (roof in plan.building.roofs) {
      minX = Math.min(minX, roof.west);
      minY = Math.min(minY, roof.south);
      maxX = Math.max(maxX, roof.east);
      maxY = Math.max(maxY, roof.north);
      for (pt in roof.surface.vertices) {
        minX = Math.min(minX, pt.x);
        minY = Math.min(minY, pt.y);
        maxX = Math.max(maxX, pt.x);
        maxY = Math.max(maxY, pt.y);
      }
    }
    final view = frame(v, plan.dimensions, minX, minY, maxX, maxY, {left: minX, right: maxX});
    final mid = view.height - 5;
    view.marks.push(Polygon(PlanNorth.arrow(PlanNorth.degrees(plan), 4, mid, 3.6), Sheet.accent, 0));
    view.label(10, mid, "N", 3, 5);
    final inset = planInset(view.width);
    final bar = PlanScale.fit(1.0 / v.scale, inset - 17);
    final cx = (13 + inset) / 2;
    view.label(cx, mid - 1.6, bar.label(), 2.5, inset - 14);
    for (i in 0...4) {
      view.marks.push(Box(cx - bar.span / 2 + i * bar.span / 4, mid + 0.9, bar.span / 4, 1.6,
        i % 2 == 0 ? Sheet.dark : "#ffffff", 0.15));
    }

    // Faint wall lines of host storeys show overhangs relative to supporting walls.
    final hostIds:Map<String, Bool> = [];
    for (roof in plan.building.roofs) hostIds.set(roof.spec.level, true);
    for (level in plan.levels) {
      if (hostIds.exists(level.id)) {
        for (w in level.walls) {
          if (w.neighbor == "")
            view.rect(w.left(), w.bottom(), w.right(), w.top(), "#d6dde3", 0);
        }
      }
    }

    for (roof in plan.building.roofs) {
      final pts = roof.surface.vertices;
      for (face in roof.surface.faces) {
        view.marks.push(Polygon([for (idx in face) {x: view.px(pts[idx].x), y: view.py(pts[idx].y)}], "#edf2f5", 0));
      }
      for (edge in roof.surface.edges) {
        final a = pts[edge.a];
        final b = pts[edge.b];
        final style = switch edge.kind {
          case Ridge: {ink: Sheet.dark, pen: 0.55};
          case Hip: {ink: Sheet.dark, pen: 0.40};
          case Valley: {ink: Sheet.accent, pen: 0.45};
          case Perimeter: {ink: Sheet.dark, pen: 0.35};
          case Seam: {ink: "#7a8c99", pen: 0.18};
        };
        view.marks.push(Line(view.px(a.x), view.py(a.y), view.px(b.x), view.py(b.y), style.ink, style.pen));
      }
      for (trim in roof.trim) {
        for (run in trim.runs) {
          final x1 = run.horizontal ? run.start : run.centre;
          final y1 = run.horizontal ? run.centre : run.start;
          final x2 = run.horizontal ? run.end : run.centre;
          final y2 = run.horizontal ? run.centre : run.end;
          view.marks.push(Line(view.px(x1), view.py(y1), view.px(x2), view.py(y2), "#4b7699", 0.3));
        }
      }
      for (dormer in roof.spec.dormers) {
        final cut = roof.openings.find(o -> o.id == dormer.id);
        final poly = cut?.polygon() ?? [
          {x: dormer.x - dormer.width / 2.0, y: dormer.y - dormer.depth / 2.0, z: 0.0},
          {x: dormer.x + dormer.width / 2.0, y: dormer.y - dormer.depth / 2.0, z: 0.0},
          {x: dormer.x + dormer.width / 2.0, y: dormer.y + dormer.depth / 2.0, z: 0.0},
          {x: dormer.x - dormer.width / 2.0, y: dormer.y + dormer.depth / 2.0, z: 0.0}
        ];
        view.marks.push(Polygon([for (p in poly) {x: view.px(p.x), y: view.py(p.y)}], "#d2e0ea", 0.3));
        view.label(view.px(dormer.x), view.py(dormer.y), dormer.label, 2.2, Math.max(8.0, dormer.width / v.scale));
      }
      for (sky in roof.spec.skylights) {
        final cut = sky.opening();
        view.rect(cut.left(), cut.south(), cut.right(), cut.north(), "#a7dae3", 0.25);
      }
      for (pen in roof.spec.penetrations) {
        if (pen.round()) {
          final r = pen.width / 2.0;
          view.addMark(Circle(view.px(pen.x), view.py(pen.y), r / v.scale, Sheet.dark, 0.25),
            MarkStyle(styleName: "roof-penetration", fill: "#c89262"));
        } else {
          view.rect(pen.x - pen.width / 2.0, pen.y - pen.sizeY() / 2.0,
            pen.x + pen.width / 2.0, pen.y + pen.sizeY() / 2.0, "#c89262", 0.25);
        }
      }
      final note = '${roof.spec.form} ${roof.spec.pitch}% · ${Numbers.fixed(roof.netSurfaceM2, 1)} m²';
      final spanW = (roof.east - roof.west) / v.scale;
      view.label(view.px((roof.west + roof.east) / 2), view.py((roof.south + roof.north) / 2), note, 2.6,
        Math.max(16.0, spanW - 4));
    }
    return view;
  }

  static function addDoorSwing(view:Viewport, hinge:{x:Float, y:Float}, open:{x:Float, y:Float},
      closed:{x:Float, y:Float}, radius:Float):Void {
    view.marks.push(Line(hinge.x, hinge.y, open.x, open.y, Sheet.dark, 0.35));
    final startDeg = Math.atan2(open.y - hinge.y, open.x - hinge.x) * 180.0 / Math.PI;
    final endDeg = Math.atan2(closed.y - hinge.y, closed.x - hinge.x) * 180.0 / Math.PI;
    var sweepDeg = endDeg - startDeg;
    while (sweepDeg <= -180.0) sweepDeg += 360.0;
    while (sweepDeg > 180.0) sweepDeg -= 360.0;
    view.addMark(Arc(hinge.x, hinge.y, radius, startDeg, sweepDeg, Sheet.dark, 0.12),
      MarkStyle(styleName: "door-swing"));
  }
}
