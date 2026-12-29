package materia.cad.ui;

import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import app.core.editor.viewport.DrawingSurface;
import app.core.editor.viewport.ViewportHandleGizmo;
import app.core.editor.viewport.ViewportInferenceOverlay;
import app.core.editor.viewport.ViewportInputHandler;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHandlers;
import app.core.editor.viewport.ViewportInputHandler.ViewportInputHost;
import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.editor.viewport.ViewportSectionState;
import app.core.ui.EditorStyles;
import app.core.ui.PerspectiveCamera;
import app.core.ui.SceneSurface;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.ui.SectionPlaneTool.SectionAnchor;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.InferenceResult;
import materia.spatial.Vec3;

/** Routes the pointer and keys to the section gizmo while it is out. */
class SectionPlaneInput implements ViewportInputHandler {
  public static inline final ID:String = "materia.cad.section-plane";
  static inline final GRAB_PIXELS:Float = 10.0;

  var geometry:Null<PartSnapGeometry> = null;
  var geometryPart:Null<HxonPartProject> = null;

  public function new() {}

  public function id():String return ID;

  public function priority():Int return ViewportInputHandlers.PRIORITY_SKETCH + 30;

  static function tool(host:ViewportInputHost):Null<SectionPlaneTool> {
    final found = SectionPlaneTool.existing(host.sceneSurface());
    return found?.isActive() == true ? found : null;
  }

  public function isActive(host:ViewportInputHost):Bool return tool(host) != null;

  public function blocksContextMenu(host:ViewportInputHost):Bool return isActive(host);

  public function blocksParameterDrag(host:ViewportInputHost):Bool return isActive(host);

  public function isDragging(host:ViewportInputHost):Bool return tool(host)?.dragging == true;

  static function ray(host:ViewportInputHost, x:Float, y:Float):{origin:Vec3, dir:Vec3} {
    final ray = host.camera().screenRay(x, y, Math.max(1.0, host.width()), Math.max(1.0, host.height()));
    return {
      origin: Vec3(ray.originX, ray.originY, ray.originZ),
      dir: Vec3(ray.directionX, ray.directionY, ray.directionZ).normalized()
    };
  }

  /** The flat face under a pixel: of the open part, or else of the hovered object. */
  function faceAt(host:ViewportInputHost, x:Float, y:Float):Null<SectionAnchor> {
    final surface = host.sceneSurface();
    final scene = CadSceneSurfaces.of(surface);
    final part = scene?.activePart();
    if (part != null) {
      var snaps = geometry;
      if (snaps == null || geometryPart != part) {
        snaps = PartSnapGeometry(part);
        geometry = snaps;
        geometryPart = part;
      }
      final face = snaps.pick(host.camera(), x, y, host.width(), host.height());
      final plane = face < 0 ? null : snaps.index()?.face(face)?.plane;
      if (plane == null) return null;
      return SectionAnchor(pointM: plane.origin.scale(0.001), normal: plane.normal);
    }
    final object = host.hoveredObjectId();
    return object == null || host.hoveredFaceIndex() < 0 ? null
      : surface.extensions.get(SectionPlaneTool.FACES_KEY)?.sectionFace(object, host.hoveredFaceIndex());
  }

  static function onArrow(host:ViewportInputHost, tool:SectionPlaneTool, x:Float, y:Float):Bool {
    final arrow = tool.arrow();
    if (arrow == null) return false;
    final segment = host.camera().projectSegment({
      x0: arrow.foot.x,
      y0: arrow.foot.y,
      z0: arrow.foot.z,
      x1: arrow.tip.x,
      y1: arrow.tip.y,
      z1: arrow.tip.z
    }, host.width(), host.height());
    if (segment == null) return false;
    final dx = segment[1].x - segment[0].x;
    final dy = segment[1].y - segment[0].y;
    final length = dx * dx + dy * dy;
    final t = length < 1e-9 ? 0.0
      : Math.max(0.0, Math.min(1.0, ((x - segment[0].x) * dx + (y - segment[0].y) * dy) / length));
    final ox = x - (segment[0].x + dx * t);
    final oy = y - (segment[0].y + dy * t);
    return ox * ox + oy * oy <= GRAB_PIXELS * GRAB_PIXELS;
  }

  static function consume(host:ViewportInputHost, event:UiEvent):Void {
    host.markInteractionDirty();
    event.preventDefault();
    event.stopPropagation();
    host.requestFrame();
  }

  public function onPointerDown(host:ViewportInputHost, event:UiEvent):Bool {
    final active = tool(host);
    if (active == null || event.button != 0) return false;
    host.updatePointerLocal(event.localX, event.localY);
    if (onArrow(host, active, event.localX, event.localY)) {
      final from = ray(host, event.localX, event.localY);
      if (!active.beginDrag(from.origin, from.dir)) return false;
      host.capturePointer(ID, event);
      consume(host, event);
      return true;
    }
    final face = faceAt(host, event.localX, event.localY);
    if (face == null || !active.dropOnFace(face)) return false;
    consume(host, event);
    return true;
  }

  public function onPointerMove(host:ViewportInputHost, event:UiEvent):Bool {
    final active = tool(host);
    if (active == null || !active.dragging) return false;
    host.updatePointerLocal(event.localX, event.localY);
    final from = ray(host, event.localX, event.localY);
    final depth = Math.max(0.001, Vec3(host.camera().targetX, host.camera().targetY, host.camera().targetZ)
      .sub(from.origin).dot(from.dir));
    _ = active.drag(from.origin, from.dir, GRAB_PIXELS * host.camera().pixelSizeAt(depth, host.height()),
      host.gridSnapEnabled() ? host.gridStep() : 0.0);
    host.markInteractionDirty();
    host.requestFrame();
    return true;
  }

  public function onPointerUp(host:ViewportInputHost, event:UiEvent):Bool {
    final active = tool(host);
    if (active == null || !active.dragging) return false;
    if (event.kind == UiEventKind.PointerUp) active.endDrag();
    else active.cancelDrag();
    host.markInteractionDirty();
    return true;
  }

  public function onKeyDown(host:ViewportInputHost, event:UiEvent):Bool {
    final active = tool(host);
    if (active == null) return false;
    final dragging = active.dragging;
    if (!active.key(event.key, event.modifiers)) return false;
    if (dragging && !active.dragging) {
      host.clearHandlerCapture();
      event.releasePointer();
    }
    consume(host, event);
    return true;
  }

  public function onCancel(host:ViewportInputHost, _commit:Bool):Bool {
    final active = tool(host);
    if (active == null || !active.dragging) return false;
    active.cancelDrag();
    return true;
  }
}

/** Paints the section plane's border, drag arrow and label over the 3D view. */
class SectionPlaneOverlayLayer implements ViewportOverlayLayer {
  final surface = DrawingSurface();

  public function new(final scene:SceneSurface) {}

  public function key():String {
    final state = ViewportSectionState.existing(scene);
    final tool = SectionPlaneTool.existing(scene);
    return 'section:${state?.revision ?? 0}:${tool?.visualRevision ?? 0}';
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float):Void {
    final tool = SectionPlaneTool.existing(scene);
    if (tool == null || !tool.state().sectionActive) return;
    final corners = tool.outline();
    final arrow = tool.arrow();
    if (corners.length < 4 || arrow == null) return;
    surface.beginPaint();
    final cyan = SpatialInference3D.COLOR_CYAN;
    final shown = [for (corner in corners) camera.project(corner.x, corner.y, corner.z, width, height)];
    final fill = PathBuilder();
    var complete = true;
    for (index in 0...shown.length) {
      final point = shown[index];
      if (point == null) complete = false;
      else if (index == 0) fill.moveTo(point.x, point.y);
      else fill.lineTo(point.x, point.y);
    }
    if (complete) canvas.fillTransient(fill.close().build(), ViewportInferenceOverlay.color(cyan, 0.08));
    final border = PathBuilder();
    for (index in 0...corners.length) line(border, camera, corners[index], corners[(index + 1) % 4], width, height);
    canvas.strokeTransient(border.build(), ViewportInferenceOverlay.color(cyan, 0.7), 1.4);

    final foot = camera.project(arrow.foot.x, arrow.foot.y, arrow.foot.z, width, height);
    final tip = camera.project(arrow.tip.x, arrow.tip.y, arrow.tip.z, width, height);
    if (foot == null || tip == null) return;
    if (tool.engaged) {
      final dx = tip.x - foot.x;
      final dy = tip.y - foot.y;
      final length = Math.max(1.0, Math.sqrt(dx * dx + dy * dy));
      final ux = dx / length;
      final uy = dy / length;
      final shaft = PathBuilder().moveTo(foot.x, foot.y).lineTo(tip.x, tip.y)
        .moveTo(tip.x - ux * 10.0 - uy * 6.0, tip.y - uy * 10.0 + ux * 6.0).lineTo(tip.x, tip.y)
        .lineTo(tip.x - ux * 10.0 + uy * 6.0, tip.y - uy * 10.0 - ux * 6.0);
      canvas.strokeTransient(shaft.build(), ViewportInferenceOverlay.color(cyan), 2.4);
      final hint = tool.inference;
      if (hint != null) {
        ViewportInferenceOverlay.paint(canvas, surface, fonts, camera, width, height,
          InferenceResult(hint.point, hint.kind, hint.guideStart, hint.guideEnd, hint.label, hint.colorHex));
      }
    }
    ViewportHandleGizmo.paintReadoutPill(canvas, surface, fonts, {
      cx: tip.x,
      cy: tip.y - 18.0,
      viewportWidth: width,
      viewportHeight: height,
      text: tool.typed == "" ? tool.readout() : tool.typed,
      bgColor: Color.rgba(0.06, 0.08, 0.12, 0.92),
      borderColor: ViewportInferenceOverlay.color(cyan)
    });
  }

  static function line(path:PathBuilder, camera:PerspectiveCamera, a:Vec3, b:Vec3, width:Float, height:Float):Void {
    final clipped = camera.projectSegment({x0: a.x, y0: a.y, z0: a.z, x1: b.x, y1: b.y, z1: b.z}, width, height);
    if (clipped != null) path.moveTo(clipped[0].x, clipped[0].y).lineTo(clipped[1].x, clipped[1].y);
  }
}

/** The strip shown while a section is on or X-ray is in use; the same in every workbench. */
class SectionPlaneStrip {
  public static function build(host:WorkbenchHost):Null<View> {
    final scene = host.sceneSurface;
    final state = ViewportSectionState.existing(scene);
    if (state == null || (!state.sectionActive && !state.xrayEnabled)) return null;
    final tokens = host.themeTokens();
    final items:Array<Keyed> = [];
    if (state.sectionActive) {
      final tool = SectionPlaneTool.of(scene);
      items.push(Keyed("section-readout", Text("Section " + tool.readout(), null, tokens.textPrimary)));
      for (plane in [{label: "XY", axis: 2}, {label: "XZ", axis: 1}, {label: "YZ", axis: 0}]) {
        final axis = plane.axis;
        items.push(Keyed("section-" + plane.label, Button(plane.label, null, () -> {
          _ = tool.dropPrincipal(axis);
          host.invalidateView();
        }, true, ButtonVariant.Secondary)));
      }
      if (!tool.engaged) {
        items.push(Keyed("section-move", Button("Move", null, () -> {
          tool.engage();
          host.invalidateView();
        }, true, ButtonVariant.Secondary)));
      }
      items.push(Keyed("section-flip", CommandButton("view.flip-section-plane", host.commands,
        variant: ButtonVariant.Secondary, displayLabel: "Flip")));
      items.push(Keyed("section-drawing", CommandButton("view.create-drawing-section", host.commands,
        variant: ButtonVariant.Primary, displayLabel: "Create Drawing Section View")));
      items.push(Keyed("section-off", CommandButton("view.toggle-section-plane", host.commands,
        variant: ButtonVariant.Secondary, displayLabel: "Off")));
      if (tool.message != "") items.push(Keyed("section-message", Text(tool.message, null, tokens.danger)));
    }
    if (state.xrayEnabled) {
      items.push(Keyed("section-xray", CommandButton("view.toggle-xray", host.commands,
        variant: ButtonVariant.Primary, displayLabel: "X-Ray (K)")));
    }
    final style = EditorStyles.actionRowStyle();
    style.wrapMode = LayoutWrapMode.Wrap;
    style.childGap = 4.0;
    style.rowGap = 4.0;
    return Row(items, style);
  }
}
