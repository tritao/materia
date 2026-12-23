package app;

import app.drawing.DrawingCamera;
import app.drawing.DrawingCamera.DrawingFrame;
import app.drawing.DrawingSurface;
import bimkit.core.Boundary.Face;
import bimkit.core.Building;
import bimkit.core.Orthographic;
import bimkit.core.Section;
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
import haxeon.ui.core.UiKey;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.style.StyleType;
import haxeon.ui.theme.ThemeTokens;

class OrthographicState implements Disposable {
  public final surface = new DrawingSurface();
  public var panning = false;
  public var x:Float = 0;
  public var y:Float = 0;
  var previous:Null<Building>;
  var alongX = true;
  var offset = 0;
  var side:Null<Face>;
  var cached:Null<Orthographic>;

  public function new() {}
  public function dispose():Void surface.dispose();

  public function elevation(building:Building, from:Face):Orthographic {
    final value = cached;
    if (value != null && previous == building && side == from) return value;
    previous = building;
    side = from;
    final result = new Orthographic(building, Exterior(from));
    cached = result;
    return result;
  }

  public function cut(building:Building, settings:SectionSettings):Orthographic {
    final value = cached;
    if (value != null && previous == building && side == null && alongX == settings.alongX
      && offset == settings.offset) return value;
    previous = building;
    side = null;
    alongX = settings.alongX;
    offset = settings.offset;
    final result = new Section(building, alongX, offset);
    cached = result;
    return result;
  }
}

/** Drawing coordinates are always horizontal millimetres and absolute Z. */
class OrthographicView implements Stateful<OrthographicState> {
  public static final Kind = new StyleType("architecture-orthographic");
  final editor:ArchitectureSession;
  final scene:EditorScene;
  final exterior:Bool;
  final camera:DrawingCamera;
  static inline var gutter = 88;
  static inline var footer = 32;

  public function new(editor:ArchitectureSession, scene:EditorScene) {
    this.editor = editor;
    this.scene = scene;
    exterior = editor.tool == "Elevation";
    camera = exterior ? editor.elevation.camera : editor.section.camera;
  }

  public function kind():StyleType return Kind;
  public function createState(context:BuildContext):OrthographicState return new OrthographicState();

  function drawing(state:OrthographicState):Orthographic {
    final building = editor.plan.building;
    return exterior ? state.elevation(building, editor.elevation.side) : state.cut(building, editor.section);
  }

  function frame(cut:Orthographic, width:Float, height:Float):DrawingFrame {
    final f = camera.frame(cut.left, cut.bottom, cut.right, cut.top, width - gutter, height - footer, 44);
    return new DrawingFrame(f.scale, f.originX + gutter, f.originY);
  }

  public function body(context:BuildContext, state:OrthographicState):ViewRoot {
    final style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.height = LayoutAxis.grow();
    final node = context.createNode(context.rootId("section"), LayoutVisualKind.Custom, style);
    node.focusable = true;
    node.semantics = new Semantics(AccessibilityRole.Image,
      exterior ? archkit.NamedElevation.title(editor.elevation.side) + " elevation" : "Section view");
    final tokens = context.theme.tokens;
    final fonts = context.fonts;
    node.onPaint((canvas, bounds) -> paint(state, canvas, fonts, tokens, bounds.width, bounds.height));
    node.on(UiEventKind.Scroll, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null) return;
      final p = bounds.viewportToLayout(event.x, event.y);
      camera.zoomAt(p.x - bounds.x - (bounds.width + gutter) / 2,
        p.y - bounds.y - (bounds.height - footer) / 2, Math.pow(2, -event.deltaY * 0.002));
      event.preventDefault();
      event.stopPropagation();
    });
    node.on(UiEventKind.PointerDown, event -> {
      final bounds = RenderNode.latest(node).resolved;
      if (bounds == null) return;
      if (event.button == 2) {
        state.panning = true;
        state.x = event.x;
        state.y = event.y;
        event.capturePointer();
      } else if (event.button == 0) {
        final cut = drawing(state);
        final f = frame(cut, bounds.width, bounds.height);
        final p = bounds.viewportToLayout(event.x, event.y);
        final x = p.x - bounds.x, y = p.y - bounds.y;
        if (x < gutter || y >= bounds.height - footer) return;
        final hit = cut.pick(f.worldX(x), f.worldY(y));
        _ = scene.select(hit == null ? "scene" : "hxd:" + hit);
      }
    });
    node.on(UiEventKind.PointerMove, event -> {
      if (!state.panning) return;
      camera.pan(event.x - state.x, event.y - state.y);
      state.x = event.x;
      state.y = event.y;
    });
    node.on(UiEventKind.PointerUp, _ -> state.panning = false);
    node.on(UiEventKind.PointerCancel, _ -> state.panning = false);
    node.on(UiEventKind.Blur, _ -> state.panning = false);
    node.on(UiEventKind.KeyDown, event -> {
      if (event.key == UiKey.Escape) editor.setTool("Select");
    });
    return node;
  }

  function paint(state:OrthographicState, canvas:Canvas, fonts:Null<FontCollection>, t:ThemeTokens,
      width:Float, height:Float):Void {
    final surface = state.surface;
    surface.beginPaint();
    if (width <= gutter || height <= footer) return;
    final model = editor.plan.building;
    final cut = drawing(state);
    final f = frame(cut, width, height);
    final h = height - footer;
    canvas.fillRect(new Rect(0, 0, width, height), t.surfaceSunken);
    canvas.save();
    canvas.clip(new Rect(gutter, 0, width - gutter, h));
    if (camera.grid) surface.grid(canvas, f, width, h, 100, t.separator);
    for (level in model.storeys) {
      final y = f.y(level.elevation);
      if (y < 0 || y > h) continue;
      for (i in 0...Math.ceil(width / 9)) canvas.fillRect(new Rect(gutter + i * 9, y, 5, 1), t.borderStrong);
    }
    final error = exterior ? editor.elevation.error : editor.section.error;
    var caption = exterior ? archkit.NamedElevation.title(editor.elevation.side) + " elevation"
      : editor.section.plane(editor.section.offset);
    final work = model.earthworks;
    if (!exterior && editor.compareTerrain && work != null)
      TerrainComparison.draw(canvas, f, work, editor.section.alongX, editor.section.offset);
    for (face in cut.faces) {
      final selected = scene.selectedId == "hxd:" + face.id;
      final layer = face.layer;
      final material = layer == null ? null : layer.definition;
      final rgb = material == null ? 0 : materialkit.MaterialProperties.rgb(material);
      final color = material != null ? Color.rgba(((rgb >> 16) & 255) / 255, ((rgb >> 8) & 255) / 255,
        (rgb & 255) / 255, 1) : switch face.kind {
          case Floor: face.layer != null
            && face.layerIndex % 2 == 1 ? Color.rgba(0.75, 0.84, 0.85, 1) : Color.rgba(0.52, 0.66, 0.69, 1);
          case WallBody: exterior ? Color.rgba(0.83, 0.81, 0.75, 1)
            : face.layerIndex % 2 == 1 ? Color.rgba(0.68, 0.72, 0.76, 1) : t.textSecondary;
          case Window: Color.rgba(0.48, 0.70, 0.79, 1);
          case Door: Color.rgba(0.63, 0.40, 0.23, 1);
          case Flight, Post: Color.rgba(0.71, 0.46, 0.25, 1);
          case Cover: face.layerIndex % 2 == 0 ? Color.rgba(0.29, 0.37, 0.46, 1) : Color.rgba(0.72, 0.79, 0.84, 1);
          case Girder: Color.rgba(0.33, 0.47, 0.55, 1);
        };
      final outline = face.outline;
      if (outline != null) {
        final path = new PathBuilder();
        path.moveTo(f.x(outline[0].u), f.y(outline[0].z));
        for (i in 1...outline.length) path.lineTo(f.x(outline[i].u), f.y(outline[i].z));
        final shape = path.close().build();
        canvas.fillTransient(shape, selected ? t.accent : color);
        canvas.strokeTransient(shape, t.textPrimary, 1);
        continue;
      }
      final w = face.right - face.left, d = face.top - face.bottom;
      final r = new Rect(f.x(face.left), f.y(face.top), Math.max(1, w * f.scale), Math.max(1, d * f.scale));
      canvas.fillRect(r, selected ? t.accent : color);
      canvas.drawRectBorder(r, 1, t.textPrimary);
      if ((face.kind == Window || face.kind == Door) && r.width > 8 && r.height > 8) {
        final inset = Math.min(5, Math.max(2, 60 * f.scale));
        if (r.width > inset * 2 && r.height > inset * 2)
          canvas.drawRectBorder(new Rect(r.x + inset, r.y + inset, r.width - inset * 2, r.height - inset * 2), 1,
            t.textPrimary);
      }
      if (selected && !exterior) caption = caption + "   ·   Cut " + w + " × " + d + " mm";
    }
    if (cut.ground.length > 0) {
      final path = new PathBuilder();
      for (s in cut.ground) {
        path.moveTo(f.x(s.u), f.y(s.z));
        path.lineTo(f.x(s.endU), f.y(s.endZ));
      }
      canvas.strokeTransient(path.build(), TerrainComparison.existing(), 2);
    }
    if (cut.proposed.length > 0) {
      final proposed = new PathBuilder();
      for (s in cut.proposed) {
        proposed.moveTo(f.x(s.u), f.y(s.z));
        proposed.lineTo(f.x(s.endU), f.y(s.endZ));
      }
      canvas.strokeTransient(proposed.build(), TerrainComparison.proposed(), 2);
    }
    if (cut.channelConflicts.length > 0) {
      final labels:Array<String> = [];
      for (concrete in [false, true]) for (hit in cut.channelConflicts) if (hit.concrete == concrete) {
        final path = new PathBuilder();
        for (i in 0...hit.path.length) {
          final p = hit.path[i];
          final x = f.x(editor.section.alongX ? p.x : p.y), y = f.y(p.z);
          if (i == 0) path.moveTo(x, y);
          else path.lineTo(x, y);
        }
        canvas.fillTransient(path.close().build(), concrete ? t.danger : t.warning);
        if (!labels.contains(hit.message)) labels.push(hit.message);
      }
      caption = labels.join(" · ");
    }
    if (cut.faces.length == 0 && cut.ground.length == 0) {
      surface.label(canvas, fonts, exterior ? "No solids in view" : "No solids at this cut", (width + gutter) / 2,
        h / 2,
        width - gutter - 16, t.textSecondary);
    } else {
      canvas.save();
      canvas.translate(f.x(cut.left), f.y(cut.bottom) + 25);
      surface.dimension(canvas, fonts, (cut.right - cut.left) * f.scale,
        '${Math.fround((cut.right - cut.left) * 10) / 10}',
        t.textPrimary, t.surfaceSunken);
      canvas.restore();
      for (l in model.storeys) {
        canvas.save();
        canvas.translate(f.x(cut.right) + 24, f.y(l.elevation));
        canvas.rotate(-Math.PI / 2);
        surface.dimension(canvas, fonts, l.clearHeight * f.scale, '${l.clearHeight}', t.textPrimary, t.surfaceSunken);
        canvas.restore();
      }
    }
    canvas.restore();
    var last = h + 40;
    for (l in model.storeys) {
      final y = f.y(l.elevation);
      if (y < 14 || y > h - 14 || last - y < 32) continue;
      surface.label(canvas, fonts, l.label, gutter / 2, y - 8, gutter - 10, t.textPrimary, 11);
      surface.label(canvas, fonts, l.elevation + " mm", gutter / 2, y + 7, gutter - 10, t.textSecondary, 11);
      last = y;
    }
    canvas.fillRect(new Rect(0, h, width, 1), t.separator);
    surface.label(canvas, fonts, error == "" ? caption : error, width / 2, h + 16,
      width - 12, error == "" ? t.textSecondary : t.danger);
  }
}
