package app.chrome;

import app.scene.SceneTreeReference;
import app.scene.SelectionReference;

import app.EditorApp;
import app.commands.EditorDocumentCommands;
import haxeon.ui.widgets.layout.Box;
import app.core.ui.EditorMode;
import app.core.ui.EditorStyles;
import app.core.ui.EditorWorkspaceLayout;
import app.viewport.ViewportShortcutStrip;
import app.core.ui.EditorToolbarLayout.EditorToolbarDensity;
import haxeon.ui.component.ReadScope;
import app.core.workbench.DocumentDomain.WorkbenchDomains;
import app.project.ExampleLoadController;
import app.project.TabSessionController;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.Length;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockWorkspace;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Spinner;
import haxeon.ui.widgets.layout.AppShell;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Spacer;
import haxeon.ui.widgets.layout.Stack;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;

/** The editor's bars: file, mode and transport controls above the workspace, and the status bar below it. */
class EditorChrome {
  public static inline final FILE_BAR_HEIGHT:Float = 38.0;
  static inline final CONTEXT_BAR_HEIGHT:Float = 40.0;
  /** File tier, one-pixel divider, and mode/transport tier. */
  public static inline final TOOLBAR_HEIGHT:Float = 75.0;
  public static inline final STATUS_HEIGHT:Float = 28.0;
  static inline final STATUS_COPIED_SECONDS:Float = 1.5;

  /** Build the shared shell view tree for one host frame, after `updatePresentation`. */
  public static function buildShellView(app:EditorApp):View {
    if (app.componentLab != null) return app.componentLab.view(app.ui);
    final workspaceView = DockWorkspace(app.workspace, app.workspacePanelContents,
      availableHeight: Math.max(0.0, app.viewportHeight - TOOLBAR_HEIGHT - STATUS_HEIGHT));
    final layers:Array<StackChild> = [StackChild("workspace",
      workspaceView,
      0.0,
      0.0,
      0,
      LayoutAxis.grow(),
      LayoutAxis.grow())];
    final documentDialog = EditorMenus.makeDocumentDialog(app);
    if (documentDialog != null) {
      layers.push(StackChild("document-dialog",
        documentDialog,
        0.0,
        0.0,
        100,
        LayoutAxis.grow(),
        LayoutAxis.grow()));
    }
    final shellStyle = EditorStyles.fillStyle();
    shellStyle.background = app.appearance.canvas;
    final shell = AppShell(
      Stack(layers),
      // No hand-written key: the toolbar and its command buttons track the fields they read.
      ReadScope("editor-top-bar", context -> topBar(app, context)),
      null,
      null,
      shellStyle,
      null,
      ReadScope("editor-status-bar", context -> statusBar(app, context))
    );
    final windowLayers:Array<StackChild> = [StackChild("shell",
      shell,
      0.0,
      0.0,
      0,
      LayoutAxis.grow(),
      LayoutAxis.grow())];
    if (documentDialog == null) {
      for (layer in EditorMenus.layers(app)) windowLayers.push(layer);
    }
    return Stack(windowLayers);
  }

  /** Two tiers: file and document actions above, mode and simulation controls below. */
  public static function topBar(app:EditorApp, context:BuildContext):View {
    final compact = app.toolbarDensity != Full;
    final stack = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(TOOLBAR_HEIGHT),
      direction = LayoutDirection.TopToBottom
    };
    // The dock workspace is painted after the toolbar; without this its panels would cover the tooltips
    // that hang below the transport buttons.
    stack.zIndex = 20;
    final divider = Box(LayoutAxis.grow(), LayoutAxis.fixed(1.0),
      app.appearance.theme.tokens.border);
    return Column([
      Keyed("file", fileBar(app, context, compact)),
      Keyed("divider", divider),
      Keyed("context", contextBar(app, context, compact))
    ],
      stack);
  }

  static function toolbarRowStyle(height:Float, background:Color):LayoutStyle {
    final style = EditorStyles.fillStyle();
    style.height = LayoutAxis.fixed(height);
    style.direction = LayoutDirection.LeftToRight;
    style.childAlignY = LayoutAlignmentY.Center;
    style.childGap = 6.0;
    style.padding = Insets(10.0, 3.0, 10.0, 3.0);
    style.background = background;
    return style;
  }

  public static function fileBar(app:EditorApp, _context:BuildContext, compact:Bool):View {
    final minimal = app.toolbarDensity == Minimal;
    final titleStyle = LayoutStyle();
    titleStyle.width = LayoutAxis.fixed(compact ? 72.0 : 84.0);
    final items:Array<Keyed> = [
      Keyed("brand",
        Text("MATERIA", titleStyle, app.appearance.theme.tokens.textPrimary,
        TextStyleOverride.text(Length.px(13.0), Length.px(0.5)))),
      Keyed("new", toolbarTool(app, "editor.new", "New", IconName.NewFile, compact)),
      Keyed("open", toolbarTool(app, "editor.open", "Open", IconName.FolderOpen, compact)),
      Keyed("save", toolbarTool(app, "editor.save", "Save", IconName.Save, compact, app.session.isDirty()))
    ];
    if (!minimal) {
      items.push(Keyed("undo", historyTool(app, "editor.undo", "Undo", IconName.Undo, compact)));
      items.push(Keyed("redo", historyTool(app, "editor.redo", "Redo", IconName.Redo, compact)));
    }
    final _ = app.tabs.tabRevision;
    items.push(Keyed("doc-tabs", DocumentTabBar.build(app.tabs.openTabs, app.tabs.activeTabIndex,
      app.appearance.theme.tokens, "New tab" + shortcutHint(app, "editor.new-tab"),
      {
        onSelect: index -> TabSessionController.requestTab(app, index),
        onClose: app.closeTab,
        onNew: app.openNewTab,
        iconOf: session -> WorkbenchDomains.tabIcon(session) ?? IconName.Cube
      })));
    final more = Button(compact ? "" : "More", null, () -> {
      app.chrome.toolbarMenuVisible = !app.chrome.toolbarMenuVisible;
      app.invalidateView();
    }, null, ButtonVariant.Secondary, app.chrome.toolbarMenuVisible, [EditorStyles.ToolbarButton], IconName.ChevronDown,
      null,
      null, null, null, null, null, "More editor actions");
    items.push(Keyed("more", compact
      ? Tooltip(more, Text("More editor actions"), 0.0, 36.0) : more));
    return Row(items, toolbarRowStyle(FILE_BAR_HEIGHT, app.appearance.toolbar));
  }

  // The mode strip is tinted while a simulation is active, so the non-editing state is obvious.
  static function contextBar(app:EditorApp, context:BuildContext, compact:Bool):View {
    final loading = ExampleLoadController.loadingStatus(app);
    final failure = app.projectLoadingFailure();
    if (loading != null || failure != null) {
      final items:Array<Keyed> = [];
      var text:String;
      if (loading != null) {
        items.push(Keyed("spinner",
          Spinner(loading.title)));
        text = (app.viewportWidth >= 700 ? shortenLabel(loading.title,
          app.viewportWidth >= 1000 ? 30 : 20) + " · " : "") + shortenLabel(loading.phase,
          if (app.viewportWidth >= 1000) 40 else if (app.viewportWidth >= 700) 24 else 20) + " · "
          + loading.elapsedSeconds + " s";
      } else if (failure != null) {
        text = shortenLabel(failure,
          Math.max(16, Math.min(100, (app.viewportWidth - 250) / 7)).toInt());
      }
      else {
        text = "";
      }
      items.push(Keyed("status",
        Text(text,
        null,
        loading == null ? app.appearance.theme.tokens.danger : app.appearance.theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))));
      items.push(Keyed("space", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1))));
      if (loading == null && failure != null) {
        // The row has room for only the start of a long failure.
        final full = failure;
        items.push(Keyed("details", Button("Details", null, () -> app.showLoadFailureInConsole(full), null,
          ButtonVariant.Secondary, null, [EditorStyles.ToolbarButton], accessibilityLabel: "Show failure details")));
        items.push(Keyed("copy", Button("Copy", null, () -> app.ui.clipboard.writeText(full), null,
          ButtonVariant.Secondary, null, [EditorStyles.ToolbarButton], accessibilityLabel: "Copy failure message")));
      }
      // A failure dismisses with a close icon; a load in progress keeps its Cancel label. Both are flat, like the bar's.
      final action = loading == null ? Button("", null, () -> ExampleLoadController.dismissFailure(app), true,
        ButtonVariant.Secondary,
        null, [EditorStyles.ToolbarButton], IconName.Close, null, null, null, null, null, null, "Dismiss")
        : Button(loading.cancelling ? "Cancelling…" : "Cancel", null,
        () -> ExampleLoadController.cancelLoading(app), !loading.cancelling,
        ButtonVariant.Secondary, null, [EditorStyles.ToolbarButton]);
      items.push(Keyed("action", action));
      if (loading != null) return Row(items, toolbarRowStyle(CONTEXT_BAR_HEIGHT, app.appearance.toolbar));
      // A failure is an alert, not a toolbar: tinted with the danger colour, with a bar of it along its leading edge.
      final danger = app.appearance.theme.tokens.danger;
      final accentStyle = LayoutStyle {width = LayoutAxis.fixed(3.0), height = LayoutAxis.grow(),
        background = danger};
      items.unshift(Keyed("accent", Row([], accentStyle)));
      final alertStyle = toolbarRowStyle(CONTEXT_BAR_HEIGHT, Color.rgba(danger.red, danger.green, danger.blue, 0.10));
      alertStyle.padding = Insets(0.0, 0.0, 10.0, 0.0);
      return Row(items, alertStyle);
    }
    final items:Array<Keyed> = [
      Keyed("modes", modeSwitcher(app, compact)),
      Keyed("space", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
      Keyed("transport", transportGroup(app, context, compact)),
      Keyed("space-end", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0)))
    ];
    return Row(items,
      toolbarRowStyle(CONTEXT_BAR_HEIGHT,
      app.playback.isActive() ? app.appearance.toolbarSimulating : app.appearance.toolbar));
  }

  /**
   * Segmented mode buttons; the active mode reads as selected through its command's checked state. A building cannot be
   * simulated, so it has only Design, which also leads back from Simulate.
   */
  static function modeSwitcher(app:EditorApp, compact:Bool):View {
    final style = LayoutStyle {
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 2.0
    };
    final buttons:Array<Keyed> = [];
    final designOnly = app.activeDomain()?.designModeOnly(app.session) == true;
    for (candidate in EditorMode.all()) {
      if (!designOnly || candidate == EditorMode.Design) {
        buttons.push(Keyed(candidate.id,
          toolbarTool(app, "editor.mode." + candidate.id,
          candidate.label,
          candidate.icon,
          compact)));
      }
    }
    return Row(buttons, style);
  }

  /**
   * Play/Pause, Step, Reset, and return-to-design controls for the shared simulation. A building has none, but still
   * shows a simulation that is being built or stopped.
   */
  static function transportGroup(app:EditorApp, context:BuildContext, compact:Bool):View {
    final style = LayoutStyle {
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 4.0
    };
    // A detached simulation is out of the scene, so its native release leaves the Design controls usable. Playing during
    // that release queues the build, which reads as starting until it can begin.
    final playback = app.playback;
    if (playback.isStopping() && !playback.isStopDetached())
      return Row(transportStatus(app, "Stopping simulation"), style);
    if (playback.isPrepareQueued()) return Row(transportStatus(app, "Starting simulation"), style);
    if (playback.isTransitioning() && !playback.isStopping()) {
      final cancel = Button("Cancel", null, app.cancelSimulationBuild, null, ButtonVariant.Secondary);
      return Row([
        Keyed("spinner",
          Spinner("Preparing simulation")),
        Keyed("status",
          Text(playback.buildPhase(),
          null,
          app.appearance.theme.tokens.textSecondary,
          TextStyleOverride.text(Length.px(12.0)))),
        Keyed("cancel", cancel)
      ],
        style);
    }
    if (app.activeDomain()?.designModeOnly(app.session) == true) return Row([], style);
    final running = playback.isRunning() || playback.isPreviewPlaying();
    // Labels appear when the bar has room; every button always explains itself on hover.
    final items:Array<Keyed> = [Keyed("play-pause",
      playPauseButton(app, context, running, compact))];
    items.push(Keyed("preview",
      transportButton(app, "sim.preview",
      "Preview",
      IconName.Play,
      previewExplanation(app),
      false,
      compact)));
    items.push(Keyed("step",
      transportButton(app, "sim.step",
      "Step",
      IconName.StepForward,
      "Step" + shortcutHint(app, "sim.step") + ": advance the simulation by one step",
      false,
      compact)));
    items.push(Keyed("reset",
      transportButton(app, "sim.reset",
      "Reset",
      IconName.Reset,
      "Reset" + shortcutHint(app, "sim.reset") + ": return to the starting state and stay in Simulate",
      false,
      compact)));
    items.push(Keyed("stop",
      transportButton(app, "sim.stop",
      "Stop",
      IconName.Stop,
      "Stop" + shortcutHint(app, "sim.stop") + ": discard the simulation and return to editing",
      false,
      compact)));
    if (!compact) items.push(Keyed("state", simulationStateChip(app, context)));
    return Row(items, style);
  }

  /** A spinner and `label`, in place of the transport buttons while they have to wait. */
  static function transportStatus(app:EditorApp, label:String):Array<Keyed> return [
    Keyed("spinner", Spinner(label)),
    Keyed("status",
      Text(label + "…", null, app.appearance.theme.tokens.textSecondary,
      TextStyleOverride.text(Length.px(12.0))))
  ];

  /** Runs `sim.toggle`, the command its shortcut runs, but is named and filled for what pressing it does now. */
  static function playPauseButton(app:EditorApp, context:BuildContext, running:Bool, compact:Bool):View {
    final label = running ? "Pause" : "Play";
    final action = Button(compact ? "" : label, null, () -> _ = app.commands.execute("sim.toggle"),
      (context.commandFlags(app.commands, "sim.toggle") & 1) != 0,
      running ? ButtonVariant.Secondary : ButtonVariant.Primary, null,
      [running ? EditorStyles.ToolbarButton : EditorStyles.ToolbarPrimary], running ? IconName.Pause : IconName.Play,
      accessibilityLabel: compact ? "Simulation: " + label : null);
    final effect = if (app.playback.isPreviewOpen())
      (if (running) ": freeze the geometry preview" else ": resume the geometry preview") else if (running)
      ": freeze time, keeping the simulation" else ": run the simulation";
    return Tooltip(action, Text(label + shortcutHint(app, "sim.toggle") + effect), 0.0, 36.0);
  }

  /** What Preview does at the current level, or why the open project cannot use it. */
  static function previewExplanation(app:EditorApp):String return app.playback.previewExplanation();

  /** The first key label currently bound to `commandId` (following user bindings), or `fallback`. */
  public static function shortcutLabel(app:EditorApp, commandId:String, ?fallback:String):Null<String> {
    final shortcuts = app.commands.shortcutsFor(commandId);
    return shortcuts.length == 0 ? fallback : shortcuts[0].label();
  }

  /** " (F5)" for the first key that runs a command now, following the user's bindings; empty when it has none. */
  public static function shortcutHint(app:EditorApp, commandId:String):String {
    final label = shortcutLabel(app, commandId);
    return label == null ? "" : " (" + label + ")";
  }

  /** A toolbar button that names itself and its shortcut on hover while it has no room for its label. */
  static function toolbarTool(app:EditorApp, commandId:String, label:String, icon:IconName, compact:Bool,
      primary:Bool = false):View {
    final action = toolbarAction(app, commandId, label, icon, compact, primary);
    return compact ? Tooltip(action, Text(label + shortcutHint(app, commandId)), 0.0, 36.0) : action;
  }

  /** Undo or Redo, which explains itself while an open feature draft turns it off. */
  static function historyTool(app:EditorApp, commandId:String, label:String, icon:IconName,
      compact:Bool):View {
    final blocked = EditorDocumentCommands.historyBlock(app);
    if (blocked == null) return toolbarTool(app, commandId, label, icon, compact);
    return Tooltip(toolbarAction(app, commandId, label, icon, compact), Text(label + ": " + blocked), 0.0,
      36.0);
  }

  /** A transport button that shows its label when there is room and always has a hover explanation. */
  static function transportButton(app:EditorApp, commandId:String,
      label:String,
      icon:IconName,
      explanation:String,
      primary:Bool,
      compact:Bool):View {
    final action = toolbarAction(app, commandId, label, icon, compact, primary);
    return Tooltip(action, Text(explanation), 0.0, 36.0);
  }

  /** Current simulation state as a chip that cannot be mistaken for a button label. */
  static function simulationStateChip(app:EditorApp, _context:BuildContext):View {
    final tokens = app.appearance.theme.tokens;
    final active = app.playback.isActive();
    final mission = app.missionController.report();
    final missionFailed = mission != null && mission.failure != null;
    final text = simulationStateLabel(app);
    final dotColor = if (missionFailed) tokens.danger else if (app.playback.isRunning()) tokens.success
      else if (active) tokens.warning else tokens.textSecondary;
    final chip = LayoutStyle {
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0,
      padding = Insets(10.0, 4.0, 10.0, 4.0),
      background = tokens.surface,
      radius = CornerRadii.all(11.0)
    };
    // Drawn rather than typed: the bullet glyph is not in the UI font and shows as a missing-glyph box.
    final dot = Box(LayoutAxis.fixed(8.0), LayoutAxis.fixed(8.0), dotColor, 4.0);
    return Row([
      Keyed("dot", dot),
      Keyed("text", Text(text, null, tokens.textPrimary, TextStyleOverride.text(Length.px(12.0))))
    ],
      chip);
  }

  public static function simulationStateLabel(app:EditorApp):String {
    if (app.playback.isPreviewOpen()) return "Kinematic · geometry only";
    final mission = app.missionController.report();
    final running = app.playback.isRunning();
    final active = app.playback.isActive();
    var text = if (mission != null && (mission.failure != null || running)) mission.label
      else if (running) "Running" else if (active) "Paused" else "Design";
    if (active) text += " · " + app.playback.fidelityLabel();
    return (active && app.playback.isPending()) ? text + " · rebuild pending" : text;
  }

  public static function statusBar(app:EditorApp, _context:BuildContext):View {
    final tokens = app.appearance.theme.tokens;
    final rowStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(STATUS_HEIGHT - 1.0),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 12.0,
      padding = Insets(10.0, 2.0, 10.0, 2.0),
      background = app.appearance.toolbar
    };

    final left = statusSelectionLabel(app);
    final right = statusRuntimeLabel(app);
    final wide = app.viewportWidth >= 900.0;
    final failed = app.console.lastFailure != null && left == app.console.lastFailure;
    final copying = !failed && std.time.Clock.unixTime() - app.statusCopiedAt < STATUS_COPIED_SECONDS;
    if (copying) app.invalidateView();
    final message = copying ? "Copied to clipboard" : left;
    final selectionText = MiddleEllipsisText(message, false,
      TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)),
      TextStyleOverride.foreground(app.playback.errorMessage() == null && !failed
      ? tokens.textSecondary : tokens.danger)));
    final copyable = statusSelectionCopyText(app) != null;
    var selectionView:View = selectionText;
    if (copyable || failed) {
      // Clicking the selection text copies what it names: the object's reference, and the picked face when there is one.
      // Clicking a failure opens the Console at it.
      final buttonStyle = LayoutStyle {
        width = LayoutAxis.grow(),
        height = LayoutAxis.fixed(STATUS_HEIGHT - 6.0),
        padding = Insets(6.0, 0.0, 6.0, 0.0)
      };
      final copy = Button("", buttonStyle, () -> {
        if (failed) {
          app.showFailureInConsole();
          return;
        }
        final text = statusSelectionCopyText(app);
        if (text == null) return;
        app.ui.clipboard.writeText(text);
        app.statusCopiedAt = std.time.Clock.unixTime();
        app.invalidateView();
      }, null, ButtonVariant.Navigation, null, null, null, null, null, null, selectionText, null, null,
        (failed ? "Show in Console: " : "Copy reference to the selection: ") + left);
      selectionView = copy;
    }
    final selectionTip = Tooltip(selectionView, Text(message),
      placement: TooltipPlacement.Above, fillAnchor: true,
      onlyWhenTruncated: true);
    final items:Array<Keyed> = [Keyed("selection", selectionTip)];
    if (app.viewportWidth >= 1180.0 && !failed) {
      // Fold quiet viewport shortcut hints directly into the unified bottom bar on wide windows so the 3D canvas
      // never loses vertical height to a second stacked footer strip.
      final hintsBudget = Math.max(0.0, app.viewportWidth - 700.0);
      final inlineHints = ViewportShortcutStrip.buildInline(app, hintsBudget);
      if (inlineHints != null) {
        items.push(Keyed("hints", inlineHints));
      }
    }
    if (wide) {
      items.push(Keyed("grid",
        Text(statusGridLabel(app),
        null,
        tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))));
    }
    items.push(Keyed("runtime",
      Text(right, null, tokens.textSecondary, TextStyleOverride.text(Length.px(12.0)))));
    items.push(Keyed("console-toggle", consoleToggleButton(app)));
    final wrapper = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(STATUS_HEIGHT),
      direction = LayoutDirection.TopToBottom
    };
    return Column([
      Keyed("divider", Box(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border)),
      Keyed("bar", Row(items, rowStyle))
    ], wrapper);
  }

  static function consoleToggleButton(app:EditorApp):View {
    final tokens = app.appearance.theme.tokens;
    final open = EditorWorkspaceLayout.panelVisible(app.workspace.root, "console");
    final unreadErrors = app.console.unreadErrorCount;
    final unread = app.console.unreadCount;
    final compact = app.viewportWidth < 700.0;
    final badgeCount = if (open) 0 else if (unreadErrors > 0) unreadErrors else unread;
    final label = if (compact) "" else if (badgeCount > 0) 'Console ($badgeCount)' else "Console";
    final a11y = if (open) "Hide Console" else if (unreadErrors > 0) 'Show Console ($unreadErrors errors)'
      else if (unread > 0) 'Show Console ($unread messages)' else "Show Console";
    final btnStyle = LayoutStyle {
      height = LayoutAxis.fixed(STATUS_HEIGHT - 7.0),
      padding = Insets(compact ? 4.0 : 7.0, 0.0, compact ? 4.0 : 7.0, 0.0),
      childGap = 4.0
    };
    final textColor = if (!open && unreadErrors > 0) tokens.danger
      else if (open) tokens.textPrimary else tokens.textSecondary;
    final content:View = if (label == "") {
      Row([], LayoutStyle {width = LayoutAxis.fixed(0.0), height = LayoutAxis.fixed(0.0)});
    } else {
      Text(label, null, textColor, TextStyleOverride.text(Length.px(11.5)));
    };
    final btn = Button("", btnStyle, () -> {
      if (EditorWorkspaceLayout.panelVisible(app.workspace.root, "console")) {
        app.workspace.close("console");
      } else {
        EditorWorkspaceLayout.showPanel(app.workspace, "console");
        app.console.markRead();
      }
      app.invalidateView();
    }, null, ButtonVariant.Navigation, open, [EditorStyles.ToolbarButton], IconName.Terminal,
      null, null, null, compact ? null : content, null, Length.px(12.0), a11y);
    return Tooltip(btn, Text(a11y), placement: TooltipPlacement.Above);
  }

  /** What clicking the status selection text copies, or null when it names no object (nothing selected, loading, an error). */
  static function statusSelectionCopyText(app:EditorApp):Null<String> {
    if (ExampleLoadController.loadingStatus(app) != null || app.projectLoadingFailure() != null
      || app.console.lastFailure != null
      || app.playback.errorMessage() != null) {
      return null;
    }
    if (app.scene.object(app.scene.selectedId) == null) return null;
    final key = app.treeModel.selectionKey();
    if (key == null) return null;
    final reference = SceneTreeReference.capture(app.treeModel, key, app.session.projectReference ?? app.session.path,
      app.session.projectVariant);
    return SelectionReference.copyText(reference.text(), app.scene.pickedFace);
  }

  public static function statusSelectionLabel(app:EditorApp):String {
    final loading = ExampleLoadController.loadingStatus(app);
    if (loading != null) return loading.title + " · " + loading.phase;
    if (app.projectLoadingFailure() != null) return "Project could not be opened";
    if (app.console.lastFailure != null) return app.console.lastFailure;
    final selected = app.scene.object(app.scene.selectedId);
    final simError = app.playback.errorMessage();
    var left = if (simError != null) "Simulation error: "
      + simError else if (selected == null)(app.activeDomain()?.statusSummary(app.session)
      ?? "Ready") else SelectionReference.statusText(selected.label + " selected", app.scene.pickedFace);
    final mission = app.missionController.report();
    if (mission != null
      && app.playback.isActive()
      && (app.playback.isRunning() || mission.failure != null)) {
      left = mission.detail;
    }
    final staleCount = app.session.staleEdits().length;
    if (staleCount > 0) left = staleCount + " stale project edit" + (staleCount == 1 ? "" : "s");
    return left;
  }

  /** The grid and snapping that drawing uses: the active domain's if provided, otherwise the 3D view's. */
  static function statusGridLabel(app:EditorApp):String {
    final custom = app.activeDomain()?.statusGridLabel(app.session);
    if (custom != null) return custom;
    return "Grid " + app.gridSpacingLabel() + " m · Snap " + (app.gridSnapEnabled ? "On" : "Off");
  }

  /** The simulation and robot state, or the active domain's status label. */
  public static function statusRuntimeLabel(app:EditorApp):String {
    final previewStatus = app.playback.previewStatusText();
    if (previewStatus != null) return "Kinematic · " + previewStatus;
    final layers = app.session.variant;
    // The status bar has one line, so a long stack is shortened there. The project browser and the tab's tooltip list it whole.
    final stack = layers == null ? "" : shortenLabel(layers.summary(), app.viewportWidth >= 900.0 ? 72 : 28);
    final world = WorkbenchDomains.statusWorldLabel(app.session, stack);
    if (world != null) return world;
    if (stack != "") return "Variant · " + stack;
    final running = app.playback.isRunning();
    final active = app.playback.isActive();
    var mode = if (running) "Running" else if (active) "Paused" else "Design";
    if (active && app.playback.isPending())
      mode += " · Rebuild pending";
    final worldLabel = app.playback.worldStatusLabel();
    return mode + " · " + app.playback.fidelityLabel()
      + (app.viewportWidth >= 700.0 ? " · " + app.playback.backendName() : "") + " · " + worldLabel;
  }

  static function toolbarAction(app:EditorApp, commandId:String, label:String, icon:IconName, compact:Bool,
      primary:Bool = false):CommandButton {
    // The toolbars' actions are flat, so a primary action (Play, or Save with unsaved changes) is filled among them.
    final action = CommandButton(commandId, app.commands, variant: primary
      ? ButtonVariant.Primary : ButtonVariant.Secondary, displayLabel: compact ? "" : label, leadingIcon: icon,
      classes: [primary ? EditorStyles.ToolbarPrimary : EditorStyles.ToolbarButton]);
    return action;
  }

  static function shortenLabel(value:String, maximum:Int):String {
    if (value.codePointCount() <= maximum) return value;
    var end = value.startIndex();
    final stop = value.endIndex();
    var remaining = maximum - 3;
    while (remaining > 0 && end.isBefore(stop)) {
      end = value.indexAfter(end);
      remaining--;
    }
    return value.slice(value.startIndex(), end) + "...";
  }
}
