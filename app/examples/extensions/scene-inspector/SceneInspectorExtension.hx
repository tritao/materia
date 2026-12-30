import materia.EditorHost;
import materia.EditorUi;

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

function renderPanel():String {
  final builder = EditorUi.panelBuilder();
  final count = EditorHost.sceneObjectCount();
  builder.row("Scene Objects", '$count');
  final selectedId = EditorHost.selectedObjectId();
  if (selectedId.isEmpty()) {
    builder.text("No object selected.");
  } else {
    final item = EditorHost.sceneObject(selectedId);
    if (item == null) {
      builder.row("Selected ID", selectedId);
    } else {
      builder.row("Label", item.label);
      builder.row("Kind", item.kind);
      builder.row("Size", '${item.width} x ${item.height} x ${item.depth}');
      builder.row("Position", '(${item.x}, ${item.y}, ${item.z})');
      builder.row("Visible", item.visible ? "yes" : "no");
    }
  }
  builder.button("Select Next", "example.inspector.select-next");
  builder.button("Highlight All", "example.inspector.highlight-all");
  builder.button("Clear Highlights", "example.inspector.clear-highlights");
  return builder.build();
}

function main():Void {}
