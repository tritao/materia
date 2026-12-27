package app.editor.chrome;

import app.ui.EditorSceneTree;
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
import haxeon.ui.widgets.text.Text;

/** A second view of the scene tree, with independent expansion and no selection side effects. */
class VisibilityPanel implements TreeViewModel {
  final tree:EditorSceneTree;
  final enabled:Bool;
  public function new(tree:EditorSceneTree, enabled:Bool = true) {
    this.tree = tree;
    this.enabled = enabled;
  }
  public function rootCount():Int return 1;
  public function rootRange(start:Int,
      count:Int):Array<TreeRootMetadata> return start <= 0 && count > 0 ? [new TreeRootMetadata("scene",
    true)] : [];
  public function childCount(key:String):Int return tree.visibilityChildren(key).length;
  public function childKeyAt(key:String, index:Int):String return tree.visibilityChildren(key)[index];
  // Show primary assemblies on first open; deeper ownership remains independently expandable.
  public function initiallyExpanded(key:String):Bool return tree.objectPath(key).length <= 3;
  public function estimatedExtent():Float return 32;
  public function extentIsUniform():Bool return true;
  public function extentAt(key:String):Float return 32;
  public function buildItem(key:String):View {
    var state = tree.visibilityState(key), label = tree.visibilityLabel(key);
    return new Checkbox(label, state.shown, _ -> tree.toggleVisibility(key),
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
    var body = new LayoutStyle {
      width = LayoutAxis.fixed(Math.min(340, Math.max(200, width - 16))),
      childGap = 6,
      padding = new Insets(10, 10, 10, 10)
    };
    var show = new Button("Show all", null, () -> {
      tree.showAll();
    }, enabled, ButtonVariant.Secondary);
    var isolate = new Button("Isolate selected", null, () -> {
      tree.isolateSelected();
    }, enabled && tree.selectionKey() != "scene", ButtonVariant.Secondary);
    var listStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(Math.min(380, Math.max(100, height - 150)))
    };
    var list = new TreeView(new VisibilityPanel(tree, enabled),
      listStyle,
      null,
      380,
      null,
      ["scene"]);
    var content = new Column([
      new Keyed("title", new Text("Component visibility")),
      new Keyed("actions",
        new Row([new Keyed("show", show), new Keyed("isolate", isolate)])),
      new Keyed("components", list)
    ],
      body);
    return new Popup(content, x, y, null, dismiss, anchor: new Rect(x, y, 0, 0),
      label: "Component visibility", dimBackdrop: false, menuSurface: true, viewportMargin: 8);
  }
}
