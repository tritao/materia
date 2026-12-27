package viewer;

import haxeon.editor.ViewportLook;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.GraphicsSurface;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Paint.GradientStop;
import haxeon.ui.Rect;
import haxeon.ui.ResolvedLayoutItem;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Component;
import haxeon.ui.core.Key;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.style.StyleType;
import nativekit.scene.DepthPrecision;
import nativekit.scene.PerspectiveCamera;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;

/**
 * A studio-lit GPU view of a scene with an orbit camera: left-drag orbits, right-drag pans, the wheel zooms.
 * Renders only when the source, camera or size changes, using Haxeon's shared `ViewportLook` and light grid lines
 * over a dark studio backdrop.
 */
class SceneViewport implements std.Disposable {
  public static final Kind = new StyleType("scene-viewport");
  public final key:String;
  public final camera:PerspectiveCamera = new PerspectiveCamera();
  public var gridStep:Float = 1.0;
  public var gridVisible:Bool = true;
  public var lightingPreset:Int = ViewportLook.Studio;
  public var backgroundTop:Color = Color.rgba(0.20, 0.22, 0.26, 1.0);
  public var backgroundBottom:Color = Color.rgba(0.09, 0.10, 0.12, 1.0);
  final source:SceneViewportSource;
  final host:UiHostContext;
  final style:LayoutStyle;
  var renderer:Null<SceneRenderer> = null;
  var surface:Null<GraphicsSurface> = null;
  var shownImageId:Int = 0;
  var awaitingImage:Bool = false;
  var paintNode:Null<RenderNode> = null;
  var renderedRevision:Int = -1;
  var renderedCamera:Int = -1;
  var renderedWidth:Int = 0;
  var renderedHeight:Int = 0;
  var renderedGrid:String = "";
  var pointer:Null<Int> = null;
  var panning:Bool = false;
  var lastX:Float = 0.0;
  var lastY:Float = 0.0;

  public function new(key:String, source:SceneViewportSource, host:UiHostContext, ?style:LayoutStyle) {
    this.key = key;
    this.source = source;
    this.host = host;
    var base = new LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.stretch(), clipToParent = true};
    this.style = style ?? base;
  }

  /** Width over height of what was last drawn. */
  public function aspect():Float return (renderedWidth <= 0
    || renderedHeight <= 0) ? 1.0 : renderedWidth / renderedHeight;

  /** Points the camera at a box so it fills the view. */
  public function frame(minX:Float, minY:Float, minZ:Float, maxX:Float, maxY:Float, maxZ:Float):Void {
    camera.frame((minX + maxX) / 2,
      (minY + maxY) / 2,
      (minZ + maxZ) / 2,
      maxX - minX,
      maxY - minY,
      maxZ - minZ,
      renderedWidth > 0 ? aspect() : 1.5);
  }

  /** Invalidates the viewport's retained paint when the source, camera or async GPU image changed. */
  public function invalidateIfChanged():Void {
    var node = paintNode;
    if (node == null) return;
    var current = RenderNode.latest(node);
    if (current.parent == null) return;
    if (renderedRevision != source.revision() || renderedCamera != camera.revision || renderedImageArrived())
      current.invalidatePaint();
  }

  public function view():View
    return new SceneViewportView(this);

  public function build(context:BuildContext):ViewRoot
    return context.buildKeyed(new Key(key), new SceneViewportComponent(this));

  @:allow(viewer.SceneViewportComponent)
  function render(context:BuildContext):ViewRoot {
    var node = context.createNode(context.rootId("scene-viewport"), LayoutVisualKind.Custom, style);
    node.hitTestSelf = true;
    node.focusable = true;
    node.semantics = new Semantics(AccessibilityRole.Image, "Scene view");
    paintNode = node;
    node.onPaint(paint);
    navigate(node);
    return node;
  }

  function paint(canvas:Canvas, geometry:ResolvedLayoutItem):Void {
    if (renderer == null && host.gpuRendererId != 0) renderer = SceneRenderer.createBorrowedId(host.gpuRendererId);
    var width = Math.max(1.0, Math.min(4096.0, Math.ceil(geometry.width))).toInt();
    var height = Math.max(1.0, Math.min(4096.0, Math.ceil(geometry.height))).toInt();
    var grid = gridVisible + ":" + gridStep + ":" + lightingPreset;
    var active = renderer;
    if (active != null && (surface == null || renderedRevision != source.revision() || renderedCamera != camera.revision
      || width != renderedWidth || height != renderedHeight || grid != renderedGrid)) {
      var box = source.bounds();
      if (box != null) {
        camera.fitClipRange([box],
          new DepthPrecision(SceneRenderer.depthBits(), height), width / height);
      }
      var view = new SceneView();
      view.setViewProjection(camera.viewProjection(width / height));
      view.setCameraViewPose(camera.eyePosition(), camera.viewDirection());
      if (gridVisible && gridStep > 0.0) {
        var scale = Math.tan(PerspectiveCamera.FOV_Y * Math.PI / 360.0);
        view.setWorkplaneGrid(camera.eyePosition(),
          camera.studioDirection(0.0, 0.0, -1.0),
          camera.studioDirection(scale * width / height, 0.0, 0.0),
          camera.studioDirection(0.0, scale, 0.0),
          gridStep,
          camera.distance,
          true);
      }
      applyStudioLook(view);
      var revision = source.revision();
      var step = active.renderImageStep(source.snapshot(),
        view, width, height, ViewportLook.SampleCount, 0.0, 0.0, 0.0, 0.0);
      host.submitFrameStep(step);
      renderedRevision = revision;
      renderedCamera = camera.revision;
      renderedWidth = width;
      renderedHeight = height;
      renderedGrid = grid;
    }
    if (active != null) showRenderedImage(active);
    var area = new Rect(0, 0, geometry.width, geometry.height);
    canvas.fillLinearGradientRect(area,
      0.0,
      0.0,
      0.0,
      geometry.height,
      [new GradientStop(0.0, backgroundTop), new GradientStop(1.0, backgroundBottom)]);
    if (surface != null) canvas.drawSurface(surface, area);
  }

  function applyStudioLook(view:SceneView):Void {
    var look = ViewportLook.preset(lightingPreset);
    var directions:Array<Float> = [], colors:Array<Float> = [];
    for (light in look.lights) {
      var direction = camera.studioDirection(-light.direction[0], -light.direction[1], -light.direction[2]);
      directions.push(direction[0]);
      directions.push(direction[1]);
      directions.push(direction[2]);
      directions.push(light.intensity);
      for (channel in light.color) colors.push(channel);
      colors.push(0.0);
    }
    view.setStudioLighting(directions, look.sky, look.ground, colors);
    view.setStudioEnvironment([for (light in look.lights) light.radius], look.reflection, look.exposure);
    view.setStudioEdges(ViewportLook.edgeOnLight(), ViewportLook.edgeOnDark(), ViewportLook.EdgeContrastLuminance);
    view.setStudioDetail(look.occlusionRadius, look.occlusionStrength, look.occlusionBias, look.roughnessFloor);
  }

  function showRenderedImage(active:SceneRenderer):Void {
    var rendered = active.renderedImage();
    awaitingImage = rendered.pending;
    var image = rendered.image;
    if (image == null) return;
    var id = image.nativeHandle().rawValue;
    if (id == shownImageId) {
      image.dispose();
      return;
    }
    var next = GraphicsSurface.fromImage(image);
    image.dispose();
    surface?.dispose();
    surface = next;
    shownImageId = id;
  }

  function renderedImageArrived():Bool {
    var active = renderer;
    if (!awaitingImage || active == null) return false;
    var rendered = active.renderedImage();
    awaitingImage = rendered.pending;
    var image = rendered.image;
    if (image == null) return false;
    var arrived = image.nativeHandle().rawValue != shownImageId;
    image.dispose();
    return arrived;
  }

  function navigate(node:RenderNode):Void {
    node.on(UiEventKind.PointerDown, (event:UiEvent) -> {
      if (event.button != 0 && event.button != 2) return;
      pointer = event.pointerId;
      panning = event.button == 2;
      lastX = event.x;
      lastY = event.y;
      event.capturePointer();
      event.preventDefault();
      event.stopPropagation();
    });
    node.on(UiEventKind.PointerMove, (event:UiEvent) -> {
      if (pointer == null || event.pointerId != pointer) return;
      if (panning) camera.pan(event.x - lastX, event.y - lastY, Math.max(1, renderedHeight));
      else camera.orbit(event.x - lastX, event.y - lastY);
      lastX = event.x;
      lastY = event.y;
      host.requestFrame();
      event.preventDefault();
      event.stopPropagation();
    });
    var finish = (event:UiEvent) -> {
      if (pointer == null || event.pointerId != pointer) return;
      pointer = null;
      event.releasePointer();
      event.preventDefault();
      event.stopPropagation();
    };
    node.on(UiEventKind.PointerUp, finish);
    node.on(UiEventKind.PointerCancel, finish);
    node.on(UiEventKind.Scroll, (event:UiEvent) -> {
      camera.zoom(event.deltaY);
      host.requestFrame();
      event.preventDefault();
      event.stopPropagation();
    });
  }

  public function dispose():Void {
    surface?.dispose();
    surface = null;
    renderer?.dispose();
    renderer = null;
  }
}

private struct SceneViewportComponent implements Component implements Equatable {
  final viewport:SceneViewport;

  public function new(viewport:SceneViewport)
    this.viewport = viewport;

  public function kind():StyleType
    return SceneViewport.Kind;

  public function equals(other:SceneViewportComponent):Bool
    return viewport == other.viewport;

  public function body(context:BuildContext):ViewRoot
    return viewport.render(context);
}

private struct SceneViewportView implements View {
  final viewport:SceneViewport;

  public function new(viewport:SceneViewport)
    this.viewport = viewport;

  public function build(context:BuildContext):ViewRoot
    return viewport.build(context);
}
