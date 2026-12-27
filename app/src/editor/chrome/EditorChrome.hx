package app.editor.chrome;

import app.Main.ReferenceEditorApp;
import app.editor.commands.EditorDocumentCommands;
import app.project.ExampleLoadController;
import app.ui.EditorMode;
import app.ui.EditorStyles;
import app.ui.EditorToolbarLayout.EditorToolbarDensity;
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
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Spinner;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Spacer;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;
import robotkit.core.RobotStatus;

/** The editor's bars: file, mode and transport controls above the workspace, and the status bar below it. */
class EditorChrome {
  public static inline final FILE_BAR_HEIGHT:Float = 38.0;
  static inline final CONTEXT_BAR_HEIGHT:Float = 40.0;
  /** File tier, one-pixel divider, and mode/transport tier. */
  public static inline final TOOLBAR_HEIGHT:Float = 75.0;
  public static inline final STATUS_HEIGHT:Float = 28.0;
  static inline final STATUS_COPIED_SECONDS:Float = 1.5;

  /** Two tiers: file and document actions above, mode and simulation controls below. */
  public static function topBar(app:ReferenceEditorApp, context:BuildContext):View {
    var compact = app.toolbarDensity != Full;
    var stack = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(TOOLBAR_HEIGHT),
      direction = LayoutDirection.TopToBottom
    };
    // The dock workspace is painted after the toolbar; without this its panels would cover the tooltips
    // that hang below the transport buttons.
    stack.zIndex = 20;
    var divider = new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0),
      app.appearance.theme.tokens.border);
    return new Column([
      new Keyed("file", fileBar(app, context, compact)),
      new Keyed("divider", divider),
      new Keyed("context", contextBar(app, context, compact))
    ],
      stack);
  }

  static function toolbarRowStyle(height:Float, background:Color):LayoutStyle {
    var style = ReferenceEditorApp.fillStyle();
    style.height = LayoutAxis.fixed(height);
    style.direction = LayoutDirection.LeftToRight;
    style.childAlignY = LayoutAlignmentY.Center;
    style.childGap = 6.0;
    style.padding = new Insets(10.0, 3.0, 10.0, 3.0);
    style.background = background;
    return style;
  }

  public static function fileBar(app:ReferenceEditorApp, _context:BuildContext, compact:Bool):View {
    var minimal = app.toolbarDensity == Minimal;
    var titleStyle = new LayoutStyle();
    titleStyle.width = LayoutAxis.fixed(compact ? 72.0 : 84.0);
    var items:Array<Keyed> = [
      new Keyed("brand",
        new Text("MATERIA", titleStyle, app.appearance.theme.tokens.textPrimary,
        TextStyleOverride.text(Length.px(13.0), Length.px(0.5)))),
      new Keyed("new", toolbarTool(app, "editor.new", "New", IconName.NewFile, compact)),
      new Keyed("open", toolbarTool(app, "editor.open", "Open", IconName.FolderOpen, compact)),
      new Keyed("save", toolbarTool(app, "editor.save", "Save", IconName.Save, compact, app.session.isDirty()))
    ];
    if (!minimal) {
      items.push(new Keyed("undo", historyTool(app, "editor.undo", "Undo", IconName.Undo, compact)));
      items.push(new Keyed("redo", historyTool(app, "editor.redo", "Redo", IconName.Redo, compact)));
    }
    var _ = app.tabRevision;
    items.push(new Keyed("doc-tabs", DocumentTabBar.build(app.openTabs, app.activeTabIndex,
      app.appearance.theme.tokens, app.requestTab, app.closeTab, app.openNewTab,
      "New tab" + shortcutHint(app, "editor.new-tab"), session -> {
        for (domain in app.domains) {
          final custom = domain.tabIcon(session);
          if (custom != null) return custom;
        }
        return IconName.Cube;
      })));
    var more = new Button(compact ? "" : "More", null, () -> {
      app.toolbarMenuVisible = !app.toolbarMenuVisible;
      app.invalidateView();
    }, null, ButtonVariant.Secondary, app.toolbarMenuVisible, [EditorStyles.ToolbarButton], IconName.ChevronDown, null,
      null, null, null, null, null, "More editor actions");
    items.push(new Keyed("more", compact
      ? new Tooltip(more, new Text("More editor actions"), 0.0, 36.0) : more));
    return new Row(items, toolbarRowStyle(FILE_BAR_HEIGHT, app.appearance.toolbar));
  }

  // The mode strip is tinted while a simulation is active, so the non-editing state is obvious.
  static function contextBar(app:ReferenceEditorApp, context:BuildContext, compact:Bool):View {
    var loading = ExampleLoadController.loadingStatus(app), failure = app.projectLoadingFailure();
    if (loading != null || failure != null) {
      var items:Array<Keyed> = [];
      var text:String;
      if (loading != null) {
        items.push(new Keyed("spinner",
          new Spinner(loading.title)));
        text = (app.viewportWidth >= 700 ? shortenLabel(loading.title,
          app.viewportWidth >= 1000 ? 30 : 20) + " · " : "") + shortenLabel(loading.phase,
          app.viewportWidth >= 1000 ? 40 : app.viewportWidth >= 700 ? 24 : 20) + " · " + loading.elapsedSeconds + " s";
      } else if (failure != null) {
        text = shortenLabel(failure,
          Math.max(16, Math.min(100, (app.viewportWidth - 250) / 7)).toInt());
      }
      else {
        text = "";
      }
      items.push(new Keyed("status",
        new Text(text,
        null,
        loading == null ? app.appearance.theme.tokens.danger : app.appearance.theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))));
      items.push(new Keyed("space", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1))));
      if (loading == null && failure != null) {
        // The row has room for only the start of a long failure.
        final full = failure;
        items.push(new Keyed("details", new Button("Details", null, () -> app.showLoadFailureInConsole(full), null,
          ButtonVariant.Secondary, null, [EditorStyles.ToolbarButton], accessibilityLabel: "Show failure details")));
        items.push(new Keyed("copy", new Button("Copy", null, () -> app.ui.clipboard.writeText(full), null,
          ButtonVariant.Secondary, null, [EditorStyles.ToolbarButton], accessibilityLabel: "Copy failure message")));
      }
      // A failure dismisses with a close icon; a load in progress keeps its Cancel label. Both are flat, like the bar's.
      var action = loading == null ? new Button("", null, () -> ExampleLoadController.dismissFailure(app), true,
        ButtonVariant.Secondary,
        null, [EditorStyles.ToolbarButton], IconName.Close, null, null, null, null, null, null, "Dismiss")
        : new Button(loading.cancelling ? "Cancelling…" : "Cancel", null,
        () -> ExampleLoadController.cancelLoading(app), !loading.cancelling,
        ButtonVariant.Secondary, null, [EditorStyles.ToolbarButton]);
      items.push(new Keyed("action", action));
      if (loading != null) return new Row(items, toolbarRowStyle(CONTEXT_BAR_HEIGHT, app.appearance.toolbar));
      // A failure is an alert, not a toolbar: tinted with the danger colour, with a bar of it along its leading edge.
      var danger = app.appearance.theme.tokens.danger;
      var accentStyle = new LayoutStyle {width = LayoutAxis.fixed(3.0), height = LayoutAxis.grow(),
        background = danger};
      items.unshift(new Keyed("accent", new Row([], accentStyle)));
      var alertStyle = toolbarRowStyle(CONTEXT_BAR_HEIGHT, Color.rgba(danger.red, danger.green, danger.blue, 0.10));
      alertStyle.padding = new Insets(0.0, 0.0, 10.0, 0.0);
      return new Row(items, alertStyle);
    }
    var items:Array<Keyed> = [
      new Keyed("modes", modeSwitcher(app, compact)),
      new Keyed("space", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
      new Keyed("transport", transportGroup(app, context, compact)),
      new Keyed("space-end", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0)))
    ];
    return new Row(items,
      toolbarRowStyle(CONTEXT_BAR_HEIGHT,
      app.simulation.isActive() ? app.appearance.toolbarSimulating : app.appearance.toolbar));
  }

  /**
   * Segmented mode buttons; the active mode reads as selected through its command's checked state. A building cannot be
   * simulated, so it has only Design, which also leads back from Simulate.
   */
  static function modeSwitcher(app:ReferenceEditorApp, compact:Bool):View {
    var style = new LayoutStyle {
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 2.0
    };
    var buttons:Array<Keyed> = [];
    final designOnly = app.activeDomain()?.designModeOnly(app.session) == true;
    for (candidate in EditorMode.all()) {
      if (!designOnly || candidate == EditorMode.Design) {
        buttons.push(new Keyed(candidate.id,
          toolbarTool(app, "editor.mode." + candidate.id,
          candidate.label,
          candidate.icon,
          compact)));
      }
    }
    return new Row(buttons, style);
  }

  /**
   * Play/Pause, Step, Reset, and return-to-design controls for the shared simulation. A building has none, but still
   * shows a simulation that is being built or stopped.
   */
  static function transportGroup(app:ReferenceEditorApp, context:BuildContext, compact:Bool):View {
    var style = new LayoutStyle {
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 4.0
    };
    // A detached simulation is out of the scene, so its native release leaves the Design controls usable. Playing during
    // that release queues the build, which reads as starting until it can begin.
    final stop = app.simulationStop;
    if (stop != null && !stop.isDetached()) return new Row(transportStatus(app, "Stopping simulation"), style);
    if (app.prepareAfterSimulationStop != null) return new Row(transportStatus(app, "Starting simulation"), style);
    var pending = app.simulationBuild;
    if (pending != null) {
      var cancel = new Button("Cancel", null, app.cancelSimulationBuild, null, ButtonVariant.Secondary);
      return new Row([
        new Keyed("spinner",
          new Spinner("Preparing simulation")),
        new Keyed("status",
          new Text(app.simulationBuildPhase,
          null,
          app.appearance.theme.tokens.textSecondary,
          TextStyleOverride.text(Length.px(12.0)))),
        new Keyed("cancel", cancel)
      ],
        style);
    }
    if (app.activeDomain()?.designModeOnly(app.session) == true) return new Row([], style);
    var running = app.simulation.isRunning() || app.geometryPlaying();
    // Labels appear when the bar has room; every button always explains itself on hover.
    var items:Array<Keyed> = [new Keyed("play-pause",
      playPauseButton(app, context, running, compact))];
    items.push(new Keyed("preview",
      transportButton(app, "sim.preview",
      "Preview",
      IconName.Play,
      previewExplanation(app),
      false,
      compact)));
    items.push(new Keyed("step",
      transportButton(app, "sim.step",
      "Step",
      IconName.StepForward,
      "Step" + shortcutHint(app, "sim.step") + ": advance the simulation by one step",
      false,
      compact)));
    items.push(new Keyed("reset",
      transportButton(app, "sim.reset",
      "Reset",
      IconName.Reset,
      "Reset" + shortcutHint(app, "sim.reset") + ": return to the starting state and stay in Simulate",
      false,
      compact)));
    items.push(new Keyed("stop",
      transportButton(app, "sim.stop",
      "Stop",
      IconName.Stop,
      "Stop" + shortcutHint(app, "sim.stop") + ": discard the simulation and return to editing",
      false,
      compact)));
    if (!compact) items.push(new Keyed("state", simulationStateChip(app, context)));
    return new Row(items, style);
  }

  /** A spinner and `label`, in place of the transport buttons while they have to wait. */
  static function transportStatus(app:ReferenceEditorApp, label:String):Array<Keyed> return [
    new Keyed("spinner", new Spinner(label)),
    new Keyed("status",
      new Text(label + "…", null, app.appearance.theme.tokens.textSecondary,
      TextStyleOverride.text(Length.px(12.0))))
  ];

  /** Runs `sim.toggle`, the command its shortcut runs, but is named and filled for what pressing it does now. */
  static function playPauseButton(app:ReferenceEditorApp, context:BuildContext, running:Bool, compact:Bool):View {
    var label = running ? "Pause" : "Play";
    var action = new Button(compact ? "" : label, null, () -> _ = app.commands.execute("sim.toggle"),
      (context.commandFlags(app.commands, "sim.toggle") & 1) != 0,
      running ? ButtonVariant.Secondary : ButtonVariant.Primary, null,
      [running ? EditorStyles.ToolbarButton : EditorStyles.ToolbarPrimary], running ? IconName.Pause : IconName.Play,
      accessibilityLabel: compact ? "Simulation: " + label : null);
    var effect = app.kinematicPreview != null
      ? (running ? ": freeze the geometry preview" : ": resume the geometry preview")
      : running ? ": freeze time, keeping the simulation" : ": run the simulation";
    return new Tooltip(action, new Text(label + shortcutHint(app, "sim.toggle") + effect), 0.0, 36.0);
  }

  /** What Preview does at the current level, or why the open project cannot use it. */
  static function previewExplanation(app:ReferenceEditorApp):String {
    var level = app.previewFidelity, label = nativekit.sim.SimulationCheck.label(level);
    var blocked = app.simulation.previewBlock(level, app.session);
    if (blocked != null) return label + " preview is unavailable: " + blocked;
    return "Preview at " + label + " fidelity" + (level == nativekit.sim.SimulationFidelity.Kinematic
      ? ", geometry only" : "") + "; the level is chosen in Sensors";
  }

  /** " (F5)" for the first key that runs a command now, following the user's bindings; empty when it has none. */
  public static function shortcutHint(app:ReferenceEditorApp, commandId:String):String {
    var shortcuts = app.commands.shortcutsFor(commandId);
    return shortcuts.length == 0 ? "" : " (" + shortcuts[0].label() + ")";
  }

  /** A toolbar button that names itself and its shortcut on hover while it has no room for its label. */
  static function toolbarTool(app:ReferenceEditorApp, commandId:String, label:String, icon:IconName, compact:Bool,
      primary:Bool = false):View {
    var action = toolbarAction(app, commandId, label, icon, compact, primary);
    return compact ? new Tooltip(action, new Text(label + shortcutHint(app, commandId)), 0.0, 36.0) : action;
  }

  /** Undo or Redo, which explains itself while an open feature draft turns it off. */
  static function historyTool(app:ReferenceEditorApp, commandId:String, label:String, icon:IconName,
      compact:Bool):View {
    final blocked = EditorDocumentCommands.historyBlock(app);
    if (blocked == null) return toolbarTool(app, commandId, label, icon, compact);
    return new Tooltip(toolbarAction(app, commandId, label, icon, compact), new Text(label + ": " + blocked), 0.0,
      36.0);
  }

  /** A transport button that shows its label when there is room and always has a hover explanation. */
  static function transportButton(app:ReferenceEditorApp, commandId:String,
      label:String,
      icon:IconName,
      explanation:String,
      primary:Bool,
      compact:Bool):View {
    var action = toolbarAction(app, commandId, label, icon, compact, primary);
    return new Tooltip(action, new Text(explanation), 0.0, 36.0);
  }

  /** Current simulation state as a chip that cannot be mistaken for a button label. */
  static function simulationStateChip(app:ReferenceEditorApp, _context:BuildContext):View {
    var tokens = app.appearance.theme.tokens;
    var active = app.simulation.isActive();
    var mission = app.missionController.status();
    var missionFailed = mission != null && mission.progress.failure != null;
    var text = simulationStateLabel(app);
    var dotColor = missionFailed
      ? tokens.danger : app.simulation.isRunning() ? tokens.success : active ? tokens.warning : tokens.textSecondary;
    var chip = new LayoutStyle {
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0,
      padding = new Insets(10.0, 4.0, 10.0, 4.0),
      background = tokens.surface,
      radius = CornerRadii.all(11.0)
    };
    // Drawn rather than typed: the bullet glyph is not in the UI font and shows as a missing-glyph box.
    var dot = new StyledBox(LayoutAxis.fixed(8.0), LayoutAxis.fixed(8.0), dotColor, 4.0);
    return new Row([
      new Keyed("dot", dot),
      new Keyed("text", new Text(text, null, tokens.textPrimary, TextStyleOverride.text(Length.px(12.0))))
    ],
      chip);
  }

  public static function simulationStateLabel(app:ReferenceEditorApp):String {
    if (app.kinematicPreview != null) return "Kinematic · geometry only";
    var mission = app.missionController.status();
    var text = mission != null && (mission.progress.failure != null || app.simulation.isRunning())
      ? mission.label : app.simulation.isRunning() ? "Running" : app.simulation.isActive()
      ? "Paused" : "Design";
    if (app.simulation.isActive()) text += " · " + app.simulation.fidelityLabel();
    return (app.simulation.isActive()
      && app.simulation.pending(app.sensors, app.scene)) ? text + " · rebuild pending" : text;
  }

  public static function statusBar(app:ReferenceEditorApp, _context:BuildContext):View {
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(STATUS_HEIGHT),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 12.0,
      padding = new Insets(10.0, 3.0, 10.0, 3.0),
      background = app.appearance.toolbar
    };

    var left = statusSelectionLabel(app);
    var right = statusRuntimeLabel(app);
    var wide = app.viewportWidth >= 900.0;
    var failed = app.lastFailure != null && left == app.lastFailure;
    var copying = !failed && std.time.Clock.unixTime() - app.statusCopiedAt < STATUS_COPIED_SECONDS;
    if (copying) app.invalidateView();
    var message = copying ? "Copied to clipboard" : left;
    var selectionText = new MiddleEllipsisText(message, false,
      TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)),
      TextStyleOverride.foreground(app.simulation.error == null && !failed
      ? app.appearance.theme.tokens.textSecondary : app.appearance.theme.tokens.danger)));
    var copyable = statusSelectionCopyText(app) != null;
    var selectionView:View = selectionText;
    if (copyable || failed) {
      // Clicking the selection text copies what it names: the object's reference, and the picked face when there is one.
      // Clicking a failure opens the Console at it.
      var buttonStyle = new LayoutStyle {
        width = LayoutAxis.grow(),
        height = LayoutAxis.fixed(STATUS_HEIGHT - 6.0),
        padding = new Insets(6.0, 0.0, 6.0, 0.0)
      };
      var copy = new Button("", buttonStyle, () -> {
        if (failed) {
          app.showFailureInConsole();
          return;
        }
        var text = statusSelectionCopyText(app);
        if (text == null) return;
        app.ui.clipboard.writeText(text);
        app.statusCopiedAt = std.time.Clock.unixTime();
        app.invalidateView();
      }, null, ButtonVariant.Navigation, null, null, null, null, null, null, selectionText, null, null,
        (failed ? "Show in Console: " : "Copy reference to the selection: ") + left);
      selectionView = copy;
    }
    var selectionTip = new Tooltip(selectionView, new Text(message),
      placement: TooltipPlacement.Above, fillAnchor: true,
      onlyWhenTruncated: true);
    var items:Array<Keyed> = [new Keyed("selection", selectionTip)];
    var mates = app.session.assemblyMateStatus();
    if (mates != null) {
      var trouble = mates.startsWith("Mates conflict") || app.session.assemblyMateProblem != null;
      items.push(new Keyed("mates",
        new Text(shortenLabel(mates, wide ? 72 : 32),
        null,
        trouble ? app.appearance.theme.tokens.danger : app.appearance.theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))));
    }
    if (wide) {
      items.push(new Keyed("grid",
        new Text(statusGridLabel(app),
        null,
        app.appearance.theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))));
    }
    items.push(new Keyed("runtime",
      new Text(right, null, app.appearance.theme.tokens.textSecondary, TextStyleOverride.text(Length.px(12.0)))));
    return new Row(items, style);
  }

  /** What clicking the status selection text copies, or null when it names no object (nothing selected, loading, an error). */
  static function statusSelectionCopyText(app:ReferenceEditorApp):Null<String> {
    if (ExampleLoadController.loadingStatus(app) != null || app.projectLoadingFailure() != null
      || app.lastFailure != null
      || app.simulation.error != null) {
      return null;
    }
    if (app.scene.object(app.scene.selectedId) == null) return null;
    var key = app.treeModel.selectionKey();
    if (key == null) return null;
    var reference = SceneTreeReference.capture(app.treeModel, key, app.session.projectReference ?? app.session.path,
      app.session.projectVariant);
    return SelectionReference.copyText(reference.text(), app.scene.pickedFace);
  }

  public static function statusSelectionLabel(app:ReferenceEditorApp):String {
    var loading = ExampleLoadController.loadingStatus(app);
    if (loading != null) return loading.title + " · " + loading.phase;
    if (app.projectLoadingFailure() != null) return "Project could not be opened";
    if (app.lastFailure != null) return app.lastFailure;
    var selected = app.scene.object(app.scene.selectedId);
    var left = app.simulation.error
      != null ? "Simulation error: " + app.simulation.error : selected == null
      ? (app.activeDomain()?.statusSummary(app.session) ?? "Ready")
      : SelectionReference.statusText(selected.label + " selected", app.scene.pickedFace);
    var mission = app.missionController.status();
    if (mission != null
      && app.simulation.isActive()
      && (app.simulation.isRunning() || mission.progress.failure != null)) {
      left = mission.detail;
    }
    var staleCount = app.session.staleEdits().length;
    if (staleCount > 0) left = staleCount + " stale project edit" + (staleCount == 1 ? "" : "s");
    return left;
  }

  /** The grid and snapping that drawing uses: the active domain's if provided, otherwise the 3D view's. */
  static function statusGridLabel(app:ReferenceEditorApp):String {
    final custom = app.activeDomain()?.statusGridLabel(app.session);
    if (custom != null) return custom;
    return "Grid " + app.gridSpacingLabel() + " m · Snap " + (app.gridSnapEnabled ? "On" : "Off");
  }

  /** The simulation and robot state, or the active domain's status label. */
  public static function statusRuntimeLabel(app:ReferenceEditorApp):String {
    var preview = app.kinematicPreview;
    if (preview != null) return "Kinematic · " + preview.cursor.status();
    final layers = app.session.variant;
    // The status bar has one line, so a long stack is shortened there. The project browser and the tab's tooltip list it whole.
    final stack = layers == null ? "" : shortenLabel(layers.summary(), app.viewportWidth >= 900.0 ? 72 : 28);
    for (domain in app.domains) {
      final label = domain.statusWorldLabel(app.session, stack);
      if (label != null) return label;
    }
    if (stack != "") return "Variant · " + stack;
    var mode = app.simulation.isRunning() ? "Running" : app.simulation.isActive() ? "Paused" : "Design";
    if (app.simulation.isActive() && app.simulation.pending(app.sensors, app.scene)) mode += " · Rebuild pending";
    var worldLabel = switch (app.world.status()) {
      case RobotStatus.Disconnected:
        "World Offline";
      case RobotStatus.Connecting:
        "World Connecting";
      case RobotStatus.Ready:
        "World Ready";
      case RobotStatus.Fault:
        "World Fault";
    };
    return mode + " · " + app.simulation.fidelityLabel()
      + (app.viewportWidth >= 700.0 ? " · " + app.simulation.userBackendName() : "") + " · " + worldLabel;
  }

  static function toolbarAction(app:ReferenceEditorApp, commandId:String, label:String, icon:IconName, compact:Bool,
      primary:Bool = false):CommandButton {
    // The toolbars' actions are flat, so a primary action (Play, or Save with unsaved changes) is filled among them.
    var action = new CommandButton(commandId, app.commands, variant: primary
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
