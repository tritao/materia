package app.chrome;

import app.core.ui.StudioPanel;
import app.scene.EditorSceneTree;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Rect;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.collections.TreeView;
import haxeon.ui.widgets.collections.TreeView.TreeRootMetadata;
import haxeon.ui.widgets.collections.TreeView.TreeViewModel;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Checkbox;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Popup;

/** A second view of the scene tree, with independent expansion and no selection side effects. */
class VisibilityPanel implements TreeViewModel {
  public function new(final tree:EditorSceneTree, final enabled:Bool = true) {}
  public function rootCount():Int return 1;
  public function rootRange(start:Int,
      count:Int):Array<TreeRootMetadata> return start <= 0 && count > 0 ? [TreeRootMetadata("scene",
    true)] : [];
  public function childCount(key:String):Int return tree.visibilityChildren(key).length;
  public function childKeyAt(key:String, index:Int):String return tree.visibilityChildren(key)[index];
  // Show primary assemblies on first open; deeper ownership remains independently expandable.
  public function initiallyExpanded(key:String):Bool return tree.objectPath(key).length <= 3;
  public function estimatedExtent():Float return 32;
  public function extentIsUniform():Bool return true;
  public function extentAt(key:String):Float return 32;
  public function buildItem(key:String):View {
    final state = tree.visibilityState(key);
    final label = tree.visibilityLabel(key);
    return Checkbox(label, state.shown, _ -> tree.toggleVisibility(key),
      accessibilityLabel: label + (!state.shown && state.own ? " · Hidden by parent" : ""), indeterminate: state.mixed,
      enabled:);
  }
  public function accessibleLabel(key:String):Null<String> return tree.visibilityLabel(key) + " visibility";
  public static function popup(tree:EditorSceneTree,
      x:Float,
      y:Float,
      width:Float,
      height:Float,
      enabled:Bool,
      dismiss:() -> Void):View {
    final body = LayoutStyle {
      width = LayoutAxis.fixed(Math.min(340, Math.max(200, width - 16))),
      childGap = 6,
      padding = Insets(10, 10, 10, 10)
    };
    final show = Button("Show all", null, () -> {
      tree.showAll();
    }, enabled, ButtonVariant.Secondary);
    final isolate = Button("Isolate selected", null, () -> {
      tree.isolateSelected();
    }, enabled && tree.selectionKey() != "scene", ButtonVariant.Secondary);
    final listStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(Math.min(380, Math.max(100, height - 150)))
    };
    final list = TreeView(VisibilityPanel(tree, enabled),
      listStyle,
      null,
      380,
      null,
      ["scene"]);
    final content = Column([
      Keyed("title", StudioPanel.sectionBar("Component visibility")),
      Keyed("actions",
        Row([Keyed("show", show), Keyed("isolate", isolate)])),
      Keyed("components", list)
    ],
      body);
    return Popup(content, x, y, null, dismiss, anchor: Rect(x, y, 0, 0),
      label: "Component visibility", dimBackdrop: false, menuSurface: true, viewportMargin: 8);
  }
}
