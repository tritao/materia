package tests;

import app.Present;
import app.scene.EditorScene;
import app.viewport.EditorPerspectiveViewport;
import haxeon.platform.event.EventPump;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutFrame;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Spacer;
import materia.scene.SceneView;
import nativekit.ffi.NativeKitTypes.ScrollSource;

/** Exercise real layout/event coordinates independently of the capped GPU render target. */
@:access(app.viewport.EditorPerspectiveViewport) @:access(tests.SceneEditingTests) class ViewportCoordinatesTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 0.01,
    message + ': $actual != $expected');
  static function viewportNode(root:RenderNode):Null<RenderNode> {
    if (root.semantics != null && root.semantics.label == "Scene perspective GPU view") return root;
    for (child in root.children) {
      final found = viewportNode(child);
      if (found != null) return found;
    }
    return null;
  }
  static function fill():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return style;
  }
  static function sectionInspection(events:EventPump):Void {
    final scene = EditorScene([materia.project.scene.SceneObjectData {
      id = "part",
      label = "Part",
      type = "rectangle",
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = 0.2,
      height = 0.2,
      depth = 0.4,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.5,
      green = 0.5,
      blue = 0.5,
      visible = true
    }]);
    final host = UiHostContext.detached(TestPaths.hostFonts(), events);
    final viewport = EditorPerspectiveViewport("section-test", scene, host, fill());
    final ui = UiContext();
    final definition:materia.assembly.AssemblyDefinition = {
      schemaVersion: materia.assembly.AssemblyDefinitionCodec.VERSION,
      id: "section-test",
      definitions: [{id: "part", connectors: []}],
      occurrences: [{id: "part", definition: "part", initialPose: materia.assembly.AssemblyFrames.identity()}],
      joints: []
    };
    var record = materia.project.presentation.Presentations.assembled(definition);
    final vpHost = materia.sim.blueprint.presentation.ui.AssemblyPresentationHost.of(viewport.presentationHost);
    if (vpHost == null) throw "Missing AssemblyPresentationHost";
    vpHost.setPresentation(viewport, {record: record, definition: definition, centers: null, scale: 1});
    viewport.preparePresentationFrame();
    vpHost.onSectionEdit = planes -> {
      final next:materia.presentation.AssemblyPresentation =
        std.wire.JsonWire.decode<materia.presentation.AssemblyPresentation>(std.wire.JsonWire.encode(record)).unwrap();
      next.views[0].sections = planes;
      record = next;
      vpHost.setPresentation(viewport, {record: record, definition: definition, centers: null, scale: 1});
    };
    function section():Array<Float> {
      final frame = vpHost.frame();
      if (frame == null || frame.sections.length == 0) throw "Missing section plane";
      final plane = frame.sections[0];
      final n = plane.normal;
      final p = plane.point;
      return [n.x, n.y, n.z, -n.x * p.x - n.y * p.y - n.z * p.z];
    }

    defer {
      ui.dispose();
      viewport.dispose();
      scene.dispose();
    }
    ui.submit(viewport.view(), LayoutFrame(800, 600));
    final revision = scene.revision;
    var key = viewport.presentationKey();
    viewport.inspectObject("part");
    viewport.preparePresentationFrame();
    check(viewport.sectionActive(), "inspection opens a section plane");
    check(viewport.presentationKey() != key, "inspection invalidates retained viewport");
    final plane = section();
    check(viewport.sectionView(SceneView()).clipPlaneCount() == 1,
      "section plane reaches rendering and picking views");
    final ray = viewport.camera.screenRay(400, 300, 800, 600);
    final view = viewport.prepareRenderView(viewport.camera.viewProjection(800 / 600));
    final hit = scene.pickHitRayWithView(view, ray);
    check(hit.id == "part", "section picking reaches retained geometry");
    check(plane[0] * hit.x + plane[1] * hit.y + plane[2] * hit.z + plane[3] >= -1e-6,
      "section picking excludes clipped front faces");
    viewport.updateHover(400, 300);
    check(viewport.hoveredId() == "part", "section hover follows the clipped view");
    key = viewport.presentationKey();
    viewport.flipSection();
    viewport.preparePresentationFrame();
    final flipped = section();
    for (i in 0...4) near(flipped[i], -plane[i], "flip reverses the section side");
    check(viewport.presentationKey() != key, "flip invalidates retained viewport");
    viewport.clearSection();
    viewport.preparePresentationFrame();
    check(!viewport.sectionActive(), "close section restores the complete view");
    check(viewport.prepareRenderView(viewport.camera.viewProjection(800 / 600)).clipPlaneCount() == 0,
      "closed section leaves no clip planes in the retained rendering view");
    check(scene.revision == revision, "section inspection does not edit scene geometry or visibility");
  }
  /* The viewport-coordinates entry: owns the event runtime for `run`. */
  /** Two-finger touchpad scrolling orbits around the surface under the cursor, pans with Shift, zooms with Ctrl. */
  static function touchpadNavigation(ui:UiContext, viewport:EditorPerspectiveViewport, scene:EditorScene, left:Float,
      top:Float, width:Float, height:Float):Void {
    final camera = viewport.camera;
    final target = scene.object("target");
    if (target == null) throw "Missing target";
    final point = camera.project(target.x, target.y, target.z, width, height);
    if (point == null) throw "Target is behind the camera";
    check(viewport.pick(point.x, point.y) == "target", "touchpad fixture starts over the target");
    final x = left + point.x;
    final y = top + point.y;
    var yaw = camera.yaw;
    final pitch = camera.pitch;
    var distance = camera.distance;
    ui.scroll(x, y, -40, 0, UiModifier.empty(), ScrollSource.Continuous);
    final pivot = viewport.orbitPivot;
    if (pivot == null) throw "Touchpad orbit did not choose a pivot";
    check(camera.yaw != yaw, "two-finger horizontal scroll orbits");
    near(camera.distance, distance, "touchpad orbit keeps the zoom");
    ui.scroll(x, y, 0, 30, UiModifier.empty(), ScrollSource.Continuous);
    check(viewport.orbitPivot == pivot, "one touchpad gesture keeps its pivot");
    check(camera.pitch != pitch, "two-finger vertical scroll tilts");
    final projected = camera.project(pivot[0], pivot[1], pivot[2], width, height);
    if (projected == null) throw "Touchpad pivot moved behind the camera";
    near(projected.x, point.x, "touchpad pivot stays under the cursor horizontally");
    near(projected.y, point.y, "touchpad pivot stays under the cursor vertically");

    yaw = camera.yaw;
    final focus = [camera.targetX, camera.targetY, camera.targetZ];
    ui.scroll(x, y, 25, -15, UiModifier.Shift, ScrollSource.Continuous);
    near(camera.yaw, yaw, "Shift touchpad scroll does not orbit");
    check(camera.targetX != focus[0] || camera.targetY != focus[1] || camera.targetZ != focus[2],
      "Shift touchpad scroll pans");

    distance = camera.distance;
    ui.scroll(x, y, 0, -120, UiModifier.Control, ScrollSource.Continuous);
    near(camera.yaw, yaw, "Ctrl touchpad scroll does not orbit");
    check(camera.distance < distance, "Ctrl touchpad scroll zooms in");

    for (source in [ScrollSource.Wheel, ScrollSource.Unknown]) {
      distance = camera.distance;
      ui.scroll(x, y, 0, 120, UiModifier.empty(), source);
      near(camera.yaw, yaw, "a wheel scroll does not orbit");
      check(camera.distance > distance, "a wheel scroll zooms out");
    }
    viewport.resetView();
  }

  public static function main():Int {
    TestEventRuntime.withEvents(run);
    return 0;
  }

  /** The checks on a runtime the caller started, so another entry can run them inside its own. */
  public static function run(events:EventPump):Void {
    final scene = EditorScene([materia.project.scene.SceneObjectData {
      id = "target",
      label = "Target",
      type = "rectangle",
      x = 0.3,
      y = -0.2,
      z = 0.0,
      width = 0.2,
      height = 0.2,
      depth = 0.2,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.5,
      green = 0.5,
      blue = 0.5,
      visible = true
    }]);
    final host = UiHostContext.detached(TestPaths.hostFonts(), events);
    final viewport = EditorPerspectiveViewport("coordinate-test", scene, host, fill());
    final ui = UiContext();
    final row = Row([
      Keyed("left", Spacer(LayoutAxis.fixed(300), LayoutAxis.grow())),
      Keyed("viewport", viewport.view()),
      Keyed("right", Spacer(LayoutAxis.fixed(200), LayoutAxis.grow()))
    ],
      fill());
    final layout = Column([
      Keyed("toolbar", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(80))),
      Keyed("body", row)
    ],
      fill());
    {
      defer {
        ui.dispose();
        viewport.dispose();
        scene.dispose();
      }
      // Wide, tall, both capped, fractional layout, and resizing back below the cap.
      for (size in [[3840.0, 2160.0], [1700.0, 3000.0], [3600.0, 2800.0], [3100.5, 1700.25], [1400.0, 900.0]]) {
        final node = viewportNode(ui.submit(KeyedRoot("coordinates", () -> layout),
          LayoutFrame(size[0], size[1])));
        check(node != null, "docked viewport resolves");
        final bounds = Present.of(node).globalBounds();
        final width = bounds.width;
        final height = bounds.height;
        near(bounds.x, 300, "viewport accounts for the hierarchy dock");
        near(bounds.y, 80, "viewport accounts for the toolbar");
        near(viewport.viewportWidth, width, "input dimensions update during layout before painting");
        near(viewport.viewportHeight, height, "input height updates during layout before painting");
        // Model the texture retained by the renderer; input must not use these dimensions.
        viewport.renderedWidth = Math.min(2048, Math.ceil(width)).toInt();
        viewport.renderedHeight = Math.min(2048, Math.ceil(height)).toInt();
        near(viewport.aspect(), width / height, "projection follows the displayed aspect ratio");
        scene.setPositionXY("target", 0.3, -0.2);
        viewport.camera.frame(0, 0, 0, 4, 3, 2, width / height);
        final point = viewport.camera.project(0.3, -0.2, 0, width, height);
        if (point == null) throw "Target is behind the camera";
        check(viewport.pick(point.x, point.y) == "target", "pick matches the displayed object after resize");
        if (width > 2048 || height > 2048) {
          check(EditorPerspectiveViewport.pickScene(scene,
            viewport.camera,
            viewport.renderedWidth,
            viewport.renderedHeight,
            point.x,
            point.y) != "target",
            "fixture reproduces the old texture-coordinate miss");
        }
        final x = bounds.x + point.x;
        final y = bounds.y + point.y;
        ui.pointerMove(x, y);
        check(viewport.hoveredId() == "target", "hover uses viewport-local layout coordinates");
        ui.pointerDown(x, y, 0);
        check(viewport.objectDrag == null, "press waits for click release or drag threshold");
        ui.pointerMove(x + 36, y - 18);
        ui.pointerUp(x + 36, y - 18, 0);
        final target = scene.object("target");
        if (target == null) throw "Missing target";
        final moved = viewport.camera.project(target.x, target.y, target.z, width, height);
        if (moved == null) throw "Moved target is behind the camera";
        near(moved.x, point.x + 36, "drag follows the cursor horizontally");
        near(moved.y, point.y - 18, "drag follows the cursor vertically");
        final ray = viewport.camera.screenRay(moved.x, moved.y, width, height);
        final view = scene.configureRenderView(SceneView(), viewport.camera.viewProjection(width / height));
        final hit = scene.pickHitRayWithView(view, ray);
        check(hit.id == "target", "zoom has a visible surface anchor");
        var distance = viewport.camera.distance;
        ui.scroll(bounds.x + moved.x, bounds.y + moved.y, 0, -120);
        check(viewport.camera.distance < distance, "wheel zoom reaches the docked viewport");
        final anchor = viewport.camera.project(hit.x, hit.y, hit.z, width, height);
        if (anchor == null) throw "Zoom anchor is behind the camera";
        near(anchor.x, moved.x, "zoom preserves the cursor's surface anchor horizontally");
        near(anchor.y, moved.y, "zoom preserves the cursor's surface anchor vertically");
        // Starting orbit chooses the visible surface without moving the camera.
        final eye = viewport.camera.eyePosition();
        final focus = [
          viewport.camera.targetX,
          viewport.camera.targetY,
          viewport.camera.targetZ
        ];
        distance = viewport.camera.distance;
        ui.pointerMove(bounds.x + anchor.x, bounds.y + anchor.y);
        check(viewport.hoveredObjectId == "target", "surface hover is active before orbit");
        ui.pointerDown(bounds.x + anchor.x, bounds.y + anchor.y, 2);
        check(viewport.hoveredObjectId == null, "orbit press clears surface hover");
        final pivot = viewport.orbitPivot;
        if (pivot == null) throw "Orbit did not choose a pivot";
        for (i in 0...3) {
          near(pivot[i], [hit.x, hit.y, hit.z][i], "orbit chooses the displayed surface after zoom and resize");
          check(Math.abs(viewport.camera.eyePosition()[i] - eye[i]) < 1e-8, "orbit press keeps eye unchanged");
        }
        near(viewport.camera.targetX, focus[0], "orbit press does not recenter X");
        near(viewport.camera.targetY, focus[1], "orbit press does not recenter Y");
        near(viewport.camera.targetZ, focus[2], "orbit press does not recenter Z");
        var radius = 0.0;
        for (i in 0...3) radius += Math.pow(eye[i] - pivot[i], 2);
        for (step in 1...4) {
          viewport.updateRetainedPaint();
          ui.submit(KeyedRoot("coordinates", () -> layout), LayoutFrame(size[0], size[1]));
          ui.pointerMove(bounds.x + anchor.x + step * 25, bounds.y + anchor.y + step * 12);
          check(viewport.updateRetainedPaint(), "camera paint reaches the mounted viewport");
          ui.submit(KeyedRoot("coordinates", () -> layout), LayoutFrame(size[0], size[1]));
          final metrics = ui.frameMetrics;
          check(metrics != null && metrics.reusedSubmission, "camera-only moves reuse the submitted UI tree");
          check(viewport.hoveredObjectId == null, "orbit moves keep surface hover suspended");
          check(viewport.orbitPivot == pivot, "orbit pivot stays fixed across view rebuilds");
          final projected = viewport.camera.project(pivot[0], pivot[1], pivot[2], width, height);
          if (projected == null) throw "Orbit pivot moved behind camera";
          near(projected.x, anchor.x, "off-centre orbit pivot stays horizontally fixed");
          near(projected.y, anchor.y, "off-centre orbit pivot stays vertically fixed");
        }
        ui.pointerUp(bounds.x + anchor.x + 75, bounds.y + anchor.y + 36, 2);
        ui.pointerMove(bounds.x + anchor.x, bounds.y + anchor.y);
        check(viewport.hoveredObjectId == "target", "surface hover resumes after orbit");
        final nextEye = viewport.camera.eyePosition();
        var nextRadius = 0.0;
        for (i in 0...3) nextRadius += Math.pow(nextEye[i] - pivot[i], 2);
        near(nextRadius, radius, "orbit preserves distance from the surface pivot");
        near(viewport.camera.distance, distance, "surface orbit preserves zoom");
        check(viewport.pick(2, 2) == "scene", "empty-space orbit fixture misses geometry");
        ui.pointerDown(bounds.x + 2, bounds.y + 2, 2);
        check(viewport.orbitPivot == pivot, "empty-space drag keeps the previous pivot");
        ui.pointerMove(bounds.x + 12, bounds.y + 8);
        ui.pointerUp(bounds.x + 12, bounds.y + 8, 2);
        final elsewhere = viewport.camera.state();
        elsewhere[3] += 1.0;
        viewport.camera.transitionTo(elsewhere, 60.0, std.time.Clock.unixTime() - 30.0);
        check(viewport.advanceCamera(), "the view is turning before the reset");
        viewport.resetView();
        check(!viewport.cameraAnimating() && !viewport.advanceCamera(), "reset ends a turn under way");
        near(viewport.camera.yaw, app.core.ui.PerspectiveCamera().yaw, "reset during a turn reaches the reset view");
        check(viewport.orbitPivot == null, "reset clears the surface pivot");
        touchpadNavigation(ui, viewport, scene, bounds.x, bounds.y, width, height);

      }
    }
    sectionInspection(events);
    SceneEditingTests.perspectiveHoverInputWithEvents(events);
    SceneEditingTests.dockedNavigationInputWithEvents(events);
    println('Viewport coordinates: $assertions assertions passed, plus hover and docked navigation regressions');
  }
}
