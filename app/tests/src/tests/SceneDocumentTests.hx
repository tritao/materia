package tests;

import app.Present;
import app.core.project.SceneFileDialogs;
import app.core.ui.PerspectiveCamera;
import app.persistence.SceneCodec;
import app.project.ProjectDocumentSession;
import app.project.SceneDocumentController;
import app.scene.EditorScene;
import app.viewport.PerspectiveSceneDrag;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyValue;
import materia.sim.ui.SensorConfiguration;
import std.json.Json;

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
      function withField(obj:std.json.JsonObject, name:String, value:std.json.JsonValue):std.json.JsonObject {
        final fields = [for (f in obj) if (f.name != name) f];
        fields.push(std.json.JsonField(name, value));
        return std.json.JsonObject.of(fields);
      }
      function withObjects(rootObj:std.json.JsonObject,
          list:Array<std.json.JsonValue>):std.json.JsonObject return withField(rootObj, "objects",
        std.json.JsonValue.List(list));
      final records = parsed.array("objects");
      if (records == null) throw "expected scene objects";
      final objs = records.copy();
      var obj0 = objs[0].asObject();
      final obj1 = objs[1].asObject();
      if (obj0 == null || obj1 == null) throw "expected object entries";
      obj0 = withField(withField(obj0, "id", std.json.JsonValue.Text("part/custom-id")), "label",
        std.json.JsonValue.Text("Custom part"));
      objs[0] = std.json.JsonValue.Object(obj0);
      final record = withObjects(parsed, objs);
      final loaded = EditorScene(SceneCodec.decode(Json.print(std.json.JsonValue.Object(record))));
      check(loaded.items()[0].id == "part/custom-id", "document IDs survive native scene reconstruction");
      check(loaded.items()[0].label == "Custom part", "object names restored");
      loaded.dispose();
      rejects(() -> {
        SceneCodec.decode(Json.print(std.json.JsonValue.Object(withField(record, "version",
          std.json.JsonValue.Integer(std.Int64.ofInt(99))))));
      }, "unsupported version rejected");
      final dupObjs = objs.copy();
      dupObjs[1] = std.json.JsonValue.Object(withField(obj1, "id", std.json.JsonValue.Text("part/custom-id")));
      rejects(() -> {
        SceneCodec.decode(Json.print(std.json.JsonValue.Object(withObjects(record, dupObjs))));
      }, "duplicate IDs rejected");
      final negObjs = objs.copy();
      negObjs[0] = std.json.JsonValue.Object(withField(obj0, "width", std.json.JsonValue.Number(-1)));
      rejects(() -> {
        SceneCodec.decode(Json.print(std.json.JsonValue.Object(withObjects(record, negObjs))));
      }, "negative dimensions rejected");
      final badVisObjs = objs.copy();
      badVisObjs[0] = std.json.JsonValue.Object(withField(obj0, "visible", std.json.JsonValue.Text("yes")));
      rejects(() -> {
        SceneCodec.decode(Json.print(std.json.JsonValue.Object(withObjects(record, badVisObjs))));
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
}
