package tests;

import app.project.ProjectDocumentSession;
import app.scene.EditorSceneTree;

import app.core.workbench.DocumentDomain.WorkbenchDomains;

class RecipeSceneSmoke {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception(message);
  }

  public static function run(path:String):Void {
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    final source = Embed.text("../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxon");
    std.fs.Files.writeText(path, source).unwrap();
    session.open(path);
    final project = session.mechanical ?? throw Exception("Missing motor mount");
    final domain = WorkbenchDomains.active(session.workbenches(), session)
      ?? throw Exception("Missing active recipe document domain");
    final scene = session.scene;
    check(session.architecture == null && project.document == session.document && scene.items().length == 6
      && !session.isDirty() && !domain.allowsGenericObjectEdits(session), "Invalid assembly session");
    for (item in scene.items()) {
      check(item.meshSnapshot != null && item.width > 0 && item.depth > 0,
        "Missing mesh " + item.id);
    }
    final beforePaint = scene.contentRevision;
    scene.prepareCadDetails();
    check(scene.contentRevision == beforePaint, "Rendering would mutate the assembly");
    final plate = scene.object("recipe:c2") ?? throw Exception("Missing carrier");
    check(Math.abs(plate.x - 0.1) < 0.00001 && Math.abs(plate.y + 0.02) < 0.00001
      && Math.abs(plate.depth - 0.006) < 0.00001, "Wrong carrier placement or scale");
    final tree = EditorSceneTree(scene, null, domain.hierarchyProvider(session));
    check(tree.childCount("scene") == 1 && tree.childCount("recipe-assembly") == 3
      && tree.childCount("recipe-type:a3") == 4, "Incorrect assembly hierarchy");
    tree.selectKey("recipe:c4");
    check(scene.selectedId == "recipe:c4" && tree.selectionPath().contains("recipe-type:a3"), "Lost screw selection");
    check(!scene.canMoveObject("recipe:c4") && !scene.nudgeSelected(1, 1), "Moved a mated screw");
    check(tree.toggleVisibility("recipe-type:a3") && tree.showAll() && !session.isDirty()
      && !session.document.canUndo, "Visibility entered project history");
    var rejected = false;
    try session.save() catch (_:Exception) rejected = true;
    check(rejected && std.fs.Files.readText(path).unwrap() == source, "Overwrote read-only assembly");
    std.fs.Files.writeText(path, source.replace("machinekit.assembly.motor-plate", "unknown.generator")).unwrap();
    rejected = false;
    try session.open(path) catch (_:Exception) rejected = true;
    check(rejected && session.scene == scene && !project.current.isClosed(), "Invalid recipe replaced the scene");
    std.fs.Files.writeText(path,
      Embed.text("../../../../manufacturing/machinekit/tests/authoring/plate-stack.hxon")).unwrap();
    session.openExample(path);
    check(session.path == null && project.current.isClosed() && session.scene.items().length == 2,
      "Lost stack or leaked CAD");
    final stack = session.mechanical ?? throw Exception("Missing stack");
    session.newDocument();
    check(stack.current.isClosed() && session.mechanical == null, "Mechanical session survived replacement");
  }
}
