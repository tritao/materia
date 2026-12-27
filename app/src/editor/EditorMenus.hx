package app.editor;

import app.EditorWorkspaceLayout;
import app.Main.ReferenceEditorApp;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.settings.SettingsPanel;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.settings.ShortcutsPanel;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandPalette;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Tabs;
import haxeon.ui.widgets.controls.Tabs.TabItem;
import haxeon.ui.widgets.controls.Tabs.TabsSelectionMode;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.overlays.Dialog;
import haxeon.ui.widgets.overlays.Menu;
import haxeon.ui.widgets.overlays.Menu.MenuItem;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

/** The editor's menus, popups and dialogs: everything that opens over the workspace. */
class EditorMenus {
  /** The open menus, popups and dialogs over the workspace, in stacking order. A document dialog replaces them all. */
  public static function layers(app:ReferenceEditorApp):Array<StackChild> {
    var layers:Array<StackChild> = [];
    if (app.toolbarMenuVisible) layers.push(moreActionsLayer(app));
    if (app.contextMenuVisible) layers.push(sceneContextLayer(app));
    if (app.hierarchyAddVisible) layers.push(addObjectLayer(app));
    if (app.hierarchyMenuVisible) layers.push(hierarchyObjectLayer(app));
    if (app.renameId != null) layers.push(renameLayer(app));
    if (app.visibilityPopupVisible) layers.push(visibilityLayer(app));
    if (app.viewportOptionsVisible) layers.push(viewOptionsLayer(app));
    if (app.viewAngleMenuVisible) layers.push(viewAngleLayer(app));
    final settings = app.settingsPanel;
    if (settings != null) layers.push(settingsLayer(app, settings));
    if (app.paletteVisible) layers.push(paletteLayer(app));
    return layers;
  }

  /** The More menu of the file bar: what the narrow bar leaves out, the settings, and every general panel. */
  static function moreActionsLayer(app:ReferenceEditorApp):StackChild {
    final ids = [
      "editor.new-part",
      "editor.save-as",
      "scene.export-step"
    ];
    if (app.session.blueprintAssembly != null) {
      ids.push("assembly.export-stl");
      ids.push("assembly.export-bom-json");
      ids.push("assembly.export-bom-csv");
      ids.push("assembly.export-mjcf");
      ids.push("assembly.export-drawing-pdf");
      ids.push("assembly.export-drawing-svg");
      ids.push("assembly.export-drawing-dxf");
      ids.push("assembly.export-bundle");
    }
    for (id in [
      "editor.undo",
      "editor.redo",
      "scene.frame-selected",
      "scene.fit-all",
      "scene.reset-perspective",
      "scene.lighting-studio",
      "scene.lighting-soft",
      "scene.lighting-contrast",
      "scene.toggle-grid",
      "scene.toggle-simulation-overlays",
      "editor.toggle-dark-theme",
      "start.show",
      "editor.command-palette",
      "editor.settings"
    ]) ids.push(id);
    var items = [for (id in ids) commandItem(app, id)];
    items.push(MenuItem.section("panels-heading", "Panels", true));
    for (entry in EditorWorkspaceLayout.GENERAL_PANELS)
      items.push(commandItem(app, "workspace.show." + entry.name, app.workspace.get(entry.panel)?.title));
    items.push(commandItem(app, "workspace.reset", null, true));
    var toolbarMenu = new Menu(items, Math.max(8.0, app.viewportWidth - 228.0), EditorChrome.FILE_BAR_HEIGHT, () -> {
      app.toolbarMenuVisible = false;
      app.invalidateView();
    });
    return new StackChild("editor-more-menu", toolbarMenu, 0.0, 0.0, 25);
  }

  /** The context menu of the 3D view. */
  static function sceneContextLayer(app:ReferenceEditorApp):StackChild {
    var items = [
      commandItem(app, "scene.frame-selected"),
      commandItem(app, "scene.fit-all"),
      new MenuItem("visibility",
        "Show / hide",
        () -> app.treeModel.toggleVisibility(app.treeModel.selectionKey()),
        !app.documents.blocked(), null, true),
      new MenuItem("isolate", "Isolate selected", () -> app.treeModel.isolateSelected(), !app.documents.blocked()),
      new MenuItem("show-all", "Show all", () -> app.treeModel.showAll(), !app.documents.blocked()),
      commandItem(app, "scene.duplicate", null, true),
      commandItem(app, "scene.delete"),
      commandItem(app, "scene.add-face-hole"),
      commandItem(app, "assembly.mate-planar", null, true),
      commandItem(app, "assembly.mate-coaxial"),
      commandItem(app, "assembly.mate-parallel"),
      commandItem(app, "assembly.mate-perpendicular"),
      commandItem(app, "assembly.convert-to-joint")
    ];
    var menu = new Menu(items, app.contextMenuX, app.contextMenuY, () -> {
      app.contextMenuVisible = false;
      app.invalidateView();
    });
    return new StackChild("scene-context-menu", menu, 0.0, 0.0, 25);
  }

  /** The Add object menu of the hierarchy. */
  static function addObjectLayer(app:ReferenceEditorApp):StackChild {
    var items = SceneAddMenu.items(app.commands, app.ui.commandContext, app.invalidateView);
    var addMenu = new Menu(items, app.hierarchyAddX, app.hierarchyAddY, () -> {
      app.hierarchyAddVisible = false;
      app.invalidateView();
    });
    return new StackChild("hierarchy-add-menu", addMenu, 0.0, 0.0, 25);
  }

  /** The menu of one hierarchy row. */
  static function hierarchyObjectLayer(app:ReferenceEditorApp):StackChild {
    var sceneLink = app.projectVariants.navigation(app.treeModel.selectionKey());
    var copiedItem = SceneTreeReference.capture(app.treeModel, app.treeModel.selectionKey(),
      app.session.projectReference ?? app.session.path, app.session.projectVariant);
    var objectItems = SceneTreeReference.copyItems(copiedItem, text -> {
      app.ui.clipboard.writeText(text);
      app.hierarchyMenuVisible = false;
      app.invalidateView();
    }).concat([new MenuItem("visibility",
      "Show / hide (Space)",
      () -> app.treeModel.toggleVisibility(app.treeModel.selectionKey()),
      !app.documents.blocked(), null, true), new MenuItem("isolate",
      "Isolate selected",
      () -> app.treeModel.isolateSelected(),
      !app.documents.blocked()), new MenuItem("show-all",
      "Show all",
      () -> app.treeModel.showAll(),
      !app.documents.blocked()), new MenuItem("rename",
      "Rename (F2)",
      () -> app.startRename(app.treeModel.selectionKey()),
      app.canEditObjects() && app.scene.object(app.treeModel.selectionKey()) != null),
      new MenuItem("reset-name", "Reset name", () -> {
        app.session.resetName(app.treeModel.selectionKey());
        app.hierarchyMenuVisible = false;
        app.invalidateView();
      }, app.canEditObjects() && app.scene.object(app.treeModel.selectionKey()) != null
        && app.session.generatedName(app.treeModel.selectionKey()) != null), new MenuItem("duplicate",
        "Duplicate",
        () -> app.commands.execute("scene.duplicate"),
        {var command = app.commands.get("scene.duplicate");
    command != null && command.isEnabled(app.ui.commandContext);
    }), new MenuItem("delete",
      "Delete",
      () -> app.commands.execute("scene.delete"),
      {var command = app.commands.get("scene.delete");
    command != null && command.isEnabled(app.ui.commandContext);
    }), new MenuItem("frame",
      "Frame selected",
      () -> app.commands.execute("scene.frame-selected"),
      app.scene.object(app.scene.selectedId) != null)]);
    if (sceneLink != null) objectItems.unshift(new MenuItem("open-linked-scene", sceneLink.label, () -> {
      app.projectVariants.navigate(sceneLink);
      app.hierarchyMenuVisible = false;
      app.invalidateView();
    }, app.projectVariants.snapshot().switchAllowed));
    var objectMenu = new Menu(objectItems, app.hierarchyMenuX, app.hierarchyMenuY, () -> {
      app.hierarchyMenuVisible = false;
      app.invalidateView();
    });
    return new StackChild("hierarchy-object-menu", objectMenu, 0.0, 0.0, 26);
  }

  /** The Rename object dialog. */
  static function renameLayer(app:ReferenceEditorApp):StackChild {
    return new StackChild("hierarchy-rename-dialog",
      renameDialog(app),
      0.0,
      0.0,
      40,
      LayoutAxis.grow(),
      LayoutAxis.grow());
  }

  /** The Component visibility popup. */
  static function visibilityLayer(app:ReferenceEditorApp):StackChild {
    app.treeModel.canChangeVisibility = () -> !app.documents.blocked();
    app.treeModel.onVisibilityChanged = () -> {
      app.invalidateView();
    };
    return new StackChild("component-visibility",
      VisibilityPanel.popup(app.treeModel, app.visibilityPopupX,
      app.visibilityPopupY, app.viewportWidth, app.viewportHeight, !app.documents.blocked(), () -> {
        app.visibilityPopupVisible = false;
        app.invalidateView();
      }), 0, 0, 25, LayoutAxis.grow(), LayoutAxis.grow());
  }

  /** The View options menu: grid, lighting and display. */
  static function viewOptionsLayer(app:ReferenceEditorApp):StackChild {
    var items:Array<MenuItem> = [];
    function section(key:String, label:String, ids:Array<String>):Void {
      items.push(MenuItem.section(key, label, items.length > 0));
      for (id in ids) items.push(commandItem(app, id));
    }
    section("grid-heading", "Grid",
      ["scene.grid-spacing-0.1", "scene.grid-spacing-0.2", "scene.grid-spacing-0.5"]);
    section("lighting-heading", "Lighting",
      ["scene.lighting-studio", "scene.lighting-soft", "scene.lighting-contrast"]);
    section("display-heading", "Display", [
      "scene.antialiasing-off",
      "scene.antialiasing-2x",
      "scene.antialiasing-4x",
      "scene.toggle-collisions",
      "scene.toggle-cosmetic-threads",
      "scene.toggle-services",
      "scene.toggle-simulation-overlays",
      "scene.toggle-sensors",
      "scene.toggle-sensor-readings",
      "scene.toggle-link-frames",
      "scene.toggle-collision-details",
      "scene.toggle-annotations-through-geometry"
    ]);
    var options = new Menu(items, app.viewportOptionsX, app.viewportOptionsY, () -> {
      app.viewportOptionsVisible = false;
      app.invalidateView();
    });
    return new StackChild("viewport-options-menu", options, 0.0, 0.0, 25);
  }

  /** The view angle menu. */
  static function viewAngleLayer(app:ReferenceEditorApp):StackChild {
    var angleMenu = new Menu([new MenuItem("default", "Default perspective", () -> {
      if (app.perspectiveViewport != null) app.perspectiveViewport.resetView();
    }),
      new MenuItem("iso", "Isometric", () -> {
      if (app.perspectiveViewport != null) app.perspectiveViewport.applyOrientationTarget(ViewportOrientationCube.ISO);
    }),
      new MenuItem("top", "Top view", () -> {
      if (app.perspectiveViewport != null) app.perspectiveViewport.applyOrientationTarget(ViewportOrientationCube.TOP);
    }),
      new MenuItem("bottom", "Bottom view", () -> {
      if (app.perspectiveViewport != null)
        app.perspectiveViewport.applyOrientationTarget(ViewportOrientationCube.BOTTOM);
    }),
      new MenuItem("front", "Front view", () -> {
      if (app.perspectiveViewport != null)
        app.perspectiveViewport.applyOrientationTarget(ViewportOrientationCube.FRONT);
    }),
      new MenuItem("back", "Back view", () -> {
      if (app.perspectiveViewport != null)
        app.perspectiveViewport.applyOrientationTarget(ViewportOrientationCube.BACK);
    }),
      new MenuItem("right", "Right view", () -> {
      if (app.perspectiveViewport != null)
        app.perspectiveViewport.applyOrientationTarget(ViewportOrientationCube.RIGHT);
    }),
      new MenuItem("left", "Left view", () -> {
      if (app.perspectiveViewport != null)
        app.perspectiveViewport.applyOrientationTarget(ViewportOrientationCube.LEFT);
    })], app.viewAngleMenuX, app.viewAngleMenuY, () -> {
      app.viewAngleMenuVisible = false;
      app.invalidateView();
    });
    return new StackChild("view-angle-menu", angleMenu, 0.0, 0.0, 25);
  }

  /** The Editor Settings dialog. */
  static function settingsLayer(app:ReferenceEditorApp, panel:SettingsPanelController):StackChild {
    return new StackChild("editor-settings-dialog",
      settingsDialog(app, panel),
      0.0,
      0.0,
      45,
      LayoutAxis.grow(),
      LayoutAxis.grow());
  }

  /** The command palette. */
  static function paletteLayer(app:ReferenceEditorApp):StackChild {
    var palette = new CommandPalette(app.commands, app.ui.commandContext, 0.0, 0.0, "", () -> {
      app.paletteVisible = false;
      app.invalidateView();
    }, _ -> {
      app.log("Command executed from palette");
      app.invalidateView();
    }, centered: true);
    return new StackChild("command-palette",
      palette, 0.0, 0.0, 1000, LayoutAxis.grow(), LayoutAxis.grow());
  }

  /** A menu item that runs a registered command, with its enablement, check mark and current shortcut. */
  static function commandItem(app:ReferenceEditorApp, id:String, ?label:String, separatorBefore:Bool = false):MenuItem {
    var command = app.commands.get(id);
    if (command == null) throw 'Unknown menu command "$id"';
    var shortcuts = app.commands.shortcutsFor(id);
    return new MenuItem(id, label ?? command.label, () -> app.commands.executeContext(id, app.ui.commandContext),
      command.isEnabled(app.ui.commandContext), shortcuts.length == 0 ? null : shortcuts[0].label(), separatorBefore,
      false, command.isChecked(app.ui.commandContext));
  }

  static function settingsDialog(app:ReferenceEditorApp, panel:SettingsPanelController):View {
    var body = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(Math.max(240.0, Math.min(640.0, app.viewportHeight - 200.0))),
      direction = LayoutDirection.TopToBottom
    };
    var close = new Button("Close", null, app.closeSettings);
    var closeRow = new LayoutStyle {width = LayoutAxis.grow(), childDistribution = LayoutDistribution.Center};
    var content = new Column([
      new Keyed("panel",
        new Column([new Keyed("tabs",
        new Tabs([
          new TabItem("general", "General", new SettingsPanel(panel)),
          new TabItem("shortcuts", "Shortcuts",
            app.shortcutsPanel == null ? new Text("") : new ShortcutsPanel(app.shortcutsPanel))
        ],
        app.settingsTab,
        app.showSettingsTab,
        ReferenceEditorApp.fillStyle(),
        null,
        null,
        null,
        null,
        TabsSelectionMode.Controlled))],
        body)),
      new Keyed("actions", new Row([new Keyed("close", close)], closeRow))
    ],
      ReferenceEditorApp.actionColumnStyle());
    return new Dialog("Editor Settings",
      content,
      app.closeSettings,
      Math.max(360.0, Math.min(960.0, app.viewportWidth - 80.0)));
  }

  static function renameDialog(app:ReferenceEditorApp):View {
    var fieldStyle = new LayoutStyle();
    fieldStyle.width = LayoutAxis.stretch();
    var field = new TextField(app.renameValue, value -> app.renameValue = value, style: fieldStyle,
      label: "Object name", onSubmit: _ -> app.finishRename());
    var confirm = new Button("Rename", null, app.finishRename, null, ButtonVariant.Primary);
    var content = new Column([
      new Keyed("name", field),
      new Keyed("actions",
        new Row([
          new Keyed("save", confirm),
          new Keyed("cancel", new Button("Cancel", null, () -> app.renameId = null))
        ],
        ReferenceEditorApp.actionRowStyle()))
    ],
      ReferenceEditorApp.actionColumnStyle());
    return new Dialog("Rename object", content, () -> app.renameId = null, 360.0);
  }

  /** Asks before another tab takes over: the simulation belongs to the active document and does not outlive the switch. */
  static function makeTabSwitchDialog(app:ReferenceEditorApp):View {
    var keep = () -> app.resolvePendingTab(false);
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 12.0, padding = new Insets(16, 16, 16, 16)};
    return new Dialog("Stop simulation and switch?", new Column([
      new Keyed("message", new Text("Switching tabs stops the simulation of " + app.session.label()
        + " and discards its progress. The document itself does not change.", null, null,
        TextStyleOverride.paragraph(TextWrap.WordCharacter))),
      new Keyed("buttons", new Row([
        new Keyed("switch", new Button("Stop and switch", null, () -> app.resolvePendingTab(true), null,
          ButtonVariant.Primary)),
        new Keyed("keep", new Button("Keep running", null, keep))
      ]))
    ], style), keep, 520.0, dismissOnOutside: false);
  }

  public static function makeDocumentDialog(app:ReferenceEditorApp):Null<View> {
    var _ = app.printerRevision;
    var asked = app.printerLink.confirmation;
    if (asked != null && !app.documents.needsConfirmation() && !app.documents.needsTrustConfirmation()
      && app.documents.error == null) {
      var close = () -> {
        app.printerLink.dismissConfirmation();
        app.reportedPrinterConfirmation = null;
        app.printerRevision++;
        app.invalidateView();
      };
      var body = new LayoutStyle {width = LayoutAxis.grow(), childGap = 12.0, padding = new Insets(16, 16, 16, 16)};
      return new Dialog(asked.title, new Column([new Keyed("message", new Text(asked.detail)),
        new Keyed("buttons", new Row([new Keyed("dismiss", new Button("Go back", null, close)),
        new Keyed("confirm", new Button(asked.confirmLabel, null, () -> {
          app.printerLink.confirm();
          app.reportedPrinterConfirmation = app.printerLink.confirmation;
          app.printerRevision++;
          app.invalidateView();
        }, null, ButtonVariant.Primary))]))], body), close, 520.0, dismissOnOutside: false);
    }
    if (!app.documents.needsConfirmation() && !app.documents.needsTrustConfirmation() && app.documents.error == null)
      return app.pendingTab == null ? null : makeTabSwitchDialog(app);
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 12.0, padding = new Insets(16, 16, 16, 16)};
    var buttons:Array<Keyed> = [];
    var title = "Unsaved changes";
    var message = "Save changes to " + app.session.label() + " before continuing?";
    var dismiss = () -> app.documents.resolve("cancel");
    if (app.documents.needsTrustConfirmation()) {
      title = "Run project code?";
      message = "Opening this file runs registered code: " + app.documents.trustReference;
      dismiss = () -> app.documents.resolveTrust(false);
      var run = new Button("Run code and open", null, () -> app.documents.resolveTrust(true), null,
        ButtonVariant.Primary);
      buttons.push(new Keyed("run", run));
      buttons.push(new Keyed("cancel", new Button("Cancel", null, dismiss)));
    } else if (app.documents.error != null) {
      title = "Scene document error";
      message = app.documents.error;
      dismiss = app.documents.dismissError;
      buttons.push(new Keyed("close", new Button("Close", null, app.documents.dismissError)));
    } else {
      final unfinished = app.documents.unfinishedEdit(), codeProblem = app.documents.codeProblem;
      if (unfinished != null) {
        title = "Unfinished edit";
        message = 'The edit to "$unfinished" is not applied. Apply it before saving ' + app.session.label() + "?";
      } else if (codeProblem != null) {
        title = "Code has an error";
        message = 'The text in Code cannot be saved: $codeProblem\n\nThe last valid version of ' + app.session.label()
          + " can be saved without that text.";
      }
      var save = codeProblem != null
        ? new Button("Save last valid version", null, () -> app.documents.resolve("save-valid"), null,
        ButtonVariant.Primary)
        : new Button(unfinished == null ? "Save" : "Apply and save", null, () -> app.documents.resolve("save"), null,
        ButtonVariant.Primary);
      buttons.push(new Keyed("save", save));
      if (unfinished != null) buttons.push(new Keyed("discard-edit",
        new Button("Discard edit and save", null, () -> app.documents.resolve("discard-edit"))));
      if (!app.documents.confirmingSave()) buttons.push(new Keyed("discard",
        new Button(unfinished == null && codeProblem == null ? "Discard" : "Don't save", null,
        () -> app.documents.resolve("discard"))));
      buttons.push(new Keyed("cancel", new Button("Cancel", null, dismiss)));
    }
    var content = new Column([new Keyed("message", new Text(message)), new Keyed("buttons", new Row(buttons))],
      style);
    var dialog = new Dialog(title, content, dismiss, 520.0, dismissOnOutside: false);
    return dialog;
  }
}
