package materia.project.drawing;

import materia.drawing.Sheet;
import materia.drawing.Sheet.DrawingRevision;
import materia.drawing.Sheet.Mark;
import materia.drawing.Sheet.MarkStyle;
import materia.drawing.Sheet.PaperContent;
import materia.drawing.Sheet.SheetDetails;
import materia.drawing.Sheet.TitleBlock;
import materia.drawing.Sheet.Viewport;
import materia.drawing.Sheet.ViewportTransform;
import materia.drawing.SheetAnnotations;
import materia.drawing.SheetAnnotations.BalloonSpec;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSvg;
import materia.drawing.Table;
import materia.project.drawing.DrawingAnnotationGenerator.DrawingLinearDimension;
import materia.project.drawing.DrawingBalloonLayout;
import materia.project.drawing.DrawingBalloonLayout.BalloonLayoutArea;
import materia.project.drawing.DrawingBalloonLayout.BalloonRect;
import materia.project.drawing.DrawingBalloonLayout.BalloonTarget;
import materia.project.drawing.DrawingProjection.DrawingCallout;
import materia.project.drawing.DrawingProjection.ProjectedDrawingView;
import std.bytes.Bytes;

/** One row in a mechanical drawing parts list / bill of materials table. */
struct DrawingBomRow {
  public final item:String;
  public final partId:String;
  public final description:String;
  public final quantity:String;
  public final material:String = "";
  /** Mass of one unit in kg, already formatted; the column appears when any row has one. */
  public final massKg:String = "";
}

/** Options for composing one or more projected mechanical views onto a DrawingKit Sheet. */
struct MechanicalSheetOptions {
  public final sheetId:String = "M101";
  public final project:String = "Materia";
  public final title:String = "";
  public final number:String = "M101";
  public final format:String = "A4";
  public final portrait:Bool = false;
  public final scale:Null<Float> = null;
  public final titleBlock:Null<TitleBlock> = null;
  public final details:Null<SheetDetails> = null;
  public final revision:Null<DrawingRevision> = null;
  public final bomTitle:String = "PARTS LIST";
  public final bomRows:Null<Array<DrawingBomRow>> = null;
  public final showDimensions:Bool = false;
  public final showCenterlines:Bool = true;
  public final showCallouts:Bool = true;
  /** The view that gets room around it for perimeter balloons. */
  public final balloonViewId:Null<String> = null;
}

/** Optional display and naming settings for `DrawingSvgExporter.toViewport`. */
typedef ViewportOptions = {
  ?title:String,
  ?showDimensions:Bool,
  ?viewportId:String,
  ?showCenterlines:Bool,
  ?showCallouts:Bool,
  /** Blank paper kept around the view for perimeter balloons. */
  ?balloonMarginMm:Float
}

private typedef GeometryFrame = {
  var minX:Float;
  var minY:Float;
  var maxX:Float;
  var maxY:Float;
  var spanX:Float;
  var spanY:Float;
}

private typedef LineAppearance = {
  var ink:String;
  var stroke:Float;
  var dashArray:Null<String>;
}

/** Composes projected mechanical drawing views onto DrawingKit sheets and exports SVG / PDF via SheetSvg and SheetPdf. */
class DrawingSvgExporter {
  static inline final CALLOUT_GAP_MM:Float = 7.5;
  static inline final CALLOUT_SHOULDER_MM:Float = 2.6;
  static inline final CALLOUT_CHAR_WIDTH_MM:Float = 1.65;
  static inline final CALLOUT_PITCH_MM:Float = 4.6;
  static inline final CAPTION_HEIGHT_MM:Float = 10.0;
  static inline final PAD_X_MM:Float = 6.0;
  static inline final PAD_TOP_MM:Float = 4.0;
  static inline final PAD_BOTTOM_MM:Float = 4.0;
  static inline final DIM_TOP_EXTRA_MM:Float = 7.5;
  static inline final DIM_TOP_PITCH_EXTRA_MM:Float = 13.5;
  static inline final DIM_LEFT_EXTRA_MM:Float = 8.5;
  static inline final DIM_LEFT_PITCH_EXTRA_MM:Float = 14.5;
  static inline final BALLOON_MARGIN_MM:Float = 12.0;
  static inline final BALLOON_WIDE_MARGIN_MM:Float = 21.0;
  /** More balloons than this need a second ring around the view. */
  static inline final BALLOONS_PER_RING:Int = 16;
  static inline final EXPLODE_TRAIL_STYLE = "explode-trail";

  /** Converts a projected mechanical view into a DrawingKit Viewport in paper millimetres. */
  public static function toViewport(drawing:ProjectedDrawingView, x:Float, y:Float, scaleFactor:Float = 1.0,
      ?options:ViewportOptions):Result<Viewport, String> {
    final title = options?.title;
    final showDimensions = options?.showDimensions ?? false;
    final viewportId = options?.viewportId;
    final showCenterlines = options?.showCenterlines ?? true;
    final showCallouts = options?.showCallouts ?? true;
    final invalid = validateView(drawing);
    if (invalid != "") return Err(invalid);
    if (!Math.isFinite(scaleFactor)
      || scaleFactor <= 0) {
      return Err("Drawing viewport scale must be positive and finite");
    }
    if (!Math.isFinite(x) || !Math.isFinite(y)) return Err("Drawing viewport coordinates must be finite");

    final isOrtho = !isIsometricView(drawing.viewId);
    final emitDims = showDimensions && isOrtho && !hasTrails(drawing);
    final annotations = drawing.annotations;
    final pitchDims = emitDims && annotations != null ? annotations.pitchDimensions : [];
    final hPitches = [for (d in pitchDims) if (d.horizontal) d];
    final vPitches = [for (d in pitchDims) if (!d.horizontal) d];

    final frame = geometryFrame(drawing);
    final margin = options?.balloonMarginMm ?? 0.0;
    final padLeft = margin + PAD_X_MM
      + (if (emitDims)(if (vPitches.length > 0) DIM_LEFT_PITCH_EXTRA_MM else DIM_LEFT_EXTRA_MM) else 0.0);
    final padTop = margin + PAD_TOP_MM
      + (if (emitDims)(if (hPitches.length > 0) DIM_TOP_PITCH_EXTRA_MM else DIM_TOP_EXTRA_MM) else 0.0);
    final drawnWidth = frame.spanX * scaleFactor;
    final drawnHeight = frame.spanY * scaleFactor;

    final callouts = collectCallouts(drawing, showCallouts);
    final hasCallouts = callouts.length > 0;
    var maxCalloutWidth = 0.0;
    for (callout in callouts) {
      maxCalloutWidth = Math.max(maxCalloutWidth, callout.text.codePointCount() * CALLOUT_CHAR_WIDTH_MM);
    }
    final calloutMinHeight = hasCallouts ? (callouts.length - 1) * CALLOUT_PITCH_MM + 5.0 : 0.0;
    final bodyHeight = Math.max(drawnHeight, calloutMinHeight);
    final geomOffsetY = (bodyHeight - drawnHeight) / 2.0;

    final rawContentWidth = padLeft + drawnWidth + (hasCallouts ? CALLOUT_GAP_MM + maxCalloutWidth : 0.0) + PAD_X_MM
      + margin;
    final vpWidth = Math.max(55.0, rawContentWidth);
    final vpHeight = padTop + bodyHeight + PAD_BOTTOM_MM + margin + CAPTION_HEIGHT_MM;
    final geomOffsetX = rawContentWidth < vpWidth ? (vpWidth - rawContentWidth) / 2.0 : 0.0;

    final marks:Array<Mark> = [];
    final styles:Map<Int, MarkStyle> = [];
    function push(mark:Mark, ?style:MarkStyle):Void {
      final index = marks.length;
      marks.push(mark);
      if (style != null) styles.set(index, style);
    }
    function px(modelX:Float):Float return round3(padLeft + geomOffsetX + (modelX - frame.minX) * scaleFactor);
    function py(modelY:Float):Float return round3(padTop + geomOffsetY + (frame.maxY - modelY) * scaleFactor);

    // Trails go first so the parts are drawn over them.
    final trails = drawing.explosionTrails;
    if (trails != null) {
      final appearance = styleForLine(EXPLODE_TRAIL_STYLE);
      for (trail in trails) {
        push(Line(px(trail.x1), py(trail.y1), px(trail.x2), py(trail.y2), appearance.ink, appearance.stroke),
          MarkStyle(dashArray: appearance.dashArray, lineCap: "round", styleName: EXPLODE_TRAIL_STYLE));
      }
    }

    for (line in drawing.lines) {
      final appearance = styleForLine(line.style);
      push(Line(px(line.x1), py(line.y1), px(line.x2), py(line.y2), appearance.ink, appearance.stroke),
        MarkStyle(dashArray: appearance.dashArray,
        lineCap: "round",
        styleName: line.style,
        faceName: line.faceName));
    }

    final arcs = drawing.arcs;
    if (arcs != null) {
      for (arc in arcs) {
        final appearance = styleForLine(arc.style);
        final markStyle = MarkStyle(dashArray: appearance.dashArray,
          lineCap: "round",
          styleName: arc.style,
          faceName: arc.faceName);
        final paperR = round3(arc.radius * scaleFactor);
        if (Math.abs(arc.sweepDeg) >= 359.999) {
          push(Circle(px(arc.cx), py(arc.cy), paperR, appearance.ink, appearance.stroke), markStyle);
        } else {
          push(Arc(px(arc.cx), py(arc.cy), paperR, round3(-arc.startDeg), round3(-arc.sweepDeg),
            appearance.ink, appearance.stroke), markStyle);
        }
      }
    }

    if (showCenterlines && annotations != null) {
      for (cm in annotations.centermarks) {
        final appearance = styleForLine(cm.style);
        push(Line(px(cm.x1), py(cm.y1), px(cm.x2), py(cm.y2), appearance.ink, appearance.stroke),
          MarkStyle(dashArray: appearance.dashArray, lineCap: "round", styleName: cm.style));
      }
      for (pc in annotations.pitchCircles) {
        final appearance = styleForLine(pc.style);
        final paperR = round3(pc.radius * scaleFactor);
        if (paperR > 0.1) {
          push(Circle(px(pc.cx), py(pc.cy), paperR, appearance.ink, appearance.stroke),
            MarkStyle(dashArray: appearance.dashArray, lineCap: "round", styleName: pc.style));
        }
      }
    }

    if (hasCallouts) {
      final calloutX = round3(padLeft + geomOffsetX + drawnWidth + CALLOUT_GAP_MM);
      final shoulderStartX = round3(calloutX - CALLOUT_SHOULDER_MM);
      final shoulderEndX = round3(calloutX - 0.6);
      final calloutYs = layoutCalloutPaperY(callouts, py, padTop + 2.2, padTop + bodyHeight - 2.2);
      for (index in 0...callouts.length) {
        final callout = callouts[index];
        final leaderX = px(callout.leaderX);
        final leaderY = py(callout.leaderY);
        final cy = round3(calloutYs[index]);
        final leaderStyle = MarkStyle(lineCap: "round",
          styleName: "callout-leader",
          faceName: callout.faceName);
        final arrowStyle = MarkStyle(lineCap: "round",
          styleName: "callout-arrow",
          faceName: callout.faceName);
        push(Line(leaderX, leaderY, shoulderStartX, cy, "#59636e", 0.16), leaderStyle);
        push(Line(shoulderStartX, cy, shoulderEndX, cy, "#59636e", 0.16), leaderStyle);
        appendLeaderArrow(push, leaderX, leaderY, shoulderStartX, cy, "#59636e", arrowStyle);
        push(Label(calloutX, cy, callout.text, 2.5, "#17202a"),
          MarkStyle(styleName: "callout-label", faceName: callout.faceName, textAnchor: "start"));
      }
    }

    if (emitDims) {
      // Dimensions measure the parts, not the trails between them.
      appendOverallDimensions(push, geometryFrame(drawing, includeTrails: false), px, py, drawing.lengthUnit,
        hPitches.length > 0, vPitches.length > 0);
      if (hPitches.length > 0 || vPitches.length > 0) {
        appendPitchDimensions(push, frame, hPitches, vPitches, px, py);
      }
    }

    final captionTop = round3(vpHeight - CAPTION_HEIGHT_MM);
    push(Line(0, captionTop, round3(vpWidth), captionTop, Sheet.accent, 0.35),
      MarkStyle(styleName: "caption-rule"));
    final captionTitle = title ?? '${drawing.partId} · ${drawing.viewId}';
    final scaleText = 'Scale ${formatScale(scaleFactor)}';
    final scaleWidth = Math.max(22.0, scaleText.codePointCount() * 2.0 + 4.0);
    final titleRoom = Math.max(12.0, vpWidth - scaleWidth - 4.0);
    final titleSize = Math.min(3.2, titleRoom / Math.max(1, captionTitle.codePointCount() * 0.73));
    if (titleSize >= 1.6) {
      push(Label(round3(titleRoom / 2.0), round3(vpHeight - 5.0), captionTitle, round3(titleSize), Sheet.dark),
        MarkStyle(styleName: "view-title"));
    }
    final scaleSize = Math.min(2.8, (scaleWidth - 2.0) / Math.max(1, scaleText.codePointCount() * 0.73));
    if (scaleSize >= 1.6) {
      push(Label(round3(vpWidth - scaleWidth / 2.0), round3(vpHeight - 5.0), scaleText, round3(scaleSize),
        Sheet.accent),
        MarkStyle(styleName: "view-scale"));
    }

    final content = PaperContent(round3(vpWidth), round3(vpHeight), marks, styles);
    final id = viewportId ?? drawing.viewId;
    final transform = ViewportTransform(scaleFactor, frame.minX, frame.maxY, padLeft + geomOffsetX,
      padTop + geomOffsetY);
    return Ok(Viewport.paper(id, round3(x), round3(y), content, transform));
  }

  /** Composes one or more projected views onto a full DrawingKit Sheet with title block and optional BOM Table. */
  public static function toSheet(views:Array<ProjectedDrawingView>,
      ?options:MechanicalSheetOptions):Result<Sheet, String> {
    return toSheetWithScale(views, options).map(r -> r.sheet);
  }

  /** Composes views onto a DrawingKit Sheet and also returns the exact resolved model-to-paper scale factor. */
  public static function toSheetWithScale(views:Array<ProjectedDrawingView>,
      ?options:MechanicalSheetOptions):Result<{
        sheet:Sheet,
        scale:Float
      }, String> {
    if (views.length == 0) return Err("Drawing sheet needs at least one projected view");
    for (view in views) {
      final invalid = validateView(view);
      if (invalid != "") return Err(invalid);
    }
    var opts = options ?? MechanicalSheetOptions();
    // Views without trails of their own (sections, or end-on) still show the spread-out parts.
    if (views.any(hasTrails)) opts = opts.with(showDimensions: false);
    final paper = Sheet.size(opts.format)?;
    final sheetWidth = opts.portrait ? paper.h : paper.w;
    final sheetHeight = opts.portrait ? paper.w : paper.h;
    return buildSheetWithScale(views, opts, opts.format, null, sheetWidth, sheetHeight);
  }

  /** Builds a single-view DrawingKit Sheet sized to the requested physical width and height in millimetres. */
  public static function singleViewSheet(drawing:ProjectedDrawingView, widthMm:Float = 210, heightMm:Float = 148,
      ?options:MechanicalSheetOptions):Result<Sheet, String> {
    final invalid = validateView(drawing);
    if (invalid != "") return Err(invalid);
    if (!Math.isFinite(widthMm) || !Math.isFinite(heightMm) || widthMm <= 0 || heightMm <= 0) {
      return Err("Drawing SVG page dimensions must be positive and finite");
    }
    final w = Math.round(widthMm);
    final h = Math.round(heightMm);
    if (w < 80 || h < 65) return Err("Drawing SVG page is too small for its margins");
    final opts = options ?? MechanicalSheetOptions(sheetId: '${drawing.partId}-${drawing.viewId}',
      project: drawing.partId,
      title: '${drawing.partId} · ${drawing.viewId}',
      number: drawing.viewId);
    final matched = matchIsoFormat(w, h);
    final format = matched ?? '${w}x${h}';
    final customSize = matched == null ? {w: w, h: h} : null;
    return buildSheetWithScale([drawing], opts, format, customSize, w, h).map(r -> r.sheet);
  }

  /** Renders a single projected mechanical view to physical-size SVG via DrawingKit SheetSvg. */
  public static function svg(drawing:ProjectedDrawingView, widthMm:Float = 210, heightMm:Float = 148):String {
    final sheet = switch singleViewSheet(drawing, widthMm, heightMm) {
      case Ok(value): value;
      case Err(error): throw error;
    };
    return switch SheetSvg.render(sheet) {
      case Ok(rendered): rendered;
      case Err(error): throw error;
    };
  }

  /** Composes views onto a DrawingKit Sheet and renders SVG text via SheetSvg. */
  public static function svgSheet(views:Array<ProjectedDrawingView>,
      ?options:MechanicalSheetOptions):Result<String, String> {
    final sheet = try toSheet(views, options);
    return SheetSvg.render(sheet);
  }

  /** Composes views onto a DrawingKit Sheet and renders PDF/A-2b bytes via SheetPdf. */
  public static function pdf(views:Array<ProjectedDrawingView>,
      ?options:MechanicalSheetOptions):Result<Bytes, String> {
    final sheet = try toSheet(views, options);
    final opts = options ?? MechanicalSheetOptions();
    final title = opts.title != "" ? opts.title : sheet.id;
    return SheetPdf.render([sheet], title);
  }

  /** Composes views onto a DrawingKit Sheet and writes a PDF/A-2b file via SheetPdf. */
  public static function writePdf(views:Array<ProjectedDrawingView>, destination:String,
      ?options:MechanicalSheetOptions):Result<Void, String> {
    final sheet = try toSheet(views, options);
    return SheetPdf.write([sheet], destination);
  }

  /** Composes views onto a DrawingKit Sheet and renders R12 ASCII DXF text via SheetDxf. */
  public static function dxf(views:Array<ProjectedDrawingView>,
      ?options:MechanicalSheetOptions):Result<String, String> {
    final sheet = try toSheet(views, options);
    return SheetDxf.render(sheet);
  }

  /** Composes views onto a DrawingKit Sheet and writes an R12 ASCII DXF file via SheetDxf. */
  public static function writeDxf(views:Array<ProjectedDrawingView>, destination:String,
      ?options:MechanicalSheetOptions):Result<Void, String> {
    final sheet = try toSheet(views, options);
    return SheetDxf.write(sheet, destination);
  }

  /** Serializes and writes an already-composed `materia.drawing.Sheet` to `.pdf`, `.svg`, or `.dxf` (safe off-thread). */
  public static function writeFile(sheet:Sheet, destination:String):Result<Void, String> {
    final lower = destination.toLowerCase();
    if (lower.endsWith(".pdf")) return SheetPdf.write([sheet], destination);
    if (lower.endsWith(".svg")) return SheetSvg.write(sheet, destination);
    if (lower.endsWith(".dxf")) return SheetDxf.write(sheet, destination);
    return Err('Unsupported drawing export extension for "$destination" (use .pdf, .svg, or .dxf)');
  }

  /** Right-align the headings and values of a table's last column. */
  static function rightAlignLastColumn(table:PaperContent):PaperContent {
    var column = 0.0;
    for (mark in table.marks) {
      if (mark is Label(x, _, _, _, _)) column = Math.max(column, x);
    }
    final styles:Map<Int, MarkStyle> = [];
    final marks:Array<Mark> = [];
    for (mark in table.marks) {
      switch mark {
        case Label(x, y, text, size, ink) if (x == column):
          styles.set(marks.length, MarkStyle(textAnchor: "end"));
          marks.push(Label(table.width - 1.5, y, text, size, ink));
        default:
          marks.push(mark);
      }
    }
    return PaperContent(table.width, table.height, marks, styles);
  }

  /** The view perimeter balloons go around: the isometric when there is one. */
  public static function balloonViewId(viewIds:Array<String>):Null<String> {
    for (preferred in ["Isometric", "Front", "Top", "Right"]) {
      if (viewIds.contains(preferred)) return preferred;
    }
    return viewIds.length > 0 ? viewIds[0] : null;
  }

  static function balloonMargin(opts:MechanicalSheetOptions, viewId:String):Float {
    if (opts.balloonViewId != viewId) return 0.0;
    final rows = opts.bomRows?.length ?? 0;
    return rows > BALLOONS_PER_RING ? BALLOON_WIDE_MARGIN_MM : BALLOON_MARGIN_MM;
  }

  /**
   * Balloon every BOM row that has a component anchor in the balloon view, around that view's content and clear of
   * other views and of `reserved` balloons. Answers how many found no room.
   */
  public static function appendPerimeterBalloons(sheet:Sheet, views:Array<ProjectedDrawingView>,
      bomRows:Array<DrawingBomRow>, ?reserved:Array<BalloonSpec>):Int {
    final id = balloonViewId([for (v in views) if (sheet.viewportById(v.viewId) != null) v.viewId]);
    if (id == null) return 0;
    final viewport = sheet.viewportById(id);
    final anchors = views.find(v -> v.viewId == id)?.componentAnchors;
    if (viewport == null || anchors == null) return 0;
    final targets:Array<BalloonTarget> = [];
    for (row in bomRows) {
      final anchor = anchors.find(a -> a.componentId == row.partId);
      if (anchor == null) continue;
      final paper = viewport.modelToPaper(anchor.x, anchor.y);
      if (paper != null) targets.push(BalloonTarget(row.item, paper.x, paper.y));
    }
    if (targets.length == 0) return 0;

    final radius = DrawingBalloonLayout.DEFAULT_RADIUS_MM;
    final obstacles = [
      for (other in sheet.views) if (other.id != id)
        BalloonRect(other.x, other.y, other.x + other.width, other.y + other.height)
    ];
    // The view's own caption strip.
    obstacles.push(BalloonRect(viewport.x, viewport.y + viewport.height - CAPTION_HEIGHT_MM,
      viewport.x + viewport.width, viewport.y + viewport.height));
    if (reserved != null) {
      for (b in reserved) obstacles.push(BalloonRect(b.x - radius, b.y - radius, b.x + radius, b.y + radius));
    }
    final area = BalloonLayoutArea(contentBounds(viewport), BalloonRect(9.0, 9.0, sheet.width - 9.0,
      sheet.height - 32.0), obstacles);
    final placed = DrawingBalloonLayout.layout(targets, area, radius);
    for (b in placed) {
      SheetAnnotations.appendBalloon(sheet,
        BalloonSpec('auto_balloon_${b.item}', b.item, b.x, b.y, b.targetX, b.targetY));
    }
    return targets.length - placed.length;
  }

  /** Sheet bounds of everything a view draws above its caption. */
  static function contentBounds(viewport:Viewport):BalloonRect {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    final floor = viewport.height - CAPTION_HEIGHT_MM - 0.01;
    function cover(x:Float, y:Float):Void {
      if (y >= floor) return;
      minX = Math.min(minX, x);
      minY = Math.min(minY, y);
      maxX = Math.max(maxX, x);
      maxY = Math.max(maxY, y);
    }
    for (index in 0...viewport.marks.length) {
      switch viewport.marks[index] {
        case Line(x, y, u, v, _, _):
          cover(x, y);
          cover(u, v);
        case Circle(cx, cy, r, _, _) | Arc(cx, cy, r, _, _, _, _):
          cover(cx - r, cy - r);
          cover(cx + r, cy + r);
        case Box(x, y, w, h, _, _):
          cover(x, y);
          cover(x + w, y + h);
        case Polygon(points, _, _):
          for (p in points) cover(p.x, p.y);
        case Label(x, y, text, size, _):
          final width = text.codePointCount() * size * 0.65;
          final left = viewport.markStyles.get(index)?.textAnchor == "start" ? x : x - width * 0.5;
          cover(left, y - size * 0.6);
          cover(left + width, y + size * 0.6);
        case VerticalLabel(x, y, text, size, _):
          final length = text.codePointCount() * size * 0.65;
          cover(x - size * 0.6, y - length * 0.5);
          cover(x + size * 0.6, y + length * 0.5);
      }
    }
    return BalloonRect(viewport.x + minX, viewport.y + minY, viewport.x + maxX, viewport.y + maxY);
  }

  static function buildSheetWithScale(views:Array<ProjectedDrawingView>, opts:MechanicalSheetOptions, format:String,
      customSize:Null<{w:Int, h:Int}>, sheetWidth:Int, sheetHeight:Int):Result<{
        sheet:Sheet,
        scale:Float
      }, String> {
    final usableHeight = sheetHeight - 39.0;
    final bomRows = opts.bomRows;
    var bomContent:Null<PaperContent> = null;
    if (bomRows != null && bomRows.length > 0) {
      final hasMaterial = bomRows.any(row -> row.material.trim() != "");
      final hasMass = bomRows.any(row -> row.massKg.trim() != "");
      final headings = ["ITEM", "PART", "DESCRIPTION", "QTY"];
      if (hasMaterial) headings.push("MATERIAL");
      if (hasMass) headings.push("MASS (kg)");
      final tableRows = [for (row in bomRows) {
        final cells = [row.item, row.partId, row.description, row.quantity];
        if (hasMaterial) cells.push(row.material);
        if (hasMass) cells.push(row.massKg);
        cells;
      }];
      final fragments = try Table.layout(opts.bomTitle, headings, tableRows, maxHeight: usableHeight - 4.0,
        compact: true);
      if (fragments.length > 0) bomContent = hasMass ? rightAlignLastColumn(fragments[0]) : fragments[0];
    }

    final explicitScale = opts.scale;
    final chosenScale = if (explicitScale != null) {
      if (!Math.isFinite(explicitScale)
        || explicitScale <= 0) {
        return Err("Drawing sheet scale must be positive and finite");
      }
      explicitScale;
    } else {
      try fitScale(views, sheetWidth, sheetHeight, bomContent, opts);
    };

    final sheet = createSheetShell(views, opts, format, customSize, chosenScale);
    final bom = bomContent;
    if (bom != null) {
      final bomX = round3(sheetWidth - 10.0 - bom.width);
      final bomY = round3(sheetHeight - 31.0 - bom.height);
      sheet.views.push(Viewport.paper("bom", bomX, bomY, bom));
    }

    final usedIds = Map<String, Int>();
    if (views.length == 1 && bom == null) {
      final view = views[0];
      final probe = try toViewport(view, 10.0, 10.0, chosenScale, {
        showDimensions: opts.showDimensions,
        showCenterlines: opts.showCenterlines,
        showCallouts: opts.showCallouts,
        balloonMarginMm: balloonMargin(opts, view.viewId)
      });
      final cx = round3(9.0 + Math.max(0.0, (sheetWidth - 18.0 - probe.width) / 2.0));
      final cy = round3(9.0 + Math.max(0.0, (sheetHeight - 39.0 - probe.height) / 2.0));
      final placed = try toViewport(view, cx, cy, chosenScale, {
        showDimensions: opts.showDimensions,
        showCenterlines: opts.showCenterlines,
        showCallouts: opts.showCallouts,
        balloonMarginMm: balloonMargin(opts, view.viewId)
      });
      sheet.views.push(placed);
    } else {
      for (view in views) {
        final vpId = uniqueViewportId(view, usedIds);
        final probe = try toViewport(view, 12.0, 12.0, chosenScale, {
          showDimensions: opts.showDimensions,
          viewportId: vpId,
          showCenterlines: opts.showCenterlines,
          showCallouts: opts.showCallouts,
          balloonMarginMm: balloonMargin(opts, view.viewId)
        });
        final pos = sheet.available(probe.width, probe.height);
        if (pos == null) {
          return Err('Viewport #${vpId} does not fit on ${format} at Scale ${formatScale(chosenScale)}');
        }
        final placed = try toViewport(view, pos.x, pos.y, chosenScale, {
          showDimensions: opts.showDimensions,
          viewportId: vpId,
          showCenterlines: opts.showCenterlines,
          showCallouts: opts.showCallouts,
          balloonMarginMm: balloonMargin(opts, view.viewId)
        });
        sheet.views.push(placed);
      }
    }

    final issue = sheet.problem();
    if (issue != "") return Err(issue);
    return Ok({sheet: sheet, scale: chosenScale});
  }

  static function createSheetShell(views:Array<ProjectedDrawingView>, opts:MechanicalSheetOptions, format:String,
      customSize:Null<{w:Int, h:Int}>, scaleFactor:Float):Sheet {
    final first = views[0];
    final sheetTitle = if (opts.title != "") opts.title else if (views.length == 1) '${first.partId} · ${first.viewId}'
      else '${first.partId} · Engineering Views';
    final useCustomBlock = opts.titleBlock != null;
    final useDetailsOrRev = !useCustomBlock && (opts.details != null || opts.revision != null);
    final bomRows = opts.bomRows;
    final bomCount = bomRows == null ? 0 : bomRows.length;
    final defaultBlock = TitleBlock([
      'Part: ${first.partId}',
      'ISO 6410-1 conventional thread representation',
      'Units: ${first.lengthUnit}'
    ],
      [
        'Scale ${formatScale(scaleFactor)}',
        views.length == 1 ? 'View: ${first.viewId}' : 'Views: ${views.length}',
        bomCount > 0 ? 'BOM: $bomCount items' : 'Sheet ${opts.number}'
      ]);
    final block = if (useCustomBlock) opts.titleBlock else if (useDetailsOrRev) null else defaultBlock;
    return Sheet(opts.sheetId,
      opts.project,
      sheetTitle,
      opts.number,
      format,
      customSize == null && opts.portrait,
      {
        block: block,
        details: useDetailsOrRev ? opts.details : null,
        revision: useDetailsOrRev ? opts.revision : null,
        customSize: customSize
      });
  }

  static function fitScale(views:Array<ProjectedDrawingView>, sheetWidth:Int, sheetHeight:Int,
      bom:Null<PaperContent>, opts:MechanicalSheetOptions):Result<Float, String> {
    final availW = sheetWidth - 18.0;
    final availH = sheetHeight - 39.0;
    if (availW <= 10 || availH <= 10) return Err("Drawing sheet area is too small for its margins");

    var upper = Math.POSITIVE_INFINITY;
    for (view in views) {
      final frame = geometryFrame(view);
      final maxDim = Math.max(frame.spanX, frame.spanY);
      if (maxDim > 0) upper = Math.min(upper, Math.max(availW, availH) / maxDim);
    }
    if (!Math.isFinite(upper) || upper <= 0) upper = 1.0;

    function fits(scale:Float):Bool {
      if (!Math.isFinite(scale) || scale <= 0) return false;
      final test = Sheet("fit", "Materia", "Fit", "M0", "custom", false,
        {customSize: {w: sheetWidth, h: sheetHeight}});
      if (bom != null) {
        final bomX = round3(sheetWidth - 10.0 - bom.width);
        final bomY = round3(sheetHeight - 31.0 - bom.height);
        if (bomX < 9.0 || bomY < 9.0) return false;
        test.views.push(Viewport.paper("bom", bomX, bomY, bom));
      }
      if (views.length == 1 && bom == null) {
        final probe = switch toViewport(views[0], 10.0, 10.0, scale, {
          showDimensions: opts.showDimensions,
          showCenterlines: opts.showCenterlines,
          showCallouts: opts.showCallouts,
          balloonMarginMm: balloonMargin(opts, views[0].viewId)
        }) {
          case Ok(v): v;
          case Err(_): return false;
        };
        return probe.width <= availW - 0.5 && probe.height <= availH - 0.5;
      }
      final ids = Map<String, Int>();
      for (view in views) {
        final vpId = uniqueViewportId(view, ids);
        final probe = switch toViewport(view, 12.0, 12.0, scale, {
          showDimensions: opts.showDimensions,
          viewportId: vpId,
          showCenterlines: opts.showCenterlines,
          showCallouts: opts.showCallouts,
          balloonMarginMm: balloonMargin(opts, view.viewId)
        }) {
          case Ok(v): v;
          case Err(_): return false;
        };
        final pos = test.available(probe.width, probe.height);
        if (pos == null) return false;
        test.views.push(Viewport.paper(vpId, pos.x, pos.y, PaperContent(probe.width, probe.height, [])));
      }
      return test.problem() == "";
    }

    var high = upper;
    var low = Math.min(upper, 1e-4);
    while (fits(high) && high < 1e4) high *= 2.0;
    if (!fits(low)) {
      while (low > 1e-6 && !fits(low)) low *= 0.25;
      if (!fits(low)) return Err("Projected views and table do not fit within the drawing sheet margins");
    }
    for (_ in 0...26) {
      final mid = (low + high) / 2.0;
      if (fits(mid)) low = mid;
      else high = mid;
    }
    // Slight margin so rounding never pushes a viewport onto the border.
    return Ok(low * 0.98);
  }

  static function appendOverallDimensions(push:(Mark, ?MarkStyle) -> Void, frame:GeometryFrame,
      px:(Float) -> Float, py:(Float) -> Float, unit:String, hasHPitch:Bool, hasVPitch:Bool):Void {
    final dimStyle = MarkStyle(lineCap: "round", styleName: "dimension");
    final arrowStyle = MarkStyle(lineCap: "round", styleName: "dimension-arrow");
    final x0 = px(frame.minX);
    final x1 = px(frame.maxX);
    final yTop = py(frame.maxY);
    final yBot = py(frame.minY);
    final ink = "#3b4856";

    // Horizontal overall width dimension above geometry (offset outside any inner pitch band).
    final dimY = round3(yTop - (hasHPitch ? 9.6 : 4.2));
    push(Line(x0, round3(yTop - 1.0), x0, round3(dimY - 1.2), ink, 0.14), dimStyle);
    push(Line(x1, round3(yTop - 1.0), x1, round3(dimY - 1.2), ink, 0.14), dimStyle);
    push(Line(x0, dimY, x1, dimY, ink, 0.15), dimStyle);
    appendDimArrowheads(push, x0, dimY, x1, dimY, ink, arrowStyle);
    push(Label(round3((x0 + x1) / 2.0), round3(dimY - 1.9), '${fmt(frame.spanX)} $unit', 2.2, ink), dimStyle);

    // Vertical overall height dimension on the left side (clear of right-hand callouts).
    final dimX = round3(x0 - (hasVPitch ? 10.6 : 4.8));
    push(Line(round3(x0 - 1.0), yTop, round3(dimX - 1.2), yTop, ink, 0.14), dimStyle);
    push(Line(round3(x0 - 1.0), yBot, round3(dimX - 1.2), yBot, ink, 0.14), dimStyle);
    push(Line(dimX, yTop, dimX, yBot, ink, 0.15), dimStyle);
    appendDimArrowheads(push, dimX, yTop, dimX, yBot, ink, arrowStyle);
    push(VerticalLabel(round3(dimX - 2.1), round3((yTop + yBot) / 2.0), '${fmt(frame.spanY)} $unit', 2.2, ink),
      dimStyle);
  }

  static function appendPitchDimensions(push:(Mark, ?MarkStyle) -> Void, frame:GeometryFrame,
      hPitches:Array<DrawingLinearDimension>, vPitches:Array<DrawingLinearDimension>,
      px:(Float) -> Float, py:(Float) -> Float):Void {
    final pitchStyle = MarkStyle(lineCap: "round", styleName: "pitch-dimension");
    final arrowStyle = MarkStyle(lineCap: "round", styleName: "dimension-arrow");
    final ink = "#3b4856";
    final yTop = py(frame.maxY);
    final x0 = px(frame.minX);

    if (hPitches.length > 0) {
      final pitchY = round3(yTop - 4.2);
      var lastLabelRight = Math.NEGATIVE_INFINITY;
      for (dim in hPitches) {
        final ax = px(dim.x1);
        final bx = px(dim.x2);
        final span = Math.abs(bx - ax);
        if (span < 1.5) continue;
        push(Line(ax, round3(yTop - 1.0), ax, round3(pitchY - 1.0), ink, 0.12), pitchStyle);
        push(Line(bx, round3(yTop - 1.0), bx, round3(pitchY - 1.0), ink, 0.12), pitchStyle);
        push(Line(ax, pitchY, bx, pitchY, ink, 0.14), pitchStyle);
        appendDimArrowheads(push, ax, pitchY, bx, pitchY, ink, arrowStyle);
        final midX = round3((ax + bx) * 0.5);
        final halfLabelW = dim.label.codePointCount() * 0.72;
        if (midX - halfLabelW > lastLabelRight + 0.6) {
          push(Label(midX, round3(pitchY - 1.7), dim.label, 2.0, ink), pitchStyle);
          lastLabelRight = midX + halfLabelW;
        }
      }
    }

    if (vPitches.length > 0) {
      final pitchX = round3(x0 - 4.8);
      var lastLabelBottom = Math.NEGATIVE_INFINITY;
      // Sort top-to-bottom in paper Y so collision guard stays monotonic.
      final sortedV = vPitches.copy();
      sortedV.sort((a, b) -> std.Comparison.compare(py(a.y2), py(b.y2)));
      for (dim in sortedV) {
        final ay = py(dim.y1);
        final by = py(dim.y2);
        final span = Math.abs(by - ay);
        if (span < 1.5) continue;
        push(Line(round3(x0 - 1.0), ay, round3(pitchX - 1.0), ay, ink, 0.12), pitchStyle);
        push(Line(round3(x0 - 1.0), by, round3(pitchX - 1.0), by, ink, 0.12), pitchStyle);
        push(Line(pitchX, ay, pitchX, by, ink, 0.14), pitchStyle);
        appendDimArrowheads(push, pitchX, ay, pitchX, by, ink, arrowStyle);
        final midY = round3((ay + by) * 0.5);
        final halfLabelH = dim.label.codePointCount() * 0.72;
        if (midY - halfLabelH > lastLabelBottom + 0.6) {
          push(VerticalLabel(round3(pitchX - 1.8), midY, dim.label, 2.0, ink), pitchStyle);
          lastLabelBottom = midY + halfLabelH;
        }
      }
    }
  }

  static function appendDimArrowheads(push:(Mark, ?MarkStyle) -> Void, x1:Float, y1:Float, x2:Float, y2:Float,
      ink:String, style:MarkStyle):Void {
    final dx = x2 - x1;
    final dy = y2 - y1;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 0.8) return;
    final ux = dx / len;
    final uy = dy / len;
    final nx = -uy;
    final ny = ux;
    final arrowLen = Math.min(1.8, len * 0.28);
    final arrowHalfW = arrowLen * 0.34;
    push(Line(x1, y1, round3(x1 + ux * arrowLen + nx * arrowHalfW), round3(y1 + uy * arrowLen + ny * arrowHalfW),
      ink, 0.18), style);
    push(Line(x1, y1, round3(x1 + ux * arrowLen - nx * arrowHalfW), round3(y1 + uy * arrowLen - ny * arrowHalfW),
      ink, 0.18), style);
    push(Line(x2, y2, round3(x2 - ux * arrowLen + nx * arrowHalfW), round3(y2 - uy * arrowLen + ny * arrowHalfW),
      ink, 0.18), style);
    push(Line(x2, y2, round3(x2 - ux * arrowLen - nx * arrowHalfW), round3(y2 - uy * arrowLen - ny * arrowHalfW),
      ink, 0.18), style);
  }

  static function appendLeaderArrow(push:(Mark, ?MarkStyle) -> Void, tipX:Float, tipY:Float, fromX:Float,
      fromY:Float, ink:String, style:MarkStyle):Void {
    final dx = fromX - tipX;
    final dy = fromY - tipY;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1.2) return;
    final ux = dx / len;
    final uy = dy / len;
    final nx = -uy;
    final ny = ux;
    final arrowLen = Math.min(1.6, len * 0.3);
    final arrowHalfW = arrowLen * 0.34;
    push(Line(tipX, tipY, round3(tipX + ux * arrowLen + nx * arrowHalfW),
      round3(tipY + uy * arrowLen + ny * arrowHalfW), ink, 0.18), style);
    push(Line(tipX, tipY, round3(tipX + ux * arrowLen - nx * arrowHalfW),
      round3(tipY + uy * arrowLen - ny * arrowHalfW), ink, 0.18), style);
  }

  static function collectCallouts(drawing:ProjectedDrawingView, showCallouts:Bool):Array<DrawingCallout> {
    final out:Array<DrawingCallout> = [];
    for (c in drawing.callouts) out.push(c);
    if (!showCallouts) return out;
    final ann = drawing.annotations;
    if (ann != null) {
      for (hc in ann.holeCallouts) out.push(hc);
    }
    return out;
  }

  static function isIsometricView(viewId:String):Bool {
    final lower = viewId.toLowerCase();
    return lower == "isometric" || lower == "iso" || lower.contains("iso");
  }

  static function layoutCalloutPaperY(callouts:Array<DrawingCallout>, py:(Float) -> Float,
      minY:Float, maxY:Float):Array<Float> {
    final ys = [for (c in callouts) py(c.leaderY)];
    if (ys.length <= 1) return ys;
    final order = [for (i in 0...ys.length) i];
    order.sort((a, b) -> {
      final dy = std.Comparison.compare(ys[a], ys[b]);
      if (dy != 0) return dy;
      return std.Comparison.compare(callouts[a].text, callouts[b].text);
    });
    // Clamp initial positions inside [minY, maxY] and iteratively relax overlaps without crossing leaders.
    final sorted = [for (idx in order) Math.max(minY, Math.min(maxY, ys[idx]))];
    for (_ in 0...12) {
      var moved = false;
      for (k in 1...sorted.length) {
        final needed = sorted[k - 1] + CALLOUT_PITCH_MM;
        if (sorted[k] < needed) {
          final shift = (needed - sorted[k]) * 0.5;
          sorted[k - 1] -= shift;
          sorted[k] += shift;
          moved = true;
        }
      }
      if (sorted[0] < minY) {
        final delta = minY - sorted[0];
        for (k in 0...sorted.length) sorted[k] += delta;
      }
      final last = sorted.length - 1;
      if (sorted[last] > maxY) {
        final delta = sorted[last] - maxY;
        for (k in 0...sorted.length) sorted[k] -= delta;
      }
      if (!moved) break;
    }
    // Final strict forward sweep if tightly packed.
    if (sorted[0] < minY) sorted[0] = minY;
    for (k in 1...sorted.length) {
      if (sorted[k] < sorted[k - 1] + CALLOUT_PITCH_MM) {
        sorted[k] = sorted[k - 1] + CALLOUT_PITCH_MM;
      }
    }
    for (k in 0...order.length) ys[order[k]] = sorted[k];
    return ys;
  }

  static function validateView(drawing:ProjectedDrawingView):String {
    if (drawing == null || drawing.bounds == null) {
      return "Drawing SVG export needs a projected view with linework";
    }
    final hasLines = drawing.lines != null && drawing.lines.length > 0;
    final arcs = drawing.arcs;
    final hasArcs = arcs != null && arcs.length > 0;
    if (!hasLines && !hasArcs) {
      return "Drawing SVG export needs a projected view with linework";
    }
    if (arcs != null) {
      for (arc in arcs) {
        if (!Math.isFinite(arc.cx) || !Math.isFinite(arc.cy) || !Math.isFinite(arc.radius) || arc.radius <= 0
          || !Math.isFinite(arc.startDeg) || !Math.isFinite(arc.sweepDeg)) {
          return "Drawing SVG export received an invalid arc primitive";
        }
      }
    }
    return "";
  }

  static function hasTrails(view:ProjectedDrawingView):Bool return (view.explosionTrails?.length ?? 0) > 0;

  static function geometryFrame(drawing:ProjectedDrawingView, includeTrails:Bool = true):GeometryFrame {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    if (drawing.lines != null) {
      for (line in drawing.lines) {
        minX = Math.min(minX, Math.min(line.x1, line.x2));
        minY = Math.min(minY, Math.min(line.y1, line.y2));
        maxX = Math.max(maxX, Math.max(line.x1, line.x2));
        maxY = Math.max(maxY, Math.max(line.y1, line.y2));
      }
    }
    final trails = drawing.explosionTrails;
    if (includeTrails && trails != null) {
      for (trail in trails) {
        minX = Math.min(minX, Math.min(trail.x1, trail.x2));
        minY = Math.min(minY, Math.min(trail.y1, trail.y2));
        maxX = Math.max(maxX, Math.max(trail.x1, trail.x2));
        maxY = Math.max(maxY, Math.max(trail.y1, trail.y2));
      }
    }
    final arcs = drawing.arcs;
    if (arcs != null) {
      for (arc in arcs) {
        final ab = DrawingProjection.arcBounds(arc);
        minX = Math.min(minX, ab.minX);
        minY = Math.min(minY, ab.minY);
        maxX = Math.max(maxX, ab.maxX);
        maxY = Math.max(maxY, ab.maxY);
      }
    }
    return {
      minX: minX,
      minY: minY,
      maxX: maxX,
      maxY: maxY,
      spanX: Math.max(1e-6, maxX - minX),
      spanY: Math.max(1e-6, maxY - minY)
    };
  }

  static function styleForLine(style:String):LineAppearance return switch style {
    case "section": {ink: "#17202a", stroke: 0.55, dashArray: null};
    case "section-hatch": {ink: "#17202a", stroke: 0.12, dashArray: null};
    case "thread-major": {ink: "#17202a", stroke: 0.35, dashArray: null};
    case "thread-minor": {ink: "#17202a", stroke: 0.18, dashArray: null};
    case "hidden": {ink: "#17202a", stroke: 0.18, dashArray: "1.5 1.0"};
    case "centermark": {ink: "#59636e", stroke: 0.14, dashArray: null};
    case "centre" | "center" | "centreline" | "centerline" | "pitch-circle": {
      ink: "#59636e",
      stroke: 0.15,
      dashArray: "4.0 1.0 0.8 1.0"
    };
    case "explode-trail": {ink: "#5a6577", stroke: 0.18, dashArray: "6 1.5 1.5 1.5"};
    case "dimension" | "pitch-dimension": {ink: "#3b4856", stroke: 0.15, dashArray: null};
    default: {ink: "#17202a", stroke: 0.3, dashArray: null};
  };

  static function uniqueViewportId(view:ProjectedDrawingView, used:Map<String, Int>):String {
    final base = view.viewId;
    final count = used.get(base);
    if (count == null) {
      used.set(base, 1);
      return base;
    }
    final next = count + 1;
    used.set(base, next);
    return '$base-$next';
  }

  static function matchIsoFormat(width:Int, height:Int):Null<String> {
    for (format in ["A0", "A1", "A2", "A3", "A4", "A5"]) {
      if (Sheet.size(format) is Ok(dim)) {
        if (dim.w == width && dim.h == height) return format;
      }
    }
    return null;
  }

  static function formatScale(scale:Float):String {
    if (Math.abs(scale - 1.0) < 0.0005) return "1:1";
    return scale > 1.0 ? fmt(scale) + ":1" : "1:" + fmt(1.0 / scale);
  }

  static function round3(value:Float):Float return value.roundTo(3);
  static function fmt(value:Float):String return '${round3(value)}';
}
