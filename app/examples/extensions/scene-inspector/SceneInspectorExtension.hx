import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.PluginUi;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Divider;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import materia.EditorHost;

function selectNextObject():String {
  final items = EditorHost.listSceneObjects();
  if (items.length == 0) {
    _ = EditorHost.log("Scene Inspector: scene is empty");
    return "empty";
  }
  final current = EditorHost.selectedObjectId();
  var nextIndex = 0;
  for (index => item in items) {
    if (item.id == current) {
      nextIndex = (index + 1) % items.length;
      break;
    }
  }
  final target = items[nextIndex];
  _ = EditorHost.selectObject(target.id);
  _ = EditorHost.log('Scene Inspector: selected "${target.label}" (${target.id})');
  return target.id;
}

function highlightAllObjects():String {
  final ids = [for (item in EditorHost.listSceneObjects()) item.id];
  _ = EditorHost.highlightObjects(ids);
  _ = EditorHost.log('Scene Inspector: highlighted ${ids.length} objects');
  return "ok";
}

function clearAllHighlights():String {
  _ = EditorHost.clearHighlights();
  _ = EditorHost.log("Scene Inspector: cleared highlights");
  return "ok";
}

function detailRow(key:String, label:String, value:String):Keyed {
  return Keyed(key, Row([Keyed("label", Text('$label: ')), Keyed("value", Text(value))], LayoutStyle {childGap = 6.0}));
}

function renderPanel():String {
  final children:Array<Keyed> = [];
  final count = EditorHost.sceneObjectCount();
  children.push(detailRow("count", "Scene Objects", '$count'));
  final selectedId = EditorHost.selectedObjectId();
  if (selectedId.isEmpty()) {
    children.push(Keyed("empty", Text("No object selected.")));
  } else {
    final item = EditorHost.sceneObject(selectedId);
    if (item == null) {
      children.push(detailRow("selected-id", "Selected ID", selectedId));
    } else {
      children.push(detailRow("label", "Label", item.label));
      children.push(detailRow("kind", "Kind", item.kind));
      children.push(detailRow("size", "Size", '${item.width} x ${item.height} x ${item.depth}'));
      children.push(detailRow("pos", "Position", '(${item.x}, ${item.y}, ${item.z})'));
      children.push(detailRow("vis", "Visible", item.visible ? "yes" : "no"));
    }
  }
  children.push(Keyed("sep", Divider()));
  children.push(Keyed("select-next", Button("Select Next", onClick: () -> {
    _ = selectNextObject();
  })));
  children.push(Keyed("highlight-all", Button("Highlight All", onClick: () -> {
    _ = highlightAllObjects();
  })));
  children.push(Keyed("clear-highlights", Button("Clear Highlights", onClick: () -> {
    _ = clearAllHighlights();
  })));
  return PluginUi.render(Column(children, LayoutStyle {
    width = LayoutAxis.grow(),
    childGap = 6.0,
    padding = Insets(8.0, 8.0, 8.0, 8.0)
  }), "example-scene-inspector-panel");
}

function main():Void {}
