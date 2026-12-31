package app.scene;

import app.core.ui.SceneModelingSurface.SceneModelingSurfaces;
import app.EditorApp;
import app.core.ui.EditorStyles;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.collections.TreeView;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.SearchField;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.Text;

/** Hierarchy dock panel delegating domain-specific hierarchy views to active `Workbench` implementations. */
class HierarchyPanel {
  public static inline final SIMULATION_LOCK_HINT:String = EditorStyles.SIMULATION_LOCK_HINT;

  /** The lock hint with the Stop it names beside it, for every panel a simulation locks. */
  public static function simulationLockHint(app:EditorApp, context:BuildContext):View
    return EditorStyles.simulationLockHint(app.commands, app.appearance.theme.tokens, context);

  /** An icon-only scene action, explained on hover and keyboard focus with the key that runs it now. */
  static function iconAction(app:EditorApp, commandId:String, icon:IconName, explanation:String):View {
    return Tooltip(app.sceneAction(commandId, "", icon, [EditorStyles.ToolbarButton]),
      Text(explanation + app.shortcutHint(commandId)), placement: TooltipPlacement.Below);
  }

  /**
   * Whether the row `key` or anything under it answers the search `text`, which is trimmed and in lower case. It reads
   * what the tree's own filter reads, except that the filter also keeps the selected row whatever it says.
   */
  static function matchesSearch(app:EditorApp, key:String, text:String):Bool {
    final scene = app.scene;
    final tree = app.treeModel;
    function has(value:String):Bool return value.toLowerCase().contains(text);
    if (has(tree.itemName(key))) return true;
    final item = scene.object(key);
    if (item != null) {
      if (has(tree.visibilityLabel(key)) || has(item.kind) || has(scene.objectDetail(key))) return true;
      final cad = SceneModelingSurfaces.existing(scene);
      if (cad != null) {
        for (index in 0...cad.featureCount(key)) {
          if (has(cad.featureName(key, index))) return true;
        }
      }
      final map = scene.sourceMap;
      if (map != null) {
        for (feature in map.features) {
          if (app.session.assemblySceneId(feature.occurrence) == key && has(feature.label)) return true;
        }
      }
    }
    for (child in tree.visibilityChildren(key)) {
      if (matchesSearch(app, child, text)) return true;
    }
    return false;
  }

  static function buildTreeView(app:EditorApp, search:String, minHeight:Float = 0.0):TreeView {
    final treeViewport = EditorStyles.fillStyle();
    if (minHeight > 0.0) treeViewport.height = LayoutAxis.grow(minHeight);
    // A search shows its own selection and expansion, as a tree of its own.
    final treeController = search != "" ? app.treeModel.filteredTreeController : app.treeModel.treeController;
    final tree = TreeView(app.treeModel, treeViewport, app.treeModel.scrollController, 420.0, null, ["scene"], id -> {
      app.treeModel.selectKey(id);
      app.log("Selected " + id);
      app.invalidateView();
    }, id -> {
      app.treeModel.selectKey(id);
      app.commands.execute("scene.frame-selected");
      app.log("Framed " + id);
    }, null, null, onItemContextMenu: (id, event) -> {
      app.treeModel.selectKey(id);
      app.chrome.hierarchyMenuX = Math.max(8.0, Math.min(app.viewportWidth - 228.0, event.x));
      app.chrome.hierarchyMenuY = Math.max(8.0, Math.min(app.viewportHeight - 280.0, event.y));
      app.chrome.hierarchyMenuVisible = true;
      app.invalidateView();
    }, onItemRename: app.startRename, treeController:,
      // The tree follows the scene's selection: it opens the path to it and scrolls it into view when it moves.
      selectedPath: app.treeModel.selectionPath());
    app.treeModel.canChangeVisibility = () -> !app.documents.blocked();
    app.treeModel.onVisibilityChanged = app.invalidateView;
    return tree;
  }

  static function buildScenePanel(app:EditorApp, context:BuildContext, search:String, tree:TreeView,
      treeStyle:LayoutStyle):View {
    final addStyle = LayoutStyle {padding = Insets(6.0, 8.0, 6.0, 8.0), childGap = 5.0};
    final addButton = Button("Add", addStyle, () -> {
      app.chrome.hierarchyAddVisible = true;
      app.invalidateView();
    }, null, ButtonVariant.Secondary, null, [EditorStyles.ToolbarButton], IconName.Plus,
      IconName.ChevronDown,
      null, null, null, null, null, null, event -> {
      final bounds = app.menuTriggerBounds(event);
      app.chrome.hierarchyAddX = Math.max(8.0, Math.min(app.viewportWidth - 228.0, bounds.x));
      app.chrome.hierarchyAddY = bounds.y + bounds.height + 4.0;
      app.chrome.hierarchyAddVisible = true;
      app.invalidateView();
    });
    final rows:Array<Keyed> = [Keyed("heading", EditorStyles.sectionHeading("SCENE", app.appearance.theme.tokens))];
    if (app.playback.isActive()) rows.push(Keyed("simulation-hint", simulationLockHint(app, context)));
    function setSearch(value:String):Void {
      app.chrome.hierarchySearch = value;
      app.treeModel.setFilter(value);
      app.invalidateView();
    }
    rows.push(Keyed("actions", Row([
      Keyed("add", addButton),
      Keyed("duplicate", iconAction(app, "scene.duplicate", IconName.Copy, "Duplicate the selected object")),
      Keyed("delete", iconAction(app, "scene.delete", IconName.Trash, "Delete the selected object"))
    ], EditorStyles.actionRowStyle())));
    rows.push(Keyed("search", SearchField(search, setSearch, null, "Search objects...")));
    final searchText = search.trim().toLowerCase();
    if (searchText != "") {
      final tokens = app.appearance.theme.tokens;
      var found = false;
      for (key in app.treeModel.visibilityChildren("scene")) {
        if (matchesSearch(app, key, searchText)) {
          found = true;
          break;
        }
      }
      // The tree would still list the selected row here, as if it had been found.
      if (!found) {
        rows.push(Keyed("no-matches", Text("No matching objects", null, tokens.textSecondary)));
        // The field's own clear button is already named "Clear search".
        rows.push(Keyed("clear-search", Button("Clear search", null, () -> setSearch(""), true,
          ButtonVariant.Secondary, accessibilityLabel: "Clear search and show all objects")));
        return Column(rows, treeStyle);
      }
      final selected = app.treeModel.selectionKey();
      if (selected != "scene" && !matchesSearch(app, selected, searchText)) {
        rows.push(Keyed("selection-note",
          Text("The selected row is also listed, but does not match.", null, tokens.textSecondary,
          TextStyleOverride.text(Length.px(12.0)))));
      }
    }
    rows.push(Keyed(search != "" ? "filtered-tree" : "tree", HierarchyTreeView(tree, () -> {
      // The scene's selection, which the tree follows: a click has already moved it before the tree builds again.
      final selected = app.treeModel.selectionKey();
      if (selected != "scene" && !app.documents.blocked()) app.treeModel.toggleVisibility(selected);
    })));
    if (searchText == "" && app.scene.objects.length == 0) {
      rows.push(Keyed("empty-scene-hint",
        Text("Scene is empty · click + Add above to insert a shape or CAD part.",
        LayoutStyle {width = LayoutAxis.grow(), padding = Insets(4.0, 6.0, 4.0, 4.0)},
        app.appearance.theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))));
    }
    return Column(rows, treeStyle);
  }

  /** Retained by the observable scene and search fields; the tree tracks model fields for its own rows. */
  public static function build(app:EditorApp, context:BuildContext):View {
    final search = app.chrome.hierarchySearch;
    final workbenchView = app.session.workbenches().findHierarchyView(app, context,
      minHeight -> buildTreeView(app, search, minHeight));
    if (workbenchView != null) return workbenchView;
    final treeStyle = EditorStyles.fillStyle();
    treeStyle.padding = Insets(10.0, 10.0, 10.0, 10.0);
    treeStyle.background = app.appearance.theme.tokens.surface;
    treeStyle.childGap = 6.0;
    final tree = buildTreeView(app, search);
    return buildScenePanel(app, context, search, tree, treeStyle);
  }
}
