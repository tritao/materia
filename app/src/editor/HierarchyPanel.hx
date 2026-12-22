package app.editor;

import app.Main.ReferenceEditorApp;
import haxeon.ui.Length;
import haxeon.ui.Insets;
import haxeon.ui.LayoutStyle;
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
import haxeon.ui.widgets.text.Text;

/** Hierarchy dock panel. */
@:access(app.Main.ReferenceEditorApp) class HierarchyPanel {
  public static inline var SIMULATION_LOCK_HINT:String = "Simulation active. Press Design to edit.";

  /** Retained by the observable scene and search fields; the tree tracks model fields for its own rows. */
  public static function build(app:ReferenceEditorApp, context:BuildContext):View {
    var search = app.hierarchySearch;
    var addStyle = new LayoutStyle();
    addStyle.padding = new Insets(6.0, 8.0, 6.0, 8.0);
    addStyle.childGap = 5.0;
    var addButton = new Button("Add", addStyle, () -> {
      app.hierarchyAddVisible = true;
      app.invalidateView();
    }, null, ButtonVariant.Secondary, null, [app.EditorStyles.ToolbarButton], IconName.Plus, IconName.ChevronDown, null,
      null, null, null, null,
      null, event -> {
      var bounds = app.menuTriggerBounds(event);
      app.hierarchyAddX = Math.max(8.0, Math.min(app.viewportWidth - 228.0, bounds.x));
      app.hierarchyAddY = bounds.y + bounds.height + 4.0;
      app.hierarchyAddVisible = true;
      app.invalidateView();
    });
    var treeStyle = ReferenceEditorApp.fillStyle();
    treeStyle.padding = new Insets(10.0, 10.0, 10.0, 10.0);
    treeStyle.background = app.appearance.theme.tokens.surface;
    treeStyle.childGap = 6.0;
    var treeViewport = ReferenceEditorApp.fillStyle();
    // A search shows its own selection and expansion, as a tree of its own.
    var filtered = search != "";
    var treeController = filtered ? app.treeModel.filteredTreeController : app.treeModel.treeController;
    var tree = new TreeView(app.treeModel,
      treeViewport, app.treeModel.scrollController, 420.0, null, ["scene"], id -> {
        app.treeModel.selectKey(id);
        app.log("Selected " + id);
        app.invalidateView();
      }, id -> {
      app.treeModel.selectKey(id);
      app.commands.execute("scene.frame-selected");
      app.log("Framed " + id);
    }, null, null, onItemContextMenu: (id, event) -> {
      app.treeModel.selectKey(id);
      app.hierarchyMenuX = Math.max(8.0, Math.min(app.viewportWidth - 228.0, event.x));
      app.hierarchyMenuY = Math.max(8.0, Math.min(app.viewportHeight - 280.0, event.y));
      app.hierarchyMenuVisible = true;
      app.invalidateView();
    }, onItemRename: app.startRename, treeController:,
      // The tree follows the scene's selection: it opens the path to it and scrolls it into view when it moves.
      selectedPath: app.treeModel.selectionPath());
    app.treeModel.canChangeVisibility = () -> !app.documents.blocked();
    app.treeModel.onVisibilityChanged = app.invalidateView;
    if (app.scene.part != null) return new Column([
      new Keyed("heading", app.sectionHeading("PART")),
      new Keyed("tree", tree)
    ], treeStyle);
    var rows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("SCENE"))];
    if (app.simulation.isActive()) rows.push(new Keyed("simulation-hint",
      new Text(SIMULATION_LOCK_HINT, null, app.appearance.theme.tokens.textSecondary,
      TextStyleOverride.text(Length.px(12.0)))));
    return new Column(rows.concat([new Keyed("actions",
      new Row([
        new Keyed("add", addButton),
        new Keyed("duplicate", app.sceneAction("scene.duplicate", "", IconName.Copy, [app.EditorStyles.ToolbarButton])),
        new Keyed("delete", app.sceneAction("scene.delete", "", IconName.Trash, [app.EditorStyles.ToolbarButton]))
      ],
      ReferenceEditorApp.actionRowStyle())), new Keyed("search", new SearchField(search, value -> {
        app.hierarchySearch = value;
        app.treeModel.setFilter(value);
        app.invalidateView();
      }, null, "Search objects...")),
        new Keyed(filtered ? "filtered-tree" : "tree", new HierarchyTreeView(tree, () -> {
      // The scene's selection, which the tree follows: a click has already moved it before the tree builds again.
      var selected = app.treeModel.selectionKey();
      if (selected != "scene" && !app.documents.blocked()) app.treeModel.toggleVisibility(selected);
    }))]), treeStyle);
  }

}
