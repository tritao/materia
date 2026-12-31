package tests;

import NativeKitScene;
import app.Present;
import app.core.testing.UiQuery;
import materia.cad.ui.SceneCadAdapter;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

import haxeon.ui.widgets.text.Text;

import app.EditorApp;
import app.core.ui.PerspectiveCamera;
import app.persistence.SceneCodec;
import app.project.ProjectDocumentSession;
import app.scene.EditorScene;
import app.scene.EditorSceneTree;
import materia.machine.sim.ui.ApplicationSimulation;
import app.viewport.EditorPerspectiveViewport;
import app.viewport.PerspectiveSceneDrag;
import haxeon.platform.event.EventPump;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.Appearance.Appearances;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import materia.scene.GeometryData;
import materia.scene.SceneView;
import materia.scene.Transform;
import materia.robot.core.JointTarget;
import materia.robot.core.RobotCommand;
import materia.robot.model.CollisionApproximation;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.profile.RobotDriveConfiguration;
import materia.robot.profile.RobotForkConfiguration;
import materia.robot.profile.RobotMobileConfiguration;
import materia.robot.recording.McapRecordingReader;
import materia.robot.recording.McapRobotRecording;
import materia.robot.recording.ReplayRobot;
import materia.robot.recording.RobotRecording;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.world.RobotWorld;
import materia.machine.sim.runtime.SimulationRuntime;
import materia.sim.runtime.SceneCollision;
import materia.machine.sim.ui.SensorConfiguration;
import std.bytes.Bytes;
import app.core.testing.UiQuery.PaintMark;
import app.scene.GeneratedMeshes;

@:access(app.scene.EditorScene) @:access(app.viewport.EditorPerspectiveViewport) @:access(materia.sim
  .ui.ApplicationSimulation) @:access(materia.machine.sim
  .runtime.SimulationRuntime) @:access(app.EditorApp) @:access(haxeon.ui
  .core.RenderNode) class SceneEditingTests {
  static function property(properties:Array<PropertyDescriptor>, key:String):PropertyDescriptor {
    for (candidate in properties) {
      if (candidate.id.endsWith(":" + key)) return candidate;
    }
    throw "Missing property: " + key;
  }
  static function finishLibrarySelection():Void {
    final scene = EditorScene([]);
    defer scene.dispose();
    check(scene.createRectangle(), "finish test creates a rectangle");
    var finish:Null<PropertyDescriptor> = null;
    var metallic:Null<PropertyDescriptor> = null;
    for (property in scene.properties()) {
      if (property.id.endsWith("finish")) finish = property;
      if (property.id.endsWith("metallic")) metallic = property;
    }
    check(finish != null && metallic != null, "finish properties are identified by id");
    final finishProperty:PropertyDescriptor = Present.of(finish);
    final metallicProperty:PropertyDescriptor = Present.of(metallic);
    var bronzeChoice = false;
    for (option in finishProperty.options) {
      if (option.key == "bronze") bronzeChoice = true;
    }
    check(bronzeChoice, "finish choices include the shared material library");
    final binding = PropertyBinding(finishProperty, scene.context());
    check((binding.apply(PropertyValue.Enum("bronze"))).isApplied(),
      "library finish can be selected");
    final selected = scene.object(scene.selectedId);
    check(selected != null && Appearances.same(selected.appearance, Appearances.forMaterial("bronze")),
      "library finish supplies its visual values");
    check((PropertyBinding(metallicProperty,
      scene.context()).apply(PropertyValue.Float(0.2))).isApplied(),
      "metallic edit succeeds");
    check(PropertyValue.same(binding.read(), PropertyValue.Enum("custom")),
      "edited library finish is shown as Custom");
  }

  static function sensorDocumentChanges():Void {
    final sensors = SensorConfiguration();
    var name:Null<PropertyDescriptor> = null;
    var rate:Null<PropertyDescriptor> = null;
    for (property in sensors.properties()) {
      if (property.id.endsWith(":name")) name = property;
      if (property.id.endsWith(":rate")) rate = property;
    }
    check(name != null && rate != null, "sensor properties are identified by id");
    var before = sensors.document.revision;
    check((PropertyBinding(Present.of(name),
      sensors.context()).apply(PropertyValue.Text("Renamed sensor"))).isApplied() && sensors.document.revision > before,
      "sensor rename is recorded in the shared document");
    before = sensors.document.revision;
    check((PropertyBinding(Present.of(rate),
      sensors.context()).apply(PropertyValue.Float(12.0))).isApplied() && sensors.document.revision > before,
      "sensor acquisition change is recorded in the shared document");
    sensors.dispose();

    final shared = haxeon.ui.editing.EditorDocument("shared");
    final sharedSensors = SensorConfiguration(null, shared);
    final sharedScene = EditorScene([], shared);
    final sensorRevision = shared.revision;
    check(sharedScene.createRectangle() && shared.revision > sensorRevision,
      "scene and sensor models share document change tracking");
    sharedScene.dispose();
    sharedSensors.dispose();
  }

  static function revisionSeparation():Void {
    final scene = EditorScene();
    defer scene.dispose();
    var selectionSignals = 0;
    scene.onSelectionChanged = () -> selectionSignals++;
    final content = scene.revision;
    final visual = scene.visualRevision;
    var environment = scene.environmentRevision;
    final selection = scene.selectionRevision;
    check(scene.select("tower") && scene.revision == content && scene.visualRevision > visual
      && scene.selectionRevision > selection && scene.environmentRevision == environment
      && selectionSignals == 1,
      "selection changes visual and selection revisions only");
    environment = scene.environmentRevision;
    scene.setName("tower", "Renamed tower");
    scene.setVisible("tower", false);
    scene.setColour("tower", 0.3, 0.4, 0.5);
    check(scene.environmentRevision == environment,
      "name, visibility and colour do not change the physics environment");
    scene.setPositionXY("tower", 2.0, 0.0);
    check(scene.environmentRevision > environment,
      "a collision object's position changes the physics environment");
  }

  static function appearanceArtifactRoundTrip():Void {
    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (index in 0...corners.length) indices.setInt32(index * 4, corners[index]);
    final encoded = SceneArtifact.encode({
      metresPerUnit: 0.001,
      parts: [{
        id: "shaft",
        name: "Shaft",
        red: 0.6,
        green: 0.62,
        blue: 0.65,
        appearance: Appearances.machinedSteel(),
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: []
      }]
    });
    final part = SceneArtifact.decode(encoded).parts[0];
    final steel = Appearances.machinedSteel();
    final appearance = part.appearance;
    check(appearance != null && appearance.finish == "machined-steel"
      && nearValue(appearance.metallic,
      steel.metallic) && nearValue(appearance.roughness,
      steel.roughness),
      "generated artifact retains surface finish");
  }
  static function componentFinishReset():Void {
    final source = materia.project.scene.SceneObjectData {
      id = "project:bearing",
      label = "Bearing",
      type = "rectangle",
      x = 0,
      y = 0,
      z = 0,
      width = 1,
      height = 1,
      depth = 1,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1,
      red = 0.6,
      green = 0.62,
      blue = 0.64,
      appearance = Appearances.bearingSteel(),
      visible = true
    };
    final scene = EditorScene([source]);
    scene.configureComponentFinishes([source]);
    scene.select(source.id);
    scene.setColour(source.id, 0.2, 0.25, 0.3);
    scene.setFinish(source.id, Appearances.blackOxide());
    final finish = PropertyBinding(property(scene.properties(), "finish"), scene.context());
    check((finish.apply(PropertyValue.Enum("component"))).isApplied(),
      "component finish reset is available in picker");
    final restored = scene.records()[0];
    check(restored.appearance != null && restored.appearance.finish == "bearing-steel" && nearValue(restored.red,
      0.6) && nearValue(restored.green,
      0.62),
      "component finish reset restores source finish and color");
    scene.dispose();
  }
  static function clipPrecision():materia.scene.DepthPrecision {
    return materia.scene.DepthPrecision(materia.scene.SceneRenderer.depthBits(), 600.0);
  }

  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 0.00001,
    message);

  static function perspectiveCameraMath():Void {
    final camera = PerspectiveCamera();
    final initialDistance = camera.distance;
    final initialRevision = camera.revision;
    camera.orbit(20, -10);
    check(camera.revision > initialRevision && camera.pitch > -1.49 && camera.pitch < 1.49,
      "perspective orbit changes bounded camera state");
    final flyCamera = PerspectiveCamera();
    final flyEye = flyCamera.eyePosition();
    flyCamera.look(40, -20);
    final lookedEye = flyCamera.eyePosition();
    for (axis in 0...3) near(lookedEye[axis], flyEye[axis], "fly mouse-look keeps the flyEye fixed");
    final forward = flyCamera.viewDirection();
    flyCamera.fly(1, 0, 0, 2);
    final movedEye = flyCamera.eyePosition();
    for (axis in 0...3) {
      near(movedEye[axis],
        flyEye[axis] - forward[axis] * 2,
        "fly forward moves in the look direction");
    }
    final start = flyCamera.eyePosition();
    flyCamera.fly(1, 1, 0, 2);
    final diagonal = flyCamera.eyePosition();
    final dx = diagonal[0] - start[0];
    final dy = diagonal[1] - start[1];
    final dz = diagonal[2] - start[2];
    near(Math.sqrt(dx * dx + dy * dy + dz * dz), 2, "diagonal fly speed is normalized");
    final targetX = camera.targetX;
    final targetY = camera.targetY;
    camera.pan(30, -15, 600);
    check(camera.targetX != targetX || camera.targetY != targetY, "perspective pan moves the orbit target");
    // A fixed world point follows the pointer on both screen axes, at different angles.
    for (angle in [0.0, 0.8, -0.8]) {
      final panCamera = PerspectiveCamera();
      panCamera.setAngle(angle, angle);
      final anchor = panCamera.cursorAnchor(400, 300, 800, 600);
      panCamera.pan(30, -15, 600);
      final moved = panCamera.project(anchor[0], anchor[1], anchor[2], 800, 600);
      check(moved != null && Math.abs(moved.x - 430) < 0.01 && Math.abs(moved.y - 285) < 0.01,
        "panning moves scene content with the pointer on both axes");
    }
    camera.zoom(-120);
    check(camera.distance < initialDistance, "perspective wheel zoom moves closer");
    camera.frame(2.0, -3.0, 0.0, 4.0, 2.0, 0.1, 16.0 / 9.0);
    near(camera.targetX, 2.0, "perspective framing centers X");
    near(camera.targetY, -3.0, "perspective framing centers Y");
    check(camera.distance > 0.0, "perspective framing preserves a positive distance");
    final wideDistance = camera.distance;
    camera.frame(2.0, -3.0, 0.0, 4.0, 2.0, 0.1, 0.5);
    check(camera.distance > wideDistance, "perspective framing adapts to a narrow resize");
    // Cursor anchoring must hold at off-center pixels and at the zoom clamp.
    for (delta in [-120.0, 240.0, -100000.0]) {
      final anchor = camera.cursorAnchor(170, 440, 800, 600);
      camera.zoomAt(delta, anchor[0], anchor[1], anchor[2]);
      final point = camera.project(anchor[0], anchor[1], anchor[2], 800, 600);
      check(point != null, "zoom anchor remains in front of camera");
      if (point != null) {
        check(Math.abs(point.x - 170) < 0.1, "cursor zoom preserves horizontal anchor");
        check(Math.abs(point.y - 440) < 0.1, "cursor zoom preserves vertical anchor");
      }
    }
    camera.frame(2.0, -3.0, 0.0, 4.0, 2.0, 0.1, 0.5);
    for (ix in 0...2) {
      for (iy in 0...2) {
        for (iz in 0...2) {
          final corner = camera.project(2 + (ix - 0.5) * 4, -3 + (iy - 0.5) * 2, (iz - 0.5) * 0.1, 300, 600);
          check(corner != null && corner.x >= 0 && corner.x <= 300 && corner.y >= 0 && corner.y <= 600,
            "framing fits every corner in a portrait viewport");
        }
      }
    }
    final matrix = camera.viewProjection(16.0 / 9.0);
    for (index in 0...16) {
      final value = matrix.element(index);
      check(Math.isFinite(value), "perspective matrix remains finite");
    }
    final source = [2.0, -3.0, 0.0, 1.0];
    final clip:Array<Float> = [];
    for (row in 0...4) {
      var value = 0.0;
      for (column in 0...4) value += matrix.element(column * 4 + row) * source[column];
      clip.push(value);
    }
    final projected = camera.projectWithMatrix(matrix, source[0], source[1], source[2], 1600, 900);
    check(projected != null && nearValue(projected.x, (clip[0] / clip[3] * 0.5 + 0.5) * 1600)
      && nearValue(projected.y,
      (0.5 - clip[1] / clip[3] * 0.5) * 900) && nearValue(projected.depth,
      clip[2] / clip[3]),
      "shared projection agrees with homogeneous matrix multiplication");
    check(camera.projectWithMatrix(Transform.identity().set(15, -1), 0, 0, 0, 800, 600) == null,
      "shared projection rejects points behind the camera");
    camera.reset();
    camera.fitClipRange([[-1.0, -1.0, -1.0, 1.0, 1.0, 1.0]], clipPrecision());
    check(camera.clipNear > camera.distance * 0.5 && camera.clipFar < camera.distance * 2.0,
      "viewport depth range follows nearby scene bounds");
    final overlayEye = camera.eyePosition();
    final backward = camera.viewDirection();
    final beyondScene = camera.clipFar * 1.5;
    final farX = overlayEye[0] - backward[0] * beyondScene;
    final farY = overlayEye[1] - backward[1] * beyondScene;
    final farZ = overlayEye[2] - backward[2] * beyondScene;
    check(camera.projectSegmentWithMatrix(camera.viewProjection(1.0), {
      x0: farX,
      y0: farY,
      z0: farZ,
      x1: farX - backward[0],
      y1: farY - backward[1],
      z1: farZ - backward[2]
    }, 800, 600) == null,
      "scene projection clips geometry beyond its fitted range");
    check(camera.projectSegmentWithMatrix(camera.viewProjection(1.0,
      Math.max(0.001, camera.distance / 10000.0), Math.max(100.0, camera.distance * 100.0)), {
        x0: farX,
        y0: farY,
        z0: farZ,
        x1: farX - backward[0],
        y1: farY - backward[1],
        z1: farZ - backward[2]
      }, 800, 600) != null,
      "overlay projection retains grid lines beyond scene geometry");
    final eye = camera.eyePosition();
    camera.fitClipRange([[eye[0] - 0.5, eye[1] - 0.5, eye[2] - 0.5, eye[0] + 0.5, eye[1] + 0.5, eye[2] + 0.5]],
      clipPrecision());
    check(camera.clipNear < camera.distance * 0.01 && camera.clipFar > camera.clipNear,
      "camera inside visible bounds retains nearby geometry");
    camera.fitClipRange([], clipPrecision());
    check(camera.clipNear > 0.0 && camera.clipFar > camera.clipNear, "empty scene retains a valid depth range");
    final ray = camera.screenRay(800, 450, 1600, 900);
    final planeDistance = (camera.targetZ - ray.originZ) / ray.directionZ;
    near(ray.originX + ray.directionX * planeDistance, camera.targetX, "center camera ray reaches framed X");
    near(ray.originY + ray.directionY * planeDistance, camera.targetY, "center camera ray reaches framed Y");
    final scene = EditorScene();
    camera.frame(-1.5, 0.0, 0.0, 1.6, 1.2, 0.05, 4.0 / 3.0);
    check(EditorPerspectiveViewport.pickScene(scene, camera, 800, 600, 400, 300) == "box",
      "perspective ray selects the framed object");
    scene.setVisible("box", false);
    check(EditorPerspectiveViewport.pickScene(scene, camera, 800, 600, 400, 300) == "scene",
      "perspective ray ignores hidden objects");
    scene.dispose();
    camera.reset();
    final centerRay = camera.screenRay(400, 300, 800, 600);
    final clipped = camera.projectSegment({
      x0: centerRay.originX - centerRay.directionX,
      y0: centerRay.originY - centerRay.directionY,
      z0: centerRay.originZ - centerRay.directionZ,
      x1: centerRay.originX + centerRay.directionX * 4.0,
      y1: centerRay.originY + centerRay.directionY * 4.0,
      z1: centerRay.originZ + centerRay.directionZ * 4.0
    }, 800, 600);
    check(clipped != null, "perspective line clipping retains the visible segment");
    check(Math.abs(Present.of(clipped)[0].x - 400.0) < 1.0 && Math.abs(Present.of(clipped)[0].y - 300.0) < 1.0
      && Math.abs(Present.of(clipped)[1].x - 400.0) < 1.0 && Math.abs(Present.of(clipped)[1].y - 300.0) < 1.0,
      "clipped line stays within a pixel of the viewport center");
    check(camera.projectSegment({
      x0: centerRay.originX - centerRay.directionX * 2.0,
      y0: centerRay.originY - centerRay.directionY * 2.0,
      z0: centerRay.originZ - centerRay.directionZ * 2.0,
      x1: centerRay.originX - centerRay.directionX,
      y1: centerRay.originY - centerRay.directionY,
      z1: centerRay.originZ - centerRay.directionZ
    }, 800, 600) == null,
      "perspective line clipping rejects segments behind the camera");
    final boxes:Array<materia.project.scene.SceneObjectData> = [];
    for (entry in [{id: "near", distance: 4.0}, {id: "far", distance: 6.0}]) {
      boxes.push(materia.project.scene.SceneObjectData {
        id = entry.id,
        label = entry.id,
        type = "rectangle",
        x = centerRay.originX + centerRay.directionX * entry.distance,
        y = centerRay.originY + centerRay.directionY * entry.distance,
        z = centerRay.originZ + centerRay.directionZ * entry.distance,
        width = 0.5,
        height = 0.5,
        depth = 0.5,
        red = 0.5,
        green = 0.5,
        blue = 0.5,
        visible = true,
        collisionEnabled = true,
        dynamicBody = false,
        mass = 1.0
      });
    }
    final stacked = EditorScene(boxes);
    check(EditorPerspectiveViewport.pickScene(stacked, camera, 800, 600, 400, 300) == "near",
      "perspective ray selects the nearest three-dimensional box");
    stacked.setVisible("near", false);
    check(EditorPerspectiveViewport.pickScene(stacked, camera, 800, 600, 400, 300) == "far",
      "perspective ray continues through a hidden front box");
    stacked.dispose();
    camera.reset();
    near(camera.targetX, 0.0, "perspective reset restores target X");
    near(camera.targetY, 0.0, "perspective reset restores target Y");
  }

  static function perspectiveDragging():Void {
    final scene = EditorScene();
    final camera = PerspectiveCamera();
    camera.frame(-1.5, 0.0, 0.0, 1.6, 1.2, 0.05, 4.0 / 3.0);
    final drag = PerspectiveSceneDrag.begin(scene, camera, "box", {x: 400, y: 300, width: 800, height: 600}, false,
      0.2);
    check(drag != null, "perspective drag begins on its movement plane");
    check(Present.of(drag).update(camera, 500, 300, 800, 600), "perspective drag previews movement");
    final movedX = scene.info("box").localTransform().element(12);
    check(movedX != -1.5 && Present.of(drag).commit(), "perspective release commits one move");
    check(scene.document.history.undoCount == 1, "perspective drag creates one undo entry");
    scene.document.undo();
    near(scene.info("box").localTransform().element(12), -1.5, "undo restores the perspective drag origin");
    scene.document.redo();
    near(scene.info("box").localTransform().element(12), movedX, "redo restores the perspective move");
    final cancel = PerspectiveSceneDrag.begin(scene, camera, "box", {x: 400, y: 300, width: 800, height: 600}, true,
      0.2);
    check(cancel != null && cancel.update(camera, 450, 350, 800, 600),
      "snapped perspective drag previews movement");
    check(Present.of(cancel).cancel(), "perspective drag cancels");
    near(scene.info("box").localTransform().element(12), movedX, "cancel restores the perspective drag origin");
    check(scene.document.history.undoCount == 1, "cancel adds no undo entry");
    scene.dispose();
  }

  static function assemblyOccurrenceDragging():Void {
    final scene = EditorScene([materia.project.scene.SceneObjectData {
      id = "project:motor",
      label = "Motor",
      type = "rectangle",
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = 1.0,
      height = 1.0,
      depth = 0.2,
      red = 0.5,
      green = 0.5,
      blue = 0.5,
      visible = true,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0
    }]);
    scene.configureAssemblyOccurrences(["motor"], null);
    check(!scene.canMoveObject("project:motor"), "joint-driven occurrence cannot move directly");
    final perspective = PerspectiveCamera();
    check(PerspectiveSceneDrag.begin(scene, perspective, "project:motor", {x: 400, y: 300, width: 800, height: 600},
      false, 0.2) == null,
      "perspective drag does not start for a joint-driven occurrence");
    scene.dispose();
  }

  static function semanticActionHooks():Void {
    final scene = EditorScene();
    scene.select("box");
    var moves = 0;
    scene.onSemanticAction = (action, data) -> {
      if (action == "drag.commit") moves++;
    };
    scene.setPositionXY("box", -1.4, 0.0);
    check(scene.recordMove("box", -1.5, 0.0, -1.4, 0.0) && moves == 1, "committed drag emits one semantic action");
    var edits = 0;
    final context = scene.context();
    context.onPropertyEdit = edit -> {
      if (edit != null && edit.id != null) edits++;
    };
    final visibility = PropertyBinding(property(scene.properties(), "visible"), context);
    visibility.apply(PropertyValue.Bool(false));
    check(edits == 1, "Inspector binding reports its edit outcome");
    scene.dispose();
  }

  static function cadPlateMesh():Void {
    final scene = EditorScene();
    check(SceneCadAdapter.of(scene).createMountingPlate(), "CAD mounting plate creation succeeds");
    final plate:app.scene.EditorScene.EditorSceneObject = Present.of(scene.object(scene.selectedId));
    check(plate != null && plate.kind == "cad-plate", "CAD plate retains its stable document kind");
    near(plate.width, 0.08, "CadKit millimetres convert to scene metres");
    check(scene.pick(0.0, 0.0) == "scene", "mesh picking passes through the CAD hole");
    check(scene.pick(0.03, 0.0) == plate.id, "mesh picking selects CAD material around the hole");
    final restored = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    final restoredPlate:app.scene.EditorScene.EditorSceneObject = Present.of(restored.object(plate.id));
    check(restoredPlate != null && restoredPlate.kind == "cad-plate", "CAD object kind survives scene encoding");
    check(restored.pick(0.0, 0.0) == "scene" && restored.pick(0.03, 0.0) == plate.id,
      "reopened CAD geometry retains its through-hole mesh");
    restored.dispose();
    scene.dispose();
  }

  static function assemblyPoseComposition():Void {
    for (index in 0...32) {
      final angle = index * 0.137;
      final sine = Math.sin(angle / 2);
      final pose = {
        position: [1.5, -2.0, 0.25],
        rotation: [2 * sine / 3, -sine / 3, 2 * sine / 3, Math.cos(angle / 2)]
      };
      final offset:AssemblyFrame = AssemblyFrame(0.25 * index, -0.5, 0.75,
        Math.sin(angle), 0.0, 0.0, Math.cos(angle));
      final composed = materia.process.session.AssemblyRobot.compose(pose, offset);
      final moved = materia.process.session.AssemblyRobot.rotate(pose.rotation, [offset.x, offset.y, offset.z]);
      final probe = [0.75, -0.25, 1.0];
      final expected = materia.process.session.AssemblyRobot.rotate(pose.rotation,
        materia.process.session.AssemblyRobot.rotate([offset.qx, offset.qy, offset.qz, offset.qw], probe));
      final actual = materia.process.session.AssemblyRobot.rotate(composed.rotation, probe);
      for (axis in 0...3) {
        near(composed.position[axis], pose.position[axis] + moved[axis], "composed part position");
        near(actual[axis], expected[axis], "composed part rotation follows parent then offset");
      }
      final center = [0.3, -0.7, 0.2 * index];
      final visual = SimulationRuntime.prepareAssemblyVisual({
        id: "part",
        robotIndex: 2,
        linkIndex: 3,
        offset: offset,
        center: center
      });
      final centred = materia.process.session.AssemblyRobot.composeComponents(pose.position, pose.rotation,
        visual.offset);
      final rotatedCenter = SceneCollision.rotateOffset(center[0], center[1], center[2], composed.rotation);
      for (axis in 0...3) {
        near(centred.position[axis],
          composed.position[axis] + rotatedCenter[axis],
          "prepared visual frame matches world-space geometry centre");
        near(centred.rotation[axis], composed.rotation[axis], "prepared visual frame preserves rotation");
      }
      near(centred.rotation[3], composed.rotation[3], "prepared visual frame preserves quaternion W");
      check(visual.id == "part"
        && visual.robotIndex == 2 && visual.linkIndex == 3 && offset.x == 0.25 * index && center[0] == 0.3,
        "preparing visual metadata preserves identity and authored inputs");
      final next = materia.process.session.AssemblyRobot.compose(pose, offset);
      composed.position[0] = 999;
      composed.rotation[0] = 999;
      check(next.position[0] != 999 && next.rotation[0] != 999 && pose.position[0] == 1.5,
        "composed poses retain independent output and preserve their inputs");
    }
  }

  static function simulationViewportSemantics():Void {
    final scene = EditorScene();
    scene.select("tower");
    final design = scene.info("tower").worldTransform();
    final dirty = scene.document.isDirty;
    final half = Math.PI / 8;
    final pose:{id:String, position:Array<Float>, rotation:Array<Float>} = {
      id: "tower",
      position: [3.0, 2.0, 1.5],
      rotation: [0.0, 0.0, Math.sin(half), Math.cos(half)]
    };
    near(scene.info("tower").worldTransform().element(12),
      design.element(12),
      "simulation presentation preserves design X");
    check(scene.document.isDirty == dirty && scene.document.history.undoCount == 0,
      "simulation presentation creates no dirty state or undo entry");
    final reopened = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    near(reopened.info("tower").worldTransform().element(12),
      design.element(12),
      "save and reopen preserve the design pose instead of the simulation pose");
    reopened.dispose();

    final perspective = PerspectiveCamera();
    perspective.frame(3.0, 2.0, 1.5, 1.8, 1.8, 0.2, 4.0 / 3.0);
    final perspectiveView = scene.configureRenderView(SceneView(), perspective.viewProjection(4.0 / 3.0), [pose]);
    final ray = perspective.screenRay(400, 300, 800, 600);
    check(scene.pickRayWithView(perspectiveView, ray) == "tower",
      "perspective picking follows rotated simulation geometry and stable document IDs");
    final movedPose:{id:String, position:Array<Float>, rotation:Array<Float>} = {
      id: "tower",
      position: [30.0, 20.0, 15.0],
      rotation: [0.0, 0.0, 0.0, 1.0]
    };
    final nextView = scene.configureRenderView(SceneView(), perspective.viewProjection(4.0 / 3.0), [movedPose]);
    check(scene.pickRayWithView(nextView, ray) == "scene",
      "next presentation uses the updated simulation pose");
    check(scene.pickRayWithView(perspectiveView, ray) == "tower",
      "reusing pose scratch transforms preserves previously built views");
    scene.setVisible("tower", false);
    check(scene.pickRayWithView(perspectiveView, ray) == "scene",
      "simulation picking excludes hidden geometry");
    scene.dispose();
  }

  static function editingLifecycle():Void {
    final directory = "build/editing-lifecycle-" + std.random.Random.fromEntropy().int(100000000);
    std.fs.Files.createDirectory(directory).unwrap();
    final file = directory + "/scene.materia.json";
    std.fs.Files.writeText(file, '{"format":"materia.scene","version":2,"objects":[]}').unwrap();
    final session = ProjectDocumentSession();
    session.open(file);
    final empty = session.scene;
    final tree = EditorSceneTree(empty);
    check(empty.selectedId == "scene" && tree.childCount("scene") == 0,
      "empty scene starts with synchronized root selection");
    check(empty.pick(0.0, 0.0) == "scene", "empty viewport has no stale geometry");

    final revision = empty.revision;
    check(empty.createRectangle(), "rectangle creation succeeds");
    final originalId = empty.selectedId;
    check(originalId == "rectangle-1", "created object receives a stable ID");
    check(tree.childCount("scene") == 1 && tree.childKeyAt("scene", 0) == originalId,
      "hierarchy observes created object");
    check(empty.revision > revision && empty.pick(0.0, 0.0) == originalId, "viewport observes created geometry");
    check(empty.properties().length == 14, "inspector exposes finish and collision properties");

    final name = PropertyBinding(property(empty.properties(), "name"), empty.context());
    check((name.apply(PropertyValue.Text("Hidden panel"))).isApplied(),
      "rename succeeds through inspector binding");
    final renamed = empty.object(originalId);
    check(renamed != null && renamed.label == "Hidden panel", "hierarchy model observes rename");
    check((PropertyBinding(property(empty.properties(),
      "width"), empty.context()).apply(PropertyValue.Float(2.4))).isApplied(),
      "width edit succeeds");
    check((PropertyBinding(property(empty.properties(),
      "height"), empty.context()).apply(PropertyValue.Float(0.8))).isApplied(),
      "height edit succeeds");
    check((PropertyBinding(property(empty.properties(),
      "colour"), empty.context()).apply(PropertyValue.Text("#336699"))).isApplied(),
      "colour edit succeeds");
    check((PropertyBinding(property(empty.properties(),
      "finish"), empty.context()).apply(PropertyValue.Enum("machined-steel"))).isApplied(),
      "finish preset edit succeeds");
    check((PropertyBinding(property(empty.properties(),
      "metallic"), empty.context()).apply(PropertyValue.Float(0.7))).isApplied(),
      "metallic edit succeeds");
    check((PropertyBinding(property(empty.properties(),
      "depth"), empty.context()).apply(PropertyValue.Float(0.6))).isApplied(),
      "collision depth edit succeeds");
    check((PropertyBinding(property(empty.properties(),
      "dynamic"), empty.context()).apply(PropertyValue.Bool(true))).isApplied(),
      "dynamic collision mode edit succeeds");
    check((PropertyBinding(property(empty.properties(),
      "mass"), empty.context()).apply(PropertyValue.Float(4.0))).isApplied(),
      "collision mass edit succeeds");
    final visible = PropertyBinding(property(empty.properties(), "visible"), empty.context());
    check((visible.apply(PropertyValue.Bool(false))).isApplied(),
      "visibility edit succeeds through inspector binding");
    check(empty.pick(0.0, 0.0) == "scene", "hidden object disappears from viewport picking");

    check(empty.duplicateSelected(), "hidden object duplicates");
    final duplicateId = empty.selectedId;
    final duplicate = empty.object(duplicateId);
    check(duplicateId != originalId && duplicate != null && duplicate.label == "Hidden panel copy",
      "duplicate has a distinct stable ID and copied name");
    final duplicateState = empty.items()[1];
    check(!empty.info(duplicateId).visible() && tree.childKeyAt("scene",
      0) == originalId && tree.childKeyAt("scene", 1) == duplicateId,
      "hidden state and hierarchy order duplicate together");
    check(duplicateState.width == 2.4 && duplicateState.height == 0.8 && duplicateState.depth == 0.6
      && duplicateState.dynamicBody && duplicateState.mass == 4.0 && duplicateState.collisionEnabled
      && nearValue(duplicateState.red,
      0.2) && duplicateState.appearance != null && nearValue(duplicateState.appearance.metallic,
      0.7),
      "rendering and collision settings duplicate together");
    check(empty.deleteSelected(), "duplicate deletes");
    check(empty.object(duplicateId) == null && empty.selectedId == originalId,
      "delete removes selection and selects its neighbour");
    empty.document.undo();
    check(empty.object(duplicateId) != null && empty.selectedId == duplicateId,
      "undo restores duplicate identity and selection");
    empty.document.redo();
    check(empty.object(duplicateId) == null && empty.selectedId == originalId,
      "redo deletes the same stable identity");

    try {
      session.save(file);
      check(!empty.document.isDirty && !session.label().contains("*"), "save marks the action result clean");
      empty.document.undo();
      check(empty.object(duplicateId) != null && empty.document.isDirty,
        "undo across savepoint restores object and dirty state");
      empty.document.redo();
      check(empty.object(duplicateId) == null && !empty.document.isDirty, "redo returns exactly to saved state");
      session.open(file);
      check(session.scene.items().length == 1 && session.scene.items()[0].id == originalId,
        "reopen preserves surviving stable identity");
      check(session.scene.items()[0].label == "Hidden panel" && !session.scene.info(originalId).visible(),
        "reopen preserves rename and hidden state");
      final reopened = session.scene.items()[0];
      check(reopened.width == 2.4 && reopened.height == 0.8 && reopened.depth == 0.6
        && reopened.dynamicBody && reopened.mass == 4.0 && reopened.collisionEnabled && nearValue(reopened.blue,
        0.6) && reopened.appearance != null && reopened.appearance.finish == "machined-steel"
        && nearValue(reopened.appearance.metallic,
        0.7),
        "reopen preserves dimensions, finish, colour, and collision settings");
      check(!session.scene.document.isDirty && !session.scene.document.canUndo,
        "reopened document starts clean with fresh history");
    } catch (error:Exception) {
      session.dispose();
      if (std.fs.Files.metadata(file).isOk()) std.fs.Files.delete(file).unwrap();
      if (std.fs.Files.metadata(directory).isOk()) std.fs.Files.delete(directory).unwrap();
      throw error;
    }
    session.dispose();
    std.fs.Files.delete(file).unwrap();
    std.fs.Files.delete(directory).unwrap();
  }

  static inline function nearValue(actual:Float, expected:Float):Bool return Math.abs(actual - expected) < 0.00001;

  static function rectangleProperties():Void {
    final scene = EditorScene();
    defer scene.dispose();
    scene.select("box");
    final width = PropertyBinding(property(scene.properties(), "width"), scene.context());
    final height = PropertyBinding(property(scene.properties(), "height"), scene.context());
    final colour = PropertyBinding(property(scene.properties(), "colour"), scene.context());
    check(switch (width.apply(PropertyValue.Float(0.0))) {
      case PropertyEditResult.Rejected(_):
        true;
      default:
        false;
    }, "zero width is rejected");
    var notFinite = 0.0;
    notFinite = notFinite / notFinite;
    check(switch (height.apply(PropertyValue.Float(notFinite))) {
      case PropertyEditResult.Rejected(_):
        true;
      default:
        false;
    }, "non-finite height is rejected");
    check(switch (colour.apply(PropertyValue.Text("#12GG00"))) {
      case PropertyEditResult.Rejected(_):
        true;
      default:
        false;
    }, "invalid colour is rejected");
    check((width.apply(PropertyValue.Float(4.0))).isApplied(), "width updates");
    check((height.apply(PropertyValue.Float(0.5))).isApplied(), "height updates");
    check((colour.apply(PropertyValue.Text("#33CC66"))).isApplied(), "colour updates");
    check(scene.pick(0.3, 0.0) == "box", "expanded geometry updates picking bounds");
    check(scene.pick(-1.5, 0.4) == "scene", "reduced geometry removes stale picking bounds");
    final frameCamera = PerspectiveCamera();
    frameCamera.frame(-1.5, 0.0, 0.0, 4.0, 0.5, 0.2, 4.0 / 3.0);
    near(frameCamera.targetX, -1.5, "framing uses edited object center");
    var item = scene.items()[0];
    check(nearValue(item.red, 0.2) && nearValue(item.green, 0.8) && nearValue(item.blue, 0.4),
      "edited colour updates scene material state");
    scene.document.undo();
    item = scene.items()[0];
    check(nearValue(item.red, 0.22) && nearValue(item.green, 0.52) && nearValue(item.blue, 0.85),
      "colour undo restores exact source channels");
    scene.document.undo();
    item = scene.items()[0];
    check(item.height == 1.2, "height undo restores geometry");
    scene.document.undo();
    item = scene.items()[0];
    check(item.width == 1.6 && scene.pick(0.3, 0.0) == "scene", "width undo restores geometry and picking");
    scene.document.redo();
    scene.document.redo();
    scene.document.redo();
    item = scene.items()[0];
    check(item.width == 4.0 && item.height == 0.5 && nearValue(item.green, 0.8),
      "redo restores dimensions and colour");
    final nudgeHistory = scene.document.history.undoCount;
    check(scene.nudgeSelected(0.1, 0.0), "arrow-sized nudge applies");
    check(scene.nudgeSelected(0.0, 1.0), "Shift-sized nudge applies");
    near(scene.info("box").localTransform().element(12), -1.4, "small nudge uses 0.1 m step");
    near(scene.info("box").localTransform().element(13), 1.0, "large nudge uses 1 m step");
    check(scene.document.history.undoCount == nudgeHistory + 2, "each nudge is one undo operation");
    scene.document.undo();
    near(scene.info("box").localTransform().element(13), 0.0, "large nudge undo is independent");
    scene.document.undo();
    near(scene.info("box").localTransform().element(12), -1.5, "small nudge undo is independent");
  }

  static function sensorConfiguration():Void {
    final urdfSensors = SensorConfiguration();
    final urdfLink = urdfSensors.model.addLink(Link("Unbounded URDF joint link", "link/unbounded"));
    final urdfJoint = urdfSensors.model.addJoint(Joint("unbounded",
      JointType.Revolute,
      urdfSensors.model.links[0],
      urdfLink,
      "joint/unbounded"));
    urdfJoint.limits = JointLimits(-1.0, 1.0, null, 5.0, 0.7);
    urdfJoint.mechanicalLimits = JointLimits(-1.2, 1.2, 2.0, 8.0, 1.2);
    urdfJoint.mechanicalLimits.overtravel = 0.1;
    final urdfRestored =
      SensorConfiguration(CanonicalJson.fromJson(CanonicalJson.toJsonValue(urdfSensors.records())));
    final restoredLimits = urdfRestored.model.joints[0].limits;
    final restoredMechanical = urdfRestored.model.joints[0].mechanicalLimits;
    check(restoredLimits.velocity == null
      && restoredLimits.maxAcceleration == 0.7 && restoredMechanical != null && restoredMechanical.velocity == 2.0
      && restoredMechanical.maxAcceleration == 1.2 && restoredMechanical.overtravel == 0.1,
      "sensor document preserves nullable URDF limits and mechanical ceilings");
    urdfRestored.dispose();
    urdfSensors.dispose();
    final authored = SensorConfiguration();
    final base = authored.model.links[0];
    final left = authored.model.addLink(Link("Left wheel", "link/left"));
    final right = authored.model.addLink(Link("Right wheel", "link/right"));
    final mast = authored.model.addLink(Link("Mast", "link/mast"));
    final carriage = authored.model.addLink(Link("Carriage", "link/carriage"));
    final forksLink = authored.model.addLink(Link("Forks", "link/forks"));
    final configuredLidar:materia.robot.model.Sensor = Present.of(authored.selected());
    configuredLidar.startAngleRadians = -Math.PI * 0.5;
    configuredLidar.fieldOfViewRadians = Math.PI;
    function addJoint(id:String, name:String, type:JointType, child:Link, lower:Float, upper:Float):Void {
      final joint = Joint(name, type, base, child, id);
      // Wheels turn about the base's lateral axis.
      if (type == JointType.Continuous) joint.axis = [0.0, 1.0, 0.0];
      joint.limits = JointLimits(lower, upper, 20.0, 100.0);
      authored.model.addJoint(joint);
    }
    addJoint("joint/left", "left wheel joint", JointType.Continuous, left, -100.0, 100.0);
    addJoint("joint/right", "right wheel joint", JointType.Continuous, right, -100.0, 100.0);
    addJoint("joint/lift", "mast lift", JointType.Prismatic, mast, 0.0, 2.0);
    addJoint("joint/tilt", "fork tilt", JointType.Revolute, carriage, -0.5, 0.5);
    addJoint("joint/spread", "fork spread", JointType.Prismatic, forksLink, 0.0, 0.8);
    authored.profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left",
      "joint/right", 0.1, 0.5),
      1.0,
      1.5,
      0.8,
      1.0,
      2.0,
      1.0);
    authored.profile.forkMechanism = RobotForkConfiguration("joint/lift",
      1000.0,
      600.0,
      1.8,
      "joint/tilt",
      "joint/spread");
    final reopenedAuthored =
      SensorConfiguration(CanonicalJson.fromJson(CanonicalJson.toJsonValue(authored.records())));
    final reopenedMobile:Null<RobotMobileConfiguration> = reopenedAuthored.profile.mobileBase;
    final reopenedForks:Null<RobotForkConfiguration> = reopenedAuthored.profile.forkMechanism;
    check(reopenedMobile != null && reopenedForks != null && reopenedAuthored.diagnostics().length == 0,
      "Materia robot records preserve and validate authored mechanism roles");
    final reopenedLidar:materia.robot.model.Sensor = Present.of(reopenedAuthored.selected());
    check(reopenedLidar.startAngleRadians == -Math.PI * 0.5 && reopenedLidar.fieldOfViewRadians == Math.PI,
      "sensor records preserve LiDAR angular coverage");
    final mobileConfig:RobotMobileConfiguration = Present.of(reopenedMobile);
    final forkConfig:RobotForkConfiguration = Present.of(reopenedForks);
    check(switch mobileConfig.drive {
      case Differential(leftId, rightId, radius, track):
        leftId == "joint/left" && rightId == "joint/right" && radius == 0.1 && track == 0.5;
      case _:
        false;
    }
      && forkConfig.liftJointId == "joint/lift" && forkConfig.tiltJointId == "joint/tilt"
      && forkConfig.spreadJointId == "joint/spread", "save and reopen retain drive geometry and named fork axes");
    authored.profile.forkMechanism = null;
    authored.profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Ackermann("joint/tilt",
      "joint/left", 1.2, 0.1, 0.5),
      1.0,
      1.5);
    final reopenedAckermann =
      SensorConfiguration(CanonicalJson.fromJson(CanonicalJson.toJsonValue(authored.records())));
    final ackermannConfig:RobotMobileConfiguration = Present.of(reopenedAckermann.profile.mobileBase);
    check(switch ackermannConfig.drive {
      case Ackermann(steeringId, wheelId, wheelBase, radius, angle):
        steeringId == "joint/tilt" && wheelId == "joint/left" && wheelBase == 1.2 && radius == 0.1
          && angle == 0.5;
      case _:
        false;
    }, "save and reopen retain Ackermann steering roles and dimensions");
    authored.profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Holonomic([
      "joint/left",
      "joint/right",
      "joint/tilt"
    ], 0.1, 0.3),
      1.0,
      1.5);
    final reopenedHolonomic =
      SensorConfiguration(CanonicalJson.fromJson(CanonicalJson.toJsonValue(authored.records())));
    final holonomicConfig:RobotMobileConfiguration = Present.of(reopenedHolonomic.profile.mobileBase);
    check(switch holonomicConfig.drive {
      case Holonomic(ids, radius, baseRadius):
        ids.length == 3 && ids[0] == "joint/left"
          && ids[1] == "joint/right" && ids[2] == "joint/tilt" && radius == 0.1 && baseRadius == 0.3;
      case _:
        false;
    }, "save and reopen retain holonomic wheel roles and dimensions");
    reopenedHolonomic.dispose();
    reopenedAckermann.dispose();
    reopenedAuthored.dispose();
    authored.dispose();

    final historySensors = SensorConfiguration();
    historySensors.add("imu");
    historySensors.selectRobot("robot/history-b");
    final secondCount = historySensors.model.sensors.length;
    check(historySensors.document.undo()
      && historySensors.robotId == "materia/robot" && historySensors.model.sensors.length == 2,
      "undo removes a newly added robot configuration from shared history");
    check(historySensors.document.redo()
      && historySensors.robotId == "robot/history-b" && historySensors.model.sensors.length == secondCount,
      "redo restores the new robot configuration and its selection");
    historySensors.selectRobot("materia/robot");
    check(historySensors.document.undo()
      && historySensors.robotId == "materia/robot" && historySensors.model.sensors.length == 2,
      "undo after switching robots removes its creation while preserving the active robot");
    check(historySensors.document.undo() && historySensors.model.sensors.length == 1,
      "cross-robot undo removes the sensor from its owning model");
    check(historySensors.document.redo() && historySensors.model.sensors.length == 2,
      "cross-robot redo restores the sensor to its owning model");
    check(historySensors.document.redo()
      && historySensors.robotId == "robot/history-b" && historySensors.model.sensors.length == secondCount,
      "cross-robot redo restores the new robot configuration");
    historySensors.dispose();

    final sensors = SensorConfiguration();
    check(sensors.model.sensors.length == 1 && sensors.model.sensors[sensors.selectedIndex].kind == "lidar",
      "sensor panel starts with an editable LiDAR");
    final selectionRevision = sensors.document.revision;
    check(sensors.selectRobot("robot/selected") && sensors.robotId == "robot/selected",
      "sensor configuration selects an explicit robot target");
    check(sensors.document.revision == selectionRevision + 1,
      "creating a robot configuration creates one shared history entry");
    sensors.selectRobot("materia/robot");
    final properties = sensors.properties();
    final raysProperty = [for (property in properties) if (property.id.endsWith(":rays")) property][0];
    final rays = PropertyBinding(raysProperty, sensors.context());
    check(switch rays.apply(PropertyValue.Int(361)) {
      case PropertyEditResult.Rejected(_):
        true;
      default:
        false;
    }, "sensor UI rejects ray counts above runtime capacity");
    check((rays.apply(PropertyValue.Int(32))).isApplied(), "sensor UI edits LiDAR resolution");
    check(sensors.model.sensors[sensors.selectedIndex].rayCount == 32, "sensor model receives property edit");
    sensors.add("imu");
    check(sensors.model.sensors.length == 2 && sensors.model.sensors[sensors.selectedIndex].kind == "imu",
      "sensor UI adds and selects an IMU");
    check(sensors.properties().length == 14, "IMU hides LiDAR-only range and ray fields");
    check(sensors.removeSelected() && sensors.model.sensors.length == 1, "sensor UI removes the selected sensor");
    check(sensors.document.undo() && sensors.model.sensors.length == 2,
      "sensor add/remove operations participate in undo");
    final camera = sensors.add("camera");
    camera.updateRate = 30.0;
    final cameraMount = sensors.model.addFrame(Frame("Front camera mount",
      sensors.model.links[0],
      "front-camera-mount"));
    cameraMount.position = [0.4, 0.0, 1.1];
    camera.frame = cameraMount;
    check(sensors.model.sensors.length == 3 && camera.kind == "camera" && sensors.diagnostics().length == 0,
      "sensor editor adds a mounted camera");
    final cameraScene = EditorScene();
    final cameraRestored = SensorConfiguration(SceneCodec.decodeSensors(SceneCodec.encode(cameraScene, sensors)));
    final restoredCamera = cameraRestored.model.sensors[2];
    check(restoredCamera.kind == "camera" && restoredCamera.updateRate == 30.0 && restoredCamera.frame != null
      && restoredCamera.frame.id == "front-camera-mount" && restoredCamera.frame.position[2] == 1.1,
      "scene JSON preserves camera rate and mount");
    cameraRestored.dispose();
    cameraScene.dispose();
    check(sensors.removeSelected() && sensors.model.sensors.length == 2,
      "sensor editor removes its selected camera");
    check(sensors.document.undo() && sensors.model.sensors.length == 3,
      "camera add and remove participate in undo");
    check(sensors.diagnostics().length == 0, "sensor UI produces a runtime-valid model");
    var scene = EditorScene();
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    check(simulation.rebuild(sensors, scene), "valid sensor edits build a shared simulation: " + simulation.error);
    check(!simulation.pending(sensors, scene), "successful rebuild clears sensor and environment pending state");
    scene.select("tower");
    check(!simulation.pending(sensors, scene), "selection-only changes do not dirty simulation state");
    scene.setPosition("tower", 0, 2.0);
    check(simulation.pending(sensors, scene), "scene-only geometry edits require a rebuild");
    final appliedRevision = simulation.appliedRevision;
    sensors.model.sensors[0].rayCount = 0;
    check(!simulation.rebuild(sensors, scene) && simulation.appliedRevision == appliedRevision,
      "failed sensor rebuild preserves the running configuration");
    check(simulation.pending(sensors, scene), "failed replacement retains pending environment state");
    sensors.model.sensors[0].rayCount = 8;
    simulation.start();
    check(simulation.rebuild(sensors, scene) && simulation.isRunning(),
      "rebuilding a running simulation preserves realtime state");
    simulation.stop();
    final replacement = EditorScene(scene.records());
    scene.dispose();
    scene = replacement;
    check(simulation.pending(sensors, scene),
      "replacing a document with equivalent geometry still requires a rebuild");
    check(simulation.rebuild(sensors, scene), "replacement scene rebuild succeeds");
    simulation.step();
    final observation = simulation.snapshot().robot("materia/robot");
    check(observation != null && Present.of(world.robot("materia/robot")).streams().latestFrames().length > 0,
      "applied sensor configuration produces simulated measurements");
    simulation.dispose();
    world.close();
    scene.dispose();
    sensors.dispose();

    final lifecycleSession = ProjectDocumentSession();
    final lifecycleWorld = RobotWorld();
    final lifecycleSimulation = ApplicationSimulation(lifecycleWorld,
      plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    final lifecycleRemote = ReplayRobot("remote/lifecycle", RobotRecording());
    lifecycleWorld.attach(lifecycleRemote);
    check(lifecycleSimulation.rebuild(SensorConfiguration.of(lifecycleSession), lifecycleSession.scene),
      "lifecycle fixture builds a simulation");
    lifecycleSession.beforeReplace = lifecycleSimulation.clear;
    lifecycleSession.newDocument();
    check(lifecycleSimulation.simulatedRobotIds().length == 0 && !lifecycleSimulation.isRunning()
      && lifecycleWorld.robot("materia/robot") == null
      && lifecycleWorld.robot("remote/lifecycle") == lifecycleRemote,
      "new document stops owned physics while preserving remote adapters");
    lifecycleSimulation.dispose();
    lifecycleWorld.close();
    lifecycleSession.dispose();
  }

  static function sensorWorkflow():Void {
    // Exercises the serialized multi-robot configuration boundary.
    final directory = "build/sensor-workflow-" + std.random.Random.fromEntropy().int(100000000);
    std.fs.Files.createDirectory(directory).unwrap();
    final documentPath = directory + "/robot.materia.json";
    final recordingPath = directory + "/robot.mcap";
    final session = ProjectDocumentSession();
    final rate = PropertyBinding(property(SensorConfiguration.of(session).properties(), "rate"),
      SensorConfiguration.of(session).context());
    final mountXProperty =
      [for (property in SensorConfiguration.of(session).properties()) if (property.id.endsWith(":position-x"))
      property][0];
    final mountX = PropertyBinding(mountXProperty, SensorConfiguration.of(session).context());
    check((rate.apply(PropertyValue.Float(20.0))).isApplied(),
      "sensor workflow edits acquisition rate");
    check((mountX.apply(PropertyValue.Float(0.25))).isApplied(),
      "sensor workflow edits mount position");
    check(SensorConfiguration.of(session).selectRobot("materia/robot-b"), "sensor workflow adds a second robot target");
    PropertyBinding(property(SensorConfiguration.of(session).properties(),
      "rate"), SensorConfiguration.of(session).context()).apply(PropertyValue.Float(10.0));
    final arm = SensorConfiguration.of(session).model.addLink(Link("Arm", "arm"));
    // The COM shares the X-axis joint's Y coordinate below, so gravity does
    // not mask the commanded arm motion with a static torque around that axis.
    arm.mass = 2.5;
    arm.centerOfMass = [0.1, 0.1, 0.3];
    arm.inertiaTensor = [2.0, 0.0, 0.0, 0.0, 3.0, 0.0, 0.0, 0.0, 4.0];
    arm.visualGeometry = "geometry/arm-visual";
    arm.collisionGeometry = "geometry/arm-collision";
    final joint = Joint("Arm joint", JointType.Revolute, SensorConfiguration.of(session).model.links[0], arm,
      "joint/arm");
    joint.limits.lower = -1.0;
    joint.limits.upper = 1.0;
    joint.limits.velocity = 2.0;
    joint.limits.effort = 3.0;
    joint.parentFramePosition = [0.25, 0.0, 0.0];
    joint.childFramePosition = [0.0, 0.1, 0.0];
    joint.axis = [1.0, 0.0, 0.0];
    SensorConfiguration.of(session).model.addJoint(joint);
    final armMount = SensorConfiguration.of(session).model.addFrame(Frame("Arm LiDAR mount", arm, "arm/lidar"));
    armMount.position = [0.4, 0.0, 0.0];
    SensorConfiguration.of(session).model.sensors[0].frame = armMount;
    check(SensorConfiguration.of(session).setRobotPose("materia/robot-b", [0.0, 3.0, 0.0], [0.0, 0.0, 0.0, 1.0]),
      "sensor workflow stores an explicit robot pose");
    check(session.isDirty(), "sensor edits dirty the application document");
    session.save(documentPath);
    session.open(documentPath);
    check(SensorConfiguration.of(session).configuredRobotIds().length == 2, "two robot configurations survive reload");
    check(SensorConfiguration.of(session).model.sensors[0].updateRate == 10.0,
      "selected second robot retains its independent sensor rate");
    check(SensorConfiguration.of(session).model.joints.length == 1, "joint topology survives reload");
    final restoredJoint = SensorConfiguration.of(session).model.joints[0];
    check(restoredJoint.id == "joint/arm" && restoredJoint.parent.id == "base"
      && restoredJoint.child.id == "arm" && restoredJoint.limits.lower == -1.0
      && restoredJoint.limits.upper == 1.0
      && restoredJoint.limits.effort == 3.0
      && SensorConfiguration.of(session).robotPosition("materia/robot-b")[1] == 3.0
      && SensorConfiguration.of(session).robotPosition("materia/robot")[1] == 0.0,
      "joint topology, effort limits, and robot pose survive reload");
    check(SensorConfiguration.of(session).model.links[1].mass == 2.5
      && SensorConfiguration.of(session).model.links[1].centerOfMass[1] == 0.1
      && SensorConfiguration.of(session).model.links[1].centerOfMass[2] == 0.3
      && SensorConfiguration.of(session).model.links[1].inertiaTensor[8] == 4.0
      && SensorConfiguration.of(session).model.links[1].visualGeometry == "geometry/arm-visual"
      && SensorConfiguration.of(session).model.links[1].collisionGeometry == "geometry/arm-collision"
      && restoredJoint.parentFramePosition[0] == 0.25
      && restoredJoint.childFramePosition[1] == 0.1 && restoredJoint.axis[0] == 1.0,
      "RobotModel v2 physical properties, geometry references, joint frames, and axis survive reload");
    final compiled = RobotRuntimeCompiler.compile(SensorConfiguration.of(session).model,
      materia.robot.profile.RobotProfile());
    check(compiled.links.length == 2 && compiled.links[1].mass == 2.5
      && compiled.joints[0].axis[0] == 1.0 && Present.of(compiled.identity).visualGeometry(1) == "geometry/arm-visual"
      && Present.of(compiled.identity).collisionGeometry(1) == "geometry/arm-collision",
      "runtime compiler lowers physical properties and retains geometry asset references");
    final emptyLegacyFrames:Array<std.json.JsonValue> = [];
    final emptyLegacySensors:Array<std.json.JsonValue> = [];
    final legacyLinks = [{id: "base", name: "Base"}, {id: "arm", name: "Arm"}];
    final legacyJoints = [{
      id: "joint/arm",
      name: "Arm joint",
      type: "revolute",
      parentId: "base",
      childId: "arm",
      limits: {lower: -1.0, upper: 1.0, velocity: 2.0, effort: 3.0},
      drive: std.json.JsonValue.Null
    }];
    final legacyRecord = {
      robotId: "legacy/robot",
      name: "Legacy robot",
      links: legacyLinks,
      joints: legacyJoints,
      frames: emptyLegacyFrames,
      sensors: emptyLegacySensors
    };
    var legacyRejected = false;
    try SensorConfiguration(legacyRecord) catch (error:Exception) legacyRejected = '$error'
      == "Unsupported robot authoring schema version";
    check(legacyRejected, "the robot authoring record rejects older unversioned formats");
    SensorConfiguration.of(session).selectRobot("materia/robot");
    final restoredFrame = SensorConfiguration.of(session).model.sensors[0].frame;
    check(restoredFrame != null && SensorConfiguration.of(session).model.sensors[0].updateRate == 20.0
      && restoredFrame.position[0] == 0.25,
      "sensor settings survive document save and reload");
    session.scene.setVisible("tower", false);
    final hiddenObstacle = [for (item in session.scene.records()) if (item.id == "tower") item][0];
    check(!hiddenObstacle.visible && hiddenObstacle.collisionEnabled && hiddenObstacle.depth == 0.2,
      "render visibility is independent from persisted collision geometry");
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    final monitor = ReplayRobot("monitor/remote", RobotRecording());
    world.attach(monitor);
    check(simulation.rebuild(SensorConfiguration.of(session), session.scene),
      "reloaded robots build one shared simulation");
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.pending(SensorConfiguration.of(session), session.scene),
      "backend selection requires an explicit rebuild");
    simulation.setBackend(ApplicationSimulation.DETERMINISTIC);
    check(world.robot("monitor/remote") == monitor, "shared rebuild leaves unrelated remote adapters attached");
    final appliedRevision = simulation.appliedRevision;
    SensorConfiguration.of(session).selectRobot("remote/readonly");
    world.attach(ReplayRobot("remote/readonly", RobotRecording()));
    SensorConfiguration.of(session).setReadOnlyRobots(["remote/readonly", "monitor/remote"]);
    check(!SensorConfiguration.of(session).isEditable() && SensorConfiguration.of(session).properties().length == 0,
      "remote robot sensor targets are read-only");
    check(!simulation.rebuild(SensorConfiguration.of(session),
      session.scene) && simulation.appliedRevision == appliedRevision && world.robot("materia/robot") != null,
      "remote target rejection preserves active simulated robots");
    check(SensorConfiguration.of(session).removeRobotConfiguration("remote/readonly"),
      "unsupported remote configuration can be removed without touching the live world");
    final remote = world.detach("remote/readonly");
    remote?.close();
    SensorConfiguration.of(session).selectRobot("materia/robot");
    SensorConfiguration.of(session).setReadOnlyRobots(["remote/readonly", "monitor/remote"]);
    session.scene.setPosition("tower", 1, 0.5);
    simulation.start();
    check(simulation.rebuild(SensorConfiguration.of(session),
      session.scene) && simulation.isRunning() && world.robot("monitor/remote") == monitor,
      "running scene rebuild preserves unrelated remote adapters");
    simulation.stop();
    for (_ in 0...9) simulation.step();
    final observation = simulation.snapshot();
    check(observation.robotIds().length == 3,
      "shared world publishes two simulated robots and its unchanged remote adapter");
    final firstRobot = observation.robot("materia/robot");
    if (firstRobot == null) throw "Shared simulation lost the first robot";
    var sawObstacle = false;
    for (frame in Present.of(world.robot("materia/robot")).streams().latestFrames()) {
      if (frame.kind
        == "lidar") {
        for (value in frame.values.toArray()) {
          if (value
            < SensorConfiguration.of(session).model.sensors[0].maxRange) {
            sawObstacle = true;
          }
        }
      }
    }
    check(sawObstacle, "LiDAR observes geometry populated from the Materia scene");
    final visual = simulation.visualState();
    check(visual.length == 2 && visual[1].position[1] == 3.0 && visual[0].sensors.length > 0,
      "runtime visualization exposes robot poses and sensor mounts without editing the document");
    check(visual[1].links.length == 2 && visual[1].sensors[0].linkId == "arm",
      "articulated visualization exposes the link owning each sensor mount");
    final presentation = simulation.capturePresentationSnapshot();
    check(presentation.revision > 0 && presentation.robots.length == 2 && presentation.environment.length > 0,
      "one application presentation snapshot combines a physics revision with robot visuals");
    final writer = McapRobotRecording(recordingPath);
    for (robotId in observation.robotIds()) {
      final robot = observation.robot(robotId);
      if (robot == null) throw "Shared simulation snapshot lost a robot";
      for (frame in Present.of(world.robot(robotId)).streams().latestFrames()) writer.recordSensor(robotId, frame);
    }
    writer.close();
    final loaded = McapRecordingReader.load(recordingPath);
    final recordedRobots = Map<String, Bool>();
    for (entry in loaded.entries) recordedRobots.set(entry.robotId, true);
    check(recordedRobots.exists("materia/robot") && recordedRobots.exists("materia/robot-b"),
      "recording retains observations for both simulated robots");
    final replay = ReplayRobot("materia/robot", loaded);
    final replayed = replay.streams().latestFrames();
    check(replayed.length > 0 && replayed[0].sensorId == SensorConfiguration.of(session).model.sensors[0].id,
      "record/replay preserves configured sensor identity");
    check(replayed[0].mountPosition.get(0) == 0.25 && replayed[0].values.length > 0,
      "record/replay preserves sensor mount and measurements");
    replay.close();
    simulation.dispose();
    world.close();

    session.scene.setPositionXY("tower", 1.0, 3.0);
    session.scene.select("tower");
    check((PropertyBinding(property(session.scene.properties(),
      "dynamic"), session.scene.context()).apply(PropertyValue.Bool(true))).isApplied(),
      "physics regression makes the observed obstacle dynamic");

    final mujocoWorld = RobotWorld();
    final mujocoSimulation = ApplicationSimulation(mujocoWorld, ApplicationSimulation.MUJOCO,
      plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    check(mujocoSimulation.rebuild(SensorConfiguration.of(session), session.scene),
      "MuJoCo-enabled tests require the MuJoCo backend to execute");
    mujocoSimulation.step();
    var mujocoObservation = mujocoSimulation.snapshot();
    final initialObjects = mujocoSimulation.environmentVisualState();
    final initialVisual = mujocoSimulation.visualState()[1];
    final initialArm = [for (link in initialVisual.links) if (link.id == "arm") link][0];
    final initialObstacleZ = [for (object in initialObjects) if (object.id == "tower") object.position[2]][0];
    final mountedRobot = mujocoObservation.robot("materia/robot-b");
    if (mountedRobot == null) throw "MuJoCo world lost the articulated robot";
    final mountedLidar = Present.of(mujocoWorld.robot("materia/robot-b")).streams().latestFrames()[0];
    var initialHit = false;
    for (value in mountedLidar.values.toArray()) {
      if (value < 10.0) initialHit = true;
    }
    check(mountedLidar.linkId == "arm" && initialHit,
      "joint-mounted LiDAR observes the dynamic obstacle in MuJoCo");
    mujocoWorld.submit("materia/robot-b", RobotCommand.JointTargets([JointTarget.position(0, 0.6)], null));
    for (_ in 0...8) mujocoSimulation.step();
    mujocoObservation = mujocoSimulation.snapshot();
    final mujocoRobot = mujocoObservation.robot("materia/robot");
    if (mujocoRobot == null) throw "MuJoCo world lost the configured robot";
    final mujocoFrames = Present.of(mujocoWorld.robot("materia/robot")).streams().latestFrames();
    check(Present.of(mujocoWorld.robot("materia/robot")).streams().latestFrames().length > 0
      && mujocoSimulation.visualState().length == 2,
      "MuJoCo backend publishes the same observable multi-robot contract");
    final movedVisual = mujocoSimulation.visualState()[1];
    final movedArm = [for (link in movedVisual.links) if (link.id == "arm") link][0];
    final movedObstacleZ = [for (object in mujocoSimulation.environmentVisualState()) if (object.id
      == "tower") object.position[2]][0];
    final movedMounted = mujocoObservation.robot("materia/robot-b");
    if (movedMounted == null) throw "MuJoCo world lost the moving articulated robot";
    var armMoved = false;
    for (index in 0...4) {
      if (Math.abs(movedArm.rotation[index] - initialArm.rotation[index]) > 0.00001) {
        armMoved =
          true;
      }
    }
    check(movedObstacleZ < initialObstacleZ,
      'runtime overlay follows falling obstacle (Z: $initialObstacleZ -> $movedObstacleZ)');
    check(movedMounted.positions.get(0) > mountedRobot.positions.get(0) + 0.00001,
      'position command moves the arm joint (${mountedRobot.positions.get(0)} -> '
      + '${movedMounted.positions.get(0)}, effort: ${movedMounted.efforts.get(0)})');
    check(armMoved,
      'runtime overlay follows commanded arm (rotation: ${initialArm.rotation} -> '
      + '${movedArm.rotation}; joint position: ${movedMounted.positions.get(0)}, '
      + 'effort: ${movedMounted.efforts.get(0)}, safety: ${movedMounted.safety})');
    final resetPosition = [0.4, 3.0, 0.6];
    final resetRotation = [0.0, Math.sin(0.2), 0.0, Math.cos(0.2)];
    check(SensorConfiguration.of(session).setRobotPose("materia/robot-b", resetPosition, resetRotation),
      "sensor workflow stores a 3D robot pose");
    session.save(documentPath);
    session.open(documentPath);
    check(mujocoSimulation.rebuild(SensorConfiguration.of(session), session.scene),
      "MuJoCo rebuild applies the persisted 3D robot pose");
    check(mujocoSimulation.reset(), "MuJoCo simulation resets through the shared lifecycle");
    final resetRobot = mujocoSimulation.visualState()[1];
    final persistedPosition = SensorConfiguration.of(session).robotPosition("materia/robot-b");
    final persistedRotation = SensorConfiguration.of(session).robotRotation("materia/robot-b");
    for (axis in 0...3) {
      check(Math.abs(resetRobot.position[axis] - persistedPosition[axis]) < 0.00001,
        'MuJoCo reset restores persisted robot position axis $axis');
    }
    for (axis in 0...4) {
      check(Math.abs(resetRobot.rotation[axis] - persistedRotation[axis]) < 0.00001,
        'MuJoCo reset restores persisted robot rotation axis $axis');
    }
    check(Math.abs([for (object in mujocoSimulation.environmentVisualState()) if (object.id
      == "tower") object.position[2]][0] - 0.1) < 0.00001,
      "MuJoCo reset restores the moving obstacle pose");
    final mujocoPath = recordingPath + ".mujoco";
    final mujocoWriter = McapRobotRecording(mujocoPath);
    for (frame in mujocoFrames) mujocoWriter.recordSensor("materia/robot", frame);
    mujocoWriter.close();
    final mujocoReplay = ReplayRobot("materia/robot", McapRecordingReader.load(mujocoPath));
    check(mujocoReplay.streams().latestFrames().length > 0, "MuJoCo observations survive MCAP replay");
    mujocoReplay.close();
    std.fs.Files.delete(mujocoPath).unwrap();
    final mujocoStatus = mujocoPath + ".incomplete.status";
    if (std.fs.Files.metadata(mujocoStatus).isOk()) std.fs.Files.delete(mujocoStatus).unwrap();
    mujocoSimulation.dispose();
    mujocoWorld.close();
    session.dispose();
    std.fs.Files.delete(recordingPath).unwrap();
    final statusPath = recordingPath + ".incomplete.status";
    if (std.fs.Files.metadata(statusPath).isOk()) std.fs.Files.delete(statusPath).unwrap();
  }

  static function renderingParity():Void {
    final scene = EditorScene();
    defer scene.dispose();
    var view = scene.configureRenderView(SceneView(), Transform.identity());
    check(view.selectionOverrideCount() == 1, "perspective view highlights the shared scene selection");
    view = scene.configureRenderView(SceneView(), Transform.identity(), null, "tower");
    check(view.hoverOverrideCount() == 1, "perspective view presents the hovered object");
    scene.select("scene");
    view = scene.configureRenderView(SceneView(), Transform.identity());
    check(view.selectionOverrideCount() == 0, "perspective view clears highlighting with the shared selection");
    check(view.hoverOverrideCount() == 0, "perspective view clears the hover presentation");
    scene.select("tower");
    scene.setVisible("tower", false);
    check(!scene.info("tower").visible(), "perspective snapshot observes shared visibility");
    final tower = scene.items()[1];
    check(nearValue(tower.red, 0.92) && nearValue(tower.green, 0.48) && nearValue(tower.blue, 0.22),
      "perspective snapshot retains shared object colour");
  }

  /** What the paint cache compares to decide a node draws again: the node and its paint revision. */
  static function paintState(node:haxeon.ui.core.RenderNode):PaintMark
    return PaintMark(node);

  /** The docked perspective viewport's image, which paints the scene. */
  static function viewportPaintNode(root:haxeon.ui.core.RenderNode):haxeon.ui.core.RenderNode {
    final found = UiQuery.find(root, "Scene perspective GPU view", AccessibilityRole.Image);
    if (found == null) throw "Docked viewport paint node is missing";
    return found;
  }

  /**
   * The editor chrome as a user reads it. The top bar is followed through its simulation state chip and its Save
   * button, the status bar through its runtime text: a bar whose body does not run again keeps the very nodes it
   * showed, and one that shows another state shows it in another node.
   */
  static function chromeRetention(app:EditorApp, frame:LayoutFrame):Void {
    // Force full submissions, as a live simulation does, rather than testing the outer submit cache.
    function submit():haxeon.ui.core.RenderNode {
      app.updatePresentation(0.0);
      return app.ui.submit(app.view(), frame);
    }
    function stateChip(root:haxeon.ui.core.RenderNode):haxeon.ui.core.RenderNode
      return UiQuery.require(root, app.simulationStateLabel(), AccessibilityRole.Text);
    function statusText(root:haxeon.ui.core.RenderNode):haxeon.ui.core.RenderNode
      return UiQuery.require(root, app.statusRuntimeLabel(), AccessibilityRole.Text);
    // The file bar's Save, not the document dialog's: the one in the row of the "More editor actions" menu.
    function save(root:haxeon.ui.core.RenderNode):haxeon.ui.core.RenderNode {
      final more = UiQuery.require(root, "More editor actions", AccessibilityRole.Button);
      final found = UiQuery.near(more, AccessibilityRole.Button, "Save");
      if (found == null) throw "The toolbar has no Save button";
      return found;
    }
    // A transport button, next to the state chip: the Sensors pane has buttons of the same names.
    function transport(root:haxeon.ui.core.RenderNode, label:String):haxeon.ui.core.RenderNode {
      final found = UiQuery.near(stateChip(root), AccessibilityRole.Button, label);
      if (found == null) throw "The transport has no " + label + " button";
      return found;
    }
    app.scene.createRectangle();
    check(ApplicationSimulation.of(app).rebuild(SensorConfiguration.of(app.session), app.scene,
      Present.of(app.session.extensions.get(SimulationHostServices.PROJECT))),
      "chrome test builds a shared simulation: " + ApplicationSimulation.of(app).error);
    var root = submit();
    var top = stateChip(root);
    var saveButton = save(root);
    var status = statusText(root);
    ApplicationSimulation.of(app).step();
    root = submit();
    check(stateChip(root) == top && save(root) == saveButton && statusText(root) == status,
      "new simulation poses retain unchanged top and status render subtrees");

    ApplicationSimulation.of(app).start();
    root = submit();
    check(stateChip(root) != top && statusText(root) != status,
      "starting simulation refreshes transport and status");
    check(!transport(root, "Step").enabled && transport(root, "Pause").enabled,
      "running transport shows Pause and disables Step");
    top = stateChip(root);
    saveButton = save(root);
    status = statusText(root);
    root = submit();
    check(stateChip(root) == top && save(root) == saveButton && statusText(root) == status,
      "unchanged running state retains both chrome subtrees");
    ApplicationSimulation.of(app).stop();
    root = submit();
    check(transport(root, "Step").enabled && transport(root, "Play").enabled,
      "pausing refreshes transport availability without a registry refresh");

    top = stateChip(root);
    status = statusText(root);
    ApplicationSimulation.of(app)
      .setTimestep(ApplicationSimulation.of(app).timestep * 2.0);
    root = submit();
    check(app.simulationStateLabel().contains("rebuild pending") && stateChip(root) != top
      && app.statusRuntimeLabel().contains("Rebuild pending") && statusText(root) != status,
      "pending simulation configuration refreshes both state labels");
    ApplicationSimulation.of(app).error = "Chrome test failure";
    root = submit();
    final error = UiQuery.find(root, "Simulation error: Chrome test failure", AccessibilityRole.Text);
    check(error != null && UiQuery.visible(error), "simulation errors refresh status text and color");
    ApplicationSimulation.of(app).error = null;

    // A document confirmation must also block commands inside retained chrome.
    app.documents.requestNew();
    root = submit();
    check(app.documents.blocked() && !save(root).enabled,
      "document confirmation refreshes retained command enabled states");
    app.documents.resolve("cancel");
    root = submit();
    check(save(root).enabled, "dismissing confirmation restores command availability");
    ApplicationSimulation.of(app).clear();
  }

  static function dockedNavigationInput():Void {
    TestEventRuntime.withEvents(events -> dockedNavigationInputWithEvents(events));
  }

  static function dockedNavigationInputWithEvents(events:EventPump):Void {
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    final directory = "build/navigation-input-test-" + '${std.time.Clock.unixTime().toInt()}';
    std.fs.Files.createDirectory(directory).unwrap();
    final app = EditorApp(fonts, directory + "/workspace.json");
    var requests = 0;
    final host = UiHostContext.detached(fonts, events, () -> requests++);
    final viewport = EditorPerspectiveViewport("scene-perspective", app.scene, host);
    app.setPerspectiveViewport(viewport);
    app.workspace.activate("perspective");
    final frame = LayoutFrame(1400, 900);
    defer {
      app.dispose();
      fonts.dispose();
    }
    var node = viewportPaintNode(app.submit(frame));
    final bounds = node.globalBounds();
    viewport.renderedWidth = bounds.width.toInt();
    viewport.renderedHeight = bounds.height.toInt();
    final x = bounds.x + bounds.width * 0.6;
    final y = bounds.y + bounds.height * 0.6;
    var before = paintState(node);
    final distance = viewport.camera.distance;
    // Warm both the editor submission cache and the dock pane cache.
    app.submit(frame);
    app.ui.scroll(x, y, 0, -120);
    check(viewport.camera.distance < distance, "docked wheel input changes camera distance");
    node = viewportPaintNode(app.submit(frame));
    check(!paintState(node).same(before), "docked wheel zoom repaints the viewport");
    before = paintState(node);
    final yaw = viewport.camera.yaw;
    app.ui.pointerDown(x, y, 2);
    check(viewport.orbiting(), "orbit pivot is visible on press before movement");
    final orbitPressKey = paintState(viewportPaintNode(app.submit(frame)));
    check(!orbitPressKey.same(before), "orbit press invalidates docked paint for pivot ring");
    app.ui.pointerMove(x + 30, y + 10);
    app.ui.pointerUp(x + 30, y + 10, 2);
    check(!viewport.orbiting(), "orbit pivot hides on release");
    check(viewport.camera.yaw != yaw, "docked middle drag orbits");
    check(!paintState(viewportPaintNode(app.submit(frame))).same(before), "docked orbit repaints the viewport");
    app.ui.pointerMove(x, y);
    viewportPaintNode(app.submit(frame));
    before = paintState(viewportPaintNode(app.submit(frame)));
    final drawnBefore = viewport.presentationKey();
    app.ui.pointerDown(x, y, 2);
    final pressed = paintState(viewportPaintNode(app.submit(frame)));
    check(!pressed.same(before), "stationary orbit press shows pivot ring through dock cache");
    app.ui.pointerUp(x, y, 2);
    final released = paintState(viewportPaintNode(app.submit(frame)));
    check(!released.same(pressed) && viewport.presentationKey() == drawnBefore,
      'stationary orbit release removes pivot ring through dock cache; drawn before=$drawnBefore '
      + 'after=${viewport.presentationKey()} hover=${viewport.hoverRevision} camera=${viewport.camera.revision}');
    final target = viewport.camera.targetX;
    app.ui.pointerDown(x, y, 0, haxeon.ui.core.UiEvent.UiModifier.Alt | haxeon.ui.core.UiEvent.UiModifier.Shift);
    check(!viewport.orbiting(), "panning does not show the orbit pivot");
    app.ui.pointerMove(x + 25, y, haxeon.ui.core.UiEvent.UiModifier.Alt | haxeon.ui.core.UiEvent.UiModifier.Shift);
    app.ui.pointerUp(x + 25, y, 0, haxeon.ui.core.UiEvent.UiModifier.Alt | haxeon.ui.core.UiEvent.UiModifier.Shift);
    check(viewport.camera.targetX != target, "docked Alt+Shift drag pans");
    check(!paintState(viewportPaintNode(app.submit(frame))).same(released), "docked pan repaints the viewport");
    // Hold RMB: look around the eye, then advance WASD through real app submissions.
    final eye = viewport.camera.eyePosition();
    app.ui.pointerDown(x, y, 1);
    check(viewport.flying() && !viewport.orbiting(), "right mouse enters fly without orbit marker");
    app.ui.pointerMove(x + 35, y + 20);
    final lookedEye = viewport.camera.eyePosition();
    for (axis in 0...3) near(lookedEye[axis], eye[axis], "RMB look preserves eye position");
    app.ui.key(UiEventKind.KeyDown, UiKey.W);
    final backward = viewport.camera.viewDirection();
    final speed = Math.max(0.1, viewport.camera.distance * 0.5);
    before = paintState(viewportPaintNode(app.submit(frame)));
    frame.deltaSeconds = 0.02;
    app.submit(frame);
    final moved = viewport.camera.eyePosition();
    for (axis in 0...3) {
      near(moved[axis],
        eye[axis] - backward[axis] * speed * 0.02,
        "held W advances camera once per host frame");
    }
    check(!paintState(viewportPaintNode(app.submit(LayoutFrame(1400, 900)))).same(before),
      "fly movement invalidates docked paint");
    app.ui.key(UiEventKind.KeyDown, UiKey.LeftShift, UiModifier.Shift);
    app.submit(frame);
    final fast = viewport.camera.eyePosition();
    for (axis in 0...3) {
      near(fast[axis],
        moved[axis] - backward[axis] * speed * 0.02 * 4, "Shift boosts flight speed");
    }
    app.ui.key(UiEventKind.KeyUp, UiKey.W, UiModifier.Shift);
    var stoppedRevision = viewport.camera.revision;
    app.submit(frame);
    check(viewport.camera.revision == stoppedRevision, "key release stops continuous flight");
    app.ui.key(UiEventKind.KeyDown, UiKey.D);
    app.ui.pointerUp(x + 35, y + 20, 1);
    stoppedRevision = viewport.camera.revision;
    app.submit(frame);
    check(!viewport.flying() && viewport.camera.revision == stoppedRevision,
      "RMB release clears held movement keys");
    app.ui.pointerDown(x, y, 1);
    app.submit(frame);
    check(viewport.camera.revision == stoppedRevision, "new flight starts without stale keys");
    app.ui.key(UiEventKind.KeyDown, UiKey.W);
    app.ui.key(UiEventKind.KeyDown, UiKey.Escape);
    app.submit(frame);
    check(!viewport.flying() && viewport.camera.revision == stoppedRevision,
      "Escape cancels flight and capture");
    app.ui.pointerDown(x, y, 1);
    app.ui.key(UiEventKind.KeyDown, UiKey.W);
    app.ui.windowFocusLost();
    app.submit(frame);
    check(!viewport.flying() && viewport.camera.revision == stoppedRevision,
      "window focus loss cancels flight and held movement");

    chromeRetention(app, frame);
  }

  static function perspectiveHoverInput():Void {
    TestEventRuntime.withEvents(events -> perspectiveHoverInputWithEvents(events));
  }

  static function perspectiveHoverInputWithEvents(events:EventPump):Void {
    final scene = EditorScene();
    var frameRequests = 0;
    final host = UiHostContext.detached(TestPaths.hostFonts(), events, () -> {
      frameRequests++;
    });
    final viewport = EditorPerspectiveViewport("hover-test", scene, host);
    final ui = UiContext();
    defer {
      ui.dispose();
      scene.dispose();
    }
    final rotatedBox = Transform.identity().set(0,
      0).set(1, 2).set(4, -3).set(5, 0).translated(1, 2, 3);
    final rotatedBounds = EditorPerspectiveViewport.transformedBounds(rotatedBox, 4, 6, 8);
    check(nearValue(rotatedBounds[0],
      -8) && nearValue(rotatedBounds[3], 10) && nearValue(rotatedBounds[1], -2) && nearValue(rotatedBounds[4],
      6) && nearValue(rotatedBounds[2],
      -1) && nearValue(rotatedBounds[5],
      7),
      "clip bounds preserve rotated and scaled box extents");
    final box:app.scene.EditorScene.EditorSceneObject = Present.of(scene.object("box"));
    if (box == null) throw "missing box fixture";
    viewport.setSimulationState(true, [{id: "box", position: [1.0, 2.0, 3.0], rotation: [0.0, 0.0, 0.0, 1.0]}],
      1);
    final firstTransform = viewport.displayTransform(box);
    final firstBounds = EditorPerspectiveViewport.transformedBounds(firstTransform, 0, 0, 0);
    check(nearValue(firstBounds[0], 1.0) && nearValue(firstBounds[1], 2.0),
      "display transform resolves a simulation pose by object id");
    check(viewport.displayTransform(box) == firstTransform,
      "clipping and framing reuse a pose transform within one presentation");
    viewport.setSimulationState(true, [{id: "box", position: [4.0, 5.0, 6.0], rotation: [0.0, 0.0, 0.0, 1.0]}],
      1);
    check(viewport.displayTransform(box) == firstTransform,
      "successive presentations reuse viewport scratch transforms");
    final nextBounds = EditorPerspectiveViewport.transformedBounds(viewport.displayTransform(box),
      0, 0, 0, firstBounds);
    check(nextBounds == firstBounds, "clip bounds reuse caller storage");
    check(nearValue(nextBounds[0], 4.0),
      "new pose input invalidates transforms even when the supplied revision is unchanged");
    viewport.setSimulationState(false, [], 2);
    final authoredBounds = EditorPerspectiveViewport.transformedBounds(viewport.displayTransform(box), 0, 0, 0);
    check(nearValue(authoredBounds[0], box.x), "stopping simulation restores the authored display transform");
    viewport.renderedWidth = 800;
    viewport.renderedHeight = 600;
    viewport.frameSelected();
    frameRequests = 0;
    final beforeKey = viewport.presentationKey();
    ui.submit(viewport.view(), LayoutFrame(800.0, 600.0));

    ui.pointerMove(400.0, 300.0);
    check(viewport.hoveredId() == "box", "perspective pointer hover resolves the object under the cursor");
    check(frameRequests == 1, "perspective pointer hover requests a repaint");
    check(viewport.presentationKey() != beforeKey,
      "perspective pointer hover changes the presentation cache key");
    final hoveredView = scene.configureRenderView(SceneView(),
      viewport.camera.viewProjection(800.0 / 600.0),
      null,
      viewport.hoveredId());
    check(hoveredView.hoverOverrideCount() == 1,
      "perspective pointer hover reaches the scene presentation layer");

    ui.pointerMove(0.0, 0.0);
    check(viewport.hoveredId() == null, "perspective pointer hover clears outside scene geometry");
    check(frameRequests == 2, "clearing perspective pointer hover requests a repaint");
    final clearedView = scene.configureRenderView(SceneView(),
      viewport.camera.viewProjection(800.0 / 600.0),
      null,
      viewport.hoveredId());
    check(clearedView.hoverOverrideCount() == 0,
      "cleared perspective pointer hover removes the scene presentation layer");

    // Hiding the hovered part while the cursor stands still drops the hover when the scene next presents, with no pointer move.
    ui.pointerMove(400.0, 300.0);
    check(viewport.hoveredId() == "box", "the cursor is over the box again");
    scene.setVisible("box", false);
    viewport.advanceNavigation(0.0);
    ui.submit(viewport.view(), LayoutFrame(800.0, 600.0));
    check(viewport.hoveredId() == null, "hiding the hovered part clears the hover without a pointer move");
    // Even if a stale hover id reaches the render view, a hidden object shows no hover highlight.
    final hiddenHoverView = scene.configureRenderView(SceneView(),
      viewport.camera.viewProjection(800.0 / 600.0),
      null,
      "box");
    check(hiddenHoverView.hoverOverrideCount() == 0,
      "a hidden object shows no hover highlight in the render view");
  }

  static function cadFaceHoverPresentation():Void {
    final scene = EditorScene();
    defer scene.dispose();
    check(SceneCadAdapter.of(scene).createMountingPlate(), "CAD plate is available for face hover");
    final hit = scene.hoverHit(0.03, 0.0);
    check(hit.id != "scene", "CAD face hover resolves the object under the cursor (" + hit.id + ")");
    check(hit.faceIndex >= 0, "CAD face hover preserves the picked face identity");
    final view = scene.configureRenderView(SceneView(), Transform.identity(), null, hit.id, hit.faceIndex);
    check(view.visibilityOverrideCount() == 1, "CAD face hover presents a dedicated face overlay node");
    final overlays = view.hoverOverrideValues();
    final faceNode = scene.faceHoverNodes.get(hit.id);
    check(overlays.length == 1 && faceNode != null
      && overlays[0].get_node().get_value() == faceNode.stableValue()
      && overlays[0].get_node().get_value() != scene.info(hit.id).node().stableValue(),
      "CAD face hover tints the dedicated face node, preserving the whole-object presentation");
  }

  /** A one-triangle preview object whose only face carries hover identity 7. */
  static function trianglePreviewScene():EditorScene {
    final positions = Bytes.alloc(3 * 12);
    positions.setFloat(0, -0.1);
    positions.setFloat(4, -0.1);
    positions.setFloat(8, 0.0);
    positions.setFloat(12, 0.1);
    positions.setFloat(16, -0.1);
    positions.setFloat(20, 0.0);
    positions.setFloat(24, 0.0);
    positions.setFloat(28, 0.1);
    positions.setFloat(32, 0.0);
    final normals = Bytes.alloc(3 * 12);
    for (index in 0...3) {
      normals.setFloat(index * 12, 0.0);
      normals.setFloat(index * 12 + 4, 0.0);
      normals.setFloat(index * 12 + 8, 1.0);
    }
    final indices = Bytes.alloc(3 * 4);
    indices.setInt32(0, 0);
    indices.setInt32(4, 1);
    indices.setInt32(8, 2);
    final geometry = GeometryData();
    geometry.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, positions, 3, 12);
    geometry.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normals, 3, 12);
    geometry.setIndexBuffer(indices, 3);
    geometry.addSubelement(0, 1, 7);
    geometry.setBounds(-0.1, -0.1, 0.0, 0.1, 0.1, 0.0);
    final generated = Map<String, GeometryData>();
    generated.set("preview-mesh", geometry);
    final data:Array<materia.project.scene.SceneObjectData> = [materia.project.scene.SceneObjectData {
      id = "preview",
      label = "Preview",
      type = "cad-preview",
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = 0.2,
      height = 0.2,
      depth = 0.001,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.4,
      green = 0.6,
      blue = 0.8,
      visible = true,
      meshSnapshot = "preview-mesh"
    }];
    return EditorScene(data, null, null, GeneratedMeshes(generated));
  }

  static function cadPreviewFaceHoverPresentation():Void {
    final scene = trianglePreviewScene();
    defer scene.dispose();
    final hit = scene.hoverHit(0.0, 0.0);
    check(hit.id == "preview", "CAD preview face hover resolves the preview object");
    check(hit.faceIndex == 7, "CAD preview face hover preserves the mesh face identity");
    final view = scene.configureRenderView(SceneView(), Transform.identity(), null, hit.id, hit.faceIndex);
    check(view.visibilityOverrideCount() == 1, "CAD preview face hover presents a dedicated face overlay node");
    final overlays = view.hoverOverrideValues();
    final faceNode = scene.faceHoverNodes.get(hit.id);
    check(overlays.length == 1 && faceNode != null
      && overlays[0].get_node().get_value() == faceNode.stableValue()
      && overlays[0].get_node().get_value() != scene.info(hit.id).node().stableValue(),
      "CAD preview face hover tints the dedicated face node, preserving the whole-object presentation");
  }

  static function simulatedHoverFollowsPose():Void {
    final scene = trianglePreviewScene();
    defer scene.dispose();
    final half = Math.PI / 8;
    final pose:{id:String, position:Array<Float>, rotation:Array<Float>} = {
      id: "preview",
      position: [5.0, 0.0, 0.0],
      rotation: [0.0, 0.0, Math.sin(half), Math.cos(half)]
    };
    final moved = PerspectiveCamera();
    moved.frame(5.0, 0.0, 0.0, 0.4, 0.4, 0.2, 4.0 / 3.0);
    final rest = PerspectiveCamera();
    rest.frame(0.0, 0.0, 0.0, 0.4, 0.4, 0.2, 4.0 / 3.0);
    final view = scene.configureRenderView(SceneView(), moved.viewProjection(4.0 / 3.0), [pose]);
    final movedRay = moved.screenRay(400, 300, 800, 600);
    final restRay = rest.screenRay(400, 300, 800, 600);

    // Hover tests the posed geometry, not the authored placement.
    final hit = scene.hoverHitRayWithView(view,
      movedRay.originX,
      movedRay.originY,
      movedRay.originZ,
      movedRay.directionX,
      movedRay.directionY,
      movedRay.directionZ);
    check(hit.id == "preview" && hit.faceIndex == 7,
      "simulated hover finds the face where the pose put it (" + hit.id + ")");
    final vacated = scene.hoverHitRayWithView(view,
      restRay.originX,
      restRay.originY,
      restRay.originZ,
      restRay.directionX,
      restRay.directionY,
      restRay.directionZ);
    check(vacated.id == "scene", "simulated hover ignores the authored placement the pose vacated");
    final authored = scene.hoverHitRay(movedRay.originX,
      movedRay.originY,
      movedRay.originZ,
      movedRay.directionX,
      movedRay.directionY,
      movedRay.directionZ);
    check(authored.id == "scene", "unposed hover keeps testing the authored placement");

    // The face overlay is a child node, so it needs the object's pose as well.
    check(view.poseOverrideCount() == 1, "an unhovered simulated view poses only the object");
    final hovered = scene.configureRenderView(SceneView(),
      moved.viewProjection(4.0 / 3.0),
      [pose],
      hit.id,
      hit.faceIndex);
    check(hovered.poseOverrideCount() == 2,
      "the simulated face overlay is posed with its object (" + hovered.poseOverrideCount() + ")");
    check(hovered.visibilityOverrideCount() == 1, "the simulated face overlay is shown");
    final elsewhere = scene.configureRenderView(SceneView(), moved.viewProjection(4.0 / 3.0), [pose], "scene",
      -1);
    check(elsewhere.poseOverrideCount() == 1, "no overlay pose without a hovered face");
  }

  static function packedPoseEditing():Void {
    final scene = materia.scene.Scene.create();
    final transaction = scene.beginTransaction();
    final first = transaction.createNode();
    final second = transaction.createNode();
    transaction.commit();
    final view = SceneView();
    view.replacePoses([first], [Transform.identity()]);
    check(view.poseOverrideCount() == 1, "packed pose publication records its count");
    view.setPose(first, Transform.identity().translated(2, 3, 4));
    check(view.poseOverrideCount() == 1, "editing a packed pose replaces the existing node");
    view.setPose(second, Transform.identity());
    check(view.poseOverrideCount() == 2, "editing a packed pose list can add another node");
    view.replacePoses([second], [Transform.identity()]);
    check(view.poseOverrideCount() == 1, "bulk replacement discards incremental poses");
    var rejected = false;
    try view.replacePoses([first, second], [Transform.identity()]) catch (_:Exception) rejected = true;
    check(rejected && view.poseOverrideCount() == 1, "invalid bulk replacement preserves existing poses");
    view.clearPoses();
    check(view.poseOverrideCount() == 0, "clearing removes packed poses");
    view.setPose(first, Transform.identity());
    check(view.poseOverrideCount() == 1, "incremental editing works after clearing packed poses");
    scene.dispose();
  }

  @:allow(tests.AppTests) static function main():Int {
    packedPoseEditing();
    final emptyApp = EditorApp();
    check(emptyApp.scene.items().length == 0, "default launch starts with an empty scene");
    final commandIds = emptyApp.commands.ids().join(",");
    emptyApp.invalidateView();
    check(emptyApp.commands.ids().join(",") == commandIds, "view-local invalidation preserves the command registry");
    emptyApp.dispose();
    finishLibrarySelection();
    sensorDocumentChanges();
    revisionSeparation();
    appearanceArtifactRoundTrip();
    componentFinishReset();
    dockedNavigationInput();
    perspectiveHoverInput();
    cadFaceHoverPresentation();
    cadPreviewFaceHoverPresentation();
    simulatedHoverFollowsPose();
    final scene = EditorScene();
    try {
      check(scene.items().length == 2, "two initial objects");
      check(scene.pick(-1.5, 0) == "box", "pick first object");
      check(scene.pick(1.1, 0) == "tower", "pick second object");
      check(scene.pick(8, 8) == "scene", "empty space clears selection");
      final tree = EditorSceneTree(scene);
      check(tree.childCount("scene") == 2, "hierarchy reflects scene");
      check(tree.childKeyAt("scene", 1) == "tower", "stable hierarchy identity");
      final contentBeforeSelection = scene.revision;
      final selectionBeforeSelection = scene.selectionRevision;
      check(scene.select("tower"), "selection changes to another object");
      check(scene.revision == contentBeforeSelection && scene.selectionRevision > selectionBeforeSelection,
        "selection leaves scene content revision unchanged");
      scene.select("box");

      final camera = PerspectiveCamera();
      camera.frame(-1.5, 0.0, 0.0, 1.6, 1.2, 0.05, 4.0 / 3.0);
      check(EditorPerspectiveViewport.pickScene(scene, camera, 800, 600, 400, 300) == "box",
        "perspective picking after framing");
      final originalTarget = camera.targetX;
      final originalRevision = scene.revision;
      final x = PropertyBinding(property(scene.properties(), "position-x"), scene.context());
      check((x.apply(PropertyValue.Float(-2.5))).isApplied(), "position edit accepted");
      near(scene.info("box").localTransform().element(12), -2.5, "selected object moved");
      near(scene.info("tower").localTransform().element(12), 1.1, "other object unchanged");
      near(camera.targetX, originalTarget, "editing does not move camera");
      check(scene.pick(-2.5, 0) == "box", "picking follows edited geometry");
      check(scene.pick(-1.5, 0) == "scene", "old location no longer hit");
      check(scene.revision > originalRevision, "scene content changes invalidate tracked tree reads");
      check(scene.document.isDirty && scene.document.canUndo, "edit recorded in document");

      scene.select("tower");
      final towerX = PropertyBinding(property(scene.properties(), "position-x"), scene.context());
      towerX.apply(PropertyValue.Float(2.0));
      check(scene.document.history.undoCount == 2, "different objects do not coalesce edits");
      scene.document.undo();
      near(scene.info("tower").localTransform().element(12), 1.1, "undo tower edit");
      scene.document.undo();
      near(scene.info("box").localTransform().element(12), -1.5, "undo targets original selection");
      check(!scene.document.isDirty, "undo restores initial document state");
      scene.document.redo();
      near(scene.info("box").localTransform().element(12), -2.5, "redo original object");

      final visibility = PropertyBinding(property(scene.properties(), "visible"), scene.context());
      visibility.apply(PropertyValue.Bool(false));
      check(!scene.info("tower").visible(), "hide selected object");
      check(scene.pick(1.1, 0) == "scene", "hidden object cannot be picked");
      check(!scene.document.canRedo, "new edit clears redo branch");
      scene.select("box");
      scene.document.undo();
      check(scene.info("tower").visible(), "undo visibility after selection changes");
      check(scene.pick(1.1, 0) == "tower", "restored object can be picked");

      camera.frame(-2.5, 0.0, 0.0, 1.6, 1.2, 0.05, 4.0 / 3.0);
      near(camera.targetX, -2.5, "frame selection centers X");
      near(camera.targetY, 0.0, "frame selection centers Y");
      scene.select("scene");
      check(scene.properties().length == 0 && !scene.context().hasSelection,
        "empty selection has no editable properties");
      scene.dispose();
      scene.dispose();
      rectangleProperties();
      editingLifecycle();
      renderingParity();
      perspectiveCameraMath();
      perspectiveDragging();
      assemblyOccurrenceDragging();
      semanticActionHooks();
      cadPlateMesh();
      assemblyPoseComposition();
      simulationViewportSemantics();
      sensorConfiguration();
      sensorWorkflow();
      println("Scene editing tests passed");
      return 0;
    } catch (error:Exception) {
      scene.dispose();
      println("Scene editing tests failed: " + '$error');
      println(std.StackTrace.toString(std.StackTrace.exceptionStack()));
      return 1;
    }
  }
}
