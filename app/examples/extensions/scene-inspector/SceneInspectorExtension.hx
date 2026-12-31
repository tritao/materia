import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.PluginUi;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.controls.Toggle;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Divider;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.EditorHost;

class InspectorState {
  public static var searchQuery:String = "";
  public static var kindFilter:String = "all";
  public static var visibleOnly:Bool = false;
}

function matchesFilter(label:String, id:String, kind:String, visible:Bool):Bool {
  if (InspectorState.visibleOnly && !visible) return false;
  if (InspectorState.kindFilter != "all" && kind != InspectorState.kindFilter) return false;
  final query = InspectorState.searchQuery.trim().toLowerCase();
  if (query.isEmpty()) return true;
  return label.toLowerCase().contains(query) || id.toLowerCase().contains(query);
}

function filteredObjectIds():Array<String> {
  final out:Array<String> = [];
  for (item in EditorHost.listSceneObjects()) {
    if (matchesFilter(item.label, item.id, item.kind, item.visible)) out.push(item.id);
  }
  return out;
}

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

function highlightFilteredObjects():String {
  final ids = filteredObjectIds();
  _ = EditorHost.highlightObjects(ids);
  _ = EditorHost.log('Scene Inspector: highlighted ${ids.length} matching objects');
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
  final items = EditorHost.listSceneObjects();
  final kinds:Array<String> = [];
  for (item in items) {
    if (!item.kind.isEmpty() && !kinds.contains(item.kind)) kinds.push(item.kind);
  }
  final kindOptions:Array<SelectOption<String>> = [SelectOption("all", "All Kinds", "all")];
  for (kind in kinds) kindOptions.push(SelectOption(kind, kind, kind));

  var matchCount = 0;
  for (item in items) {
    if (matchesFilter(item.label, item.id, item.kind, item.visible)) matchCount++;
  }

  final children:Array<Keyed> = [];
  children.push(detailRow("count", "Matching Objects", '$matchCount / ${items.length}'));
  children.push(Keyed("filter-query", TextField(InspectorState.searchQuery, onChange: next -> {
    InspectorState.searchQuery = next;
  }, style: LayoutStyle {width = LayoutAxis.grow()}, label: "Filter objects", placeholder: "Filter by name or ID...")));
  children.push(Keyed("filter-kind", Select(kindOptions, InspectorState.kindFilter, onChange: next -> {
    InspectorState.kindFilter = next;
  }, style: LayoutStyle {width = LayoutAxis.grow()}, accessibilityLabel: "Filter by kind")));
  children.push(Keyed("filter-visible", Toggle("Visible Only", InspectorState.visibleOnly, onChange: next -> {
    InspectorState.visibleOnly = next;
  })));
  children.push(Keyed("sep-filter", Divider()));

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
  children.push(Keyed("sep-actions", Divider()));
  children.push(Keyed("highlight-matches", Button("Highlight Matches", onClick: () -> {
    _ = highlightFilteredObjects();
  })));
  children.push(Keyed("select-next", Button("Select Next", onClick: () -> {
    _ = selectNextObject();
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
