package tests;

import app.Present;
import app.core.project.SceneFileDialogs;
import app.core.ui.PerspectiveCamera;
import app.persistence.SceneCodec;
import app.persistence.SceneObjectValidators;
import app.project.ProjectDocumentSession;
import app.project.SceneDocumentController;
import app.scene.EditorScene;
import app.viewport.PerspectiveSceneDrag;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyValue;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.scene.SketchDraftCodec;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SolverSettings;
import materia.human.sim.WorkerObjectData.WorkerObjectDataCodec;
import materia.project.scene.SceneObjectData;
import materia.project.scene.SceneObjectValidator;
import materia.machine.sim.ui.SensorConfiguration;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

class SceneDocumentTests {
  public static function main():Void {
    run();
    println("Scene document tests passed");
  }

  static function property(properties:Array<PropertyDescriptor>, key:String):PropertyDescriptor {
    for (candidate in properties) {
      if (candidate.id.endsWith(":" + key)) return candidate;
    }
    throw "Missing property: " + key;
  }
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 0.00001,
    message);
  static function rejects(action:() -> Void, message:String):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    check(rejected, message);
  }
  static function edit(session:ProjectDocumentSession, value:Float):Void {
    session.scene.select("box");
    PropertyBinding(property(session.scene.properties(),
      "position-x"), session.scene.context()).apply(PropertyValue.Float(value));
  }

  public static function run():Void {
    final directory = "build/document-tests-" + std.random.Random.fromEntropy().int(100000000);
    std.fs.Files.createDirectory(directory).unwrap();
    final first = directory + "/scene.materia.json";
    final second = directory + "/copy.materia.json";
    final bad = directory + "/invalid.materia.json";
    final codeOwned = directory + "/code-owned.materia.json";
    final session = ProjectDocumentSession();
    try {
      edit(session, 1.25);
      session.save(first);
      check(!session.scene.document.isDirty && session.path != null, "save establishes path and savepoint");
      final saved = std.fs.Files.readText(first).unwrap();
      edit(session, 2.5);
      check(session.scene.document.history.undoCount == 2, "edits cannot coalesce across a savepoint");
      session.scene.document.undo();
      near(session.scene.info("box").localTransform().element(12), 1.25, "undo returns to saved position");
      check(!session.scene.document.isDirty, "undo reaches clean savepoint");
      session.scene.document.undo();
      check(session.scene.document.isDirty, "undo before saved state is dirty");
      session.scene.document.redo();
      check(!session.scene.document.isDirty, "redo reaches saved state");
      edit(session, 3.5);
      check(session.scene.document.history.undoCount == 2, "new branch after undo does not merge through savepoint");
      final originalPath = session.path;
      rejects(() -> session.save(first + "/cannot-write.json"), "failed write is reported");
      check(session.path == originalPath && session.scene.document.isDirty, "failed save retains path and dirty state");
      check(std.fs.Files.readText(first).unwrap() == saved, "failed save preserves original file");
      session.save(second);
      check(std.fs.Files.readText(first).unwrap() == saved, "Save As preserves original document");
      check(session.path != originalPath && !session.scene.document.isDirty, "Save As adopts new path");

      session.scene.select("tower");
      PropertyBinding(property(session.scene.properties(),
        "visible"), session.scene.context()).apply(PropertyValue.Bool(false));
      session.save(second);
      final encoded = SceneCodec.encode(session.scene, SensorConfiguration.of(session));
      var oldRevision = session.scene.revision;
      session.newDocument();
      check(session.scene.revision > oldRevision, "new document invalidates retained viewport and tree caches");
      oldRevision = session.scene.revision;
      session.open(second);
      check(session.scene.revision > oldRevision, "opened document invalidates retained viewport and tree caches");
      check(SceneCodec.encode(session.scene, SensorConfiguration.of(session)) == encoded,
        "round trip preserves every serialized property");
      check(!session.scene.document.canUndo && !session.scene.document.isDirty,
        "opened document starts with clean history");
      check(!session.scene.info("tower").visible(), "hidden state is restored");
      check(session.scene.pick(1.1, 0) == "scene", "loaded hidden geometry is excluded from picking");

      final parsed = Json.parse(encoded).unwrap().asObject();
      if (parsed == null) throw "expected JSON object";
      function withField(obj:JsonObject, name:String, value:JsonValue):JsonObject {
        final fields = [for (f in obj) if (f.name != name) f];
        fields.push(JsonField(name, value));
        return JsonObject.of(fields);
      }
      function withObjects(rootObj:JsonObject, list:Array<JsonValue>):JsonObject return withField(rootObj, "objects",
        JsonValue.List(list));
      final records = parsed.array("objects");
      if (records == null) throw "expected scene objects";
      final objs = records.copy();
      var obj0 = objs[0].asObject();
      final obj1 = objs[1].asObject();
      if (obj0 == null || obj1 == null) throw "expected object entries";
      obj0 = withField(withField(obj0, "id", JsonValue.Text("part/custom-id")), "label",
        JsonValue.Text("Custom part"));
      objs[0] = JsonValue.Object(obj0);
      final record = withObjects(parsed, objs);
      final loaded = EditorScene(SceneCodec.decode(Json.print(JsonValue.Object(record))));
      check(loaded.items()[0].id == "part/custom-id", "document IDs survive native scene reconstruction");
      check(loaded.items()[0].label == "Custom part", "object names restored");
      loaded.dispose();
      rejects(() -> {
        SceneCodec.decode(Json.print(JsonValue.Object(withField(record, "version",
          JsonValue.Integer(std.Int64.ofInt(99))))));
      }, "unsupported version rejected");
      final dupObjs = objs.copy();
      dupObjs[1] = JsonValue.Object(withField(obj1, "id", JsonValue.Text("part/custom-id")));
      rejects(() -> {
        SceneCodec.decode(Json.print(JsonValue.Object(withObjects(record, dupObjs))));
      }, "duplicate IDs rejected");
      final negObjs = objs.copy();
      negObjs[0] = JsonValue.Object(withField(obj0, "width", JsonValue.Number(-1)));
      rejects(() -> {
        SceneCodec.decode(Json.print(JsonValue.Object(withObjects(record, negObjs))));
      }, "negative dimensions rejected");
      final badVisObjs = objs.copy();
      badVisObjs[0] = JsonValue.Object(withField(obj0, "visible", JsonValue.Text("yes")));
      rejects(() -> {
        SceneCodec.decode(Json.print(JsonValue.Object(withObjects(record, badVisObjs))));
      }, "wrong field types rejected");
      rejects(() -> {
        SceneCodec.decode("null");
      }, "null root rejected");
      rejects(() -> {
        SceneCodec.decode('{"format":"materia.scene","version":2,"objects":null}');
      }, "null objects rejected");
      final empty = EditorScene(SceneCodec.decode('{"format":"materia.scene","version":2,"objects":[]}'));
      check(empty.items().length == 0 && empty.selectedId == "scene", "empty scene opens safely");
      empty.dispose();

      std.fs.Files.writeText(bad, "{ broken JSON").unwrap();
      edit(session, 4.0);
      final previousScene = session.scene;
      final previousHistory = session.scene.document.history.undoCount;
      rejects(() -> session.open(bad), "invalid file fails to open");
      check(session.scene == previousScene && session.scene.document.history.undoCount == previousHistory,
        "invalid open preserves scene and history");
      rejects(() -> session.open(directory + "/missing.json"), "missing file fails to open");

      var chosen:Null<String> = null;
      final chooserError:Null<String> = null;
      final controller = SceneDocumentController(session,
        (_, _, done) -> done(chosen, chooserError), () -> {});
      var answer:(Null<String>) -> Void = _ -> throw "No native prompt is pending";
      var confirmations = 0;
      controller.confirmUnsaved = (label, done) -> {
        check(label == session.label(), "native prompt identifies the current document");
        confirmations++;
        answer = done;
      };
      var nativeClosed = false;
      controller.requestClose(() -> nativeClosed = true);
      check(controller.blocked() && !controller.needsConfirmation(), "native prompt blocks edits without an overlay");
      controller.requestNew();
      check(confirmations == 1, "repeated actions cannot open duplicate native prompts");
      answer("cancel");
      check(!nativeClosed && !controller.blocked() && session.isDirty(), "native Cancel preserves the document");
      controller.requestClose(() -> nativeClosed = true);
      answer("discard");
      check(nativeClosed && !controller.blocked(), "native Don't Save continues closing");
      controller.confirmUnsaved = (_, done) -> done(null);
      controller.requestNew();
      check(controller.needsConfirmation(), "native failure restores the custom prompt");
      controller.resolve("cancel");
      controller.confirmUnsaved = (_, _) -> throw "unavailable";
      controller.requestNew();
      check(controller.needsConfirmation(), "native startup failure restores the custom prompt");
      controller.resolve("cancel");
      controller.confirmUnsaved = null;
      controller.requestNew();
      check(controller.needsConfirmation(), "New asks before discarding edits");
      controller.resolve("cancel");
      check(session.scene == previousScene && session.scene.document.isDirty, "Cancel preserves document");
      controller.requestNew();
      controller.resolve("discard");
      check(session.scene != previousScene && session.path == null && !session.scene.document.isDirty,
        "Discard creates a fresh untitled document");
      edit(session, 5);
      controller.confirmUnsaved = (_, done) -> done("save");
      var cancelledNativeClose = false;
      controller.requestClose(() -> cancelledNativeClose = true);
      check(!cancelledNativeClose && session.isDirty() && !controller.blocked(),
        "native Save with a cancelled chooser keeps the document open");
      controller.confirmUnsaved = null;
      var closed = false;
      controller.requestClose(() -> closed = true);
      controller.resolve("save");
      check(!closed && session.scene.document.isDirty, "cancelled save chooser does not close");
      chosen = first + "/impossible";
      controller.requestClose(() -> closed = true);
      controller.resolve("save");
      check(!closed && controller.error != null && session.scene.document.isDirty, "failed save does not close");
      controller.dismissError();
      chosen = second;
      controller.requestClose(() -> closed = true);
      controller.resolve("save");
      check(closed && !session.scene.document.isDirty, "successful save continues close request");
      edit(session, 6);
      chosen = bad;
      controller.requestOpen();
      controller.resolve("discard");
      check(controller.error != null && session.scene.document.isDirty, "failed open after Discard retains document");
      controller.dismissError();
      chosen = first;
      controller.requestOpen();
      controller.resolve("discard");
      near(session.scene.info("box").localTransform().element(12), 1.25, "Open loads chosen scene");
      check(!controller.blocked() && !session.scene.document.isDirty, "Open resets workflow and dirty state");
      std.fs.Files.writeText(codeOwned, SceneCodec.encode(session.scene, null, {
        project: {
          version: 2, reference: "missing-project.py", overrides: [], removed: [], instances: []
        },
        authoredObjects: []
      })).unwrap();
      chosen = codeOwned;
      final beforeTrust = session.scene;
      controller.requestOpen();
      check(controller.needsTrustConfirmation()
        && controller.trustReference == "missing-project.py" && session.scene == beforeTrust,
        "project code is not run before trust confirmation");
      controller.resolveTrust(false);
      check(!controller.blocked() && session.scene == beforeTrust, "cancelling project code leaves the document open");
      controller.requestOpen();
      controller.resolveTrust(true);
      check(controller.error != null && session.scene == beforeTrust,
        "missing project leaves the scene intact");
      controller.dismissError();
      controller.requestOpen();
      std.fs.Files.writeText(codeOwned, std.fs.Files.readText(first).unwrap()).unwrap();
      controller.resolveTrust(true);
      check(controller.error?.contains("Scene changed") == true && session.scene == beforeTrust,
        "approval is bound to the reviewed scene");
      controller.dismissError();
      chosen = first;

      edit(session, -2.0);
      session.save(first);
      final historyBeforeDrag = session.scene.document.history.undoCount;
      final camera = PerspectiveCamera();
      camera.frame(-2.0, 0.0, 0.0, 1.6, 1.2, 0.05, 4.0 / 3.0);
      var drag:Null<PerspectiveSceneDrag> = null;
      var commitCount = 0;
      var cancelCount = 0;
      final boundaryController = SceneDocumentController(session, (_, _, done) -> done(null, null),
        () -> {}, () -> {
          if (drag != null && Present.of(drag).commit()) commitCount++;
          drag = null;
        }, () -> {
        if (drag != null && Present.of(drag).cancel()) cancelCount++;
        drag = null;
      });
      drag = PerspectiveSceneDrag.begin(session.scene, camera, "box", {x: 400, y: 300, width: 800, height: 600}, false,
        0.2);
      check(drag != null, "document-boundary perspective drag begins");
      check(Present.of(drag).update(camera, 500, 300, 800, 600), "document-boundary drag previews movement");
      final movedX = session.scene.info("box").localTransform().element(12);
      check(!session.scene.document.isDirty, "active drag preview remains outside saved history");
      boundaryController.save();
      check(commitCount == 1 && drag == null, "Save commits the active drag");
      check(!session.scene.document.isDirty && session.scene.document.history.undoCount == historyBeforeDrag + 1,
        "Save establishes a savepoint after the committed move");
      session.scene.document.undo();
      near(session.scene.info("box").localTransform().element(12),
        -2.0,
        "undo after Save restores the pre-drag position");
      check(session.scene.document.isDirty, "undo before the drag savepoint is dirty");
      session.scene.document.redo();
      near(session.scene.info("box").localTransform().element(12),
        movedX,
        "redo after Save restores the persisted drag");
      check(!session.scene.document.isDirty, "redo returns to the drag savepoint");

      edit(session, -2.5);
      camera.frame(-2.5, 0.0, 0.0, 1.6, 1.2, 0.05, 4.0 / 3.0);
      function beginDirtyDrag():Void {
        drag = PerspectiveSceneDrag.begin(session.scene, camera, "box", {x: 400, y: 300, width: 800, height: 600},
          false,
          0.2);
        check(drag != null && Present.of(drag).update(camera, 500, 300, 800, 600),
          "dirty perspective drag previews movement");
      }
      beginDirtyDrag();
      boundaryController.requestNew();
      check(cancelCount == 1 && drag == null && boundaryController.needsConfirmation(),
        "New cancels drag before starting the unsaved-change flow");
      near(session.scene.info("box").localTransform().element(12),
        -2.5,
        "New interruption restores the pre-drag position");
      boundaryController.resolve("cancel");

      beginDirtyDrag();
      boundaryController.requestOpen();
      check(cancelCount == 2 && boundaryController.needsConfirmation(),
        "Open cancels drag before starting the unsaved-change flow");
      boundaryController.resolve("cancel");
      var boundaryClosed = false;
      beginDirtyDrag();
      boundaryController.requestClose(() -> boundaryClosed = true);
      check(cancelCount == 3 && boundaryController.needsConfirmation() && !boundaryClosed,
        "Close cancels drag before starting the unsaved-change flow");
      boundaryController.resolve("cancel");

      final local = std.fs.Files.workingDirectory().join("Studio #1/100% + café.hxon");
      final uri = SceneFileDialogs.localUri(local) ?? throw Exception("Missing dialog URI");
      check(uri.contains("Studio%20%231/100%25") && SceneFileDialogs.localPath(uri) == local.toString(),
        "Initial dialog path round trip");
      check(SceneFileDialogs.localUri("relative.hxon") == null, "Relative dialog paths have no initial folder");
      check(SceneFileDialogs.localPath("file:///tmp/a%20b+c.json") == "/tmp/a b+c.json",
        "file URI decoding preserves plus");
      check(SceneFileDialogs.localPath("file://localhost/tmp/a.json") == "/tmp/a.json", "localhost URI accepted");
      rejects(() -> {
        SceneFileDialogs.localPath("file://remote/tmp/a");
      }, "remote URI rejected");
      rejects(() -> {
        SceneFileDialogs.localPath("file:///tmp/%ZZ");
      }, "invalid URI escape rejected");
      rejects(() -> {
        SceneFileDialogs.localPath("file:///tmp/%00");
      }, "NUL URI rejected");
      testPluggableObjectValidators();
      session.dispose();
      std.fs.Files.delete(first).unwrap();
      std.fs.Files.delete(second).unwrap();
      std.fs.Files.delete(bad).unwrap();
      std.fs.Files.delete(codeOwned).unwrap();
      std.fs.Files.delete(directory).unwrap();
      println("Scene document tests passed");
    } catch (error:Exception) {
      session.dispose();
      throw error;
    }
  }

  static function rejectsWith(action:() -> Void, expectedFragment:String, message:String):Void {
    var actual:Null<String> = null;
    try action() catch (error:Exception) actual = '$error';
    check(actual != null && actual.contains(expectedFragment),
      '$message (expected "$expectedFragment", got ${actual ?? "no error"})');
  }

  static function makeRecord(id:String, type:String):SceneObjectData return SceneObjectData {
    id,
    label = id,
    type,
    x = 0.0,
    y = 0.0,
    z = 0.0,
    width = 1.0,
    height = 1.0,
    depth = 0.1,
    collisionEnabled = true,
    dynamicBody = false,
    mass = 1.0,
    red = 0.5,
    green = 0.5,
    blue = 0.5,
    visible = true
  };

  static function testPluggableObjectValidators():Void {
    final panelExtensionKey = "custom.panel.material";
    final panelValidator:SceneObjectValidator = {kinds: ["custom-panel"],
      decode: (raw, record, _ctx) -> {
        final legacyGrade = raw.string("panel_grade");
        if (legacyGrade != null && record.extension(panelExtensionKey) == null) {
          record.setExtension(panelExtensionKey, legacyGrade.trim());
        }
        final material = record.extension(panelExtensionKey);
        if (material == null || material.trim() == "") {
          throw "Custom panel requires custom.panel.material";
        }
        record.setExtension(panelExtensionKey, material.trim());
        record.z = 0.0;
      },
        rejectForeign: (_raw, record, _ctx) -> {
      if (record.extension(panelExtensionKey) != null) {
        throw "custom.panel.material belongs only to custom-panel objects";
      }
    },
      encode: (record, fields) -> {
      final material = record.extension(panelExtensionKey);
      if (material != null) fields.push(JsonField("panel_grade", JsonValue.Text(material)));
    }
    };
    final extended = SceneObjectValidators.withExtra([panelValidator]);

    // Custom pluggable kind round-trips through encode/decode without modifying SceneCodec.
    final panel = makeRecord("panel-1", "custom-panel");
    panel.z = 2.5;
    panel.setExtension(panelExtensionKey, "  birch-18mm  ");
    final encodedPanel = SceneCodec.encode({recordsForSave: () -> [panel]}, null, null, extended);
    check(encodedPanel.contains('"panel_grade"'), "custom validator encode hook emits kind-specific JSON field");
    final decodedPanel = SceneCodec.decode(encodedPanel, extended);
    check(decodedPanel.length == 1 && decodedPanel[0].type == "custom-panel"
      && decodedPanel[0].extension(panelExtensionKey) == "birch-18mm" && decodedPanel[0].z == 0.0,
      "custom pluggable kind decodes, validates, and normalizes cleanly");

    // Without the custom validator, SceneCodec rejects the custom kind as unsupported.
    rejectsWith(() -> SceneCodec.decode(encodedPanel), "Unsupported scene object type: custom-panel",
      "unregistered custom kind rejected by default validators");

    // Unknown object kind still throws the exact unsupported-type error.
    final mystery = makeRecord("mystery-1", "mystery-widget");
    final encodedMystery = SceneCodec.encode({recordsForSave: () -> [mystery]});
    rejectsWith(() -> SceneCodec.decode(encodedMystery), "Unsupported scene object type: mystery-widget",
      "unknown object kind rejected");

    // Custom validator rejects invalid payload on its own kind and rejects foreign ownership on rectangles.
    final invalidPanel = makeRecord("panel-bad", "custom-panel");
    final encodedInvalidPanel = SceneCodec.encode({recordsForSave: () -> [invalidPanel]}, null, null, extended);
    rejectsWith(() -> SceneCodec.decode(encodedInvalidPanel, extended),
      "Custom panel requires custom.panel.material",
      "custom validator rejects missing required extension");
    final foreignPanelExt = makeRecord("rect-bad", "rectangle");
    foreignPanelExt.setExtension(panelExtensionKey, "birch-18mm");
    final encodedForeignExt = SceneCodec.encode({recordsForSave: () -> [foreignPanelExt]});
    rejectsWith(() -> SceneCodec.decode(encodedForeignExt, extended),
      "custom.panel.material belongs only to custom-panel objects",
      "custom validator rejectForeign blocks extension on rectangle");

    // Validator registry rejects empty and duplicate kind declarations.
    rejectsWith(() -> SceneCodec.decode(encodedPanel, [{kinds: []}]),
      "Scene object validator must declare at least one kind",
      "empty validator kinds rejected");
    rejectsWith(() -> SceneCodec.decode(encodedPanel,
      SceneObjectValidators.withExtra([SceneObjectValidators.rectangle()])),
      "Duplicate scene object validator for type: rectangle",
      "duplicate validator kind rejected");

    final builtin = BuiltinSceneValidators.all();

    // Default persistence validators know only the core rectangle primitive.
    check(SceneObjectValidators.defaults().length == 1
      && SceneObjectValidators.defaults()[0].kinds.length == 1
      && SceneObjectValidators.defaults()[0].kinds[0] == SceneObjectValidators.RECTANGLE_KIND,
      "default persistence validators contain only rectangle");
    for (verticalKind in ["cad-part", "cad-preview", "cad-extrusion-library", "stock-simulation", "human-worker"]) {
      final verticalRecord = makeRecord("only-vertical-" + verticalKind, verticalKind);
      final encodedVertical = SceneCodec.encode({recordsForSave: () -> [verticalRecord]}, null, null, builtin);
      rejectsWith(() -> SceneCodec.decode(encodedVertical), "Unsupported scene object type: " + verticalKind,
        'default persistence validators reject $verticalKind without extension registration');
    }

    // Built-in human-worker validator normalizes z, physics flags, and pure yaw rotation, and rejects foreign worker data.
    final workerRecord = makeRecord("worker-norm", "human-worker");
    workerRecord.z = 3.2;
    workerRecord.collisionEnabled = true;
    workerRecord.dynamicBody = true;
    // Combined pitch + yaw quaternion; validator must strip pitch and keep pure Z yaw.
    final halfPitch = 0.25;
    final halfYaw = 0.4;
    final qx = Math.sin(halfPitch) * Math.cos(halfYaw);
    final qy = Math.sin(halfPitch) * Math.sin(halfYaw);
    final qz = Math.cos(halfPitch) * Math.sin(halfYaw);
    final qw = Math.cos(halfPitch) * Math.cos(halfYaw);
    workerRecord.rotation = [qx, qy, qz, qw];
    WorkerObjectDataCodec.write(workerRecord, {
      asset: "sim/anim/assets/quaternius/worker-ual.glb",
      job: '{"version":1,"loop":false,"steps":[]}',
      zones: ["zone-a"]
    });
    final encodedWorker = SceneCodec.encode({recordsForSave: () -> [workerRecord]}, null, null, builtin);
    final encodedWorkerRoot = Json.parse(encodedWorker).unwrap().asObject();
    final encodedWorkerObjs = encodedWorkerRoot?.array("objects");
    final encodedWorkerObj = encodedWorkerObjs == null ? null : encodedWorkerObjs[0].asObject();
    check(encodedWorkerObj != null && !encodedWorkerObj.has("worker")
      && encodedWorkerObj.field("extensions")?.asObject()?.field(WorkerObjectDataCodec.EXTENSION_KEY)
      != null,
      "human-worker encodes under extensions[materia.human.worker] without top-level worker field");
    final decodedWorker = SceneCodec.decode(encodedWorker, builtin);
    final restoredWorker = decodedWorker[0];
    final restoredRot = restoredWorker.rotation;
    final restoredWorkerData = WorkerObjectDataCodec.read(restoredWorker);
    check(restoredWorker.z == 0.0 && !restoredWorker.collisionEnabled && !restoredWorker.dynamicBody
      && restoredWorkerData != null && restoredWorkerData.zones.length == 1
      && restoredRot != null && restoredRot[0] == 0.0 && restoredRot[1] == 0.0,
      "human-worker validator normalizes floor height, physics flags, and yaw-only rotation");

    // Legacy top-level "worker" JSON migrates into extensions["materia.human.worker"] on decode.
    if (encodedWorkerRoot == null || encodedWorkerObj == null) throw "Expected worker JSON object";
    final legacyWorkerFields = [for (f in encodedWorkerObj) if (f.name != "extensions") f];
    legacyWorkerFields.push(JsonField("worker", JsonValue.Object(JsonObject.of([
      JsonField("asset", JsonValue.Text("sim/anim/assets/quaternius/worker-ual.glb")),
      JsonField("job", JsonValue.Text('{"version":1,"loop":false,"steps":[]}')),
      JsonField("zones", JsonValue.List([JsonValue.Text("zone-legacy")]))
    ]))));
    final legacyWorkerRoot = [for (f in encodedWorkerRoot) if (f.name != "objects") f];
    legacyWorkerRoot.push(JsonField("objects", JsonValue.List([JsonValue.Object(JsonObject.of(legacyWorkerFields))])));
    final legacyWorkerDecoded = SceneCodec.decode(Json.print(JsonValue.Object(JsonObject.of(legacyWorkerRoot))),
      builtin);
    final legacyWorkerData = WorkerObjectDataCodec.read(legacyWorkerDecoded[0]);
    check(legacyWorkerData != null && legacyWorkerData.zones.length == 1
      && legacyWorkerData.zones[0] == "zone-legacy"
      && legacyWorkerDecoded[0].extension(WorkerObjectDataCodec.EXTENSION_KEY) != null,
      "legacy top-level worker JSON maps into extensions[materia.human.worker]");
    final reencodedLegacy = SceneCodec.encode({recordsForSave: () -> legacyWorkerDecoded}, null, null, builtin);
    final reencodedLegacyObjs = Json.parse(reencodedLegacy).unwrap().asObject()?.array("objects");
    final reencodedLegacyObj = reencodedLegacyObjs == null ? null : reencodedLegacyObjs[0].asObject();
    check(reencodedLegacyObj != null && !reencodedLegacyObj.has("worker")
      && reencodedLegacyObj.field("extensions")?.asObject()?.field(WorkerObjectDataCodec.EXTENSION_KEY)
      != null,
      "re-encoding migrated worker writes extensions[materia.human.worker] only");

    // Injecting "worker" field or extensions["materia.human.worker"] onto a rectangle is rejected.
    final rectBase = makeRecord("rect-with-worker", "rectangle");
    final rectRoot = Json.parse(SceneCodec.encode({recordsForSave: () -> [rectBase]})).unwrap().asObject();
    if (rectRoot == null) throw "Expected rectangle JSON root";
    final rectObjs = rectRoot.array("objects");
    final rectObj = rectObjs == null ? null : rectObjs[0].asObject();
    if (rectObj == null) throw "Expected rectangle JSON object";
    final withWorkerFields = [for (f in rectObj) f];
    withWorkerFields.push(JsonField("worker", JsonValue.Object(JsonObject.of([
      JsonField("asset", JsonValue.Text("a.glb")),
      JsonField("job", JsonValue.Text("{}")),
      JsonField("zones", JsonValue.List([]))
    ]))));
    final rootWithBadWorker = [for (f in rectRoot) if (f.name != "objects") f];
    rootWithBadWorker.push(JsonField("objects", JsonValue.List([JsonValue.Object(JsonObject.of(withWorkerFields))])));
    rejectsWith(() -> SceneCodec.decode(Json.print(JsonValue.Object(JsonObject.of(rootWithBadWorker))), builtin),
      "Worker data belongs only to human-worker objects",
      "worker field rejected on non-worker object");
    final rectWithWorkerExt = makeRecord("rect-with-worker-ext", "rectangle");
    WorkerObjectDataCodec.write(rectWithWorkerExt, {asset: "a.glb", job: "{}", zones: []});
    rejectsWith(() -> SceneCodec.decode(SceneCodec.encode({recordsForSave: () -> [rectWithWorkerExt]}), builtin),
      "Worker data belongs only to human-worker objects",
      "worker extension rejected on non-worker object");
    final emptyWorker = makeRecord("worker-missing-ext", "human-worker");
    rejectsWith(() -> SceneCodec.decode(SceneCodec.encode({recordsForSave: () -> [emptyWorker]}, null, null, builtin),
      builtin),
      "Missing scene field: worker",
      "human-worker without worker extension rejected");

    // Built-in cad-preview, cad-extrusion-library, and cad-* sketchDraft validators.
    final preview = makeRecord("preview-1", "cad-preview");
    preview.meshSnapshot = "mesh-bytes";
    check(SceneCodec.decode(SceneCodec.encode({recordsForSave: () -> [preview]}, null, null, builtin),
      builtin)[0].meshSnapshot == "mesh-bytes",
      "cad-preview round-trips with bounded meshSnapshot");
    final badPreview = makeRecord("preview-empty", "cad-preview");
    rejectsWith(() -> SceneCodec.decode(SceneCodec.encode({recordsForSave: () -> [badPreview]}, null, null, builtin),
      builtin),
      "CAD preview object requires a bounded mesh snapshot",
      "cad-preview without meshSnapshot rejected");
    final rectWithMesh = makeRecord("rect-mesh", "rectangle");
    rectWithMesh.meshSnapshot = "mesh-bytes";
    rejectsWith(() -> SceneCodec.decode(SceneCodec.encode({recordsForSave: () -> [rectWithMesh]}), builtin),
      "Mesh snapshots are only valid on CAD preview objects",
      "meshSnapshot on rectangle rejected");

    final libNoGraph = makeRecord("lib-no-graph", "cad-extrusion-library");
    rejectsWith(() -> SceneCodec.decode(SceneCodec.encode({recordsForSave: () -> [libNoGraph]}, null, null, builtin),
      builtin),
      "Library part requires a recipe graph",
      "cad-extrusion-library without cadGraph rejected");
    final libWithGraph = makeRecord("lib-ok", "cad-extrusion-library");
    libWithGraph.cadGraph = "{}";
    check(SceneCodec.decode(SceneCodec.encode({recordsForSave: () -> [libWithGraph]}, null, null, builtin),
      builtin)[0].cadGraph == "{}",
      "cad-extrusion-library with cadGraph decodes");

    final sketch = ConstrainedSketch(Plane(Vector(0.0, 0.0, 0.0), Vector(1.0, 0.0, 0.0), Vector(0.0, 0.0, 1.0)),
      "mm", SolverSettings());
    final newDraft = SketchDraftCodec.encode(sketch, -1);
    final editDraft = SketchDraftCodec.encode(sketch, 0);
    final cadPart = makeRecord("part-1", "cad-part");
    cadPart.sketchDraft = newDraft;
    check(SceneCodec.decode(SceneCodec.encode({recordsForSave: () -> [cadPart]}, null, null, builtin),
      builtin)[0].sketchDraft == newDraft,
      "cad-part accepts new sketchDraft");
    final cadPlateBad = makeRecord("plate-bad", "cad-plate");
    cadPlateBad.sketchDraft = newDraft;
    rejectsWith(() -> SceneCodec.decode(SceneCodec.encode({recordsForSave: () -> [cadPlateBad]}, null, null, builtin),
      builtin),
      "new sketch drafts require a generic CAD part",
      "cad-plate rejects new sketchDraft with negative featureIndex");
    final rectDraft = makeRecord("rect-draft", "rectangle");
    rectDraft.sketchDraft = editDraft;
    rejectsWith(() -> SceneCodec.decode(SceneCodec.encode({recordsForSave: () -> [rectDraft]}), builtin),
      "Invalid sketch draft owner",
      "rectangle rejects sketchDraft");
    final cadPartTwo = makeRecord("part-2", "cad-part");
    cadPartTwo.sketchDraft = editDraft;
    rejectsWith(() -> SceneCodec.decode(SceneCodec.encode({recordsForSave: () -> [cadPart, cadPartTwo]}, null, null,
      builtin), builtin),
      "Scene documents can contain only one active sketch draft",
      "multiple active sketch drafts in one document rejected");
  }
}
