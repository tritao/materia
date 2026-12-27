package app.editor.chrome;

import app.Main.ReferenceEditorApp;
import app.core.ui.EditorStyles;
import app.core.ui.EditorWorkspaceLayout;
import app.editor.viewport.ViewportOrientationCube;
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
import machinekit.ui.CncWorkbench;

/** The editor's menus, popups and dialogs: everything that opens over the workspace. */
class EditorMenus {
  /** The open menus, popups and dialogs over the workspace, in stacking order. A document dialog replaces them all. */
  public static function layers(app:ReferenceEditorApp):Array<StackChild> {
    final layers:Array<StackChild> = [];
    if (app.chrome.toolbarMenuVisible) layers.push(moreActionsLayer(app));
    if (app.chrome.contextMenuVisible) layers.push(sceneContextLayer(app));
    if (app.chrome.hierarchyAddVisible) layers.push(addObjectLayer(app));
    if (app.chrome.hierarchyMenuVisible) layers.push(hierarchyObjectLayer(app));
    if (app.chrome.renameId != null) layers.push(renameLayer(app));
    if (app.chrome.visibilityPopupVisible) layers.push(visibilityLayer(app));
    if (app.chrome.viewportOptionsVisible) layers.push(viewOptionsLayer(app));
    if (app.chrome.viewAngleMenuVisible) layers.push(viewAngleLayer(app));
    final settings = app.settingsPanel;
    if (settings != null) layers.push(settingsLayer(app, settings));
    if (app.chrome.paletteVisible) layers.push(paletteLayer(app));
    return layers;
  }

  /** The More menu of the file bar: what the narrow bar leaves out, the settings, and every general panel. */
  static function moreActionsLayer(app:ReferenceEditorApp):StackChild {
    final ids = [
      "editor.new-part",
      "editor.save-as",
      "scene.export-step"
    ];
    final domainIds = app.activeDomain()?.moreMenuCommandIds(app.session);
    if (domainIds != null) {
      for (id in domainIds) ids.push(id);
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
    ]) {
      ids.push(id);
    }
    final items = [for (id in ids) commandItem(app, id)];
    items.push(MenuItem.section("panels-heading", "Panels", true));
    for (entry in EditorWorkspaceLayout.GENERAL_PANELS)
      items.push(commandItem(app, "workspace.show." + entry.name, app.workspace.get(entry.panel)?.title));
    items.push(commandItem(app, "workspace.reset", null, true));
    final toolbarMenu = Menu(items, Math.max(8.0, app.viewportWidth - 228.0), EditorChrome.FILE_BAR_HEIGHT, () -> {
      app.chrome.toolbarMenuVisible = false;
      app.invalidateView();
    });
    return StackChild("editor-more-menu", toolbarMenu, 0.0, 0.0, 25);
  }

  /** The context menu of the 3D view. */
  static function sceneContextLayer(app:ReferenceEditorApp):StackChild {
    final items = [
      commandItem(app, "scene.frame-selected"),
      commandItem(app, "scene.fit-all"),
      MenuItem("visibility",
        "Show / hide",
        () -> app.treeModel.toggleVisibility(app.treeModel.selectionKey()),
        !app.documents.blocked(), null, true),
      MenuItem("isolate", "Isolate selected", () -> app.treeModel.isolateSelected(), !app.documents.blocked()),
      MenuItem("show-all", "Show all", () -> app.treeModel.showAll(), !app.documents.blocked()),
      commandItem(app, "scene.duplicate", null, true),
      commandItem(app, "scene.delete"),
      commandItem(app, "scene.add-face-hole"),
      commandItem(app, "assembly.mate-planar", null, true),
      commandItem(app, "assembly.mate-coaxial"),
      commandItem(app, "assembly.mate-parallel"),
      commandItem(app, "assembly.mate-perpendicular"),
      commandItem(app, "assembly.convert-to-joint")
    ];
    final menu = Menu(items, app.chrome.contextMenuX, app.chrome.contextMenuY, () -> {
      app.chrome.contextMenuVisible = false;
      app.invalidateView();
    });
    return StackChild("scene-context-menu", menu, 0.0, 0.0, 25);
  }

  /** The Add object menu of the hierarchy. */
  static function addObjectLayer(app:ReferenceEditorApp):StackChild {
    final items = SceneAddMenu.items(app.commands, app.ui.commandContext, app.invalidateView);
    final addMenu = Menu(items, app.chrome.hierarchyAddX, app.chrome.hierarchyAddY, () -> {
      app.chrome.hierarchyAddVisible = false;
      app.invalidateView();
    });
    return StackChild("hierarchy-add-menu", addMenu, 0.0, 0.0, 25);
  }

  /** The menu of one hierarchy row. */
  static function hierarchyObjectLayer(app:ReferenceEditorApp):StackChild {
    final sceneLink = app.projectVariants.navigation(app.treeModel.selectionKey());
    final copiedItem = SceneTreeReference.capture(app.treeModel, app.treeModel.selectionKey(),
      app.session.projectReference ?? app.session.path, app.session.projectVariant);
    final objectItems = SceneTreeReference.copyItems(copiedItem, text -> {
      app.ui.clipboard.writeText(text);
      app.chrome.hierarchyMenuVisible = false;
      app.invalidateView();
    }).concat([MenuItem("visibility",
      "Show / hide (Space)",
      () -> app.treeModel.toggleVisibility(app.treeModel.selectionKey()),
      !app.documents.blocked(), null, true), MenuItem("isolate",
      "Isolate selected",
      () -> app.treeModel.isolateSelected(),
      !app.documents.blocked()), MenuItem("show-all",
      "Show all",
      () -> app.treeModel.showAll(),
      !app.documents.blocked()), MenuItem("rename",
      "Rename (F2)",
      () -> app.startRename(app.treeModel.selectionKey()),
      app.canEditObjects() && app.scene.object(app.treeModel.selectionKey()) != null),
      MenuItem("reset-name", "Reset name", () -> {
        app.session.resetName(app.treeModel.selectionKey());
        app.chrome.hierarchyMenuVisible = false;
        app.invalidateView();
      }, app.canEditObjects() && app.scene.object(app.treeModel.selectionKey()) != null
        && app.session.generatedName(app.treeModel.selectionKey()) != null), MenuItem("duplicate",
        "Duplicate",
        () -> app.commands.execute("scene.duplicate"),
        {final command = app.commands.get("scene.duplicate");
    command != null && command.isEnabled(app.ui.commandContext);
    }), MenuItem("delete",
      "Delete",
      () -> app.commands.execute("scene.delete"),
      {final command = app.commands.get("scene.delete");
    command != null && command.isEnabled(app.ui.commandContext);
    }), MenuItem("frame",
      "Frame selected",
      () -> app.commands.execute("scene.frame-selected"),
      app.scene.object(app.scene.selectedId) != null)]);
    if (sceneLink != null) {
      objectItems.unshift(MenuItem("open-linked-scene", sceneLink.label, () -> {
        app.projectVariants.navigate(sceneLink);
        app.chrome.hierarchyMenuVisible = false;
        app.invalidateView();
      }, app.projectVariants.snapshot().switchAllowed));
    }
    final objectMenu = Menu(objectItems, app.chrome.hierarchyMenuX, app.chrome.hierarchyMenuY, () -> {
      app.chrome.hierarchyMenuVisible = false;
      app.invalidateView();
    });
    return StackChild("hierarchy-object-menu", objectMenu, 0.0, 0.0, 26);
  }

  /** The Rename object dialog. */
  static function renameLayer(app:ReferenceEditorApp):StackChild {
    return StackChild("hierarchy-rename-dialog",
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
    return StackChild("component-visibility",
      VisibilityPanel.popup(app.treeModel, app.chrome.visibilityPopupX,
      app.chrome.visibilityPopupY, app.viewportWidth, app.viewportHeight, !app.documents.blocked(), () -> {
        app.chrome.visibilityPopupVisible = false;
        app.invalidateView();
      }), 0, 0, 25, LayoutAxis.grow(), LayoutAxis.grow());
  }

  /** The View options menu: grid, lighting and display. */
  static function viewOptionsLayer(app:ReferenceEditorApp):StackChild {
    final items:Array<MenuItem> = [];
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
    final options = Menu(items, app.chrome.viewportOptionsX, app.chrome.viewportOptionsY, () -> {
      app.chrome.viewportOptionsVisible = false;
      app.invalidateView();
    });
    return StackChild("viewport-options-menu", options, 0.0, 0.0, 25);
  }

  /** The view angle menu. */
  static function viewAngleLayer(app:ReferenceEditorApp):StackChild {
    final angleMenu = Menu([MenuItem("default", "Default perspective", () -> {
      app.perspectiveViewport?.resetView();
    }),
      MenuItem("iso", "Isometric", () -> {
      app.perspectiveViewport?.applyOrientationTarget(ViewportOrientationCube.ISO);
    }),
      MenuItem("top", "Top view", () -> {
      app.perspectiveViewport?.applyOrientationTarget(ViewportOrientationCube.TOP);
    }),
      MenuItem("bottom", "Bottom view", () -> {
      app.perspectiveViewport?.applyOrientationTarget(ViewportOrientationCube.BOTTOM);
    }),
      MenuItem("front", "Front view", () -> {
      app.perspectiveViewport?.applyOrientationTarget(ViewportOrientationCube.FRONT);
    }),
      MenuItem("back", "Back view", () -> {
      app.perspectiveViewport?.applyOrientationTarget(ViewportOrientationCube.BACK);
    }),
      MenuItem("right", "Right view", () -> {
      app.perspectiveViewport?.applyOrientationTarget(ViewportOrientationCube.RIGHT);
    }),
      MenuItem("left", "Left view", () -> {
      app.perspectiveViewport?.applyOrientationTarget(ViewportOrientationCube.LEFT);
    })], app.chrome.viewAngleMenuX, app.chrome.viewAngleMenuY, () -> {
      app.chrome.viewAngleMenuVisible = false;
      app.invalidateView();
    });
    return StackChild("view-angle-menu", angleMenu, 0.0, 0.0, 25);
  }

  /** The Editor Settings dialog. */
  static function settingsLayer(app:ReferenceEditorApp, panel:SettingsPanelController):StackChild {
    return StackChild("editor-settings-dialog",
      settingsDialog(app, panel),
      0.0,
      0.0,
      45,
      LayoutAxis.grow(),
      LayoutAxis.grow());
  }

  /** The command palette. */
  static function paletteLayer(app:ReferenceEditorApp):StackChild {
    final palette = CommandPalette(app.commands, app.ui.commandContext, 0.0, 0.0, "", () -> {
      app.chrome.paletteVisible = false;
      app.invalidateView();
    }, _ -> {
      app.log("Command executed from palette");
      app.invalidateView();
    }, centered: true);
    return StackChild("command-palette",
      palette, 0.0, 0.0, 1000, LayoutAxis.grow(), LayoutAxis.grow());
  }

  /** A menu item that runs a registered command, with its enablement, check mark and current shortcut. */
  static function commandItem(app:ReferenceEditorApp, id:String, ?label:String, separatorBefore:Bool = false):MenuItem {
    final command = app.commands.get(id);
    if (command == null) throw 'Unknown menu command "$id"';
    final shortcuts = app.commands.shortcutsFor(id);
    return MenuItem(id, label ?? command.label, () -> app.commands.executeContext(id, app.ui.commandContext),
      command.isEnabled(app.ui.commandContext), shortcuts.length == 0 ? null : shortcuts[0].label(), separatorBefore,
      false, command.isChecked(app.ui.commandContext));
  }

  static function settingsDialog(app:ReferenceEditorApp, panel:SettingsPanelController):View {
    final body = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(Math.max(240.0, Math.min(640.0, app.viewportHeight - 200.0))),
      direction = LayoutDirection.TopToBottom
    };
    final close = Button("Close", null, app.closeSettings);
    final closeRow = LayoutStyle {width = LayoutAxis.grow(), childDistribution = LayoutDistribution.Center};
    final content = Column([
      Keyed("panel",
        Column([Keyed("tabs",
        Tabs([
          TabItem("general", "General", SettingsPanel(panel)),
          TabItem("shortcuts", "Shortcuts",
            app.shortcutsPanel == null ? Text("") : ShortcutsPanel(app.shortcutsPanel))
        ],
        app.settingsTab,
        app.showSettingsTab,
        EditorStyles.fillStyle(),
        null,
        null,
        null,
        null,
        TabsSelectionMode.Controlled))],
        body)),
      Keyed("actions", Row([Keyed("close", close)], closeRow))
    ],
      EditorStyles.actionColumnStyle());
    return Dialog("Editor Settings",
      content,
      app.closeSettings,
      Math.max(360.0, Math.min(960.0, app.viewportWidth - 80.0)));
  }

  static function renameDialog(app:ReferenceEditorApp):View {
    final fieldStyle = LayoutStyle();
    fieldStyle.width = LayoutAxis.stretch();
    final field = TextField(app.chrome.renameValue, value -> app.chrome.renameValue = value, style: fieldStyle,
      label: "Object name", onSubmit: _ -> app.finishRename());
    final confirm = Button("Rename", null, app.finishRename, null, ButtonVariant.Primary);
    final content = Column([
      Keyed("name", field),
      Keyed("actions",
        Row([
          Keyed("save", confirm),
          Keyed("cancel", Button("Cancel", null, () -> app.chrome.renameId = null))
        ],
        EditorStyles.actionRowStyle()))
    ],
      EditorStyles.actionColumnStyle());
    return Dialog("Rename object", content, () -> app.chrome.renameId = null, 360.0);
  }

  /** Asks before another tab takes over: the simulation belongs to the active document and does not outlive the switch. */
  static function makeTabSwitchDialog(app:ReferenceEditorApp):View {
    final keep = () -> app.project.TabSessionController.resolvePendingTab(app, false);
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 12.0, padding = Insets(16, 16, 16, 16)};
    return Dialog("Stop simulation and switch?", Column([
      Keyed("message", Text("Switching tabs stops the simulation of " + app.session.label()
        + " and discards its progress. The document itself does not change.", null, null,
        TextStyleOverride.paragraph(TextWrap.WordCharacter))),
      Keyed("buttons", Row([
        Keyed("switch", Button("Stop and switch", null,
          () -> app.project.TabSessionController.resolvePendingTab(app, true), null,
          ButtonVariant.Primary)),
        Keyed("keep", Button("Keep running", null, keep))
      ]))
    ], style), keep, 520.0, dismissOnOutside: false);
  }

  public static function makeDocumentDialog(app:ReferenceEditorApp):Null<View> {
    final printer = CncWorkbench.existingPrinter(app);
    if (printer != null) {
      final _ = printer.revision;
      final asked = printer.link.confirmation;
      if (asked != null && !app.documents.needsConfirmation() && !app.documents.needsTrustConfirmation()
        && app.documents.error == null) {
        final close = () -> {
          printer.link.dismissConfirmation();
          printer.reportedConfirmation = null;
          printer.revision++;
          app.invalidateView();
        };
        final body = LayoutStyle {width = LayoutAxis.grow(), childGap = 12.0, padding = Insets(16, 16, 16, 16)};
        return Dialog(asked.title, Column([Keyed("message", Text(asked.detail)),
          Keyed("buttons", Row([Keyed("dismiss", Button("Go back", null, close)),
          Keyed("confirm", Button(asked.confirmLabel, null, () -> {
            printer.link.confirm();
            printer.reportedConfirmation = printer.link.confirmation;
            printer.revision++;
            app.invalidateView();
          }, null, ButtonVariant.Primary))]))], body), close, 520.0, dismissOnOutside: false);
      }
    }
    if (!app.documents.needsConfirmation() && !app.documents.needsTrustConfirmation() && app.documents.error == null)
      return app.tabs.pendingTab == null ? null : makeTabSwitchDialog(app);
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 12.0, padding = Insets(16, 16, 16, 16)};
    final buttons:Array<Keyed> = [];
    var title = "Unsaved changes";
    var message = "Save changes to " + app.session.label() + " before continuing?";
    var dismiss = () -> app.documents.resolve("cancel");
    if (app.documents.needsTrustConfirmation()) {
      title = "Run project code?";
      message = "Opening this file runs registered code: " + app.documents.trustReference;
      dismiss = () -> app.documents.resolveTrust(false);
      final run = Button("Run code and open", null, () -> app.documents.resolveTrust(true), null,
        ButtonVariant.Primary);
      buttons.push(Keyed("run", run));
      buttons.push(Keyed("cancel", Button("Cancel", null, dismiss)));
    } else if (app.documents.error != null) {
      title = "Scene document error";
      message = app.documents.error;
      dismiss = app.documents.dismissError;
      buttons.push(Keyed("close", Button("Close", null, app.documents.dismissError)));
    } else {
      final unfinished = app.documents.unfinishedEdit();
      final codeProblem = app.documents.codeProblem;
      if (unfinished != null) {
        title = "Unfinished edit";
        message = 'The edit to "$unfinished" is not applied. Apply it before saving ' + app.session.label() + "?";
      } else if (codeProblem != null) {
        title = "Code has an error";
        message = 'The text in Code cannot be saved: $codeProblem\n\nThe last valid version of ' + app.session.label()
          + " can be saved without that text.";
      }
      final save = codeProblem != null
        ? Button("Save last valid version", null, () -> app.documents.resolve("save-valid"), null,
        ButtonVariant.Primary)
        : Button(unfinished == null ? "Save" : "Apply and save", null, () -> app.documents.resolve("save"), null,
        ButtonVariant.Primary);
      buttons.push(Keyed("save", save));
      if (unfinished != null) {
        buttons.push(Keyed("discard-edit",
          Button("Discard edit and save", null, () -> app.documents.resolve("discard-edit"))));
      }
      if (!app.documents.confirmingSave()) {
        buttons.push(Keyed("discard",
          Button(unfinished == null && codeProblem == null ? "Discard" : "Don't save", null,
          () -> app.documents.resolve("discard"))));
      }
      buttons.push(Keyed("cancel", Button("Cancel", null, dismiss)));
    }
    final content = Column([Keyed("message", Text(message)), Keyed("buttons", Row(buttons))],
      style);
    final dialog = Dialog(title, content, dismiss, 520.0, dismissOnOutside: false);
    return dialog;
  }
}
