package tests;

import app.editor.SceneTreeRow;
import haxeon.platform.app.Runtime;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutFrame;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.widgets.collections.TreeView;
import haxeon.ui.widgets.collections.TreeView.TreeRootMetadata;
import haxeon.ui.widgets.collections.TreeView.TreeViewModel;

private class SceneRows implements TreeViewModel {
  public function new() {}
  public function rootCount():Int return 1000;
  public function rootRange(start:Int, count:Int):Array<TreeRootMetadata>
    return [for (i in start...start + count) TreeRootMetadata("group-" + i, false)];
  public function childCount(key:String):Int return 0;
  public function childKeyAt(key:String, index:Int):String return "";
  public function initiallyExpanded(key:String):Bool return false;
  public function estimatedExtent():Float return 28;
  public function extentIsUniform():Bool return true;
  public function extentAt(key:String):Float return 28;
  public function revision():Int return 1;
  public function buildItem(key:String):View return SceneTreeRow(key, "Hobber " + key, IconName.Hierarchy,
    {detail: "Part occurrence: " + key,
    visible: true,
    ownVisible: true,
    mixed: false,
    toggle: () -> {},
    isolate: () -> {}
  });
}

@:access(app.Main.ReferenceEditorApp)
class SceneTreeHoverTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;
  public static function main():Int {
    FrameAssemblyDragTests.run();
    final runtime = Runtime.start();
    final fonts = FontCollection.create();
    fonts.addDefaultFonts();
    var ui = UiContext(null, fonts);
    ui.buildContext.environment.reducedMotion = true;
    final style = LayoutStyle {width = LayoutAxis.fixed(420), height = LayoutAxis.fixed(420)};
    final tree = TreeView(SceneRows(), style);
    var frame = LayoutFrame(420, 420);
    var submit = () -> ui.submit(tree, frame);
    var editor:Null<app.Main.ReferenceEditorApp> = null;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--artifact=")) {
        final path = arg.removePrefix("--artifact=");
        final host = app.Main.ReferenceEditorApp(fonts,
          "/tmp/materia-hover-workspace-" + std.random.Random.fromEntropy().int(1000000) + ".json",
          null, {projectPath: path});
        if (!host.workspace.isOpen("hierarchy")) host.workspace.open("hierarchy", "inspector");
        host.workspace.activate("hierarchy");
        host.treeModel.selectKey(host.scene.items()[0].id);
        host.invalidateView();
        ui.dispose();
        ui = host.ui;
        frame = LayoutFrame(1320, 900);
        submit = () -> host.submit(frame);
        editor = host;
      }
    }
    final dragHost = editor;
    if (std.process.Environment.arguments().contains("--drag") && dragHost != null) {
      submit();
      frame.deltaSeconds = 1 / 60;
      var item = dragHost.scene.object("project:machine/Xbridge");
      if (item == null) item = dragHost.scene.object("project:Xbridge");
      if (item == null) throw "The drag benchmark requires a hobber artifact containing Xbridge";
      final origin = [item.x, item.y, item.z];
      final drag = dragHost.scene.beginAssemblyDrag(item.id, origin);
      if (drag == null) throw "Xbridge cannot be dragged";
      final contentRevision = dragHost.scene.contentRevision;
      for (i in 0...40) {
        final start = std.time.Clock.unixTime();
        drag.update(origin[0] + 0.01 * Math.sin(i * 0.2), origin[1], origin[2]);
        final moved = std.time.Clock.unixTime();
        submit();
        final end = std.time.Clock.unixTime();
        println('DRAG step=$i update_ms=${(moved-start)*1000} submit_ms=${(end-moved)*1000}');
      }
      check(dragHost.scene.contentRevision == contentRevision,
        "pose previews retain hierarchy and cosmetic content caches");
      drag.cancel();
      var restored = dragHost.scene.object(item.id);
      check(restored != null && Math.abs(restored.x - origin[0]) < 1e-9, "cancel restores Xbridge");
      final definition = dragHost.session.projectAssemblyDefinition;
      final record = dragHost.session.projectAssemblyState;
      if (definition == null || record == null) throw "Hobber has no assembly state";
      final state = cadkit.modeling.AssemblyState(definition, record);
      final model = state.kinematicModel().model;
      final jointId = item.id == "project:Xbridge" ? "X" : "machine/X";
      final snapshot = kinematicskit.KinematicSnapshot.of(state.kinematicSeed());
      final axis = snapshot.jointWorldAxis(model.jointIndex(jointId));
      var committedDrag:Null<app.project.SceneAssemblyDrag> = null;
      final attempts:Array<String> = [];
      for (direction in [-1, 1]) {
        if (committedDrag != null) continue;
        final candidate = dragHost.scene.beginAssemblyDrag(item.id, origin);
        if (candidate == null) throw "Cannot restart Xbridge drag";
        candidate.update(origin[0] + direction * 0.001 * axis.x,
          origin[1] + direction * 0.001 * axis.y, origin[2] + direction * 0.001 * axis.z);
        attempts.push(candidate.message());
        if (candidate.following()) committedDrag = candidate;
        else candidate.cancel();
      }
      if (committedDrag == null) throw "No reachable Xbridge pull: " + attempts.join("; ");
      final heldItem = dragHost.scene.object(item.id);
      if (heldItem == null) throw "Xbridge disappeared during drag";
      final held = [heldItem.x, heldItem.y, heldItem.z];
      check(committedDrag.commit(), "release commits Xbridge as an edit");
      dragHost.session.document.undo();
      restored = dragHost.scene.object(item.id);
      check(restored != null && Math.abs(restored.x - origin[0]) < 1e-9, "undo restores Xbridge");
      dragHost.session.document.redo();
      restored = dragHost.scene.object(item.id);
      check(restored != null && Math.abs(restored.x - held[0]) < 1e-6
        && Math.abs(restored.y - held[1]) < 1e-6 && Math.abs(restored.z - held[2]) < 1e-6,
        "redo restores the dragged Xbridge pose");
      println("DRAG cancel/commit/undo/redo passed");
      dragHost.dispose();
      fonts.dispose();
      runtime.dispose();
      return 0;
    }
    final expansionOnly = std.process.Environment.arguments().contains("--expand");
    final host = editor;
    if (expansionOnly && host != null) host.treeModel.selectKey("scene");
    frame.deltaSeconds = expansionOnly ? 1 / 60 : 0;
    var root = submit();
    if (expansionOnly && host != null) {
      final key = host.treeModel.assemblyKey();
      var rowLabel = host.treeModel.accessibleLabel(key);
      if (rowLabel == null) rowLabel = key;
      for (cycle in 0...12) {
        var target:Null<RenderNode> = null;
        root.walk(row -> {
          if (row.semantics != null && row.semantics.role == AccessibilityRole.TreeItem
            && row.semantics.label == rowLabel) {
            row.walk(node -> {
              if (node.semantics != null && node.semantics.role == AccessibilityRole.Button
                && (node.semantics.label == "Expand " + rowLabel || node.semantics.label == "Collapse " + rowLabel)) {
                target = node;
              }
            });
          }
        });
        final arrow = target;
        if (arrow == null) throw "Missing assembly disclosure";
        final bounds = arrow.globalBounds();
        final started = std.time.Clock.unixTime();
        ui.pointerMove(bounds.x + 8, bounds.y + bounds.height / 2);
        ui.pointerDown(bounds.x + 8, bounds.y + bounds.height / 2, 0);
        ui.pointerUp(bounds.x + 8, bounds.y + bounds.height / 2, 0);
        final clicked = std.time.Clock.unixTime();
        root = submit();
        final ended = std.time.Clock.unixTime();
        final metrics = ui.frameMetrics;
        if (metrics == null) throw "missing expansion metrics";
        println('EXPANSION cycle=$cycle input_ms=${(clicked-started)*1000} submit_ms=${(ended-clicked)*1000} view_ms=${metrics.viewSeconds*1000} tree_ms=${metrics.treeAndStyleSeconds*1000} layout_ms=${metrics.nativeLayoutSeconds*1000} reconcile_ms=${metrics.reconcileSeconds*1000} nodes=${metrics.nodeCount} styles=${metrics.styleResolutions}');
        for (_ in 0...12) root = submit();
      }
      host.dispose();
      fonts.dispose();
      runtime.dispose();
      return 0;
    }
    final rows:Array<RenderNode> = [];
    root.walk(node -> {
      if (node.semantics != null && node.semantics.role == AccessibilityRole.TreeItem
        && node.resolved != null && node.globalBounds().y >= 0
        && node.globalBounds().y < frame.height - 40) {
        rows.push(node);
      }
    });
    check(rows.length >= 8, "not enough scene rows: " + rows.length);
    var layouts = 0;
    var layoutReused = 0;
    var resolutions = 0;
    var maxResolutions = 0;
    final samples:Array<Float> = [];
    for (i in 0...160) {
      final bounds = rows[i % 8].globalBounds();
      final started = std.time.Clock.unixTime();
      ui.pointerMove(bounds.x + Math.min(140, bounds.width / 2), bounds.y + 12);
      root = submit();
      if (i < 16) continue;
      samples.push((std.time.Clock.unixTime() - started) * 1000);
      final metrics = ui.frameMetrics;
      if (metrics == null) throw "missing frame metrics";
      if (metrics.nativeLayoutSubmitted || metrics.layoutSolves > 0) layouts++;
      if (metrics.nativeLayoutReused) layoutReused++;
      resolutions += metrics.styleResolutions;
      if (metrics.styleResolutions > maxResolutions) maxResolutions = metrics.styleResolutions;
    }
    samples.sort((a, b) -> std.Comparison.compare(a, b));
    final metrics = ui.frameMetrics;
    if (metrics == null) throw "missing frame metrics";
    println('SCENE HOVER: nodes=${metrics.nodeCount} layout=$layouts layoutReused=$layoutReused styleResolutions=$resolutions maxStylesPerFrame=$maxResolutions p50_ms=${samples[72]} p95_ms=${samples[136]}');
    if (!std.process.Environment.arguments().contains("--baseline")) {
      check(layouts == 0, "hovering scene rows submitted native layout");
      check(layoutReused == samples.length, "hovering scene rows did not reuse native layout");
      // Each SceneTreeRow is a Component whose hover updates only the two touched rows, never the full tree.
      check(maxResolutions <= 16 && maxResolutions * 8 < metrics.nodeCount,
        'hovering scene rows rebuilt too much of the tree ($maxResolutions style resolutions across ${metrics.nodeCount} nodes)');
    }
    if (editor != null) editor.dispose();
    else ui.dispose();
    fonts.dispose();
    runtime.dispose();
    return 0;
  }
}
