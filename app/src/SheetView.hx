package app;

import app.drawing.DrawingSurface;
import archkit.Plan;
import archkit.Sheets;
import drawingkit.Sheet;
import drawingkit.Sheet.Mark;
import drawingkit.Sheet.Viewport;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.Stateful;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.style.StyleType;
import std.Observable;

class SheetState implements Observable implements Disposable {
  public final surface = new DrawingSurface();
  public var drag:Null<Viewport>;
  public var dx = 0;
  public var dy = 0;
  public var panning = false;
  public var startX:Float = 0;
  public var startY:Float = 0;
  public final cache = new SheetCache();

  public function new() {}
  public function dispose():Void surface.dispose();
  public function cancel():Void {
    drag = null;
    panning = false;
  }

}

/** Memoization is independent of observable interaction state. */
class SheetCache {
  var previous:Null<Plan>;
  var cached:Null<Sheet>;
  public function new() {}

  public function page(plan:Plan, id:String):Sheet {
    final current = cached;
    if (previous == plan && current != null && current.id == id) return current;
    final result = switch Sheets.compose(plan, id) {
      case Ok(sheet): sheet;
      case Err(reason): throw new Exception('Could not compose sheet #$id: $reason');
    };
    previous = plan;
    cached = result;
    return result;
  }
}

/** Viewport placement uses paper coordinates, independently of screen zoom. */
class SheetView implements Stateful<SheetState> {
  public static final Kind = new StyleType("architecture-sheet");
  final editor:ArchitectureSession;
  final id:String;
  static inline var footer = 32;

  public function new(editor:ArchitectureSession, id:String) {
    this.editor = editor;
    this.id = id;
  }

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):SheetState return new SheetState();

  public function body(context:BuildContext, state:SheetState):ViewRoot {
    final style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.height = LayoutAxis.grow();
    final node = context.createNode(context.rootId("sheet"), LayoutVisualKind.Custom, style);
    node.focusable = true;
    node.semantics = new Semantics(AccessibilityRole.Image, "Drawing sheet view");
    final t = context.theme.tokens;
    final fonts = context.fonts;
    final plan = editor.plan;
    final page = state.cache.page(plan, id);
    final camera = editor.sheetCamera;
    function frame(w:Float, h:Float) return camera.frame(0, -page.height, page.width, 0, w, h - footer, 14);
    node.onPaint((canvas, bounds) -> {
      final w = bounds.width, h = bounds.height - footer;
      if (w <= 0 || h <= 0) return;
      final f = frame(w, bounds.height);
      final s = f.scale;
      final surface = state.surface;
      surface.beginPaint();
      canvas.save();
      canvas.clip(new Rect(0, 0, w, h));
      canvas.fillRect(new Rect(0, 0, w, h), t.surfaceSunken);
      canvas.fillRect(new Rect(f.x(0), f.y(0), page.width * s, page.height * s), Color.rgba(1, 1, 1));
      draw(canvas, fonts, surface, page.marks, f.x(0), f.y(0), s);
      for (v in page.views) {
        final active = state.drag == v;
        final x = f.x(v.x + (active ? state.dx : 0));
        final y = f.y(-v.y - (active ? state.dy : 0));
        draw(canvas, fonts, surface, v.marks, x, y, s);
        if (active || editor.sheets.selected == v.id) canvas.drawRectBorder(new Rect(x, y, v.width * s, v.height * s),
          1.5, t.accent);
      }
      canvas.restore();
      final issue = editor.message != "" ? editor.message : page.problem();
      surface.label(canvas, fonts, issue == "" ? "Drag views   ·   Scroll to zoom   ·   Middle drag to pan" : issue,
        w / 2, h + 16, w - 12, issue == "" ? t.textSecondary : t.danger);
    });
    node.on(UiEventKind.Scroll, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null || state.drag != null) return;
      final p = bounds.viewportToLayout(event.x, event.y);
      camera.zoomAt(p.x - bounds.x - bounds.width / 2, p.y - bounds.y - (bounds.height - footer) / 2,
        Math.pow(2, -event.deltaY * 0.002));
      event.preventDefault();
      event.stopPropagation();
    });
    node.on(UiEventKind.PointerDown, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null) return;
      final p = bounds.viewportToLayout(event.x, event.y);
      final f = frame(bounds.width, bounds.height);
      if (p.y - bounds.y >= bounds.height - footer) return;
      if (event.button == 2) state.panning = true;
      else if (event.button == 0) {
        state.drag = page.pick(f.worldX(p.x - bounds.x), -f.worldY(p.y - bounds.y));
        editor.sheets.select(plan, state.drag?.id ?? "");
        if (state.drag == null) return;
        state.dx = state.dy = 0;
      } else return;
      state.startX = p.x;
      state.startY = p.y;
      event.capturePointer();
    });
    node.on(UiEventKind.PointerMove, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null) return;
      final p = bounds.viewportToLayout(event.x, event.y);
      if (state.panning) {
        camera.pan(p.x - state.startX, p.y - state.startY);
        state.startX = p.x;
        state.startY = p.y;
      } else if (state.drag != null) {
        final s = frame(bounds.width, bounds.height).scale;
        final v = state.drag;
        if (v == null) return;
        final threshold = editor.sheets.snap && !event.modifiers.contains(UiModifier.Alt) ? 6 / s : 0.0;
        final position = page.align(v, v.x + (p.x - state.startX) / s, v.y + (p.y - state.startY) / s, threshold);
        state.dx = position.x - Math.round(v.x);
        state.dy = position.y - Math.round(v.y);
      }
    });
    node.on(UiEventKind.PointerUp, _ -> {
      final v = state.drag;
      state.cancel();
      if (v != null && plan == editor.plan && page.views.contains(v) && (state.dx != 0 || state.dy != 0))
        editor.create(Sheets.move(plan, v.id, Math.round(v.x) + state.dx, Math.round(v.y) + state.dy));
    });
    node.on(UiEventKind.PointerCancel, _ -> state.cancel());
    node.on(UiEventKind.Blur, _ -> state.cancel());
    node.on(UiEventKind.KeyDown, event -> {
      if (event.key == UiKey.Escape) {
        if (state.drag != null) state.cancel();
        else editor.setTool("Select");
      }
    });
    return node;
  }

  static function color(hex:String):Color {
    final n = Int.parse(hex.substr(1), 16).unwrapOr(0);
    return Color.fromBytes(n >> 16, (n >> 8) & 255, n & 255);
  }

  static function draw(canvas:Canvas, fonts:Null<FontCollection>, surface:DrawingSurface, marks:Array<Mark>,
      left:Float, top:Float, scale:Float):Void {
    for (mark in marks) switch mark {
      case Polygon(points, ink, stroke):
        final path = new PathBuilder();
        path.moveTo(left + points[0].x * scale, top + points[0].y * scale);
        for (i in 1...points.length) path.lineTo(left + points[i].x * scale, top + points[i].y * scale);
        final shape = path.close().build();
        canvas.fillTransient(shape, color(ink));
        canvas.strokeTransient(shape, color(Sheet.dark), Math.max(0.6, stroke * scale));
      case Box(x, y, w, h, ink, stroke):
        final r = new Rect(left + x * scale, top + y * scale, w * scale, h * scale);
        canvas.fillRect(r, color(ink));
        if (stroke > 0) canvas.drawRectBorder(r, Math.max(0.6, stroke * scale), color(Sheet.dark));
      case Line(x, y, u, v, ink, stroke):
        final path = new PathBuilder();
        path.moveTo(left + x * scale, top + y * scale).lineTo(left + u * scale, top + v * scale);
        canvas.strokeTransient(path.build(), color(ink), Math.max(0.6, stroke * scale));
      case VerticalLabel(x, y, text, size, ink):
        canvas.save();
        canvas.translate(left + x * scale, top + y * scale);
        canvas.rotate(-Math.PI / 2);
        surface.label(canvas, fonts, text, 0, 0, 4096, color(ink), size * scale);
        canvas.restore();
      case Label(x, y, text, size, ink):
        surface.label(canvas, fonts, text, left + x * scale, top + y * scale, 4096, color(ink), size * scale);
    }
  }
}
