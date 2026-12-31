package materia.cad.ui;

import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import app.core.workbench.DeclaredWorkbench;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench;
import app.core.workbench.Workbench.ViewportShortcutContext;
import app.core.workbench.Workbench.ViewportShortcutHint;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution.WorkbenchContributions;
import app.core.workbench.WorkbenchDescriptor;
import materia.cad.sketch.edit.SketchConstrainer;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;
import std.Observable;

/** Per-host folded-section state for the Sketch dock panel, stored in `WorkbenchHost.extensions`. */
class SketchPanelState implements Observable {
  public static final KEY = ExtensionKey<SketchPanelState>("sketch.panel-state", raw -> raw as? SketchPanelState);

  /** Which sections of the sketch panel are folded away (by name). */
  public final folded:Map<String, Bool> = Map();
  /** Monotonic revision for reactive rebuilds when sections fold or unfold. */
  public var revision:Int = 0;

  public function new() {}

  public function toggle(name:String):Void {
    if (folded.exists(name)) folded.remove(name);
    else folded.set(name, true);
    revision++;
  }

  public static function of(host:WorkbenchHost):SketchPanelState
    return host.extensions.getOrCreate(KEY, () -> SketchPanelState());
}

/** Sketch workbench: 2D profile drawing, geometric constraints, viewport HUD, and solver diagnostics. */
class SketchWorkbench {
  public static function create(?contributed:WorkbenchContributions):Workbench {
    return DeclaredWorkbench(WorkbenchDescriptor("sketch", "Sketch", Sketch,
      "Draw and constrain the profiles of part features", true, commandIds()), SketchCommands.register,
      {contributed: contributed,
      panels: [DockPanelDescriptor("sketch", "Sketch", true, true, IconName.Grid)],
      registerPanels: (_workspace, contents, host) -> {
        contents.push(DockPanelContent.observing("sketch", context -> {
          final scene = CadSceneSurfaces.of(host.sceneSurface);
          if (scene == null) return Text("Sketch editing is unavailable for this scene.");
          final state = SketchPanelState.of(host);
          return SketchPanel.build(host, scene, SketchCommands.tools(), state.folded, state.revision,
            state.toggle, context);
        }));
      },
        viewportHudLayers: (host, availableWidth) -> {
      final scene = CadSceneSurfaces.of(host.sceneSurface);
      if (scene != null) {
        final sketchCorner = SketchPanel.corner(host, scene);
        final sketchStrip = SketchPanel.strip(host, scene, SketchCommands.tools());
        if (sketchCorner != null || sketchStrip != null) {
          final hudItems:Array<Keyed> = [];
          if (sketchCorner != null) hudItems.push(Keyed("sketch-corner", sketchCorner));
          if (sketchStrip != null) hudItems.push(Keyed("sketch-strip", sketchStrip));
          final hudStyle = LayoutStyle {width = LayoutAxis.stretch(), childGap = 6.0};
          // Leave clear room for the top-right orientation cube while allowing the grouped tool strip to stay compact.
          final hudWidth = Math.max(220.0, availableWidth - 115.0);
          return [StackChild("sketch-hud", Column(hudItems, hudStyle), 10.0, 52.0, 2, LayoutAxis.fixed(hudWidth))];
        }
      }
      return [];
    },
      viewportShortcuts: host -> {
      final scene = CadSceneSurfaces.of(host.sceneSurface);
      if (scene == null || !scene.hasActiveSketchEdit()) return null;
      final tokens = host.themeTokens();
      final dimKey = shortcutLabel(host, "sketch.tool.dimension", "D");
      final escKey = shortcutLabel(host, "sketch.escape", "Esc");
      return ViewportShortcutContext("Sketch", [
        ViewportShortcutHint("Click", "Place"),
        ViewportShortcutHint(dimKey, "Dimension"),
        ViewportShortcutHint(escKey, "Select / Finish"),
        ViewportShortcutHint("RMB", "Orbit"),
        ViewportShortcutHint("Scroll", "Zoom")
      ], tokens.isDark ? tokens.info : tokens.accent);
    }
    });
  }

  static function shortcutLabel(host:WorkbenchHost, commandId:String, fallback:String):String {
    final shortcuts = host.commands.shortcutsFor(commandId);
    return shortcuts.length == 0 ? fallback : shortcuts[0].label();
  }

  static function commandIds():Array<String> {
    final ids = [for (tool in SketchCommands.tools()) "sketch.tool." + tool[0]];
    for (kind in SketchConstrainer.kinds()) ids.push("sketch.constrain." + kind);
    for (name in [
      "create-sketch",
      "create-face-sketch",
      "edit-sketch",
      "repair-sketch-support-face",
      "apply-sketch",
      "cancel-sketch",
      "add-sketch-rectangle",
      "clear-sketch-draft"
    ]) {
      ids.push("scene." + name);
    }
    for (name in [
      "fully-define",
      "select-culprits",
      "resolve",
      "remove-redundant",
      "delete",
      "construction",
      "undo",
      "redo",
      "look-at",
      "slice",
      "copy",
      "paste",
      "escape",
      "enter"
    ]) {
      ids.push("sketch." + name);
    }
    return ids;
  }
}
