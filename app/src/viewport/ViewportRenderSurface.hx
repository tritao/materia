package app.viewport;

import app.core.editor.viewport.ViewportSectionState;
import haxeon.editor.ViewportLook;
import haxeon.platform.window.SurfaceFrameStep;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.GraphicsSurface;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Paint.GradientStop;
import haxeon.ui.Rect;
import haxeon.ui.ResolvedLayoutItem;
import haxeon.ui.TextLayout;
import haxeon.ui.TextStyle;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.NodeId;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.project.CanonicalJson;
import materia.scene.SceneRenderer;
import materia.scene.SceneView;
import materia.scene.Transform;
import materia.sim.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import materia.sim.runtime.RuntimePresentationSnapshot.SimulationRobotVisual;
import materia.sim.ui.RobotViewportOverlayLayer;
import materia.sim.ui.RobotViewportOverlayLayer.RobotAnnotationVisibility;
import materia.sim.ui.ViewportRobotAnnotations;
import materia.spatial.Vec3;
import std.bytes.Bytes;
import std.json.JsonValue;
import std.time.Clock;

private class ViewportAnnotationVisibilityAdapter implements RobotAnnotationVisibility {
  public function new(final annotations:ViewportAnnotations) {}

  public function linksVisible():Bool return annotations.linksVisible();
  public function mountVisible(robot:String, sensor:String):Bool return annotations.mountVisible(robot, sensor);
  public function readingsVisible(robot:String, sensor:String):Bool return annotations.readingsVisible(robot, sensor);
}

/**
 * GPU render surface lifecycle, offscreen image submission, render-thread watching,
 * MSAA/studio lighting sync, and frame/depth capture for `EditorPerspectiveViewport`.
 */
class ViewportRenderSurface {
  /** Whether frames overlap while the camera moves: smoother, but the view trails the pointer by up to a refresh more. */
  #if wasm
  static final overlapsMovingFrames = false;
  #else
  static final overlapsMovingFrames = std.process.Environment.variable("MATERIA_OVERLAP_FRAMES") == "1";
  #end

  var surface:Null<GraphicsSurface> = null;
  var renderedRevision:String = "";
  var retainedRenderView:Null<SceneView>;
  var retainedRenderViewKey:String = "";
  internal var retainedFocusView:Null<SceneView>;
  var retainedFocusViewKey:String = "";
  var renderedViewportWidth:Float = 0.0;
  var renderedViewportHeight:Float = 0.0;
  var renderedCameraRevision:Int = -1;
  /** Whether the shown image was drawn for a moving camera, which may leave out parts that just came into view. */
  internal var renderedMoving:Bool = false;
  var cameraMovedAt:Float = 0.0;
  var renderedLightingRevision:Int = -1;
  var renderedSliceRevision:Int = -1;
  var renderedSectionClipRevision:Int = -1;
  var renderedSectionStateRevision:Int = -1;
  var renderedHoverRevision:Int = -1;
  var renderedCollisionRevision:Int = -1;
  var renderCount:Int = 0;
  var lastRenderSeconds:Float = 0.0;
  var totalRenderSeconds:Float = 0.0;
  var sampleCountEffective:Int = 1;
  var sampleCountMaximum:Int = 1;
  /** The scene image the surface shows, by graphics-image id, and whether queued steps may replace it. */
  var shownImageId:Int = 0;
  var awaitingImage:Bool = false;
  internal var gpuExhausted:Bool = false;
  var budgetMessage:Null<TextLayout>;
  var renderedSampleCount:Int = 0;
  internal var paintNodeId:Null<NodeId>;
  var paintNode:Null<RenderNode>;
  internal var submittedPaintKey:Null<String>;

  public function new() {}

  public static function defaultStyle():LayoutStyle
    return LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.stretch(), clipToParent = true};

  /** Changes of the scene's section plane and X-ray. */
  static function sectionRevision(vp:EditorPerspectiveViewport):Int
    return ViewportSectionState.existing(vp.scene)?.revision ?? 0;

  /** Revision key for state that changes the retained viewport presentation. */
  public function presentationKey(vp:EditorPerspectiveViewport):String {
    return vp.scene.visualRevision + ":" + vp.parameterKey() + ":" + vp.camera.revision + ":" + vp.lightingRevision
      + ":" + vp.sliceRevision + ":" + vp.sectionClip.revision + ":" + sectionRevision(vp) + ":"
      + vp.sketchDragRevision + ":" + vp.scene.cad.sketchRevision() + ":" + vp.scene.cad.sketchPreviewRevision() + ":"
      + vp.assemblyDragRevision + ":"
      + vp.matePickRevision + ":" + vp.presentationRevision + ":" + vp.hoverRevision + ":" + vp.orientationCube.revision
      + ":" + vp.overlayLayers.key() + ":orbit:" + vp.orbiting() + ":" + vp.gridVisible + ":" + vp.gridStep + ":"
      + vp.sampleCountRequested + ":" + vp.collisionRevision;
  }

  /** Invalidate only the display list; an unmounted binding needs the owner's ordinary UI rebuild. */
  public function updateRetainedPaint(vp:EditorPerspectiveViewport):Bool {
    final nextKey = paintKey(vp);
    // With a dedicated render thread the first UI paint can precede GPU creation.
    // Invalidate that retained background once the renderer can be borrowed.
    final ready = vp.renderer == null && vp.host.gpuRendererId != 0;
    if (renderedMoving) vp.host.requestFrame();
    if (!ready && submittedPaintKey == nextKey && !restImageDue(vp) && !renderedImageArrived(vp)) {
      return true;
    }
    final built = paintNode;
    if (built == null) return false;
    final current = RenderNode.latest(built);
    // A node no longer in the tree is not drawn: the owner's rebuild has to make a new one.
    if (current.parent == null) return false;
    current.invalidatePaint();
    submittedPaintKey = nextKey;
    return true;
  }

  internal function paintKey(vp:EditorPerspectiveViewport):String return "perspective:" + vp.scene.visualRevision + ":"
    + vp.parameterKey() + ":" + vp.runtimeRevision + ":" + vp.presentationRevision + ":"
    + vp.scene.cad.part?.overlaySketch?.id + ":cosmetic:" + vp.cosmeticThreadsVisible + ":overlays:"
    + vp.overlaysVisible
    + ":annotations:" + vp.annotations.key() + ":" + vp.annotationSourceRevision + ":" + vp.sliceRevision + ":"
    + vp.sectionClip.revision + ":section:" + sectionRevision(vp) + ":" + vp.sketchDragRevision + ":"
    + vp.scene.cad.sketchRevision() + ":" + vp.scene.cad.sketchPreviewRevision() + ":" + vp.assemblyDragRevision
    + ":hover:"
    + vp.hoverRevision + ":"
    + vp.orientationCube.revision + ":" + vp.overlayLayers.key() + ":" + vp.camera.revision + ":orbit:" + vp.orbiting()
    + ":light:" + vp.lightingRevision + ":aa:" + vp.sampleCountRequested + ":" + vp.renderedWidth + "x"
    + vp.renderedHeight + ":grid:" + vp.gridVisible + ":" + vp.gridStep + ":collisions:" + vp.collisionRevision;

  /** Build and bind the viewport's custom UI node inside its component scope. */
  public function renderNode(vp:EditorPerspectiveViewport, context:BuildContext, style:LayoutStyle,
      accessibleName:String):ViewRoot {
    final id = context.rootId("perspective");
    final node = context.createNode(id, LayoutVisualKind.Custom, style);
    node.onResolved(geometry -> {
      // One viewport can be shown in more than one place over time (a dock and an overlay), and a place that keeps its
      // node shows it again without building: the image laid out last is the one paint patches, and it repaints, since
      // what it drew last is from before it was hidden.
      if (paintNode != node) {
        paintNodeId = id;
        paintNode = node;
        submittedPaintKey = std.reactive.ReactiveRuntime.withoutTracking(() -> paintKey(vp));
        node.invalidatePaint();
      }
      vp.benchmarkGeometry = geometry;
      vp.updateViewportSize(geometry.width, geometry.height);
    });
    node.hitTestSelf = true;
    node.focusable = true;
    node.semantics = Semantics(AccessibilityRole.Image, accessibleName);
    // The owner reconciles paint every frame before building; reading the key here would rebuild the panel holding the
    // viewport for every camera move, hover or collision change.
    submittedPaintKey = std.reactive.ReactiveRuntime.withoutTracking(() -> paintKey(vp));
    paintNodeId = id;
    paintNode = node;
    final fonts = context.fonts;
    node.onPaint((canvas, bounds) -> {
      paint(vp, canvas, bounds);
      if (!gpuExhausted && !vp.inputHandlers.blocksParameterDrag(vp.inputHost) && vp.editingEnabled()
        && vp.offsetOriginal == null && vp.parameters != null) {
        vp.parameters.paint(canvas, fonts, vp.camera, bounds.width, bounds.height);
      }
      if (!gpuExhausted && !vp.simulationActive)
        vp.overlayLayers.paint(canvas, fonts, vp.camera, bounds.width, bounds.height);
      if (!gpuExhausted && !vp.readOnly && !vp.simulationActive)
        vp.orientationCube.paint(canvas, fonts, vp.camera, bounds.width, bounds.height);
    });
    ViewportInputController.installNavigation(vp, node);
    return node;
  }

  public function setSimulationState(vp:EditorPerspectiveViewport, active:Bool,
      poses:Array<SimulationPoseVisual>, revision:Int, ?robots:Array<SimulationRobotVisual>):Void {
    if (active && vp.offsetOriginal != null) vp.cancelPresentationOffsetEdit();
    vp.simulationActive = active;
    vp.simulationPoses = poses == null ? [] : poses.copy();
    vp.runtimeRevision = revision;
    vp.simulationPoseById.clear();
    vp.cameraController.clearTransformCache();
    if (active) {
      for (pose in vp.simulationPoses) {
        if (!vp.simulationPoseById.exists(pose.id)) {
          vp.simulationPoseById.set(pose.id, pose);
        }
      }
    }
    vp.annotationRobots = ViewportRobotAnnotations.measured(robots ?? []);
  }

  public function paintCollisions(vp:EditorPerspectiveViewport, canvas:Canvas, width:Float, height:Float):Void {
    if (!vp.overlaysVisible || !vp.annotations.enabled || vp.collisionPairs.length == 0) return;
    final selected = vp.selectionTree == null ? [vp.scene.selectedId] : vp.selectionTree.selectedObjects();
    final projection = vp.camera.viewProjection(width / Math.max(1.0, height));
    vp.overlays.paintCollisions(canvas, vp.collisionPairs, vp.annotations, selected,
      occlusionView(vp, projection), width, height);
  }

  public function paintSensors(vp:EditorPerspectiveViewport, canvas:Canvas, width:Float, height:Float):Void {
    if (!vp.overlaysVisible || !vp.annotations.any() || vp.annotationRobots.length == 0) return;
    final projection = vp.camera.viewProjection(width / Math.max(1.0, height));
    final view = occlusionView(vp, projection);
    final isVisible:Null<(Vec3, Float, Float, Float, Float) -> Bool> = view == null ? null
      : (world, screenX, screenY, w, h) -> vp.overlays.visible(view, world, screenX, screenY, w, h);
    final layer = RobotViewportOverlayLayer.forScene(vp.scene);
    layer.sync(true, vp.annotationRobots, ViewportAnnotationVisibilityAdapter(vp.annotations),
      vp.annotationSourceRevision + ":" + vp.annotations.key());
    layer.paintWithOcclusion(canvas, vp.camera, width, height, isVisible);
  }

  /** The displayed scene to test annotations against, or null when they show through geometry. */
  function occlusionView(vp:EditorPerspectiveViewport, projection:Transform):Null<SceneView>
    return vp.annotations.throughGeometry ? null : vp.pickView(vp.displayPoses(), projection);

  public function sampleCount():Int return sampleCountEffective;

  public function supportsSamples(samples:Int):Bool return samples <= sampleCountMaximum;

  public function invalidate():Void renderedRevision = "";

  public function hasRenderedImage(vp:EditorPerspectiveViewport):Bool return vp.renderer != null && surface != null;

  public function ensureRenderer(vp:EditorPerspectiveViewport):Void {
    if (vp.renderer != null || vp.host.gpuRendererId == 0) return;
    vp.renderer = SceneRenderer.createBorrowedId(vp.host.gpuRendererId);
  }

  /** Whether a drag moved the camera just now. A pause this short between pointer moves is still one movement. */
  public function cameraMoving(vp:EditorPerspectiveViewport):Bool
    return vp.navigationPointer != null && haxeon.platform.app.PlatformClock.now() - cameraMovedAt < 0.1;

  /** Whether the camera came to rest on an image drawn for a moving one: every part belongs in the next. */
  public function restImageDue(vp:EditorPerspectiveViewport):Bool return renderedMoving && !cameraMoving(vp);

  public function paint(vp:EditorPerspectiveViewport, canvas:Canvas, geometry:ResolvedLayoutItem):Void {
    vp.updateViewportSize(geometry.width, geometry.height);
    ensureRenderer(vp);
    final width = Math.max(1.0, Math.min(2048.0, Math.ceil(geometry.width))).toInt();
    final height = Math.max(1.0, Math.min(2048.0, Math.ceil(geometry.height))).toInt();
    final displayRevision = vp.scene.visualRevision + ":" + vp.runtimeRevision + ":"
      + vp.presentationRevision + ":" + vp.previewKey();
    final activeRenderer = vp.renderer;
    if (renderedCameraRevision != vp.camera.revision) cameraMovedAt = haxeon.platform.app.PlatformClock.now();
    final needsRender = (surface == null && !gpuExhausted) || renderedRevision != displayRevision
      || renderedCameraRevision != vp.camera.revision || restImageDue(vp)
      || renderedLightingRevision != vp.lightingRevision
      || renderedSliceRevision != vp.sliceRevision || renderedSectionClipRevision != vp.sectionClip.revision
      || renderedSectionStateRevision != sectionRevision(vp)
      || renderedSampleCount != vp.sampleCountRequested || renderedHoverRevision != vp.hoverRevision
      || renderedCollisionRevision != vp.collisionRevision || width != vp.renderedWidth || height != vp.renderedHeight
      || vp.viewportWidth != renderedViewportWidth || vp.viewportHeight != renderedViewportHeight;
    if (activeRenderer != null && needsRender) {
      final started = Clock.unixTime();
      vp.fitCameraClipRange();
      final fovOverride = vp.readOnly ? inspectionFov(vp) : 0.0;
      final view = prepareRenderView(vp, vp.camera.viewProjection(vp.aspect(), -1, -1, fovOverride));
      final moving = cameraMoving(vp);
      view.setCameraMoving(moving);
      if (moving) vp.host.overlapFrames = overlapsMovingFrames;
      else if (renderedMoving) vp.host.overlapFrames = false;
      vp.lastViewSetupSeconds = Clock.unixTime() - started;
      // The scene renders on the render executor, ahead of this frame's UI: the step re-renders the image the surface
      // below shows, so the frame draws what it queued. The image is transparent wherever there is no geometry, so the
      // gradient shows through.
      final changes = vp.scene.takeRenderChanges();
      var step:SurfaceFrameStep;
      {
        defer changes?.dispose();
        step = activeRenderer.renderImageStep(vp.scene.renderSnapshot(),
          view, width, height, vp.sampleCountRequested, {red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0}, changes);
      }
      vp.host.submitFrameStep(step);
      renderedRevision = displayRevision;
      renderedCameraRevision = vp.camera.revision;
      renderedMoving = moving;
      renderedLightingRevision = vp.lightingRevision;
      renderedSliceRevision = vp.sliceRevision;
      renderedSectionClipRevision = vp.sectionClip.revision;
      renderedSectionStateRevision = sectionRevision(vp);
      renderedSampleCount = vp.sampleCountRequested;
      renderedHoverRevision = vp.hoverRevision;
      renderedCollisionRevision = vp.collisionRevision;
      renderedViewportWidth = vp.viewportWidth;
      renderedViewportHeight = vp.viewportHeight;
      vp.renderedWidth = width;
      vp.renderedHeight = height;
      lastRenderSeconds = Clock.unixTime() - started;
      totalRenderSeconds += lastRenderSeconds;
      renderCount++;
    }
    if (vp.renderer != null) showRenderedImage(vp);
    if (vp.renderer == null || awaitingImage || renderedMoving) vp.host.requestFrame();
    canvas.fillLinearGradientRect(Rect(0, 0, geometry.width, geometry.height),
      0.0,
      0.0,
      0.0,
      geometry.height,
      [GradientStop(0.0, ViewportBackground.top()), GradientStop(1.0, ViewportBackground.bottom())]);
    if (gpuExhausted) {
      var message = budgetMessage;
      if (message == null) {
        message = TextLayout.create(vp.host.fonts,
          "3D view exceeded GPU capacity. Hide some objects to retry.", 280.0, TextStyle(14.0));
        message.setColor(Color.rgba(0.45, 0.15, 0.08, 1));
        budgetMessage = message;
      }
      canvas.drawText(message, 20, 64);
      return;
    }
    if (vp.gridVisible && vp.gridStep > 0.0) {
      vp.overlays.paintWorkplane(canvas, vp.gridStep, geometry.width, geometry.height);
    }
    if (surface != null) canvas.drawSurface(surface, Rect(0, 0, geometry.width, geometry.height));
    paintSensors(vp, canvas, geometry.width, geometry.height);
    if (vp.simulationActive && vp.overlaysVisible) {
      vp.missionOverlay.paint(canvas, vp.camera, geometry.width, geometry.height);
    }
    paintCollisions(vp, canvas, geometry.width, geometry.height);
    final drag = vp.assemblyDrag;
    if (drag != null) vp.overlays.paintAssemblyDrag(canvas, drag, geometry.width, geometry.height);
    vp.paintPresentationOffset(canvas, geometry.width, geometry.height);
    final segments = vp.scene.partEdgeSegments;
    if (segments != null && segments.length > 0) {
      vp.overlays.paintPartEdges(canvas, vp.scene.requiredObject(vp.scene.selectedId), segments, geometry.width,
        geometry.height);
    }
    vp.sketchOverlay.paint(canvas, geometry.width, geometry.height, vp.gridVisible, vp.sketchPointerX,
      vp.sketchPointerY);
    if (vp.orbiting()) vp.overlays.paintOrbitPivot(canvas, vp.orbitPivot, geometry.width, geometry.height);
  }

  /**
   * Shows the image the scene renderer last rendered. A step renders into the image already shown, so a new image only
   * arrives with the first render and a new size; while steps are queued, `updateRetainedPaint` watches for it.
   */
  function showRenderedImage(vp:EditorPerspectiveViewport):Void {
    final activeRenderer = vp.renderer;
    if (activeRenderer == null) return;
    final rendered = activeRenderer.renderedImage();
    gpuExhausted = rendered.exhausted;
    sampleCountEffective = rendered.sampleCount;
    sampleCountMaximum = rendered.maxSampleCount;
    watchRenderedImage(vp, rendered.pending);
    final image = rendered.image;
    if (image == null) return;
    final id = image.nativeHandle().rawValue;
    if (id == shownImageId) {
      image.dispose();
      return;
    }
    final next = GraphicsSurface.fromImage(image);
    image.dispose();
    surface?.dispose();
    surface = next;
    shownImageId = id;
  }

  // The host can sleep before the first image or a resized image arrives.
  // Keep polling only while the render executor still has queued work.
  function watchRenderedImage(vp:EditorPerspectiveViewport, pending:Bool):Void {
    awaitingImage = pending;
    if (pending) vp.host.requestFrame();
  }

  /** Whether the renderer has an image this viewport does not show yet; queries it only while steps are queued. */
  public function renderedImageArrived(vp:EditorPerspectiveViewport):Bool {
    final activeRenderer = vp.renderer;
    if (!awaitingImage || activeRenderer == null) return false;
    final rendered = activeRenderer.renderedImage();
    awaitingImage = rendered.pending;
    if (awaitingImage) vp.host.requestFrame();
    final image = rendered.image;
    final statusChanged = rendered.exhausted != gpuExhausted;
    if (image == null) return statusChanged;
    final arrived = statusChanged || image.nativeHandle().rawValue != shownImageId;
    image.dispose();
    return arrived;
  }

  public function renderViewKey(vp:EditorPerspectiveViewport):String {
    return vp.scene.visualRevision + ":" + vp.scene.selectionRevision + ":"
      + vp.runtimeRevision + ":" + vp.simulationActive
      + ":" + vp.presentationRevision + ":" + vp.lightingRevision + ":" + vp.sliceRevision + ":"
      + vp.sectionClip.revision + ":" + sectionRevision(vp) + ":" + vp.camera.orthographic + ":"
      + vp.scene.cad.hasActiveSketchEdit() + ":" + vp.hoverRevision + ":" + vp.collisionRevision
      + ":" + vp.cosmeticThreadsVisible + ":" + vp.readOnly + ":" + vp.gridVisible + ":" + vp.gridStep + ":"
      + vp.previewKey();
  }

  /** Camera motion changes projection and lighting, not the scene's presentation overrides. */
  public function prepareRenderView(vp:EditorPerspectiveViewport, projection:Transform):SceneView {
    var view = retainedRenderView;
    if (view == null || retainedRenderViewKey != renderViewKey(vp)) {
      view = vp.sectionView(vp.scene.configureRenderView(SceneView(), projection, vp.displayPoses(),
        vp.hoveredObjectId, vp.hoveredFaceIndex, vp.collisionPairs, vp.cosmeticThreadsVisible));
      final sourceSelection = vp.scene.sourceSelection;
      final sourceFeatures = sourceSelection == null ? null : sourceSelection();
      view.setFullDetail(vp.readOnly || vp.scene.cad.part?.focusedStep != null
        || (sourceFeatures != null && sourceFeatures.length > 0));
      vp.visiblePreview()?.applyPreview(view);
      retainedRenderView = view;
      // Creating derived overlays can publish a new visual revision; retain the resulting state.
      retainedRenderViewKey = renderViewKey(vp);
    } else {
      view.setViewProjection(projection);
    }
    configureView(vp, view);
    return view;
  }

  /**
   * The viewport's camera pose, grid and studio look on `view`. Every render path (the live paint, frame and depth
   * captures) goes through prepareRenderView, so they all draw the same view, not only while a live frame's
   * configuration happens to be retained.
   */
  public function configureView(vp:EditorPerspectiveViewport, view:SceneView):Void {
    view.setCameraViewPose(vp.camera.eyePosition(), vp.camera.viewDirection());
    // The GPU grid casts its rays from the eye, which a parallel projection does not have.
    if (vp.gridVisible && vp.gridStep > 0.0 && !vp.camera.orthographic) {
      final scale = Math.tan(materia.scene.PerspectiveCamera.FOV_Y * Math.PI / 360.0);
      view.setWorkplaneGrid(vp.camera.eyePosition(),
        vp.camera.studioDirection(0.0, 0.0, -1.0),
        vp.camera.studioDirection(scale * vp.aspect(), 0.0, 0.0),
        vp.camera.studioDirection(0.0, scale, 0.0),
        vp.gridStep,
        vp.camera.distance);
    }
    final look = ViewportLook.preset(vp.lightingPreset);
    final directions:Array<Float> = [];
    final colors:Array<Float> = [];
    for (light in look.lights) {
      // Look directions point from each light into the scene; the shader needs the reverse.
      final direction = vp.camera.studioDirection(-light.direction[0], -light.direction[1], -light.direction[2]);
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

  /** The centre pick's view. Configuring one walks every object, so a camera move only aims the one retained. */
  public function prepareFocusView(vp:EditorPerspectiveViewport, projection:Transform):SceneView {
    final retained = retainedFocusView;
    final key = renderViewKey(vp);
    // A clip plane (sketch slice or section plane) cuts away geometry relative to plane/camera.
    if (retained != null && retainedFocusViewKey == key && vp.activeClipPlane() == null)
      return retained.setViewProjection(projection);
    final view = vp.sectionView(vp.scene.configureRenderView(SceneView(), projection, vp.displayPoses(), null, -1, null,
      vp.cosmeticThreadsVisible));
    retainedFocusView = view;
    // Configuring can publish a new visual revision, as in prepareRenderView.
    retainedFocusViewKey = renderViewKey(vp);
    return view;
  }

  /**
   * Depth of the displayed scene from this camera, rendered at `width` x `height`
   * with that aspect and with the near plane fitted for that size.
   */
  public function captureDepth(vp:EditorPerspectiveViewport, width:Int, height:Int):ViewportDepth {
    ensureRenderer(vp);
    final target = vp.renderer;
    if (target == null) throw "The viewport has no renderer to capture depth with";
    if (vp.draftTool()?.preparePreview() == true) vp.host.requestFrame();
    vp.scene.prepareFrame(vp.cosmeticThreadsVisible);
    final shownWidth = vp.viewportWidth;
    final shownHeight = vp.viewportHeight;
    vp.updateViewportSize(width, height);
    defer {
      vp.updateViewportSize(shownWidth, shownHeight);
      vp.fitCameraClipRange();
    }
    final fov = vp.readOnly ? inspectionFov(vp) : materia.scene.PerspectiveCamera.FOV_Y;
    vp.fitCameraClipRange();
    final view = prepareRenderView(vp, vp.camera.viewProjection(vp.aspect(), -1, -1, vp.readOnly ? fov : 0));
    final snapshot = vp.scene.renderSnapshot();
    final window = target.captureDepth(snapshot, view, width, height);
    final objects = Bytes.alloc(width * height * 4);
    final faces = Bytes.alloc(width * height * 4);
    target.captureSurfaceIds(snapshot, view, width, height, objects, faces);
    final focus = vp.centreFocusDepth();
    return ViewportDepth(width, height, window, {
      near: vp.camera.clipNear,
      far: vp.camera.clipFar,
      fovY: fov,
      focusDepth: focus > 0.0 ? focus : vp.camera.distance,
      depthBits: SceneRenderer.depthBits()
    }, objects, faces);
  }

  /**
   * The displayed frame as RGBA8 from this camera at `width` x `height`, with the
   * viewport's own lighting, edges and sample count; an empty background is transparent.
   */
  public function captureFrame(vp:EditorPerspectiveViewport, width:Int, height:Int):Bytes {
    ensureRenderer(vp);
    final target = vp.renderer;
    if (target == null) throw "The viewport has no renderer to capture a frame with";
    if (vp.draftTool()?.preparePreview() == true) vp.host.requestFrame();
    vp.scene.prepareFrame(vp.cosmeticThreadsVisible);
    final shownWidth = vp.viewportWidth;
    final shownHeight = vp.viewportHeight;
    vp.updateViewportSize(width, height);
    defer {
      vp.updateViewportSize(shownWidth, shownHeight);
      vp.fitCameraClipRange();
    }
    final fov = vp.readOnly ? inspectionFov(vp) : materia.scene.PerspectiveCamera.FOV_Y;
    vp.fitCameraClipRange();
    final view = prepareRenderView(vp, vp.camera.viewProjection(vp.aspect(), -1, -1, vp.readOnly ? fov : 0));
    final pixels = target.captureRgba8(vp.scene.renderSnapshot(), view, width, height,
      {red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0});
    // The capture brought the render plan up to this snapshot, so the next live frame must not apply its changes again.
    final changes = vp.scene.takeRenderChanges();
    changes?.dispose();
    return pixels;
  }

  public function diagnosticState(vp:EditorPerspectiveViewport):JsonValue return CanonicalJson.toJsonValue({
    width: vp.renderedWidth,
    height: vp.renderedHeight,
    viewportWidth: vp.viewportWidth,
    viewportHeight: vp.viewportHeight,
    composition: "gpu-surface",
    renders: renderCount,
    sampleCount: sampleCountEffective,
    cpuTransferBytes: 0,
    benchmarkInputs: vp.benchmarkInputs,
    lastRenderMilliseconds: lastRenderSeconds * 1000.0,
    averageRenderMilliseconds: renderCount == 0 ? 0.0 : totalRenderSeconds * 1000.0 / renderCount,
    orbitPivot: vp.orbitPivot,
    sections: vp.presentationResult == null ? [] : vp.presentationResult.sections,
    camera: {
      targetX: vp.camera.targetX,
      targetY: vp.camera.targetY,
      targetZ: vp.camera.targetZ,
      yaw: vp.camera.yaw,
      pitch: vp.camera.pitch,
      distance: vp.camera.distance
    }
  });

  public function dispose(vp:EditorPerspectiveViewport):Void {
    if (renderedMoving) vp.host.overlapFrames = false;
    retainedRenderView = null;
    retainedRenderViewKey = "";
    retainedFocusView = null;
    retainedFocusViewKey = "";
    surface?.dispose();
    surface = null;
    shownImageId = 0;
    awaitingImage = false;
    gpuExhausted = false;
    budgetMessage?.dispose();
    budgetMessage = null;
    paintNodeId = null;
    paintNode = null;
    submittedPaintKey = null;
  }

  static function inspectionFov(vp:EditorPerspectiveViewport):Float
    return Math.max(5, Math.min(110, materia.scene.PerspectiveCamera.FOV_Y * vp.inspectionZoom));
}
