package tests;

import app.viewport.ViewportDepth;
import app.viewport.ViewportState;
import haxeon.image.ImageTypes.PixelFormat;
import haxeon.image.Images;
import materia.project.CanonicalJson;
import materia.scene.DepthPrecision;
import std.bytes.Bytes;

/**
 * Replays a viewport state copied in the editor ("Copy view state") and writes
 * what its depth buffer holds there:
 *
 *   depth.png    view depth of every covered pixel, log scale near white to far dark; background blue
 *   steps.png    depth-buffer step per pixel in that pixel's footprints: green well under
 *                the limit, yellow at it, red ten times over; background black
 *   summary.json near/far, focus, step percentiles, pixels over the limit
 *   window-depth.f32  raw window depth, float32 per pixel, rows from the top down
 *   faces.png    which subelement won each pixel: one flat colour per (object, subelement), a
 *                dark line where neighbours differ. Subelements are B-rep faces when the mesh
 *                carries face ids, otherwise triangles, so plain meshes show their tessellation.
 *   frame.png    the rendered frame as the viewport draws it (lighting, edges, samples)
 *   density.png  visible CAD edges per pixel (white one edge, yellow two or three, red four or more);
 *                density.json counts them, and holds the lines' share of the frame as drawn (`ink`, see lineInk)
 *   frame-shaded.png  the same frame without edges (strokes or screen-space)
 *
 * --presentation-camera keeps the presentation view's own framing instead of the
 * recorded camera, and state.json then records that framing: a way to start a
 * state from a named view without the editor open.
 *
 * --probe=x,y (repeatable) lists every CAD stroke segment passing within 2.5 px of that pixel: the part, its
 * B-rep edge, feature and step flags, world end points, and its window depth there against the captured surface's,
 * with the view-depth gap in mm (negative: the segment lies in front of the surface). The gap compares the surface at
 * the probe pixel with the segment at its nearest point, up to 2.5 px away: on an oblique surface that offset alone
 * moves the gap by about a pixel's worth of slope, so read it as identification, not as a visibility verdict.
 *
 * --bounds=text (repeatable) prints the world bounding box of every part whose id contains `text`, as displayed.
 *
 * Exits non-zero when the focus step exceeds --max-focus-step-px (default the
 * camera's own target), when more than --max-crowded-lines of the frame's line
 * windows are crowded (see lineInk) or, if given, the largest step exceeds
 * --max-step-px. Throws when the project cannot be opened.
 *
 *   xvfb-run -a haxeon/scripts/haxeon run --project app/tests/performance/haxeon.toml -- \
 *     --depth-capture --state=view.json --out=DIR [--max-focus-step-px=F] [--max-step-px=F] [--max-crowded-lines=F] [editor launch args]
 */
@:access(app.desktop.Main) @:access(app.EditorApp) @:access(app.viewport.EditorPerspectiveViewport) class DepthCapture {
  static inline final TIMEOUT_SECONDS = 900.0;
  /** The largest share of the windows with lines (see lineInk) that lines may crowd. */
  static inline final MAX_CROWDED_LINES = 0.02;

  public static function main():Int return run(std.process.Environment.arguments());

  public static function run(cliArgs:Array<String>):Int {
    var statePath:Null<String> = null;
    var out:Null<String> = null;
    final launch:Array<String> = [];
    var focusLimit = DepthPrecision.FOCUS_STEP_PIXELS * 1.01;
    var maxLimit = Math.POSITIVE_INFINITY;
    var crowdedLimit = MAX_CROWDED_LINES;
    var presentationCamera = false;
    final probes:Array<Array<Int>> = [];
    final boundsFilters:Array<String> = [];
    for (arg in cliArgs) {
      if (arg.startsWith("--state=")) statePath = arg.removePrefix("--state=");
      else if (arg.startsWith("--out=")) out = arg.removePrefix("--out=");
      else if (arg.startsWith("--max-focus-step-px=")) {
        focusLimit =
          Float.parse(arg.removePrefix("--max-focus-step-px=").trim()).unwrapOr(Math.NaN);
      }
      else if (arg.startsWith("--max-crowded-lines=")) {
        crowdedLimit =
          Float.parse(arg.removePrefix("--max-crowded-lines=").trim()).unwrapOr(Math.NaN);
      }
      else if (arg.startsWith("--max-step-px=")) {
        maxLimit =
          Float.parse(arg.removePrefix("--max-step-px=").trim()).unwrapOr(Math.NaN);
      }
      else if (arg == "--presentation-camera") presentationCamera = true;
      else if (arg.startsWith("--bounds=")) boundsFilters.push(arg.removePrefix("--bounds="));
      else if (arg.startsWith("--probe=")) {
        final xy = arg.removePrefix("--probe=").split(",");
        final px = (switch Int.parse(xy[0].trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        final py = (switch Int.parse(xy[1].trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (px == null || py == null) throw 'Invalid --probe argument: $arg';
        probes.push([px, py]);
      }
      else {
        launch.push(arg);
      }
    }
    if (statePath == null || out == null) throw "DepthCapture requires --state=FILE and --out=DIR";
    final state = ViewportStates.decode(std.fs.Files.readText(statePath).unwrap());
    if (state.project != null) launch.push("--project=" + state.project);
    final outDir:String = out;
    std.fs.Files.createDirectory(outDir).unwrap();

    final live = app.desktop.Main.open(launch);
    final started = std.time.Clock.unixTime();
    var crowding = 0.0;
    var phase = 0;
    var settleFrames = 0;
    var summary:Null<ViewportDepthSummary> = null;
    while (live.tick()) {
      if (std.time.Clock.unixTime() - started > TIMEOUT_SECONDS) throw 'DepthCapture timed out in phase $phase';
      final editor = app.desktop.Main.liveEditor;
      if (editor == null || editor.openingProject() || editor.projectVariants.isLoading()
        || editor.documents.blocked()) {
        continue;
      }
      // Without its project the view is empty, and an empty view passes every check.
      if (editor.startFailure != null) throw editor.startFailure;
      final viewport = editor.perspectiveViewport;
      if (viewport == null) continue;
      switch phase {
        case 0:
          // Open what the state names.
          final variant = state.variant;
          if (variant != null && editor.session.projectVariant != variant) {
            // The project lists its variants once its entrypoint has compiled.
            if (editor.projectVariants.snapshot().variants.count(v -> v.id == variant) == 1)
              editor.projectVariants.select(variant);
            continue;
          }
          final document = state.document;
          if (document != null) {
            editor.documents.requestOpenPath(document);
            if (editor.documents.error != null) throw editor.documents.error;
          }
          phase = 1;
        case 1:
          if (state.presentation != null && !viewport.presentationHost.hasPresentation()) continue;
          if (presentationCamera
            && state.presentation == null) {
            throw "--presentation-camera needs a presentation in the state";
          }
          viewport.applyViewState(state);
          if (presentationCamera) viewport.pendingViewState = null;
          phase = 2;
        case 2:
          if (viewport.viewStatePending()
            || (viewport.presentationHost.hasPresentation() && viewport.presentationHost.cameraDirty())) {
            continue;
          }
          // Let the frame that follows the camera publish its presentation poses.
          if (++settleFrames < 3) continue;
          final width = Math.min(2048, Math.ceil(state.width)).toInt();
          final height = Math.min(2048, Math.ceil(state.height)).toInt();
          final depth = viewport.captureDepth(width, height);
          final limit = DepthPrecision.FOCUS_STEP_PIXELS;
          for (probe in probes) probeStrokes(editor, viewport, depth, probe[0], probe[1]);
          for (filter in boundsFilters) {
            for (item in editor.scene.items()) {
              if (item.id.contains(filter)) {
                final t = viewport.displayTransform(item);
                final hx = Math.abs(item.width) / 2;
                final hy = Math.abs(item.height) / 2;
                final hz = Math.abs(item.depth) / 2;
                final c = [t.element(12), t.element(13), t.element(14)];
                final e = [for (r in 0...3) Math.abs(t.element(r)) * hx + Math.abs(t.element(4 + r)) * hy
                  + Math.abs(t.element(8 + r)) * hz];
                println('bounds ${item.id}: x ${c[0] - e[0]}..${c[0] + e[0]} y ${c[1] - e[1]}..${c[1] + e[1]} z ${c[2] - e[2]}..${c[2] + e[2]}');
              }
            }
          }
          std.fs.Files.write(outDir + "/depth.png", depthImage(depth)).unwrap();
          std.fs.Files.write(outDir + "/steps.png", stepImage(depth, limit)).unwrap();
          std.fs.Files.write(outDir + "/window-depth.f32", depth.windowBytes()).unwrap();
          if (depth.hasSurfaceIds()) std.fs.Files.write(outDir + "/faces.png", faceImage(depth)).unwrap();
          final drawn = viewport.captureFrame(width, height);
          std.fs.Files.write(outDir + "/frame.png", encodePng(width, height, drawn)).unwrap();
          // The same frame without edge strokes separates stroke artefacts from surface ones.
          final edges = materia.cad.ui.CadRenderContributor.edgeMode(editor.scene);
          materia.cad.ui.CadRenderContributor.setEdgeMode(editor.scene, Shaded);
          final shaded = viewport.captureFrame(width, height);
          std.fs.Files.write(outDir + "/frame-shaded.png", encodePng(width, height, shaded)).unwrap();
          materia.cad.ui.CadRenderContributor.setEdgeMode(editor.scene, edges);
          final density = strokeDensity(editor, viewport, depth);
          final ink = lineInk(drawn, shaded, width, height);
          std.fs.Files.write(outDir + "/density.png", density.image).unwrap();
          std.fs.Files.writeText(outDir + "/density.json",
            std.json.Json.print(CanonicalJson.toJsonValue({
              pixels: density.pixels,
              single: density.single,
              shared: density.shared,
              crowded: density.crowded,
              ink: ink
            }), "  ")).unwrap();
          println('depth-capture lines: ${ink.windows} windows with lines, ${ink.crowded} over 60% ink, most ${ink.most}');
          crowding = ink.windows == 0 ? 0.0 : ink.crowded / ink.windows;
          println('stroke density: ${density.pixels} stroke pixels, ${density.shared} with two or more edges, ${density.crowded} with four or more');
          final result = depth.summary(limit);
          std.fs.Files.writeText(outDir + "/summary.json",
            std.json.Json.print(CanonicalJson.toJsonValue(result), "  ")).unwrap();
          final replayed = viewport.viewState();
          replayed.width = state.width;
          replayed.height = state.height;
          if (state.project != null) replayed.project = state.project;
          if (state.variant != null) replayed.variant = state.variant;
          if (state.document != null) replayed.document = state.document;
          std.fs.Files.writeText(outDir + "/state.json", ViewportStates.encode(replayed)).unwrap();
          println("depth-capture " + std.json.Json.print(CanonicalJson.toJsonValue(result)));
          summary = result;
          break;
      }
    }
    live.close();
    final result = summary;
    if (result == null) throw "The editor closed before the depth was captured";
    var failed = false;
    if (result.focusStepPixels > focusLimit) {
      println('depth-capture: focus step ${result.focusStepPixels} px exceeds $focusLimit px');
      failed = true;
    }
    if (result.maxStepPixels > maxLimit) {
      println('depth-capture: largest step ${result.maxStepPixels} px exceeds $maxLimit px');
      failed = true;
    }
    if (crowding > crowdedLimit) {
      println('depth-capture: $crowding of the windows with lines are over 60% ink, more than $crowdedLimit');
      failed = true;
    }
    return failed ? 1 : 0;
  }

  /**
   * How much of the frame its lines take, from the frame drawn with and without them: over windows of 8x8 pixels, the
   * mean share of the way each pixel's lines take it from its shading to black or white. `windows` counts those with any
   * line, `crowded` those over 60%, where detail reads as a dark band; `most` is the largest share.
   */
  static function lineInk(drawn:Bytes, shaded:Bytes, width:Int, height:Int):{windows:Int, crowded:Int, most:Float} {
    var windows = 0, crowded = 0, most = 0.0;
    var row = 0;
    while (row + 8 <= height) {
      var column = 0;
      while (column + 8 <= width) {
        var total = 0.0;
        for (y in row...row + 8) {
          for (x in column...column + 8) {
            final i = (y * width + x) * 4 + 1, before = shaded.get(i), after = drawn.get(i);
            if (before != after) total += Math.abs(after - before) / (after < before ? before : 255 - before);
          }
        }
        final share = total / 64;
        if (share > 0.02) windows++;
        if (share > 0.6) crowded++;
        if (share > most) most = share;
        column += 8;
      }
      row += 8;
    }
    return {windows: windows, crowded: crowded, most: most};
  }

  /** The view-projection the capture rendered with, at its own size, column-major. */
  static function captureViewProjection(viewport:app.viewport.EditorPerspectiveViewport,
      depth:ViewportDepth):Array<Float> {
    final shownWidth = viewport.viewportWidth;
    final shownHeight = viewport.viewportHeight;
    viewport.updateViewportSize(depth.width, depth.height);
    viewport.fitCameraClipRange();
    final vp = viewport.camera.viewProjection(depth.width / depth.height);
    viewport.updateViewportSize(shownWidth, shownHeight);
    viewport.fitCameraClipRange();
    return [for (i in 0...16) vp.element(i)];
  }

  /**
   * How crowded the visible CAD strokes are: each segment is walked across the screen, and each B-rep edge (all the
   * segments of one curve) counted once per pixel it passes through where it lies on the visible surface (within two
   * pixels' depth of it, so hidden edges do not count) and draws at least half its full coverage (an edge with a size
   * fades below it, as the stroke shader fades it).
   * Reports the stroke pixels and those that one, two or more, and four or more edges pass through, and writes
   * density.png (white one edge, yellow two or three, red four or more).
   */
  static function strokeDensity(editor:app.EditorApp, viewport:app.viewport.EditorPerspectiveViewport,
      depth:ViewportDepth):{
        image:Bytes,
        pixels:Int,
        single:Int,
        shared:Int,
        crowded:Int
      } {
    final width = depth.width, height = depth.height, m = captureViewProjection(viewport, depth);
    function clip(p:Array<Float>):Array<Float> return [for (r in 0...4) m[r] * p[0] + m[4 + r] * p[1] + m[8 + r] * p[2]
      + m[12 + r]];
    final horizontal = Math.sqrt(m[0] * m[0] + m[4] * m[4] + m[8] * m[8]);
    final counts = [for (_ in 0...width * height) 0], last = [for (_ in 0...width * height) -1];
    var edge = 0, scene = editor.scene;
    for (item in scene.items()) {
      final runtime:Null<app.scene.EditorSceneRenderBridge.EditorSceneRuntimeObject> = try scene.runtimeFor(item.id)
        catch (_:Exception)
        null;
      if (runtime == null) continue;
      final entry = materia.cad.ui.CadRenderContributor.CadSceneState.of(scene).entryFor(runtime.geometry);
      if (entry == null) continue;
      final t = viewport.displayTransform(item), tm = [for (i in 0...16) t.element(i)];
      final scale = (Math.sqrt(tm[0] * tm[0] + tm[1] * tm[1] + tm[2] * tm[2])
        + Math.sqrt(tm[4] * tm[4] + tm[5] * tm[5] + tm[6] * tm[6])
        + Math.sqrt(tm[8] * tm[8] + tm[9] * tm[9] + tm[10] * tm[10])) / 3;
      function world(x:Float, y:Float, z:Float):Array<Float>
        return [
          tm[0] * x + tm[4] * y + tm[8] * z + tm[12],
          tm[1] * x + tm[5] * y + tm[9] * z + tm[13],
          tm[2] * x + tm[6] * y + tm[10] * z + tm[14]
        ];
      final edgeNumbers = Map<Int, Int>();
      for (stroke in @:privateAccess entry.data.cadStrokes) {
        var known = edgeNumbers.get(stroke.id), number = 0;
        if (known == null) {
          edge++;
          number = edge;
          edgeNumbers.set(stroke.id, number);
        } else {
          number = known;
        }
        final q = stroke.points, a = world(q[0], q[1], q[2]), b = world(q[3], q[4], q[5]);
        final ca = clip(a), cb = clip(b);
        if (ca[3] <= 1e-6 || cb[3] <= 1e-6) continue;
        final ax = (ca[0] / ca[3] + 1) * 0.5 * width, ay = (1 - ca[1] / ca[3]) * 0.5 * height;
        final bx = (cb[0] / cb[3] + 1) * 0.5 * width, by = (1 - cb[1] / cb[3]) * 0.5 * height;
        final steps = Math.max(1, Math.ceil(Math.max(Math.abs(bx - ax), Math.abs(by - ay)) * 2)).toInt();
        if (steps > 100000) continue;
        for (k in 0...steps + 1) {
          final u = k / steps, x = (ax + u * (bx - ax)).toInt(), y = (ay + u * (by - ay)).toInt();
          if (x < 0 || y < 0 || x >= width || y >= height || !depth.covered(x, y)) continue;
          final index = y * width + x;
          if (last[index] == number) continue;
          // Screen-linear u to the segment's own parameter, then its distance along the view axis there.
          final s = (u / cb[3]) / ((1 - u) / ca[3] + u / cb[3]), w = (1 - s) * ca[3] + s * cb[3];
          final pixel = 2 * w / Math.max(horizontal * width, 1e-12);
          if (Math.abs(w - depth.viewDepth(x, y)) > Math.max(2 * pixel, 1e-4)) continue;
          if (stroke.step > 0.0 && stroke.step * scale / pixel < 0.5) continue;
          last[index] = number;
          counts[index]++;
        }
      }
    }
    var pixels = 0, single = 0, shared = 0, crowded = 0, rgba = Bytes.alloc(width * height * 4);
    for (i in 0...width * height) {
      final n = counts[i],
        colour = if (n == 0) 0x000000 else if (n == 1) 0xffffff else if (n < 4) 0xffd000 else 0xff2020;
      if (n > 0) pixels++;
      if (n == 1) single++;
      if (n >= 2) shared++;
      if (n >= 4) crowded++;
      rgba.set(i * 4, (colour >> 16) & 255);
      rgba.set(i * 4 + 1, (colour >> 8) & 255);
      rgba.set(i * 4 + 2, colour & 255);
      rgba.set(i * 4 + 3, 255);
    }
    return {
      image: encodePng(width, height, rgba),
      pixels: pixels,
      single: single,
      shared: shared,
      crowded: crowded
    };
  }

  /** Projects every CAD stroke with the capture's camera and reports those near pixel (px, py). */
  static function probeStrokes(editor:app.EditorApp, viewport:app.viewport.EditorPerspectiveViewport,
      depth:ViewportDepth, px:Int, py:Int):Void {
    final width = depth.width;
    final height = depth.height;
    final m = captureViewProjection(viewport, depth);
    function clip(p:Array<Float>):Array<Float> return [for (r in 0...4) m[r] * p[0] + m[4 + r] * p[1] + m[8 + r] * p[2]
      + m[12 + r]];
    final surface = depth.covered(px, py) ? depth.viewDepth(px, py) : Math.POSITIVE_INFINITY;
    println('probe ($px,$py): surface window ${depth.windowDepth(px, py)} view ${surface} m, object ${depth.objectAt(px, py)} face ${depth.faceAt(px, py)}');
    final scene = editor.scene;
    var scanned = 0;
    var withRuntime = 0;
    var withCad = 0;
    var strokes = 0;
    var nearest = Math.POSITIVE_INFINITY;
    var nearestId = "";
    for (item in scene.items()) {
      scanned++;
      final runtime:Null<app.scene.EditorSceneRenderBridge.EditorSceneRuntimeObject> = try scene.runtimeFor(item.id)
        catch (_:Exception)
        null;
      if (runtime == null) continue;
      withRuntime++;
      final entry = materia.cad.ui.CadRenderContributor.CadSceneState.of(scene).entryFor(runtime.geometry);
      if (entry == null) continue;
      withCad++;
      final t = viewport.displayTransform(item);
      final tm = [for (i in 0...16) t.element(i)];
      function world(x:Float, y:Float, z:Float):Array<Float>
        return [
          tm[0] * x + tm[4] * y + tm[8] * z + tm[12],
          tm[1] * x + tm[5] * y + tm[9] * z + tm[13],
          tm[2] * x + tm[6] * y + tm[10] * z + tm[14]
        ];
      for (stroke in @:privateAccess entry.data.cadStrokes) {
        final q = stroke.points;
        final a = world(q[0], q[1], q[2]);
        final b = world(q[3], q[4], q[5]);
        final ca = clip(a);
        final cb = clip(b);
        if (ca[3] <= 1e-6 || cb[3] <= 1e-6) continue;
        final ax = (ca[0] / ca[3] + 1) * 0.5 * width;
        final ay = (1 - ca[1] / ca[3]) * 0.5 * height;
        final bx = (cb[0] / cb[3] + 1) * 0.5 * width;
        final by = (1 - cb[1] / cb[3]) * 0.5 * height;
        final dx = bx - ax;
        final dy = by - ay;
        final len2 = dx * dx + dy * dy;
        final u = len2 > 0 ? Math.max(0, Math.min(1, ((px + 0.5 - ax) * dx + (py + 0.5 - ay) * dy) / len2)) : 0.0;
        final ex = ax + u * dx - (px + 0.5);
        final ey = ay + u * dy - (py + 0.5);
        strokes++;
        if (Math.sqrt(ex * ex + ey * ey) < nearest) {
          nearest = Math.sqrt(ex * ex + ey * ey);
          nearestId = item.id;
        }
        if (ex * ex + ey * ey > 2.5 * 2.5) continue;
        // Screen-linear u to the segment's own parameter, then its window depth there.
        final s = (u / cb[3]) / ((1 - u) / ca[3] + u / cb[3]);
        final p = [for (k in 0...3) a[k] + s * (b[k] - a[k])];
        final cp = clip(p);
        final window = (cp[2] / cp[3] + 1) * 0.5;
        final ndc = window * 2 - 1;
        final view = 2 * depth.far * depth.near / ((depth.far + depth.near) - ndc * (depth.far - depth.near));
        println('  ${item.id} edge ${stroke.id} feature ${stroke.feature} step ${stroke.step} '
          + 'from [${a.map(v -> v.roundTo(5))}] to [${b.map(v -> v.roundTo(5))}] '
          + 'off ${Math.sqrt(ex * ex + ey * ey).roundTo(2)} px, window ${window}, view gap ${Math.fround((view - surface) * 1e6) / 1e3} mm');
      }
    }
    println('  scanned $scanned items, $withRuntime with nodes, $withCad with CAD strokes, $strokes segments; nearest $nearest px on $nearestId');
  }

  static function depthImage(depth:ViewportDepth):Bytes {
    final summary = depth.summary(DepthPrecision.FOCUS_STEP_PIXELS);
    final nearest = Math.max(1e-12, summary.nearestSurface);
    final ratio = Math.max(1.0 + 1e-9, summary.farthestSurface / nearest);
    final pixels = Bytes.alloc(depth.width * depth.height * 4);
    for (y in 0...depth.height) {
      for (x in 0...depth.width) {
        final index = (y * depth.width + x) * 4;
        if (!depth.covered(x, y)) {
          put(pixels, index, 40, 60, 110);
          continue;
        }
        // Log depth: CAD scenes span decades, and equal ratios read as equal steps.
        final shade = (255 * (1.0 - 0.85 * Math.log(depth.viewDepth(x, y) / nearest) / Math.log(ratio))).toInt();
        put(pixels, index, shade, shade, shade);
      }
    }
    return encodePng(depth.width, depth.height, pixels);
  }

  /** Log scale around the limit: 0.1x and below green, 1x yellow, 10x and above red. */
  static function stepImage(depth:ViewportDepth, limit:Float):Bytes {
    final pixels = Bytes.alloc(depth.width * depth.height * 4);
    for (y in 0...depth.height) {
      for (x in 0...depth.width) {
        final index = (y * depth.width + x) * 4;
        if (!depth.covered(x, y)) {
          put(pixels, index, 0, 0, 0);
          continue;
        }
        final t = Math.max(0.0, Math.min(1.0, (Math.log(depth.stepPixels(x, y) / limit) / Math.log(10) + 1.0) / 2.0));
        // Green (0) -> yellow (0.5) -> red (1).
        final red = t < 0.5 ? (510 * t).toInt() : 255;
        final green = t < 0.5 ? 200 : (200 * (1.0 - t) * 2.0).toInt();
        put(pixels, index, red, green, 40);
      }
    }
    return encodePng(depth.width, depth.height, pixels);
  }

  static function faceImage(depth:ViewportDepth):Bytes {
    final pixels = Bytes.alloc(depth.width * depth.height * 4);
    function key(x:Int, y:Int):Int return depth.objectAt(x, y) * 7919 + depth.faceAt(x, y);
    for (y in 0...depth.height) {
      for (x in 0...depth.width) {
        final index = (y * depth.width + x) * 4;
        if (depth.objectAt(x, y) == 0) {
          put(pixels, index, 0, 0, 0);
          continue;
        }
        final k = key(x, y);
        final boundary = (x + 1 < depth.width && key(x + 1, y) != k) || (y + 1 < depth.height && key(x, y + 1) != k);
        if (boundary) {
          put(pixels, index, 20, 20, 20);
          continue;
        }
        // A stable, well-spread colour per face.
        final h = (k * 0x9E3779B1) >>> 8;
        put(pixels, index, 90 + (h & 0x7f), 90 + ((h >> 7) & 0x7f), 90 + ((h >> 14) & 0x7f));
      }
    }
    return encodePng(depth.width, depth.height, pixels);
  }

  static function encodePng(width:Int, height:Int, pixels:Bytes):Bytes {
    return switch Images.encodePng(pixels, width, height, PixelFormat.Rgba8) {
      case Ok(bytes): bytes;
      case Err(error): throw Exception('Could not encode PNG: ${error.describe()}');
    };
  }

  static function put(pixels:Bytes, index:Int, red:Int, green:Int, blue:Int):Void {
    pixels.set(index, red);
    pixels.set(index + 1, green);
    pixels.set(index + 2, blue);
    pixels.set(index + 3, 255);
  }
}
