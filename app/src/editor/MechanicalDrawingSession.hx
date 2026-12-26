package app.editor;

import app.BlueprintAssemblySession;
import app.EditorScene;
import app.HxonPartProject;
import app.drawing.DrawingCamera;
import app.drawing.SheetRenderer;
import cadkit.Mesh;
import cadkit.Shape;
import cadkit.drawing.Dxf;
import cadkit.threads.Threads;
import drawingkit.Sheet;
import drawingkit.Sheet.DrawingRevision;
import drawingkit.Sheet.Mark;
import drawingkit.Sheet.MarkStyle;
import drawingkit.Sheet.PaperContent;
import drawingkit.Sheet.SheetDetails;
import drawingkit.Sheet.Viewport;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import materia.drawing.DrawingProjection;
import materia.drawing.DrawingProjection.DrawingSectionSpec;
import materia.drawing.DrawingProjection.DrawingViewSpec;
import materia.drawing.DrawingProjection.ProjectedDrawingView;
import materia.drawing.DrawingSvgExporter;
import materia.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.ThreadRenderData;
import std.Observable;
import std.bytes.Bytes;
import std.fs.Files;

/** Active interactive placement tool on the 2D engineering drawing sheet. */
enum DrawingTool {
  Select;
  Balloon;
  Gdt;
  LinearDimension;
}

/** User-placed circular BOM callout balloon in paper millimetres. */
typedef DrawingBalloon = {
  final id:String;
  final itemNumber:String;
  final x:Float;
  final y:Float;
  final targetX:Float;
  final targetY:Float;
}

/** ISO 1101 geometric dimensioning & tolerancing (GD&T) feature control frame in paper mm. */
typedef DrawingGdtFrame = {
  final id:String;
  final symbol:String;
  final tolerance:String;
  final datumA:String;
  final datumB:String;
  final x:Float;
  final y:Float;
  final targetX:Float;
  final targetY:Float;
}

/** User-placed point-to-point linear dimension in paper millimetres (displays model mm). */
typedef DrawingLinearDim = {
  final id:String;
  final x1:Float;
  final y1:Float;
  final x2:Float;
  final y2:Float;
  final offsetMm:Float;
  final label:String;
}

private typedef DrawingSourceSnapshot = {
  final key:String;
  final part:SceneArtifactPart;
  final metresPerUnit:Float;
  final boundsCenter:Array<Float>;
  final title:String;
  final bomRows:Array<DrawingBomRow>;
}

/**
 * Interactive 2D Mechanical Engineering Drawing workspace session.
 *
 * Projects `.part.hxon` parts, `.assembly.hxon` blueprint assemblies, or legacy CAD parts
 * into associative multi-view `drawingkit.Sheet` sheets with hidden-line removal, section
 * cuts + hatching, ISO 6410-1 thread callouts, BOM / Parts List tables, draggable viewports,
 * interactive BOM balloons, GD&T feature-control frames, linear dimensions, and PDF/SVG/DXF export.
 */
class MechanicalDrawingSession implements Observable {
  public final camera = new DrawingCamera();

  // View toggles
  public var includeFront:Bool = true;
  public var includeTop:Bool = true;
  public var includeRight:Bool = true;
  public var includeIso:Bool = true;
  public var includeSection:Bool = false;
  /** Section plane axis: 0 = X, 1 = Y, 2 = Z. */
  public var sectionAxis:Int = 1;

  // Display options
  public var showHiddenLines:Bool = true;
  public var showDimensions:Bool = true;
  public var showBom:Bool = true;
  public var showBalloons:Bool = false;

  // Paper & title block metadata
  public var format:String = "A3";
  public var portrait:Bool = false;
  /** `0.0` = Auto-fit; positive values specify explicit scale factor (e.g. `1.0`, `0.5`, `0.2`). */
  public var scaleFactor:Float = 0.0;
  public var sheetNumber:String = "M101";
  public var drawnBy:String = "Materia";
  public var checkedBy:String = "";
  public var revisionCode:String = "A";

  // Interactive tool & annotations
  public var activeTool:DrawingTool = Select;
  public var selectedViewportId:String = "";
  public var gdtSymbol:String = "⌖";
  public var gdtTolerance:String = "∅0.1";
  public var gdtDatumA:String = "A";
  public var gdtDatumB:String = "B";
  public var revision:Int = 0;
  public var lastError:String = "";

  public final balloons:Array<DrawingBalloon> = [];
  public final gdtFrames:Array<DrawingGdtFrame> = [];
  public final dimensions:Array<DrawingLinearDim> = [];
  final viewportOffsets:Map<String, {dx:Float, dy:Float}> = new Map();

  @:unobservable var cachedKey:String = "";
  @:unobservable var cachedSheet:Null<Sheet> = null;
  @:unobservable var cachedScaleFactor:Float = 1.0;
  @:unobservable var nextAnnotationId:Int = 1;

  public function new() {}

  public function toggleView(which:String):Void {
    switch which {
      case "front": includeFront = !includeFront;
      case "top": includeTop = !includeTop;
      case "right": includeRight = !includeRight;
      case "iso": includeIso = !includeIso;
      case "section": includeSection = !includeSection;
      default: return;
    }
    // Always keep at least one view active.
    if (!includeFront && !includeTop && !includeRight && !includeIso && !includeSection) includeFront = true;
    invalidate();
  }

  public function setFormat(nextFormat:String):Void {
    if (nextFormat != "A4" && nextFormat != "A3" && nextFormat != "A2" && nextFormat != "A1") return;
    if (format == nextFormat) return;
    format = nextFormat;
    viewportOffsets.clear();
    invalidate();
  }

  public function togglePortrait():Void {
    portrait = !portrait;
    viewportOffsets.clear();
    invalidate();
  }

  public function setScaleFactor(nextScale:Float):Void {
    if (!Math.isFinite(nextScale) || nextScale < 0.0) return;
    scaleFactor = nextScale;
    invalidate();
  }

  public function setSectionAxis(axis:Int):Void {
    final clamped = axis < 0 ? 0 : (axis > 2 ? 2 : axis);
    if (sectionAxis == clamped) return;
    sectionAxis = clamped;
    invalidate();
  }

  public function toggleOption(which:String):Void {
    switch which {
      case "hidden": showHiddenLines = !showHiddenLines;
      case "dims": showDimensions = !showDimensions;
      case "bom": showBom = !showBom;
      case "balloons": showBalloons = !showBalloons;
      default: return;
    }
    invalidate();
  }

  public function setTool(tool:DrawingTool):Void {
    activeTool = tool;
    revision++;
  }

  /** Offset a dragged viewport by `(dx, dy)` paper millimetres. */
  public function moveViewport(viewportId:String, dx:Float, dy:Float):Void {
    if (viewportId == "" || !Math.isFinite(dx) || !Math.isFinite(dy)) return;
    final cur = viewportOffsets.get(viewportId) ?? {dx: 0.0, dy: 0.0};
    viewportOffsets.set(viewportId, {dx: cur.dx + dx, dy: cur.dy + dy});
    invalidate();
  }

  public function resetLayout():Void {
    viewportOffsets.clear();
    invalidate();
  }

  /** Place a circular numbered callout balloon at `(x, y)` pointing at `(targetX, targetY)` in paper mm. */
  public function addBalloon(itemNumber:String, x:Float, y:Float, targetX:Float, targetY:Float):String {
    final id = "balloon-" + (nextAnnotationId++);
    balloons.push({id: id, itemNumber: itemNumber, x: x, y: y, targetX: targetX, targetY: targetY});
    invalidate();
    return id;
  }

  /** Place an ISO 1101 GD&T feature-control frame at `(x, y)` with leader to `(targetX, targetY)` in paper mm. */
  public function addGdtFrame(x:Float, y:Float, targetX:Float, targetY:Float, ?symbol:String,
      ?tolerance:String, ?datumA:String, ?datumB:String):String {
    final id = "gdt-" + (nextAnnotationId++);
    gdtFrames.push({
      id: id,
      symbol: symbol ?? gdtSymbol,
      tolerance: tolerance ?? gdtTolerance,
      datumA: datumA ?? gdtDatumA,
      datumB: datumB ?? gdtDatumB,
      x: x,
      y: y,
      targetX: targetX,
      targetY: targetY
    });
    invalidate();
    return id;
  }

  /** Place a linear dimension between two paper-mm points, auto-scaled into model mm. */
  public function addLinearDimension(x1:Float, y1:Float, x2:Float, y2:Float, offsetMm:Float = 8.0,
      ?customLabel:String):String {
    final id = "dim-" + (nextAnnotationId++);
    final paperDist = Math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1));
    final modelMm = cachedScaleFactor > 1e-6 ? paperDist / cachedScaleFactor : paperDist;
    final label = customLabel ?? (formatNum(modelMm) + " mm");
    dimensions.push({id: id, x1: x1, y1: y1, x2: x2, y2: y2, offsetMm: offsetMm, label: label});
    invalidate();
    return id;
  }

  public function clearAnnotations():Void {
    balloons.truncate(0);
    gdtFrames.truncate(0);
    dimensions.truncate(0);
    invalidate();
  }

  public function invalidate():Void {
    cachedKey = "";
    cachedSheet = null;
    revision++;
  }

  /** Effective model-to-paper scale factor used on the last composed sheet. */
  public function effectiveScaleFactor():Float return cachedScaleFactor;

  /**
   * Build or return the memoized `drawingkit.Sheet` for the currently open part or blueprint assembly.
   */
  public function compose(scene:EditorScene, ?blueprint:BlueprintAssemblySession):Result<Sheet, String> {
    final source = switch extractSource(scene, blueprint) {
      case Ok(s): s;
      case Err(msg):
        lastError = msg;
        return Err(msg);
    };
    final key = buildCacheKey(source.key);
    final existing = cachedSheet;
    if (existing != null && cachedKey == key) return Ok(existing);

    final specs = buildViewSpecs(source.boundsCenter);
    final views:Array<ProjectedDrawingView> = [];
    for (spec in specs) {
      try {
        views.push(DrawingProjection.project(source.part, source.metresPerUnit, spec));
      } catch (failure:Exception) {
        lastError = failure.message;
        return Err(failure.message);
      }
    }

    final opts = new MechanicalSheetOptions(
      sheetId: sheetNumber,
      project: source.title,
      title: source.title + " · Engineering Drawing",
      number: sheetNumber,
      format: format,
      portrait: portrait,
      scale: scaleFactor > 0.0 ? scaleFactor : null,
      details: new SheetDetails(drawnBy, checkedBy, "Issued"),
      revision: new DrawingRevision(revisionCode, "Current", "Associative 2D drawing"),
      bomTitle: "PARTS LIST",
      bomRows: showBom ? source.bomRows : null,
      showDimensions: showDimensions
    );

    final built = switch DrawingSvgExporter.toSheetWithScale(views, opts) {
      case Ok(s): s;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final sheet = built.sheet;

    // Exact model-to-paper scale factor for interactive point-to-point dimension measurements.
    cachedScaleFactor = built.scale;

    applyViewportOffsets(sheet);
    appendAutoBalloons(sheet, source.bomRows);
    appendAnnotations(sheet);

    lastError = "";
    cachedKey = key;
    cachedSheet = sheet;
    return Ok(sheet);
  }

  /** Render the current engineering drawing sheet to physical-size SVG text. */
  public function renderSvg(scene:EditorScene, ?blueprint:BlueprintAssemblySession):Result<String, String> {
    final sheet = try compose(scene, blueprint);
    return SheetSvg.render(sheet);
  }

  /** Render the current engineering drawing sheet to PDF/A-2b bytes. */
  public function renderPdf(scene:EditorScene, ?blueprint:BlueprintAssemblySession):Result<Bytes, String> {
    final sheet = try compose(scene, blueprint);
    return SheetPdf.render([sheet], sheetNumber);
  }

  /** Render the current engineering drawing sheet to CAD DXF text. */
  public function renderDxf(scene:EditorScene, ?blueprint:BlueprintAssemblySession):Result<String, String> {
    final sheet = try compose(scene, blueprint);
    final drawing = SheetRenderer.toDrawing2D(sheet);
    return Ok(Dxf.write(drawing));
  }

  /** Write the current engineering drawing sheet directly to `.pdf`, `.svg`, or `.dxf`. */
  public function exportFile(scene:EditorScene, ?blueprint:BlueprintAssemblySession,
      path:String):Result<Void, String> {
    final sheet = try compose(scene, blueprint);
    return writeSheetToFile(sheet, path);
  }

  /** Serialize and write an already-composed `drawingkit.Sheet` to `.pdf`, `.svg`, or `.dxf` (safe off-thread). */
  public static function writeSheetToFile(sheet:Sheet, path:String):Result<Void, String> {
    final lower = path.toLowerCase();
    if (lower.endsWith(".pdf")) return SheetPdf.write([sheet], path);
    if (lower.endsWith(".svg")) {
      final text = try SheetSvg.render(sheet);
      return Files.writeAtomicText(path, text).mapErr(e -> 'Cannot write $path: ${e.describe()}');
    }
    if (lower.endsWith(".dxf")) {
      final drawing = SheetRenderer.toDrawing2D(sheet);
      return Files.writeAtomicText(path, Dxf.write(drawing)).mapErr(e -> 'Cannot write $path: ${e.describe()}');
    }
    return Err('Unsupported drawing export extension for "$path" (use .pdf, .svg, or .dxf)');
  }

  function buildCacheKey(sourceKey:String):String {
    var offKey = "";
    for (k => v in viewportOffsets) offKey += '$k:${Math.round(v.dx * 100)},${Math.round(v.dy * 100)};';
    return '$sourceKey|$includeFront:$includeTop:$includeRight:$includeIso:$includeSection:$sectionAxis'
      + '|$showHiddenLines:$showDimensions:$showBom:$showBalloons'
      + '|$format:$portrait:$scaleFactor:$sheetNumber:$drawnBy:$checkedBy:$revisionCode'
      + '|$offKey|b${balloons.length}:g${gdtFrames.length}:d${dimensions.length}:$revision';
  }

  function buildViewSpecs(center:Array<Float>):Array<DrawingViewSpec> {
    final specs:Array<DrawingViewSpec> = [];
    if (includeFront) specs.push({
      id: "Front",
      direction: [0.0, -1.0, 0.0],
      up: [0.0, 0.0, 1.0],
      showHiddenLines: showHiddenLines
    });
    if (includeTop) specs.push({
      id: "Top",
      direction: [0.0, 0.0, 1.0],
      up: [0.0, 1.0, 0.0],
      showHiddenLines: showHiddenLines
    });
    if (includeRight) specs.push({
      id: "Right",
      direction: [1.0, 0.0, 0.0],
      up: [0.0, 0.0, 1.0],
      showHiddenLines: showHiddenLines
    });
    if (includeIso) {
      final inv3 = 1.0 / Math.sqrt(3.0);
      final inv6 = 1.0 / Math.sqrt(6.0);
      specs.push({
        id: "Isometric",
        direction: [inv3, -inv3, inv3],
        up: [-inv6, inv6, 2.0 * inv6],
        showHiddenLines: false
      });
    }
    if (includeSection) {
      final normal = sectionAxis == 0 ? [1.0, 0.0, 0.0] : (sectionAxis == 1 ? [0.0, -1.0, 0.0] : [0.0, 0.0, 1.0]);
      final dir = normal;
      final up = sectionAxis == 2 ? [0.0, 1.0, 0.0] : [0.0, 0.0, 1.0];
      specs.push({
        id: "Section A-A",
        direction: dir,
        up: up,
        showHiddenLines: false,
        section: new DrawingSectionSpec(center, normal, false)
      });
    }
    return specs;
  }

  function applyViewportOffsets(sheet:Sheet):Void {
    for (i in 0...sheet.views.length) {
      final v = sheet.views[i];
      final off = viewportOffsets.get(v.id);
      if (off == null || (Math.abs(off.dx) < 1e-6 && Math.abs(off.dy) < 1e-6)) continue;
      final nx = Math.max(10.0, Math.min(sheet.width - 10.0 - v.width, v.x + off.dx));
      final ny = Math.max(10.0, Math.min(sheet.height - 32.0 - v.height, v.y + off.dy));
      final content = new PaperContent(v.width, v.height, v.marks.copy(), v.markStyles);
      sheet.views[i] = new Viewport(v.id, "", nx, ny, v.scale, 0, 0, 0, 0, content: content);
    }
  }

  function appendAutoBalloons(sheet:Sheet, bomRows:Array<DrawingBomRow>):Void {
    if (!showBalloons || bomRows.length == 0 || sheet.views.length == 0) return;
    final primary = sheet.views.find(v -> v.id != "bom") ?? sheet.views[0];
    final count:Int = bomRows.length < 6 ? bomRows.length : 6;
    for (i in 0...count) {
      final row = bomRows[i];
      final tx = primary.x + primary.width * (0.25 + 0.1 * i);
      final ty = primary.y + primary.height * 0.35;
      final bx = primary.x + primary.width + 6.0;
      final by = primary.y + 8.0 + i * 9.5;
      drawBalloonMarks(sheet, row.item, bx, by, tx, ty);
    }
  }

  function appendAnnotations(sheet:Sheet):Void {
    for (b in balloons) drawBalloonMarks(sheet, b.itemNumber, b.x, b.y, b.targetX, b.targetY);
    for (g in gdtFrames) drawGdtMarks(sheet, g);
    for (d in dimensions) drawDimensionMarks(sheet, d);
  }

  static function drawBalloonMarks(sheet:Sheet, item:String, bx:Float, by:Float, tx:Float, ty:Float):Void {
    final r = 3.6;
    final dx = tx - bx, dy = ty - by;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len > r + 0.5) {
      final sx = bx + (dx / len) * r;
      final sy = by + (dy / len) * r;
      addSheetMark(sheet, Line(sx, sy, tx, ty, "#334155", 0.2), new MarkStyle(styleName: "callout-leader"));
    }
    // 16-segment circular balloon ring
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...16) {
      final a = (k / 16.0) * Math.PI * 2.0;
      pts.push({x: bx + Math.cos(a) * r, y: by + Math.sin(a) * r});
    }
    addSheetMark(sheet, Polygon(pts, "#ffffff", 0.25), new MarkStyle(styleName: "callout-label"));
    addSheetMark(sheet, Label(bx, by, item, 2.5, Sheet.dark), new MarkStyle(styleName: "callout-label"));
  }

  static function drawGdtMarks(sheet:Sheet, g:DrawingGdtFrame):Void {
    final cells = [g.symbol, g.tolerance];
    if (g.datumA.trim() != "") cells.push(g.datumA.trim());
    if (g.datumB.trim() != "") cells.push(g.datumB.trim());
    final h = 6.0;
    final widths = [for (c in cells) Math.max(6.0, c.codePointCount() * 2.1 + 3.0)];
    // Leader line from left edge of frame to target point.
    addSheetMark(sheet, Line(g.x, g.y + h * 0.5, g.targetX, g.targetY, "#334155", 0.2),
      new MarkStyle(styleName: "callout-leader"));
    var cursor = g.x;
    for (i in 0...cells.length) {
      final cw = widths[i];
      addSheetMark(sheet, Box(cursor, g.y, cw, h, "#ffffff", 0.25), new MarkStyle(styleName: "callout-label"));
      addSheetMark(sheet, Label(cursor + cw * 0.5, g.y + h * 0.5, cells[i], 2.4, Sheet.dark),
        new MarkStyle(styleName: "callout-label"));
      cursor += cw;
    }
  }

  static function drawDimensionMarks(sheet:Sheet, d:DrawingLinearDim):Void {
    final dx = d.x2 - d.x1, dy = d.y2 - d.y1;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1e-4) return;
    final nx = -dy / len, ny = dx / len;
    final ax = d.x1 + nx * d.offsetMm, ay = d.y1 + ny * d.offsetMm;
    final bx = d.x2 + nx * d.offsetMm, by = d.y2 + ny * d.offsetMm;
    final dimStyle = new MarkStyle(styleName: "dimension");
    addSheetMark(sheet, Line(d.x1, d.y1, ax, ay, Sheet.accent, 0.16), dimStyle);
    addSheetMark(sheet, Line(d.x2, d.y2, bx, by, Sheet.accent, 0.16), dimStyle);
    addSheetMark(sheet, Line(ax, ay, bx, by, Sheet.accent, 0.22), dimStyle);
    final mx = (ax + bx) * 0.5, my = (ay + by) * 0.5 - 2.2;
    addSheetMark(sheet, Label(mx, my, d.label, 2.5, Sheet.accent), dimStyle);
  }

  static function addSheetMark(sheet:Sheet, mark:Mark, ?style:MarkStyle):Void {
    final idx = sheet.marks.length;
    sheet.marks.push(mark);
    if (style != null) sheet.markStyles.set(idx, style);
  }

  function extractSource(scene:EditorScene,
      blueprint:Null<BlueprintAssemblySession>):Result<DrawingSourceSnapshot, String> {
    // 1. `.part.hxon` parametric part
    final part = scene.part;
    if (part != null) {
      final doc = part.current.partDocument;
      if (doc == null) return Err("Open part has no evaluated CAD geometry");
      final shape = doc.result();
      final bounds = shape.bounds();
      final lo = bounds.get_min(), hi = bounds.get_max();
      final center = [
        (lo.get_x() + hi.get_x()) * 0.5,
        (lo.get_y() + hi.get_y()) * 0.5,
        (lo.get_z() + hi.get_z()) * 0.5
      ];
      final label = doc.part.header.labels.length > 0 ? doc.part.header.labels[0] : (doc.part.header.id ?? "Part");
      final id = doc.part.header.id ?? label;
      final artifact = artifactFromShape(id, label, shape);
      final sheetMat = doc.sheetFeature()?.sheet()?.material?.id ?? "";
      final bom = [
        new DrawingBomRow("1", id, label, "1", sheetMat)
      ];
      return Ok({
        key: "hxon:" + part.revision + ":" + id,
        part: artifact,
        metresPerUnit: doc.document.metresPerUnit,
        boundsCenter: center,
        title: label,
        bomRows: bom
      });
    }

    // 2. `.assembly.hxon` parametric blueprint assembly
    if (blueprint != null && !blueprint.closed) {
      final eval = blueprint.evaluated();
      if (eval != null && eval.resolved.length > 0) {
        final items:Array<{
          mesh:Mesh, ox:Float, oy:Float, oz:Float,
          xx:Float, xy:Float, xz:Float,
          yx:Float, yy:Float, yz:Float,
          zx:Float, zy:Float, zz:Float
        }> = [];
        final counts = new Map<String, {partId:String, desc:String, qty:Int}>();
        final order:Array<String> = [];
        for (occ in eval.resolved) {
          final compiled = blueprint.compiled(occ.id);
          if (compiled == null) continue;
          final mesh = compiled.part.shape.tessellate(0.12, 0.45);
          final p = occ.pose;
          items.push({
            mesh: mesh,
            ox: p.ox, oy: p.oy, oz: p.oz,
            xx: p.xx, xy: p.xy, xz: p.xz,
            yx: p.yx, yy: p.yy, yz: p.yz,
            zx: p.zx, zy: p.zy, zz: p.zz
          });
          final key = occ.componentId;
          final existing = counts.get(key);
          if (existing == null) {
            counts.set(key, {partId: key, desc: occ.label, qty: 1});
            order.push(key);
          } else {
            existing.qty++;
          }
        }
        if (items.length > 0) {
          final merged = Mesh.mergeTransformed(items);
          final lo = merged.bounds.get_min(), hi = merged.bounds.get_max();
          final center = [
            (lo.get_x() + hi.get_x()) * 0.5,
            (lo.get_y() + hi.get_y()) * 0.5,
            (lo.get_z() + hi.get_z()) * 0.5
          ];
          final title = eval.name;
          final artifact:SceneArtifactPart = {
            id: title,
            name: title,
            red: 0.55,
            green: 0.62,
            blue: 0.70,
            vertexCount: merged.mesh.vertexCount,
            indexCount: merged.mesh.indexCount,
            vertices: merged.mesh.vertices,
            normals: merged.mesh.normals,
            indices: merged.mesh.indices,
            edgeSegments: merged.mesh.edgeSegments,
            edgeIds: merged.mesh.edgeIds,
            faceRanges: []
          };
          final bom:Array<DrawingBomRow> = [];
          for (i in 0...order.length) {
            final row = counts.get(order[i]);
            if (row != null) bom.push(new DrawingBomRow('${i + 1}', row.partId, row.desc, '${row.qty}', ""));
          }
          return Ok({
            key: "bp:" + blueprint.revision + ":" + title,
            part: artifact,
            metresPerUnit: 0.001,
            boundsCenter: center,
            title: title,
            bomRows: bom
          });
        }
      }
    }

    // 3. Fallback: selected legacy CAD part in scene
    final selected = scene.object(scene.selectedId);
    if (selected != null && scene.isCadPart(selected.id)) {
      final cad = scene.cadSession(selected.id);
      final shape = cad.document.outputFeatureOrNull()?.currentShape();
      if (shape != null) {
        final bounds = shape.bounds();
        final lo = bounds.get_min(), hi = bounds.get_max();
        final center = [
          (lo.get_x() + hi.get_x()) * 0.5,
          (lo.get_y() + hi.get_y()) * 0.5,
          (lo.get_z() + hi.get_z()) * 0.5
        ];
        return Ok({
          key: "cad:" + selected.id + ":" + cad.revision,
          part: artifactFromShape(selected.id, selected.label, shape),
          metresPerUnit: cad.document.metresPerUnit,
          boundsCenter: center,
          title: selected.label,
          bomRows: [new DrawingBomRow("1", selected.id, selected.label, "1", "")]
        });
      }
    }

    return Err("Open a .part.hxon part or .assembly.hxon assembly to generate a 2D engineering drawing.");
  }

  static function artifactFromShape(id:String, label:String, shape:Shape):SceneArtifactPart {
    final mesh = shape.tessellate(0.08, 0.4);
    final threads = Threads.ofShape(shape);
    final threadData:Array<ThreadRenderData> = [];
    for (t in threads) {
      final spec = t.attribute.spec;
      threadData.push({
        faceName: t.attribute.faceName,
        faceIndex: t.faceIndex,
        origin: [t.frame.origin.x, t.frame.origin.y, t.frame.origin.z],
        xDirection: [t.frame.xDirection.x, t.frame.xDirection.y, t.frame.xDirection.z],
        direction: [t.frame.normal.x, t.frame.normal.y, t.frame.normal.z],
        length: t.length,
        ringAtStart: t.ringAtStart,
        ringAtEnd: t.ringAtEnd,
        spec: {
          designation: spec.designation,
          majorDiameter: spec.majorDiameter,
          pitch: spec.pitch,
          starts: spec.starts,
          hand: spec.hand,
          internal: spec.internal,
          toleranceClass: spec.toleranceClass,
          profile: spec.profile
        }
      });
    }
    return {
      id: id,
      name: label,
      red: 0.55,
      green: 0.62,
      blue: 0.70,
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      vertices: mesh.vertices,
      normals: mesh.normals,
      indices: mesh.indices,
      edgeSegments: mesh.edgeSegments,
      edgeIds: mesh.edgeIds,
      faceRanges: [],
      threads: threadData.length > 0 ? threadData : null
    };
  }

  static function formatNum(v:Float):String {
    final r = Math.round(v * 10.0) / 10.0;
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }
}
