package materia.cad.ui;

import app.core.editor.viewport.DrawingSurface;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.editor.viewport.ViewportInferenceOverlay;
import app.core.ui.PerspectiveCamera;
import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SolveDiagnostic;
import materia.cad.sketch.SolvedSketch;
import materia.cad.sketch.edit.SketchPreview;
import materia.cad.sketch.edit.SketchSpace;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;

/** Summary of a sketch's current constraint degrees-of-freedom state for HUD display and tests. */
typedef SketchDofSummary = {
  /** `"constrained"`, `"under"`, `"redundant"`, or `"conflict"`. */
  final status:String;
  final freeCount:Int;
  final label:String;
}

/**
 * Draws the scene's sketch over the 3D view: the draft being edited with its grid, tool preview, glyphs and dimensions,
 * or the outline and dimensions of the sketch a part document shows. Everything goes through the sketch's own space, so
 * units and the part's placement are right.
 */
class ViewportSketchOverlay implements std.Disposable {
  static final CONSTRUCTION_COLOR = Color.rgba(0.55, 0.62, 0.7, 0.9);
  static final SELECTED_COLOR = Color.rgba(1.0, 0.45, 0.2, 1.0);
  static final HOVER_COLOR = Color.rgba(1.0, 0.95, 0.6, 1.0);
  static final GRID_COLOR = Color.rgba(0.5, 0.55, 0.62, 0.22);
  static final PREVIEW_COLOR = Color.rgba(0.9, 0.95, 1.0, 0.95);
  static final GUIDE_COLOR = Color.rgba(0.6, 0.9, 0.6, 0.7);

  /** The face a modeless stroke would land on, and the region a pull would take. */
  static final FACE_COLOR = Color.rgba(0.13, 0.83, 0.93, 0.95);
  static final REGION_COLOR = Color.rgba(0.32, 0.68, 1.0, 0.28);

  /** Sketch geometry whose constraints contradict each other. */
  static final CONFLICT_COLOR = Color.rgba(0.92, 0.14, 0.18, 1.0);

  /** Sketch geometry involved in redundant constraints. */
  static final REDUNDANT_COLOR = Color.rgba(0.96, 0.68, 0.14, 1.0);

  /** Sketch geometry that is fully constrained by its solver constraints. */
  static final CONSTRAINED_COLOR = Color.rgba(0.16, 0.78, 0.42, 0.98);

  /** Sketch geometry its constraints still leave free to move. */
  static final FREE_COLOR = Color.rgba(0.32, 0.68, 1.0, 0.98);

  final hudSurface = DrawingSurface();
  var annotations:Null<SketchAnnotationPainter> = null;

  public function new(final scene:CadPartSceneSurface, final camera:PerspectiveCamera,
      @:borrowed final fonts:FontCollection) {}

  /** Releases the shaped text; the next paint shapes it again. */
  public function dispose():Void {
    hudSurface.dispose();
    annotations?.dispose();
    annotations = null;
  }

  /** Color corresponding to a curve's live DOF state (`"conflicting"`, `"redundant"`, `"construction"`, `"under"`, `"constrained"`). */
  public static function colorForDof(dofState:String):Color {
    return switch dofState {
      case "conflicting": CONFLICT_COLOR;
      case "redundant": REDUNDANT_COLOR;
      case "construction": CONSTRUCTION_COLOR;
      case "under": FREE_COLOR;
      default: CONSTRAINED_COLOR;
    };
  }

  /** Compute the live DOF summary (`constrained` / `under` / `redundant` / `conflict`) for a sketch and its latest solution. */
  public static function computeDofSummary(sketch:ConstrainedSketch, solution:Null<SolvedSketch>,
      hasConflicts:Bool = false):SketchDofSummary {
    final diag = solution?.diagnostic;
    if (hasConflicts || (diag != null && (diag.status == "conflicting" || diag.status == "nonconvergent"))
      || (solution != null && (solution.failedPoints.length > 0 || solution.failedEntities.length > 0))) {
      return {status: "conflict", freeCount: 0, label: "Over-constrained / Conflict"};
    }
    if (diag != null && diag.status == "redundant") {
      final count = diag.constraintIds.length;
      return {status: "redundant", freeCount: diag.degreesOfFreedom,
        label: 'Redundant constraints · $count'};
    }
    if (solution == null) {
      final pts = sketch.viewPoints().length;
      return pts == 0
        ? {status: "constrained", freeCount: 0, label: "Empty sketch"}
        : {status: "under", freeCount: pts, label: 'Under-constrained · $pts free'};
    }
    final free = solution.freePoints.length + solution.freeEntities.length;
    if (free == 0) {
      return {status: "constrained", freeCount: 0, label: "Fully constrained · 0 DOF"};
    }
    return {status: "under", freeCount: free, label: 'Under-constrained · $free free'};
  }

  /** The constraint whose glyph or label was last drawn at a viewport point, or null. */
  public function constraintAt(x:Float, y:Float):Null<String>
    return annotations?.constraintAt(x, y);

  /** Updates the hovered constraint badge for the viewport point and returns its id (or null). */
  public function hoverConstraintAt(x:Float, y:Float):Null<String> {
    final id = constraintAt(x, y);
    scene.sketchControllerRef().setHoverConstraint(id);
    return id;
  }

  /** Whether a dimension's label was last drawn at a viewport point. */
  public function isDimensionAt(x:Float, y:Float):Bool
    return annotations != null && annotations.isDimensionAt(x, y);

  /** Draws what the scene shows of its sketch; `pointerX`, `pointerY` is where the tool's value fields go (viewport pixels). */
  public function paint(canvas:Canvas, width:Float, height:Float, gridVisible:Bool, pointerX:Float,
      pointerY:Float):Void {
    final modeless = scene.extensions.get(ModelessFaceSketchController.KEY);
    if (modeless != null && modeless.engaged) {
      paintModeless(canvas, modeless, width, height, pointerX, pointerY);
      return;
    }
    final part = scene.activePart();
    if (part?.overlaySketch != null && part?.editingSketch != true) paintShownSketch(canvas, width, height);
    else paintDraft(canvas, width, height, gridVisible, pointerX, pointerY);
  }

  /** The overlay's painter, made when first needed; it stays owned by the overlay. */
  @:borrowed function annotationPainter():SketchAnnotationPainter {
    final existing = annotations;
    if (existing != null) return existing;
    final made = SketchAnnotationPainter(fonts);
    annotations = made;
    return made;
  }

  /** The face being drawn on in place: its outline, the strokes, the region under the pointer and the 3D cue. */
  function paintModeless(canvas:Canvas, modeless:ModelessFaceSketchController, width:Float, height:Float,
      pointerX:Float, pointerY:Float):Void {
    final face = modeless.face;
    if (face == null) return;
    final space = face.space;
    final project = (x:Float, y:Float) -> {
      final world = space.toWorld(x, y);
      return camera.project(world.x, world.y, world.z, width, height);
    };
    final outline = PathBuilder();
    var outlined = false;
    for (edge in face.outline) {
      var started = false;
      for (v in edge) {
        final p = camera.project(v.x, v.y, v.z, width, height);
        if (p == null) {
          started = false;
        } else if (started) {
          outline.lineTo(p.x, p.y);
          outlined = true;
        } else {
          outline.moveTo(p.x, p.y);
          started = true;
        }
      }
    }
    if (outlined)
      canvas.strokeTransient(outline.build(), modeless.workplaneLocked ? SELECTED_COLOR : FACE_COLOR, 2.0);
    final hovered = modeless.hoveredRegion;
    if (hovered >= 0 && hovered < modeless.regions.length) {
      final area = PathBuilder();
      var visible = true;
      for (points in modeless.regions[hovered].loops) {
        for (i in 0...(points.length / 2).toInt()) {
          final p = project(points[2 * i], points[2 * i + 1]);
          if (p == null) visible = false;
          else if (i == 0) area.moveTo(p.x, p.y);
          else area.lineTo(p.x, p.y);
        }
        area.close();
      }
      if (visible) {
        final path = area.build();
        canvas.fillTransient(path, REGION_COLOR);
        canvas.strokeTransient(path, HOVER_COLOR, 2.0);
      }
    }
    final strokes = PathBuilder();
    var drawn = false;
    for (curve in modeless.curves(Math.max(pixelSize(space, width, height) * 0.5, 1e-9))) {
      if (!curve.projected && strokePolyline(strokes, curve.points, project)) drawn = true;
    }
    if (drawn) canvas.strokeTransient(strokes.build(), FREE_COLOR, 2.2);
    final preview = modeless.preview();
    if (preview != null) paintPreview(canvas, preview, project);
    final cue = modeless.inference;
    if (cue != null) {
      hudSurface.beginPaint();
      ViewportInferenceOverlay.paint(canvas, hudSurface, fonts, camera, width, height, cue);
    }
    final fields = modeless.hudFields();
    if (fields.length > 0) annotationPainter().paintHud(canvas, fields, modeless.hudFocus(), pointerX, pointerY);
  }

  /** The profile outline and dimensions of a sketch that is shown but not edited. */
  function paintShownSketch(canvas:Canvas, width:Float, height:Float):Void {
    final dimensions = scene.activePart()?.overlaySketch;
    if (dimensions == null) return;
    final space = dimensions.space;
    final project = (x:Float, y:Float) -> {
      final world = space.toWorld(x, y);
      return camera.project(world.x, world.y, world.z, width, height);
    };
    final pixel = pixelSize(space, width, height);
    final lines = dimensions.profileLines(Math.max(pixel * 0.5, 1e-9));
    if (lines.length > 0) {
      final outline = PathBuilder();
      for (points in lines) strokePolyline(outline, points, project);
      canvas.strokeTransient(outline.build(), Color.rgba(0.08, 0.28, 0.78, 1), 2);
    }
    annotationPainter().paint(canvas, dimensions.annotations(pixel), project,
      null, "", "");
  }

  /**
   * The draft's curves as the native tessellation draws them, points, the active tool's preview (its rubber band and snap
   * marker), and what is selected.
   */
  function paintDraft(canvas:Canvas, width:Float, height:Float, gridVisible:Bool, pointerX:Float, pointerY:Float):Void {
    final controller = scene.sketchControllerRef();
    final space = controller.space();
    final sketch = controller.snapshot();
    if (space == null || sketch == null) return;
    final activeSpace = space;
    final solution = controller.solution();
    final project = (x:Float, y:Float) -> {
      final world = activeSpace.toWorld(x, y);
      return camera.project(world.x, world.y, world.z, width, height);
    };
    final pixel = pixelSize(space, width, height);
    final constrained = PathBuilder();
    final free = PathBuilder();
    final construction = PathBuilder();
    final selected = PathBuilder();
    final hovered = PathBuilder();
    var hasConstrained = false;
    var hasFree = false;
    var hasConstruction = false;
    var hasSelected = false;
    var hasHovered = false;
    final diagnostic = controller.editor()?.diagnostic();
    final conflicts = diagnosticGeometry(diagnostic, sketch, false);
    final redundants = diagnosticGeometry(diagnostic, sketch, true);
    final conflicting = PathBuilder();
    final redundant = PathBuilder();
    var hasConflicting = false;
    var hasRedundant = false;
    // The grid of the sketch plane under the geometry.
    if (gridVisible) paintGrid(canvas, space, project, width, height, pixel);
    final picker = controller.projectionTool();
    if (picker != null) {
      final outlines = PathBuilder();
      var drawn = false;
      for (i in 0...picker.edges.length) {
        final active = picker.highlighted(i);
        final path = active ? hovered : outlines;
        var started = false;
        for (v in picker.edges[i]) {
          final p = camera.project(v.x, v.y, v.z, width, height);
          if (p == null) started = false;
          else if (!started) {
            path.moveTo(p.x, p.y);
            started = true;
          } else {
            path.lineTo(p.x, p.y);
            if (active) hasHovered = true;
            else drawn = true;
          }
        }
      }
      if (drawn) canvas.strokeTransient(outlines.build(), PREVIEW_COLOR, 1.5);
    }
    final preview = controller.preview();
    final pattern = preview?.pattern;
    final ghosts = PathBuilder();
    var hasGhosts = false;
    final removal = controller.removal();
    final deletion = PathBuilder();
    var marked = false;
    for (curve in controller.overlay(Math.max(pixel * 0.5, 1e-9))) {
      if (pattern != null && pattern.seed.exists(curve.entityId)) {
        for (transform in pattern.copies) {
          if (strokePolyline(ghosts, curve.points, (x, y) -> project(transform.x(x, y), transform.y(x, y))))
            hasGhosts = true;
        }
      }
      if (pattern != null && pattern.replaced.exists(curve.entityId)) continue;
      if ((removal != null && removal.edges.contains(curve.entityId))
        || (pattern != null && pattern.removed.exists(curve.entityId))) {
        if (strokePolyline(deletion, curve.points, project)) marked = true;
        continue;
      }
      final state = curve.dofState;
      final path = if (curve.selected) selected
        else if (curve.hovered) hovered
        else if (state == "conflicting") conflicting
        else if (state == "redundant") redundant
        else if (state == "construction") construction
        else if (state == "under") free
        else constrained;
      final drawn = curve.construction && !curve.selected && !curve.hovered
        ? dashPolyline(path, curve.points, project) : strokePolyline(path, curve.points, project);
      if (drawn) {
        if (curve.selected) hasSelected = true;
        else if (curve.hovered) hasHovered = true;
        else if (state == "conflicting") hasConflicting = true;
        else if (state == "redundant") hasRedundant = true;
        else if (state == "construction") hasConstruction = true;
        else if (state == "under") hasFree = true;
        else hasConstrained = true;
      }
    }
    if (hasConstruction) canvas.strokeTransient(construction.build(), CONSTRUCTION_COLOR, 1.0);
    if (hasConstrained) canvas.strokeTransient(constrained.build(), CONSTRAINED_COLOR, 2.2);
    if (hasFree) canvas.strokeTransient(free.build(), FREE_COLOR, 2.0);
    if (hasRedundant) canvas.strokeTransient(redundant.build(), REDUNDANT_COLOR, 2.8);
    if (hasConflicting) canvas.strokeTransient(conflicting.build(), CONFLICT_COLOR, 3.0);
    if (hasHovered) canvas.strokeTransient(hovered.build(), HOVER_COLOR, 3.0);
    if (hasSelected) canvas.strokeTransient(selected.build(), SELECTED_COLOR, 3.0);
    if (hasGhosts) canvas.strokeTransient(ghosts.build(), PREVIEW_COLOR, 2.0);
    if (marked) canvas.strokeTransient(deletion.build(), Color.rgba(0.94, 0.18, 0.09, 1), 3);
    final editor = controller.editor();
    for (point in sketch.points()) {
      var at = [point.x, point.y];
      if (solution != null) {
        try at = solution.point(point.id) catch (_:Exception) {
          // A point the solution does not hold is drawn where the sketch has it.
        }
      }
      final projected = project(at[0], at[1]);
      if (projected == null) continue;
      final isFree = solution != null && solution.freePoints.contains(point.id);
      if (pattern != null && pattern.points.contains(point.id)) {
        for (transform in pattern.copies) {
          final ghost = project(transform.x(at[0], at[1]), transform.y(at[0], at[1]));
          if (ghost != null) canvas.fillRect(Rect(ghost.x - 3, ghost.y - 3, 6, 6), PREVIEW_COLOR);
        }
      }
      final isSelected = editor != null && editor.selection.hasPoint(point.id);
      final size = isSelected ? 8.0 : 6.0;
      final pointColor = if (isSelected) SELECTED_COLOR
        else if (conflicts.exists(point.id)) CONFLICT_COLOR
        else if (redundants.exists(point.id)) REDUNDANT_COLOR
        else if (isFree) FREE_COLOR
        else CONSTRAINED_COLOR;
      canvas.fillRect(Rect(projected.x - size / 2, projected.y - size / 2, size, size), pointColor);
    }
    final painter = annotationPainter();
    final isConflict = diagnostic != null
      && (diagnostic.status == "conflicting" || diagnostic.status == "nonconvergent");
    final isRedundant = diagnostic != null && diagnostic.status == "redundant";
    final diagIds:Array<String> = diagnostic == null ? [] : diagnostic.constraintIds;
    painter.paint(canvas, controller.annotations(pixel), project, controller.editingDimension(),
      controller.dimensionText(), controller.dimensionError(), {
        selected: controller.selectedConstraints(),
        hovered: controller.hoverConstraintId ?? "",
        conflicting: isConflict ? diagIds : [],
        redundant: isRedundant ? diagIds : []
      });
    final hudFields = controller.hudFields();
    if (hudFields.length > 0)
      painter.paintHud(canvas, hudFields, controller.hudFocus(), pointerX, pointerY);
    if (preview != null) paintPreview(canvas, preview, project);
    paintDofBadge(canvas, sketch, solution, hasConflicting, width, height);
  }

  function paintDofBadge(canvas:Canvas, sketch:ConstrainedSketch, solution:Null<SolvedSketch>,
      hasConflicts:Bool, width:Float, height:Float):Void {
    final summary = computeDofSummary(sketch, solution, hasConflicts);
    final bg = switch summary.status {
      case "conflict": Color.rgba(0.45, 0.08, 0.10, 0.92);
      case "redundant": Color.rgba(0.42, 0.28, 0.04, 0.92);
      case "constrained": Color.rgba(0.08, 0.30, 0.18, 0.92);
      default: Color.rgba(0.10, 0.20, 0.36, 0.92);
    };
    final border = switch summary.status {
      case "conflict": CONFLICT_COLOR;
      case "redundant": REDUNDANT_COLOR;
      case "constrained": CONSTRAINED_COLOR;
      default: FREE_COLOR;
    };
    hudSurface.beginPaint();
    final pillW = Math.max(124.0, summary.label.codePointCount() * 6.8 + 18.0);
    ViewportHandleGizmo.paintReadoutPill(canvas, hudSurface, fonts, {
      cx: width - pillW * 0.5 - 12.0,
      cy: 24.0,
      viewportWidth: width,
      viewportHeight: height,
      text: summary.label,
      bgColor: bg,
      borderColor: border
    });
  }

  /**
   * The points and curves named by conflicting (or redundant) constraints in `diagnostic`.
   * Empty while the sketch solves cleanly.
   */
  public static function diagnosticGeometry(diagnostic:Null<SolveDiagnostic>, sketch:ConstrainedSketch,
      wantRedundant:Bool):Map<String, Bool> {
    final result = Map<String, Bool>();
    if (diagnostic == null) return result;
    final match = wantRedundant
      ? diagnostic.status == "redundant"
      : (diagnostic.status == "conflicting" || diagnostic.status == "nonconvergent");
    if (!match) return result;
    for (constraint in sketch.viewConstraints()) {
      if (!diagnostic.constraintIds.contains(constraint.id)) continue;
      final named = [constraint.first, constraint.second, constraint.third];
      for (id in named) {
        if (id != null) result.set(id, true);
      }
      for (entity in sketch.viewEntities()) {
        var shared = 0;
        for (id in [entity.first, entity.second, entity.third, entity.fourth]) {
          if (id != null && named.contains(id)) shared++;
        }
        if (shared >= 2) result.set(entity.id, true);
      }
    }
    return result;
  }

  function paintPreview(canvas:Canvas, preview:SketchPreview,
      project:(Float, Float) -> Null<PerspectiveScreenPoint>):Void {
    final rubber = PathBuilder();
    var hasRubber = false;
    final lines = preview.lines;
    for (index in 0...(lines.length / 4).toInt()) {
      final a = project(lines[4 * index], lines[4 * index + 1]);
      final b = project(lines[4 * index + 2], lines[4 * index + 3]);
      if (a == null || b == null || (a.x == b.x && a.y == b.y)) continue;
      rubber.moveTo(a.x, a.y).lineTo(b.x, b.y);
      hasRubber = true;
    }
    for (index in 0...(preview.circles.length / 3).toInt()) {
      if (strokePolyline(rubber,
        circlePolyline(preview.circles[3 * index], preview.circles[3 * index + 1], preview.circles[3 * index + 2]),
        project)) {
        hasRubber = true;
      }
    }
    for (index in 0...(preview.arcs.length / 5).toInt()) {
      if (strokePolyline(rubber,
        arcPolyline(preview.arcs[5 * index], preview.arcs[5 * index + 1], preview.arcs[5 * index + 2],
        preview.arcs[5 * index + 3], preview.arcs[5 * index + 4]), project)) {
        hasRubber = true;
      }
    }
    for (index in 0...(preview.ellipses.length / 5).toInt()) {
      if (strokePolyline(rubber,
        ellipsePolyline(preview.ellipses[5 * index], preview.ellipses[5 * index + 1], preview.ellipses[5 * index + 2],
        preview.ellipses[5 * index + 3], preview.ellipses[5 * index + 4]), project)) {
        hasRubber = true;
      }
    }
    if (hasRubber) canvas.strokeTransient(rubber.build(), PREVIEW_COLOR, 1.5);
    final guides = PathBuilder();
    var hasGuides = false;
    for (index in 0...(preview.guides.length / 4).toInt()) {
      final a = project(preview.guides[4 * index], preview.guides[4 * index + 1]);
      final b = project(preview.guides[4 * index + 2], preview.guides[4 * index + 3]);
      if (a == null || b == null) continue;
      guides.moveTo(a.x, a.y).lineTo(b.x, b.y);
      hasGuides = true;
    }
    if (hasGuides) canvas.strokeTransient(guides.build(), GUIDE_COLOR, 1.0);
    final box = preview.box;
    if (box != null) {
      final corners = [[box[0], box[1]], [box[2], box[1]], [box[2], box[3]], [box[0], box[3]], [box[0], box[1]]];
      final outline = PathBuilder();
      var first = true;
      var any = false;
      for (corner in corners) {
        final projected = project(corner[0], corner[1]);
        if (projected == null) continue;
        if (first) outline.moveTo(projected.x, projected.y);
        else outline.lineTo(projected.x, projected.y);
        first = false;
        any = true;
      }
      if (any) {
        canvas.strokeTransient(outline.build(),
          preview.crossing ? Color.rgba(0.5, 1.0, 0.5, 0.9) : Color.rgba(0.5, 0.7, 1.0, 0.9), 1.0);
      }
    }
    final snap = preview.snap;
    if (snap != null) {
      final marker = project(snap.x, snap.y);
      if (marker != null)
        canvas.fillRect(Rect(marker.x - 5, marker.y - 5, 10, 10), PREVIEW_COLOR);
    }
  }

  /** The spacing of a sketch grid line for a pixel size: 1, 2 or 5 times a power of ten, about sixty pixels apart. */
  public static function gridSpacing(pixel:Float):Float {
    final target = Math.max(pixel * 60.0, 1e-12);
    final power = Math.pow(10.0, Math.floor(Math.log(target) / Math.log(10.0)));
    for (factor in [1.0, 2.0, 5.0, 10.0]) {
      if (power * factor >= target) return power * factor;
    }
    return power * 10.0;
  }

  /** The lines of the sketch plane's grid across the view (sketch units), skipped when the plane is seen edge on. */
  function paintGrid(canvas:Canvas, space:SketchSpace,
      project:(Float, Float) -> Null<PerspectiveScreenPoint>, width:Float, height:Float, pixel:Float):Void {
    var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (corner in [[0.0, 0.0], [width, 0.0], [width, height], [0.0, height]]) {
      final at = SketchViewportInput.toSketch(space, camera, corner[0], corner[1], Math.max(1, width),
        Math.max(1, height));
      if (at == null) return;
      low = [Math.min(low[0], at.x), Math.min(low[1], at.y)];
      high = [Math.max(high[0], at.x), Math.max(high[1], at.y)];
    }
    final step = gridSpacing(pixel);
    final columns = Math.ceil((high[0] - low[0]) / step);
    final rows = Math.ceil((high[1] - low[1]) / step);
    if (columns > 200 || rows > 200 || !Math.isFinite(columns) || !Math.isFinite(rows)) return;
    final path = PathBuilder();
    var any = false;
    var x = Math.floor(low[0] / step) * step;
    while (x <= high[0]) {
      final a = project(x, low[1]);
      final b = project(x, high[1]);
      if (a != null && b != null) {
        path.moveTo(a.x, a.y).lineTo(b.x, b.y);
        any = true;
      }
      x += step;
    }
    var y = Math.floor(low[1] / step) * step;
    while (y <= high[1]) {
      final a = project(low[0], y);
      final b = project(high[0], y);
      if (a != null && b != null) {
        path.moveTo(a.x, a.y).lineTo(b.x, b.y);
        any = true;
      }
      y += step;
    }
    if (any) canvas.strokeTransient(path.build(), GRID_COLOR, 1.0);
  }

  /** Strokes a polyline of sketch coordinates into `path`; false when none of it is visible. */
  static function strokePolyline(path:PathBuilder, points:Array<Float>,
      project:(Float, Float) -> Null<PerspectiveScreenPoint>):Bool {
    var started = false;
    for (index in 0...(points.length / 2).toInt()) {
      final projected = project(points[2 * index], points[2 * index + 1]);
      if (projected == null) {
        started = false;
        continue;
      }
      if (!started) {
        path.moveTo(projected.x, projected.y);
        started = true;
      } else {
        path.lineTo(projected.x, projected.y);
      }
    }
    return points.length >= 4;
  }

  /** As `strokePolyline`, but dashed (`dash` pixels on, `gap` off along the screen path): construction geometry. */
  static function dashPolyline(path:PathBuilder, points:Array<Float>,
      project:(Float, Float) -> Null<PerspectiveScreenPoint>,
      dash:Float = 7.0, gap:Float = 4.0):Bool {
    var previous:Null<PerspectiveScreenPoint> = null;
    var visible = false;
    var into = 0.0;
    var drawing = true;
    for (index in 0...(points.length / 2).toInt()) {
      final at = project(points[2 * index], points[2 * index + 1]);
      if (at == null) {
        previous = null;
        continue;
      }
      if (previous == null) {
        previous = at;
        into = 0.0;
        drawing = true;
        continue;
      }
      final dx = at.x - previous.x;
      final dy = at.y - previous.y;
      final length = Math.sqrt(dx * dx + dy * dy);
      var walked = 0.0;
      while (walked < length) {
        final limit = drawing ? dash : gap;
        final step = Math.min(limit - into, length - walked);
        // Start a subpath only when there is ink. A trailing move in a gap
        // leaves an empty subpath and can invalidate the whole batched stroke.
        if (drawing && into == 0) path.moveTo(previous.x + dx * walked / length, previous.y + dy * walked / length);
        walked += step;
        into += step;
        final x = previous.x + dx * walked / length;
        final y = previous.y + dy * walked / length;
        if (drawing) {
          path.lineTo(x, y);
          visible = true;
        }
        if (into >= limit - 1e-9) {
          drawing = !drawing;
          into = 0.0;
        }
      }
      previous = at;
    }
    return visible;
  }

  static function circlePolyline(cx:Float, cy:Float, radius:Float):Array<Float> {
    final result:Array<Float> = [];
    for (step in 0...65) {
      final angle = 2 * Math.PI * step / 64;
      result.push(cx + radius * Math.cos(angle));
      result.push(cy + radius * Math.sin(angle));
    }
    return result;
  }

  /** An arc as the preview describes it: centre, radius, start angle and a signed sweep. */
  static function arcPolyline(cx:Float, cy:Float, radius:Float, start:Float, sweep:Float):Array<Float> {
    final result:Array<Float> = [];
    final steps = Math.max(8, Math.min(128, Math.abs(sweep) * 24)).toInt();
    for (step in 0...steps + 1) {
      final angle = start + sweep * step / steps;
      result.push(cx + radius * Math.cos(angle));
      result.push(cy + radius * Math.sin(angle));
    }
    return result;
  }

  /** An ellipse as the preview describes it: centre, the semi-axis along the direction, the one across it, the direction. */
  static function ellipsePolyline(cx:Float, cy:Float, along:Float, across:Float, rotation:Float):Array<Float> {
    final result:Array<Float> = [];
    final c = Math.cos(rotation);
    final s = Math.sin(rotation);
    for (step in 0...97) {
      final t = 2 * Math.PI * step / 96;
      final x = along * Math.cos(t);
      final y = across * Math.sin(t);
      result.push(cx + x * c - y * s);
      result.push(cy + x * s + y * c);
    }
    return result;
  }

  /** How many sketch units one screen pixel covers at the middle of the view. */
  function pixelSize(space:SketchSpace, width:Float, height:Float):Float {
    final at = SketchViewportInput.toSketch(space, camera, width / 2, height / 2, width, height);
    return at == null ? 0.05 : at.pixel;
  }
}
