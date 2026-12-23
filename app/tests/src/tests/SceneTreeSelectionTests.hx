package tests;

import app.Present;
import app.EditorScene;
import app.EditorSceneTree;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.RenderNode;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutFrame;
import haxeon.ui.widgets.collections.TreeView;
import haxeon.ui.widgets.collections.TreeView.TreeController;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.semantics.Semantics.AccessibilityState;

/** Repeated builds intentionally recreate TreeView, as the retained Hierarchy dock does. */
@:access(tests.SceneVisibilityTests) class SceneTreeSelectionTests {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function find(root:RenderNode, label:String):Null<RenderNode> {
    if (root.semantics != null
      && root.semantics.role == AccessibilityRole.TreeItem && root.semantics.label == label) return root;
    for (child in root.children) {
      var row = find(child, label);
      if (row != null) return row;
    }
    return null;
  }
  static function selected(root:RenderNode, label:String):Bool {
    var node = find(root, label);
    return node != null && node.semantics != null && node.semantics.states.contains(AccessibilityState.Selected);
  }
  static function anySelected(root:RenderNode):Bool {
    if (root.semantics != null
      && root.semantics.role == AccessibilityRole.TreeItem
      && root.semantics.states.contains(AccessibilityState.Selected)) return true;
    for (child in root.children) if (anySelected(child)) return true;
    return false;
  }
  public static function main():Int {
    run();
    return 0;
  }
  public static function run():Void {
    var fonts = FontCollection.create();
    fonts.add(TestPaths.font());
    var ui = new UiContext(null, fonts), data = SceneVisibilityTests.data();
    for (i in 0...80) {
      var record = SceneVisibilityTests.data()[0];
      record.id = 'filler-$i';
      record.label = 'Filler $i';
      data.insert(i, record);
    }
    var scene = new EditorScene(data), model = new EditorSceneTree(scene, SceneVisibilityTests.definition());
    var callbacks = 0, frame = new LayoutFrame(400, 180);
    // The hierarchy keeps a selection and expansion for its tree and one for search results, as the editor does.
    var trees:Map<String, TreeController> = [
      "selection-tree" => new TreeController(),
      "selection-filtered" => new TreeController()
    ];
    var shown = trees.get("selection-tree");
    function make(key:String = "selection-tree"):TreeView {
      var style = new LayoutStyle();
      style.width = LayoutAxis.fixed(400);
      style.height = LayoutAxis.fixed(180);
      var controller = trees.get(key);
      if (controller == null) throw 'No tree controller $key';
      shown = controller;
      var tree = new TreeView(model, style, model.scrollController, 180, null, ["scene"], id -> {
        callbacks++;
        model.selectKey(id);
      }, treeController: controller, selectedPath: model.selectionPath());
      return tree;
    }
    try {
      scene.select("filler-0");
      var tree = make("selection-tree"), root = ui.submit(tree, frame);
      check(selected(root, "Filler 0"), "initial controlled selection");
      // The top-level items are the tree's roots: the scene itself has no row.
      check(find(root, "Scene") == null, "a scene with objects has no row of its own");
      check(Present.of(shown).setExpanded(model.assemblyKey(), false), "the root assembly starts open and collapses");
      ui.submit(tree, frame);
      scene.select("project:tool");
      tree = make("selection-tree");
      root = ui.submit(tree, frame);
      check(Present.of(shown).isExpanded(model.assemblyKey())
        && Present.of(shown).isExpanded(model.assemblyKey("machine/slide"))
        && Present.of(shown).isExpanded(model.assemblyKey("machine/slide/tooling")),
        "3D selection opens all collapsed ancestors");
      check(selected(root, "tool") && Present.of(shown).selectedKey == "project:tool",
        "viewport selection overrides retained tree selection");
      check(model.scrollController.offsetY > 1000, "selected offscreen row is scrolled into the viewport");
      check(callbacks == 0, "programmatic synchronization never fires a user selection callback");
      check(ui.focus.focusedId == null, "reveal does not steal keyboard focus from the viewport");
      var offset = model.scrollController.offsetY;
      tree = make("selection-tree");
      ui.submit(tree, frame);
      check(model.scrollController.offsetY == offset, "unchanged selection leaves scroll alone");
      Present.of(shown).setExpanded(model.assemblyKey("machine/slide/tooling"), false);
      tree = make("selection-tree");
      ui.submit(tree, frame);
      check(!Present.of(shown).isExpanded(model.assemblyKey("machine/slide/tooling")),
        "explicit collapse remains closed until a new selection");
      scene.select("project:cover");
      tree = make("selection-tree");
      root = ui.submit(tree, frame);
      check(selected(root, "cover") && Present.of(shown).isExpanded(model.assemblyKey("machine")),
        "select another part in a different assembly");
      scene.select("project:bracket");
      tree = make("selection-tree");
      root = ui.submit(tree, frame);
      check(selected(root, "bracket"), "selection within one assembly also refreshes the row");
      model.setFilter("cover");
      tree = make("selection-filtered");
      ui.submit(tree, frame);
      scene.select("project:tool");
      tree = make("selection-filtered");
      root = ui.submit(tree, frame);
      check(selected(root, "tool"), "viewport-picked row remains reachable through the active filter");
      check(model.childCount(model.assemblyKey("machine")) == 2,
        "selection reveal preserves the search filter for other rows");
      model.setFilter("");
      tree = make("selection-tree");
      root = ui.submit(tree, frame);
      check(selected(root, "tool"),
        "clearing search restores the current selection rather than stale retained state");
      scene.select("scene");
      tree = make("selection-tree");
      root = ui.submit(tree, frame);
      check(Present.of(shown).selectedKey == null && !anySelected(root),
        "clearing 3D selection leaves no row selected");
      model.selectKey(model.assemblyKey("machine"));
      tree = make("selection-tree");
      root = ui.submit(tree, frame);
      check(selected(root, model.itemName(model.assemblyKey("machine"))), "tree-only group selection is retained");
      scene.select("project:cover");
      tree = make("selection-tree");
      root = ui.submit(tree, frame);
      check(selected(root, "cover"), "viewport selection replaces a selected group");
      check(!scene.document.isDirty, "selection and expansion never dirty the document");
    } catch (error:Exception) {
      ui.dispose();
      scene.dispose();
      fonts.dispose();
      throw error;
    }
    ui.dispose();
    scene.dispose();
    fonts.dispose();
    println('Scene tree selection: $assertions assertions passed');
  }
}
