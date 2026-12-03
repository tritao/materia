package app.editor;

import app.EditorSceneTree;
import haxeon.ui.*;
import haxeon.ui.core.*;
import haxeon.ui.widgets.KeyedView;
import haxeon.ui.widgets.collections.*;
import haxeon.ui.widgets.controls.*;
import haxeon.ui.widgets.layout.*;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.overlays.Popup;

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
    count:Int):Array<TreeRootMetadata> return start <= 0 && count > 0 ? [new TreeRootMetadata(
      "scene",
      true
    )] : [];
  public function childCount(key:String):Int return tree.visibilityChildren(key).length;
  public function childKeyAt(key:String, index:Int):String return tree.visibilityChildren(key)[index];
  // Show primary assemblies on first open; deeper ownership remains independently expandable.
  public function initiallyExpanded(key:String):Bool return tree.objectPath(key).length <= 3;
  public function estimatedExtent():Float return 32;
  public function extentIsUniform():Bool return true;
  public function extentAt(key:String):Float return 32;
  public function buildItem(key:String):View {
    var state = tree.visibilityState(key), label = tree.visibilityLabel(key);
    return new Checkbox("visibility-check:" + key, label, state.shown, _ -> tree.toggleVisibility(key),
      accessibilityLabel: label + (!state.shown && state.own ? " · Hidden by parent" : ""), indeterminate: state.mixed,
      enabled: enabled);
  }
  public static function popup(
    tree:EditorSceneTree,
    x:Float,
    y:Float,
    width:Float,
    height:Float,
    enabled:Bool,
    dismiss:Void -> Void
  ):View {
    var body = new LayoutStyle();
    body.width = LayoutAxis.fixed(Math.min(340, Math.max(200, width - 16)));
    body.childGap = 6;
    body.padding = new Insets(10, 10, 10, 10);
    var show = new Button("Show all", null, () -> {tree.showAll();
    }, "visibility-show-all", enabled
    , ButtonVariant.Secondary);
    var isolate = new Button("Isolate selected", null, () -> {tree.isolateSelected();
    }, "visibility-isolate", enabled && tree.selectionKey() != "scene"
    , ButtonVariant.Secondary);
    var listStyle = new LayoutStyle();
    listStyle.width = LayoutAxis.grow();
    listStyle.height = LayoutAxis.fixed(Math.min(380, Math.max(100, height - 150)));
    var list = new TreeView(
      "visibility-components",
      new VisibilityPanel(tree, enabled),
      listStyle,
      null,
      380,
      null,
      ["scene"]
    );
    var content = new Column(
      "visibility-content",
      [
        new KeyedView("title", new Text("Component visibility")),
        new KeyedView(
          "actions",
          new Row("visibility-actions", [new KeyedView("show", show), new KeyedView("isolate", isolate)])
        ),
        new KeyedView("components", list)
      ],
      body
    );
    var popup = new Popup("component-visibility", content, x, y, null, dismiss, label: "Component visibility", dimBackdrop: false, menuSurface: true, viewportMargin: 8);
    popup.anchorRectProvider = () -> new Rect(x, y, 0, 0);
    return popup;
  }
}
