package tests;

import app.scene.EditorScene;
import app.scene.EditorSceneTree;
import app.viewport.EditorPerspectiveViewport;
import haxeon.platform.event.EventPump;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutFrame;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.widgets.collections.TreeView;
import haxeon.ui.widgets.collections.TreeView.TreeController;

@:access(tests.SceneVisibilityTests) @:access(app.viewport.EditorPerspectiveViewport) class ViewportSelectionTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  public static function main():Int {
    run();
    SceneTreeSelectionTests.run();
    return SceneVisibilityTests.main();
  }
  public static function run():Void {
    TestEventRuntime.withEvents(events -> runWithEvents(events));
  }

  static function runWithEvents(events:EventPump):Void {
    final data = SceneVisibilityTests.data();
    for (item in data) {
      item.x = item.id == "project:tool" ? 0 : 10;
    }
    final definition = SceneVisibilityTests.definition();
    for (occurrence in definition.occurrences) occurrence.includePath = "machine/axes/tooling";
    final scene = EditorScene(data);
    final tree = EditorSceneTree(scene, definition);
    final host = UiHostContext.detached(TestPaths.hostFonts(), events);
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    final fonts = FontCollection.create();
    fonts.add(TestPaths.font());
    final viewport = EditorPerspectiveViewport("selection-test", scene, host, style);
    final ui = UiContext(null, fonts);
    viewport.selectionTree = tree;
    final frame = LayoutFrame(800, 600);
    defer {
      ui.dispose();
      viewport.dispose();
      scene.dispose();
      fonts.dispose();
    }
    ui.submit(viewport.view(), frame);
    tree.selectKey("scene");
    final baseView = viewport.prepareRenderView(viewport.camera.viewProjection(800 / 600));
    check(baseView.selectionOverrideCount() == 0, "rendering starts without selection overrides");
    check(baseView.studioEnvironmentEnabled(), "a prepared view carries the studio look without a live paint");
    viewport.camera.orbit(5, 2);
    check(viewport.prepareRenderView(viewport.camera.viewProjection(800 / 600)) == baseView,
      "camera motion retains scene presentation overrides");
    tree.selectKey("project:tool");
    check(viewport.prepareRenderView(viewport.camera.viewProjection(800 / 600)).selectionOverrideCount() == 1,
      "selection updates the retained rendering view");
    tree.selectKey("scene");
    check(viewport.prepareRenderView(viewport.camera.viewProjection(800 / 600)).selectionOverrideCount() == 0,
      "clearing selection removes its retained tint");
    viewport.setSimulationState(true, [{id: "project:tool", position: [2, 3, 4], rotation: [0, 0, 0, 1]}], 1);
    final posed = viewport.prepareRenderView(viewport.camera.viewProjection(800 / 600));
    check(posed.poseOverrideCount() == 1, "runtime poses reach the retained rendering view");
    check(posed.studioEnvironmentEnabled(), "a rebuilt view keeps the studio look");
    viewport.setSimulationState(false, [], 2);
    check(viewport.prepareRenderView(viewport.camera.viewProjection(800 / 600)).poseOverrideCount() == 0,
      "leaving simulation removes retained poses");
    tree.selectKey(tree.assemblyKey("machine/axes"));
    viewport.frameSelected();
    check(Math.abs(viewport.camera.targetX - 5) < 0.00001, "frame assembly uses the union of member bounds");
    tree.selectKey("project:tool");
    viewport.frameSelected();
    check(Math.abs(viewport.camera.targetX) < 0.00001, "frame part uses only that occurrence");
    tree.selectKey("scene");
    viewport.camera.frame(0, 0, 0, 4, 3, 2, 800 / 600);
    var point = viewport.camera.project(0, 0, 0, 800, 600);
    if (point == null) throw "Missing projected test point";
    var x = point.x;
    var y = point.y;
    final path = tree.objectPath("project:tool");
    check(path.length >= 6, "fixture has deep authored assembly groups");
    check(viewport.pick(x, y) == "project:tool", "ray hits the nested part");
    final original = tree.selectionKey();
    ui.pointerDown(x, y, 0);
    check(tree.selectionKey() == original, "press alone does not advance hierarchy");
    ui.pointerCancel(0, x, y);
    check(tree.selectionKey() == original, "cancelled click does not select");
    final history = scene.document.history.undoCount;
    for (_ in 0...3) {
      ui.pointerDown(x, y, 0);
      ui.pointerUp(x, y, 0);
      check(tree.selectionKey() == "project:tool", "each completed click selects the hit part directly");
      check(tree.selectedObjects().length == 1 && tree.selectedObjects()[0] == "project:tool",
        "viewport selection highlights only the hit occurrence");
      final view = scene.configureRenderView(nativekit.scene.SceneView(),
        viewport.camera.viewProjection(800 / 600),
        null,
        null,
        -1,
        null,
        false);
      check(view.selectionOverrideCount() == 1, "render view highlights only the selected part");
      check(ui.focus.focusedId != null, "click leaves the viewport focused for Space");
    }
    check(scene.document.history.undoCount == history, "selection never adds undo entries");
    ui.key(UiEventKind.KeyDown, UiKey.Space);
    check(!scene.isVisible("project:tool"), "Space hides viewport selection");
    check(tree.selectionKey() == "project:tool", "hidden part stays selected in tree");
    check(scene.document.history.undoCount == history + 1, "Space creates exactly one visibility edit");
    ui.key(UiEventKind.KeyRepeat, UiKey.Space);
    ui.key(UiEventKind.KeyUp, UiKey.Space);
    check(!scene.isVisible("project:tool") && scene.document.history.undoCount == history + 1,
      "holding Space does not flicker visibility");
    ui.key(UiEventKind.KeyDown, UiKey.Space);
    ui.key(UiEventKind.KeyUp, UiKey.Space);
    check(scene.isVisible("project:tool"), "Space shows hidden selection again");
    scene.document.undo();
    check(!scene.isVisible("project:tool"), "visibility change supports undo");
    scene.document.undo();
    tree.canChangeVisibility = () -> false;
    ui.key(UiEventKind.KeyDown, UiKey.Space);
    ui.key(UiEventKind.KeyUp, UiKey.Space);
    check(scene.isVisible("project:tool"), "document edit guard blocks Space");
    tree.canChangeVisibility = () -> true;
    ui.key(UiEventKind.KeyDown, UiKey.Space, UiModifier.Shift);
    ui.key(UiEventKind.KeyUp, UiKey.Space, UiModifier.Shift);
    check(scene.isVisible("project:tool"), "modified Space does not toggle visibility");
    // Camera changes and previous group selections never change the viewport selection scope.
    viewport.camera.orbit(1, 0);
    point = viewport.camera.project(0, 0, 0, 800, 600);
    if (point == null) throw "Missing reprojection";
    x = point.x;
    y = point.y;
    ui.pointerDown(x, y, 0);
    ui.pointerUp(x, y, 0);
    check(tree.selectionKey() == "project:tool", "camera movement preserves direct part picking");
    tree.selectKey("project:tool");
    check(viewport.pick(2, 2) == "scene", "the deselection point is genuinely empty");
    ui.pointerMove(2, 2);
    ui.pointerDown(2, 2, 0);
    ui.pointerUp(2, 2, 0);
    check(scene.selectedId == "scene" && tree.selectionKey() == "scene" && tree.selectedObjects().length == 0,
      "empty-space click clears a tree-selected physical object");
    check(viewport.prepareRenderView(viewport.camera.viewProjection(800 / 600)).selectionOverrideCount() == 0,
      "empty-space click removes the tree-selected object's render highlight");
    tree.selectKey("project:tool");
    ui.pointerMove(2, 2);
    ui.submit(viewport.view(), frame);
    ui.pointerDown(2, 2, 0);
    ui.submit(viewport.view(), frame);
    check(viewport.navigationPointer != null, "a frame between press and release preserves the pending click");
    ui.pointerUp(2, 2, 0);
    check(scene.selectedId == "scene" && tree.selectionKey() == "scene",
      "empty-space deselection survives a frame between press and release");
    tree.selectKey(path[1]);
    ui.pointerDown(2, 2, 0);
    ui.pointerUp(2, 2, 0);
    check(tree.selectionKey() == "scene" && tree.selectedObjects().length == 0,
      "empty-space click clears a tree-only group selection and highlight");
    ui.pointerDown(x, y, 0);
    ui.pointerUp(x, y, 0);
    check(tree.selectionKey() == "project:tool", "click after empty space selects the hit part");
    tree.selectKey(path[1]);
    ui.key(UiEventKind.KeyDown, UiKey.Space);
    ui.key(UiEventKind.KeyUp, UiKey.Space);
    check(!scene.isVisible("project:tool") && !scene.isVisible("project:base"),
      "group Space hides the whole subtree");
    check(tree.selectionKey() == path[1], "hidden group remains selected");
    scene.document.undo();
    tree.selectKey("project:cover");
    ui.pointerDown(x, y, 0);
    ui.pointerUp(x, y, 0);
    check(tree.selectionKey() == "project:tool", "viewport click replaces external selection with the hit part");
    tree.selectKey(path[1]);
    ui.pointerDown(x, y, 0);
    ui.pointerUp(x, y, 0);
    check(tree.selectionKey() == "project:tool", "viewport click replaces an assembly selection with the hit part");
    tree.selectKey("project:cover");
    ui.pointerDown(x, y, 0);
    ui.pointerMove(x + 20, y + 10);
    ui.pointerUp(x + 20, y + 10, 0);
    check(tree.selectionKey() == "project:tool", "drag selects the physical part directly");
    check(viewport.navigationPointer == null, "drag releases pointer capture");
    // Direct viewport selection reveals every authored ancestor in the tree.
    final treeUi = UiContext(null, fonts);
    final treeStyle = LayoutStyle();
    treeStyle.width = LayoutAxis.fixed(300);
    treeStyle.height = LayoutAxis.fixed(160);
    // Each frame describes the tree again, as the Hierarchy panel does; a selection given anew opens its path.
    final shown = TreeController();
    function describe():TreeView return TreeView(tree,
      treeStyle,
      tree.scrollController,
      160,
      null,
      ["scene"],
      treeController: shown,
      selectedPath: tree.selectionPath());
    treeUi.submit(describe(), LayoutFrame(300, 160));
    for (key in path.slice(1, path.length - 1)) shown.setExpanded(key, false);
    tree.selectKey("project:cover");
    treeUi.submit(describe(), LayoutFrame(300, 160));
    tree.selectKey("project:tool");
    treeUi.submit(describe(), LayoutFrame(300, 160));
    treeUi.submit(describe(), LayoutFrame(300, 160));
    for (key in path.slice(1, path.length - 1)) check(shown.isExpanded(key), 'tree reveals ancestor $key');
    check(shown.selectedKey == "project:tool", "deep picked row is selected");
    check(tree.scrollController.offsetY > 0, "deep row scrolls into view");
    treeUi.dispose();
    viewport.simulationActive = true;
    ui.key(UiEventKind.KeyDown, UiKey.Space);
    ui.key(UiEventKind.KeyUp, UiKey.Space);
    check(scene.isVisible("project:tool"), "simulation mode blocks visibility edits");
    viewport.simulationActive = false;
    final field = haxeon.ui.widgets.text.TextField("", _ -> {});
    final fieldNode = ui.submit(field, frame);
    ui.focusWidget(fieldNode.id);
    ui.key(UiEventKind.KeyDown, UiKey.Space);
    ui.key(UiEventKind.KeyUp, UiKey.Space);
    check(scene.isVisible("project:tool"), "Space in a text field never changes scene visibility");
    println('Viewport selection: $checks checks passed');
  }
}
