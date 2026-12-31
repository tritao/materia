package tests;

import materia.assembly.AssemblyDefinition.AssemblyVector;

/** Capture a named presentation through the real editor without saving its session cursor. */
@:access(app.desktop.Main) @:access(app.EditorApp) @:access(app.viewport.EditorPerspectiveViewport) class PresentationCapture {
  static function mean(values:Array<Float>):Float {
    var sum = 0.0;
    for (value in values) sum += value;
    return sum / values.length;
  }
  public static function main():Int return run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Int {
    var id:Null<String> = null;
    var document:Null<String> = null;
    final launch:Array<String> = [];
    var explode = 0.0;
    var distanceScale = 1.0;
    var step = 0;
    var dragFrames = 0;
    final dragSamples:Array<Float> = [];
    var dragTick = 0;
    var lastTick = 0.0;
    var lastFrame = -1;
    var section:Null<materia.presentation.AssemblyPresentation.SectionPlane> = null;
    var originalPoint:Null<AssemblyVector> = null;
    var shaded = false;
    var sectionMode = "contours";
    final hide:Array<String> = [];
    var yaw = Math.NaN;
    var pitch = Math.NaN;
    final uiSamples:Array<Float> = [];
    final paintSamples:Array<Float> = [];
    final submitSamples:Array<Float> = [];
    final nativeSamples:Array<Float> = [];
    var procedure:Null<String> = null;
    var editOffset:Null<String> = null;
    for (arg in args) {
      if (arg.startsWith("--document=")) document = arg.removePrefix("--document=");
      else if (arg == "--shaded") shaded = true;
      else if (arg.startsWith("--section-mode=")) sectionMode = arg.removePrefix("--section-mode=");
      else if (arg.startsWith("--hide-occurrence=")) hide.push(arg.removePrefix("--hide-occurrence="));
      else if (arg.startsWith("--camera-yaw=")) {
        yaw =
          Float.parse(arg.removePrefix("--camera-yaw=").trim()).unwrapOr(Math.NaN);
      }
      else if (arg.startsWith("--camera-pitch=")) {
        pitch =
          Float.parse(arg.removePrefix("--camera-pitch=").trim()).unwrapOr(Math.NaN);
      }
      else if (arg.startsWith("--view=")) id = arg.removePrefix("--view=");
      else if (arg.startsWith("--explode=")) {
        explode =
          Float.parse(arg.removePrefix("--explode=").trim()).unwrapOr(Math.NaN);
      }
      else if (arg.startsWith("--distance-scale=")) {
        distanceScale =
          Float.parse(arg.removePrefix("--distance-scale=").trim()).unwrapOr(Math.NaN);
      }
      else if (arg.startsWith("--section-drag=")) {
        final count = (switch Int.parse(arg.removePrefix("--section-drag=").trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (count == null || count < 1) throw "Invalid section drag frame count";
        dragFrames = count;
      } else if (arg.startsWith("--edit-offset=")) editOffset = arg.removePrefix("--edit-offset=");
      else if (arg.startsWith("--procedure=")) procedure = arg.removePrefix("--procedure=");
      else if (arg.startsWith("--step=")) {
        final parsed = (switch Int.parse(arg.removePrefix("--step=").trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (parsed == null || parsed < 0) throw "Invalid procedure step";
        step = parsed;
      } else {
        launch.push(arg);
      }
    }
    if (id == null) throw "PresentationCapture requires --view=ID and editor launch arguments";
    if (sectionMode != "none" && sectionMode != "caps" && sectionMode != "contours") throw "Invalid section mode";
    std.process.Environment.setVariable("NK_SCENE_SECTION_CONTOURS", sectionMode == "caps" ? "0" : "1");
    final live = app.desktop.Main.open(launch);
    var selected = false;
    while (live.tick()) {
      final editor = app.desktop.Main.liveEditor;
      if (document != null && editor != null && !editor.openingProject()) {
        editor.documents.requestOpenPath(document);
        document = null;
        if (editor.documents.error != null) throw editor.documents.error;
      }
      if (!selected && editor != null && !editor.openingProject()) {
        final viewport = editor.perspectiveViewport;
        final vpHost = viewport == null
          ? null : materia.sim.blueprint.presentation.ui.AssemblyPresentationHost.of(viewport.presentationHost);
        if (viewport != null && vpHost != null && vpHost.controller != null) {
          if (shaded) materia.cad.ui.CadRenderContributor.setEdgeMode(editor.scene, Shaded);
          final presentation = vpHost.controller;
          if (presentation == null) throw "Missing presentation";
          final selectedView = presentation.record.views.filter(view -> view.id == id)[0];
          println("capture-visibility " + materia.project.CanonicalJson.write(selectedView.visibility));
          for (occurrence in hide) {
            selectedView.visibility.push({
              select: {occurrence: occurrence, subtree: false},
              mode: Hidden
            });
          }
          vpHost.selectView(id, viewport);
          vpHost.setExplode(explode, viewport);
          if (procedure != null) {
            vpHost.selectProcedure(procedure, viewport);
            final controller = vpHost.controller;
            if (controller != null) {
              for (_ in 0...step) controller.next(false);
            }
          }
          vpHost.markCameraDirty();
          vpHost.updateCamera(viewport);
          viewport.camera.setTarget(viewport.camera.targetX,
            viewport.camera.targetY,
            viewport.camera.targetZ,
            viewport.camera.distance * distanceScale);
          if (Math.isFinite(yaw)
            || Math.isFinite(pitch)) {
            viewport.camera.setAngle(Math.isFinite(yaw) ? yaw : viewport.camera.yaw,
              Math.isFinite(pitch) ? pitch : viewport.camera.pitch);
          }
          viewport.fitCameraClipRange();
          println("capture-camera " + materia.project.CanonicalJson.write({
            eye: viewport.camera.eyePosition(),
            direction: viewport.camera.viewDirection(),
            near: viewport.camera.clipNear,
            far: viewport.camera.clipFar
          }));
          if (editOffset != null) {
            editor.scene.select("project:" + editOffset);
            app.viewport.PresentationViewportController.editOffset(editor, viewport);
          }
          if (dragFrames > 0) {
            final controller = vpHost.controller;
            if (controller == null) throw "Missing presentation controller";
            final view = controller.record.views.filter(view -> view.id == id)[0];
            if (view.sections.length == 0) throw "Section drag requires an active section";
            section = view.sections[0];
            originalPoint = section.point;
            if (sectionMode == "none") view.sections = [];
          }
          editor.invalidateView();
          selected = true;
          lastTick = haxeon.platform.app.PlatformClock.now();
          final metrics = editor.ui.frameMetrics;
          if (metrics != null) lastFrame = metrics.frameNumber;
        }
      } else if (selected && dragFrames > 0 && section != null && editor != null) {
        final metrics = editor.ui.frameMetrics;
        if (metrics == null || metrics.frameNumber == lastFrame) continue;
        lastFrame = metrics.frameNumber;
        // On the platform clock, as the renderer's GPU timings are, so the report matches each frame to its render.
        final now = haxeon.platform.app.PlatformClock.now();
        final viewport = editor.perspectiveViewport;
        if (viewport == null) throw "Missing presentation viewport";
        final vpHost = materia.sim.blueprint.presentation.ui.AssemblyPresentationHost.of(viewport.presentationHost);
        final controller = vpHost?.controller;
        if (controller == null) throw "Missing presentation controller";
        final point = originalPoint;
        if (point == null) throw "Missing original section point";
        if (dragTick >= 8 && dragTick < dragFrames + 8) {
          dragSamples.push((now - lastTick) * 1000);
          uiSamples.push(metrics.totalSeconds * 1000);
          paintSamples.push(metrics.customPaintSeconds * 1000);
          submitSamples.push(metrics.submitSeconds * 1000);
          nativeSamples.push(metrics.nativeRenderSeconds * 1000);
          println("section-drag-frame " + materia.project.CanonicalJson.write({
            tick: dragTick - 8,
            uiFrame: metrics.frameNumber,
            sampledAtSeconds: now,
            intervalMs: (now - lastTick) * 1000,
            uiMs: metrics.totalSeconds * 1000,
            customPaintMs: metrics.customPaintSeconds * 1000,
            submitMs: metrics.submitSeconds * 1000,
            nativeRenderMs: metrics.nativeRenderSeconds * 1000
          }));
        }
        lastTick = now;
        if (dragTick < dragFrames + 8) {
          final delta = 2.0 * Math.sin(dragTick * 2 * Math.PI / dragFrames);
          final n = section.normal;
          section.point = AssemblyVector(point.x + n.x * delta, point.y + n.y * delta, point.z + n.z * delta);
          controller.selectView(id);
          editor.invalidateView();
          dragTick++;
        } else if (dragTick == dragFrames + 8) {
          section.point = point;
          controller.selectView(id);
          editor.invalidateView();
          dragTick++;
          dragSamples.sort((a, b) -> std.Comparison.compare(a, b));
          var sum = 0.0;
          for (ms in dragSamples) sum += ms;
          println("section-drag " + materia.project.CanonicalJson.write({
            view: id,
            mode: sectionMode,
            frames: dragSamples.length,
            uiMeanMs: mean(uiSamples),
            customPaintMeanMs: mean(paintSamples),
            submitMeanMs: mean(submitSamples),
            nativeRenderMeanMs: mean(nativeSamples),
            meanMs: sum / dragSamples.length,
            p95Ms: dragSamples[(dragSamples.length * 0.95).toInt()],
            maxMs: dragSamples[dragSamples.length - 1]
          }));
        }
      }
    }
    if (dragFrames > 0
      && dragSamples.length != dragFrames) {
      throw "Section drag capture ended before all frames were measured";
    }
    final result = live.close();
    if (!selected) throw "No assembly presentation opened for capture";
    return result;
  }
}
