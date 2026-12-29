package tests;

import app.scene.EditorScene;
import app.scene.EditorSceneTree;
import app.scene.SceneTreeReference;
import haxeon.platform.app.Runtime;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.widgets.overlays.Menu;
import materia.cad.modeling.AssemblyModel;
import materia.project.scene.SceneObjectData;

class SceneTreeReferenceTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function find(root:RenderNode, label:String):RenderNode {
    var found:Null<RenderNode> = null;
    root.walk(node -> {
      if (node.semantics != null && node.semantics.role == AccessibilityRole.MenuItem
        && node.semantics.label == label) {
        found = node;
      }
    });
    if (found == null) throw "Missing menu action: " + label;
    return found;
  }
  public static function main():Int {
    final runtime = Runtime.start();
    final records:Array<SceneObjectData> = [for (id in ["bolt-a", "bolt-b"]) SceneObjectData {
      id = "project:" + id, label = "M6 bolt", type = "rectangle", x = 0.0, y = 0.0, z = 0.0, width = 1.0, height = 1.0,
      depth = 1.0, collisionEnabled = false, dynamicBody = false, mass = 1.0, red = 0.5, green = 0.5, blue = 0.5,
      visible = true
    }];
    final scene = EditorScene(records);
    final model = AssemblyModel("m");
    model.add("bolt-a");
    model.add("bolt-b");
    final definition = model.definition("fixture");
    for (occurrence in definition.occurrences) occurrence.includePath = "Hardware";
    scene.sourceMap = {
      features: [{id: "bolt-seat", label: "Bolt seat", occurrence: "bolt-a", faces: [], whole: true}],
      members: []
    };
    final tree = EditorSceneTree(scene, definition);
    tree.canChangeVisibility = () -> false;
    tree.selectKey("project:bolt-a");
    final before = materia.project.CanonicalJson.write(scene.records());
    final history = scene.document.history.undoCount;
    final selection = tree.selectionKey();
    final reference = SceneTreeReference.capture(tree, selection,
      std.fs.Files.workingDirectory().toString() + "/machinekit/example/materia.project.hxon", "machine");
    final duplicate = SceneTreeReference.capture(tree, "project:bolt-b");
    check(reference.name == "M6 bolt" && duplicate.name == reference.name, "fixture must contain repeated names");
    check(reference.key != duplicate.key && reference.text().contains("Key: project:bolt-a"),
      "reference lost occurrence identity");
    check(reference.text().contains("Path: Scene / Fixture / Hardware / M6 bolt"),
      "reference lost authored hierarchy");
    check(reference.text().contains("Project: machinekit/example/materia.project.hxon"),
      "project path is not portable within this checkout");
    check(reference.text().contains("Variant: machine"), "reference lost the selected project variant");
    final group = SceneTreeReference.capture(tree, tree.assemblyKey("Hardware"));
    check(group.name == "Hardware" && group.key == "assembly:fixture:Hardware", "group reference is not exact");
    final source = SceneTreeReference.capture(tree, "source:bolt-seat");
    check(source.name == "Bolt seat" && source.path.join(" / ") == "Scene / Fixture / Hardware / M6 bolt / Bolt seat",
      "source feature lost its owning occurrence");
    tree.setFilter("not-a-match");
    check(SceneTreeReference.capture(tree, selection).path.join(" / ") == reference.path.join(" / "),
      "search changed the copied path");
    final root = SceneTreeReference.capture(tree, "scene");
    check(root.name == "Scene" && root.path.join(" / ") == "Scene", "scene root cannot be referenced");
    check(!duplicate.text().contains("Project:") && !duplicate.text().contains("Variant:"),
      "absent context became invented metadata");
    check(materia.project.CanonicalJson.write(scene.records()) == before && scene.document.history.undoCount == history
      && tree.selectionKey() == selection,
      "capturing references changes selection, document data or undo history");
    // The menu uses a snapshot, so a later selection must not redirect its copy actions.
    tree.selectKey("project:bolt-b");
    final copied:Array<String> = [];
    final actions = SceneTreeReference.copyItems(reference, text -> copied.push(text));
    check(actions[0].enabled && actions[1].enabled, "read-only copy actions are disabled");
    final fonts = FontCollection.create();
    fonts.addDefaultFonts();
    final ui = UiContext(null, fonts);
    final menu = Menu(actions, 10, 10);
    final menuRoot = ui.submit(menu, LayoutFrame(400, 240));
    final copy = find(menuRoot, "Copy reference").globalBounds();
    ui.pointerDown(copy.x + 8, copy.y + 8, 0);
    ui.pointerUp(copy.x + 8, copy.y + 8, 0);
    check(copied.length == 1 && copied[0] == reference.text(), "routed menu click copied a different selection");
    final copyName = actions[1];
    copyName.onSelect?.call();
    check(copied.length == 2 && copied[1] == "M6 bolt", "Copy name included IDs or display decorations");
    check(scene.document.history.undoCount == history, "copy actions added undo entries");
    ui.dispose();
    fonts.dispose();
    scene.dispose();
    runtime.dispose();
    println('PASS: $checks scene tree reference checks, including routed copy actions, duplicate names, groups and source features');
    return 0;
  }
}
