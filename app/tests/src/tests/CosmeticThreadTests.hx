package tests;

import materia.cad.ui.CadRenderContributor;
import NativeKitScene;
import app.core.ui.PerspectiveCamera;
import app.scene.EditorScene;
import app.viewport.EditorPerspectiveViewport;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cad.scene.CadGeometryData;
import materia.cad.scene.CadSceneGeometry;
import materia.cad.scene.CosmeticThreadMesh;
import materia.cad.scene.CosmeticThreadTexture;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.cad.threads.Threads;
import haxeon.platform.event.EventPump;
import haxeon.ui.host.UiHostContext;
import materia.project.ThreadSpecData.ThreadHand;
import materia.project.ThreadSpecData.ThreadProfile;
import materia.scene.GeometryData;
import materia.scene.GeometryData.GeometryStream;
import materia.scene.SceneView;
import materia.scene.Transform;
import materia.project.scene.SceneObjectData;
import std.bytes.Bytes;
import std.reactive.Effect;
import app.scene.GeneratedMeshes;

/** Thread intervals use the published mesh, and their runtime children follow the owning object. */
@:access(app.scene.EditorScene) @:access(app.viewport.EditorPerspectiveViewport) @:access(materia.scene.GeometryData) class CosmeticThreadTests {
  static var checks = 0;
  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }
  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 5e-7, message + ': $a != $b');
  static function stream(data:GeometryData, semantic:NksceneVertexSemantic):GeometryStream {
    final value = data.stream(semantic);
    if (value == null) throw 'No stream $semantic';
    return value;
  }
  static function pointKey(bytes:Bytes, index:Int):String return bytes.getInt32(index
    * 12) + ":" + bytes.getInt32(index * 12 + 4) + ":" + bytes.getInt32(index * 12 + 8);
  static function sameBytes(a:Bytes, b:Bytes):Bool {
    if (a.length != b.length) return false;
    for (index in 0...a.length) {
      if (a.get(index) != b.get(index)) return false;
    }
    return true;
  }
  static function cylinder(length:Float, hand:ThreadHand = RightHand, starts:Int = 1):CadGeometryData {
    final plain = Part.cylinderSpan(2.5, -30, 0);
    final threaded = Part(Threads.attach(plain.shape,
      "cyl.side",
      ThreadSpec("M6", 6, 1, {starts: starts, hand: hand, internal: true}),
      AxisMaximum,
      length));
    plain.close();
    defer threaded.close();
    final result = cast(CadSceneGeometry.fromMesh(threaded.shape.tessellate(), threaded.shape), CadGeometryData);
    return result;
  }

  static function mesh():Void {
    final centimetres = materia.cad.scene.CadGeometryData.CadThreadGeometry(cylinder(20).threads[0].source, [0, 0, 0],
      0.01);
    near(centimetres.pitch, 0.001, "nominal pitch keeps its millimetre unit independently of artifact coordinates");
    final full = cylinder(30);
    final source = full.subelementGeometry(full.threads[0].source.faceIndex);
    if (source == null) throw "Missing source face";
    final overlay = CosmeticThreadMesh.build(full, full.threads[0]);
    check(overlay.triangleCount() == source.triangleCount(), "unclipped triangles retain the face's triangle count");
    final original = stream(source, NksceneVertexSemantic.Position).bytes;
    final retained = stream(overlay, NksceneVertexSemantic.Position).bytes;
    final sourcePoints:Map<String, Bool> = [];
    for (index in 0...source.vertexCount()) sourcePoints.set(pointKey(original, index), true);
    for (index in 0...overlay.vertexCount()) {
      check(sourcePoints.exists(pointKey(retained, index)),
        "unclipped positions equal published Float32 vertices");
    }
    final referenced:Map<Int, Bool> = [];
    for (index in 0...source.triangleCount() * 3) referenced.set(source.indexAt(index), true);
    var count = 0;
    for (_ in referenced.keys()) count++;
    check(overlay.vertexCount() >= count && overlay.vertexCount() < count + 10,
      "only the seam duplicates source vertices");
    final uv = stream(overlay, NksceneVertexSemantic.Texcoord0).bytes;
    for (triangle in 0...overlay.triangleCount()) {
      final values = [for (corner in 0...3) uv.getFloat(overlay.indexAt(triangle * 3 + corner) * 8)];
      check(Math.max(values[0], Math.max(values[1], values[2])) - Math.min(values[0], Math.min(values[1], values[2]))
        < 0.1,
        "seam triangles interpolate a short angular interval");
    }
    final right = cylinder(20, RightHand, 2);
    final left = cylinder(20, LeftHand, 2);
    final rightMesh = CosmeticThreadMesh.build(right, right.threads[0]);
    final leftMesh = CosmeticThreadMesh.build(left,
      left.threads[0]);
    check(rightMesh.triangleCount() == leftMesh.triangleCount(), "hand does not change clipped triangles");
    final rightUv = stream(rightMesh, NksceneVertexSemantic.Texcoord0).bytes;
    final leftUv = stream(leftMesh, NksceneVertexSemantic.Texcoord0).bytes;
    final rightPoints = stream(rightMesh, NksceneVertexSemantic.Position).bytes;
    var end = 0.0;
    for (index in 0...rightMesh.vertexCount()) {
      near(rightUv.getFloat(index * 8) + leftUv.getFloat(index * 8),
        2 * CosmeticThreadMesh.phase("cyl.side"),
        "left hand mirrors U");
      near(rightUv.getFloat(index * 8 + 4), leftUv.getFloat(index * 8 + 4), "hand preserves V");
      final local = right.threads[0].frame.toLocal(Vector(rightPoints.getFloat(index * 12),
        rightPoints.getFloat(index * 12 + 4),
        rightPoints.getFloat(index * 12 + 8)));
      check(local.z >= -1e-8 && local.z <= 0.02000001, "20 mm thread clips inside a 30 mm face");
      end = Math.max(end, local.z);
    }
    near(end, 0.02, "clipped triangles reach the exact thread end");
    check(rightMesh.nativeValue().get_stroke_segment_count() > 0, "partial thread draws an end ring");
    for (triangle in 0...rightMesh.triangleCount()) {
      var low = Math.POSITIVE_INFINITY;
      var high = Math.NEGATIVE_INFINITY;
      for (corner in 0...3) {
        final u = rightUv.getFloat(rightMesh.indexAt(triangle * 3 + corner) * 8);
        low = Math.min(low, u);
        high = Math.max(high, u);
      }
      check(high - low < 0.2, "multi-start seams unwrap before multiplying by starts");
    }
    check(CosmeticThreadMesh.phase("bore1:cyl.side") != CosmeticThreadMesh.phase("bore2:cyl.side"),
      "phase belongs to the face name");
  }

  static function texture():Void {
    final spec = ThreadSpec("M6", 6, 1).data();
    final normal = CosmeticThreadTexture.pixels(spec, true);
    final color = CosmeticThreadTexture.pixels(spec, false);
    check(normal.length == 87380 && color.length == 87380, "all eight RGBA8 mip levels are supplied");
    var minimum = 255;
    var maximum = 0;
    var normalized = true;
    for (pixel in 0...(normal.length / 4).toInt()) {
      final offset = pixel * 4;
      final x = normal.get(offset) / 127.5 - 1;
      final y = normal.get(offset + 1) / 127.5 - 1;
      final z = normal.get(offset + 2) / 127.5 - 1;
      if (pixel < 128 * 128 && Math.abs(x * x + y * y + z * z - 1) >= 0.02) normalized = false;
      minimum = Math.min(minimum, color.get(offset)).toInt();
      maximum = Math.max(maximum, color.get(offset)).toInt();
    }
    check(normalized, "base level normals stay normalized");
    final tail = normal.length - 4;
    final meanZ = normal.get(tail + 2) / 127.5 - 1;
    check(meanZ > 0.5 && meanZ < 0.9, "last thread mip retains unresolved flank variance");
    // Every mip stores the vector average of its four children, never their normalized direction.
    var previous = 0;
    var next = 128 * 128 * 4;
    var side = 64;
    while (side > 0) {
      for (y in 0...side) {
        for (x in 0...side) {
          for (axis in 0...3) {
            var sum = 0;
            for (dy in 0...2) {
              for (dx in 0...2) {
                sum += normal.get(previous
                  + ((y * 2 + dy) * side * 2 + x * 2 + dx) * 4 + axis);
              }
            }
            check(Math.abs(normal.get(next + (y * side + x) * 4 + axis) - sum / 4) <= 0.51,
              "mip retains mean normal and inherited variance");
          }
        }
      }
      previous = next;
      next += side * side * 4;
      side = (side / 2).toInt();
    }
    check(minimum == 245 && maximum == 255, "roots are slightly darker than the part colour");
    check(!sameBytes(CosmeticThreadTexture.pixels(ThreadSpec("TR6x1",
      6, 1, {profile: Trapezoidal}).data(), true),
      normal),
      "trapezoidal flanks differ from metric flanks");
  }

  static function ballRace():Void {
    for (length in [105.0, 237.0, 600.0]) {
      final screw = materia.machine.motion.BallScrew(length);
      final part = screw.geometry();
      final envelope = screw.geometry(Envelope);
      final outside = part.subtract(envelope);
      near(outside.volume(), 0, "detailed shaft remains inside nominal envelope");
      outside.close();
      check(part.volume() < envelope.volume(), "turned end details remove material");
      check(Threads.ofShape(envelope.shape).length == 0, "collision envelope has no cosmetic thread");
      envelope.close();
      final threads = Threads.ofShape(part.shape);
      check(threads.length == 1 && threads[0].attribute.faceName.endsWith(":e.race)"),
        "only central race is threaded");
      near(threads[0].frame.origin.z, 50, "race starts after input journal");
      near(threads[0].length, length - 75, "race ends before output journal");
      check(threads[0].attribute.spec.profile == Ball && !threads[0].attribute.spec.internal,
        "external rounded ball profile");
      near(threads[0].attribute.spec.pitch, 5, "ball race pitch");
      check(threads[0].attribute.spec.hand == RightHand, "ball race hand");
      final cad = cast(CadSceneGeometry.fromMesh(part.shape.tessellate(), part.shape), CadGeometryData);
      final overlay = CosmeticThreadMesh.build(cad, cad.threads[0]);
      check(overlay.triangleCount() > 0, "ball race overlay exists");
      final positions = stream(overlay, NksceneVertexSemantic.Position).bytes;
      for (index in 0...overlay.vertexCount()) {
        final z = positions.getFloat(index * 12 + 8);
        check(z >= 0.05 - 1e-7 && z <= (length - 25) / 1000 + 1e-7, "overlay excludes both journals");
      }
      part.close();
      final exported = materia.machine.assembly.AssemblyPreview.part("screw",
        "Ball screw", screw.geometry(), screw.materialId);
      final saved = materia.project.SceneArtifact.decode(materia.project.SceneArtifact.encode({
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: [exported]
      }));
      final savedThreads = saved.parts[0].threads;
      if (savedThreads == null) throw "Missing saved ball race";
      check(savedThreads.length == 1 && savedThreads[0].spec.profile == Ball,
        "ball profile survives artifact round trip");
      final generated:Map<String, GeometryData> = [];
      generated.set("ball-race", cad);
      final scene = EditorScene([SceneObjectData {
        id = "ball",
        label = "Ball screw",
        type = "cad-preview",
        x = 0.0,
        y = 0.0,
        z = 0.0,
        width = 0.016,
        height = 0.016,
        depth = length / 1000,
        collisionEnabled = false,
        dynamicBody = false,
        mass = 1.0,
        red = 0.7,
        green = 0.7,
        blue = 0.7,
        visible = true,
        meshSnapshot = "ball-race"
      }],
        null,
        null,
        GeneratedMeshes(generated));
      defer scene.dispose();
      scene.prepareFrame();
      check(CadRenderContributor.of(scene.renderContributors).threads.nodesFor("ball").length == 1,
        "ball race creates runtime visual child");
    }
    final spec = ThreadSpec("BALL16x5", 16, 5, {profile: Ball}).data();
    final normal = CosmeticThreadTexture.pixels(spec, true);
    check(!sameBytes(normal, CosmeticThreadTexture.pixels(ThreadSpec("M16x5", 16, 5).data(), true)),
      "rounded groove differs from metric flanks");
    for (pixel in 0...(normal.length / 4).toInt()) {
      final offset = pixel * 4;
      final x = normal.get(offset) / 127.5 - 1;
      final y = normal.get(offset + 1) / 127.5 - 1;
      final z = normal.get(offset + 2) / 127.5 - 1;
      check(pixel < 128 * 128 ? Math.abs(x * x + y * y + z * z - 1) < 0.02 : x * x + y * y + z * z <= 1.02,
        "ball race base normals unit; mips retain mean length");
    }
  }

  static function ballHardware():Void {
    final nut = materia.machine.motion.BallNut();
    final body = nut.geometry();
    final envelope = nut.geometry(Envelope);
    final outside = body.subtract(envelope);
    near(outside.volume(), 0, "nut fittings included in envelope");
    outside.close();
    near(nut.connector("mountFace").frame.z, 45, "nut mounting face retained");
    near(nut.connector("bore").frame.z, 17.5, "nut bore datum retained");
    for (point in nut.boltPattern()) {
      final drill = Part.cylinderSpan(2.6, 34.9, 45.1, point.x, point.y);
      final common = body.intersect(drill);
      near(common.volume(), 0, "six flange holes retained");
      common.close();
      drill.close();
    }
    for (z in [0.1, 44.9]) {
      final tool = Part.cylinderSpan(0.2, z - 0.03, z + 0.03, 10.2, 0);
      final common = body.intersect(tool);
      near(common.volume(), 0, "seal seat is recessed");
      common.close();
      tool.close();
    }
    final bore = Part.cylinderSpan(7.9, -0.1, 45.1);
    final common = body.intersect(bore);
    near(common.volume(), 0, "nut bore stays clear");
    common.close();
    bore.close();
    body.close();
    envelope.close();
    final screw = materia.machine.motion.BallScrew(237);
    final shaft = screw.geometry();
    final hardware = screw.retainer();
    final local = hardware.geometry();
    final placed = local.translated(Vector(0,
      0,
      materia.machine.motion.BallScrewRetainer.STATION));
    local.close();
    var overlap = shaft.intersect(placed);
    near(overlap.volume(), 0, "retaining hardware clears shaft");
    overlap.close();
    final support = materia.machine.motion.ScrewSupportUnit.bk12().geometry();
    final bearing = support.translated(Vector(0,
      0,
      37.5));
    support.close();
    overlap = bearing.intersect(placed);
    near(overlap.volume(), 0, "washer meets bearing without penetration");
    overlap.close();
    near(screw.connector("retainer").frame.z + hardware.connector("bearingFace").frame.z,
      25,
      "retainer bears at fixed support face");
    final pulley = materia.machine.motion.transmission.TimingPulley(HTD5M, 20, 12, 15).geometry();
    final mountedPulley = pulley.translated(Vector(0, 0, 5));
    pulley.close();
    overlap = mountedPulley.intersect(placed);
    near(overlap.volume(), 0, "retainer clears belt-drive screw pulley");
    overlap.close();
    mountedPulley.close();
    shaft.close();
    placed.close();
    bearing.close();
  }

  /** A paint runs in a tracking scope and may not publish the scene, so the frame's update step builds the threads. */
  static function paintsWithoutPublishing(scene:EditorScene, events:EventPump):Void {
    final viewport = EditorPerspectiveViewport("thread-paint", scene,
      UiHostContext.detached(TestPaths.hostFonts(), events));
    var revision = scene.contentRevision;
    viewport.preparePresentationFrame();
    check(CadRenderContributor.of(scene.renderContributors).threads.nodesFor("thread").length == 1
      && scene.contentRevision != revision,
      "the update step builds and publishes the threads");
    revision = scene.contentRevision;
    var painted = false;
    final paint = Effect(() -> {
      viewport.fitCameraClipRange();
      painted = true;
    });
    check(painted && scene.contentRevision == revision, "a paint in a tracking scope publishes nothing");
    paint.dispose();
    scene.dispose();
  }

  static function presentation():Void {
    final geometry = cylinder(20);
    final generated:Map<String, GeometryData> = [];
    generated.set("thread-mesh", geometry);
    final objects:Array<SceneObjectData> = [SceneObjectData {
      id = "thread",
      label = "Thread",
      type = "cad-preview",
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = 0.005,
      height = 0.005,
      depth = 0.03,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.7,
      green = 0.7,
      blue = 0.7,
      visible = true,
      meshSnapshot = "thread-mesh"
    }];
    TestEventRuntime.withEvents(events -> paintsWithoutPublishing(EditorScene(objects, null, null,
      GeneratedMeshes(generated)),
      events));
    final scene = EditorScene(objects, null, null, GeneratedMeshes(generated));
    defer scene.dispose();
    final pose:{id:String, position:Array<Float>, rotation:Array<Float>} = {
      id: "thread",
      position: [2, 3, 4],
      rotation: [0, 0, 0, 1]
    };
    final camera = PerspectiveCamera();
    camera.frame(2, 3, 3.985, 0.04, 0.04, 0.05, 4.0 / 3.0);
    scene.prepareFrame();
    final view = scene.configureRenderView(SceneView(), camera.viewProjection(4.0 / 3.0), [pose]);
    check(CadRenderContributor.of(scene.renderContributors).threads.nodesFor("thread").length == 1,
      "one thread creates one runtime child");
    check(view.poseOverrideCount() == 2, "the child receives its owner's runtime pose");
    final hit = scene.hoverHitRayWithView(view, 2.01, 3.001, 3.995, -1, 0, 0);
    check(hit.id == "thread" && hit.faceIndex == geometry.threads[0].source.faceIndex,
      "posed thread triangles pick the owning object and exact face: "
      + hit.id + "/" + hit.faceIndex + " expected " + geometry.threads[0].source.faceIndex);
    check(view.visibilityOverrideValues()[0].get_visible() != 0, "cosmetic threads are shown by default");
    final child = CadRenderContributor.of(scene.renderContributors).threads.nodesFor("thread")[0];
    scene.select("thread");
    final selected = scene.configureRenderView(SceneView(), Transform.identity());
    check(selected.selectionOverrideCount() == 1 && selected.materialOverrideValues().length == 0,
      "selection tint is inherited by the thread child without replacing its textured material");
    scene.select("scene");
    final hovered = scene.configureRenderView(SceneView(), Transform.identity(), null, "thread");
    check(hovered.hoverOverrideCount() == 1 && hovered.materialOverrideValues().length == 0,
      "hover tint is inherited by the thread child without replacing its textured material");
    final diagnostic = scene.configureRenderView(SceneView(),
      Transform.identity(),
      null,
      null,
      -1,
      [app.core.ui.SceneCollisionPair("thread", "environment", -0.001, [0, 0, 0], [0, 0, 0], true)]);
    check(diagnostic.diagnosticTintValues().length == 1 && diagnostic.materialOverrideValues().length == 0,
      "diagnostic tint reaches thread children through the parent and keeps their textures");
    final hidden = scene.configureRenderView(SceneView(), Transform.identity(), null, null, -1, null, false);
    check(hidden.visibilityOverrideValues()[0].get_visible() == 0, "the view setting hides threads");
    scene.prepareFrame();
    check(CadRenderContributor.of(scene.renderContributors).threads.nodesFor("thread")[0].equals(child),
      "unchanged mesh reuses its child");
    final item = scene.object("thread");
    if (item == null) throw "threaded object is missing";
    scene.setColour("thread", 0.3, item.green, item.blue);
    scene.prepareFrame();
    check(!CadRenderContributor.of(scene.renderContributors).threads.nodesFor("thread")[0].equals(child),
      "appearance edit rebuilds the child's material");
    scene.select("thread");
    scene.failureInjection = point -> {
      if (point == "transaction.before-commit") throw "abort thread deletion";
    };
    var rejected = false;
    try scene.deleteSelected() catch (_:Exception) rejected = true;
    scene.failureInjection = null;
    check(rejected && scene.object("thread") != null
      && CadRenderContributor.of(scene.renderContributors).threads.nodesFor("thread").length == 1,
      "failed deletion retains the object and derived child");
    check(scene.deleteSelected(), "threaded object can be deleted");
    scene.prepareFrame();
    check(CadRenderContributor.of(scene.renderContributors).threads.nodesFor("thread").length == 0,
      "deleted objects release thread children");
  }

  public static function main():Int {
    mesh();
    texture();
    presentation();
    ballRace();
    ballHardware();
    trace('CosmeticThreadTests passed ($checks checks)');
    return 0;
  }
}
