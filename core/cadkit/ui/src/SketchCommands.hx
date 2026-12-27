package cadkit.ui;

import app.core.workbench.Workbench.WorkbenchHost;
import cadkit.sketch.edit.SketchConstrainer;
import cadkit.sketch.edit.SketchKeymap;
import cadkit.ui.HxonPartProject.CadPartSceneSurface;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiKey;

/** Optional host capability for sketch-specific 3D viewport actions (look-at and section slice). */
interface SketchViewportHost {
  public function lookAtSketch():Bool;
  public function toggleSketchSlice():Void;
  public function isSketchSliced():Bool;
}

/** The sketch tool, constraint and repair commands: what the sketch panel's buttons run (and what a command palette lists). */
class SketchCommands {
  /** The tools, in the order the panel lists them: the tool's name, its label, and its group. */
  public static function tools():Array<Array<String>> {
    return [
      ["select", "Select", "create"],
      ["line", "Line", "create"],
      ["rectangle", "Rectangle", "create"],
      ["circle", "Circle", "create"],
      ["guide", "Guide", "create"],
      ["project-edge", "Project edge", "create"],
      ["project-face", "Project face", "create"],
      ["move", "Move", "modify"],
      ["contour", "Remove contour", "modify"],
      ["arc", "Arc", "create"],
      ["ellipse", "Ellipse", "create"],
      ["spline", "Spline", "create"],
      ["conic", "Conic", "create"],
      ["slot", "Slot", "create"],
      ["polygon", "Polygon", "create"],
      ["point", "Point", "create"],
      ["trim", "Trim", "modify"],
      ["extend", "Extend", "modify"],
      ["split", "Split", "modify"],
      ["fillet", "Fillet", "modify"],
      ["chamfer", "Chamfer", "modify"],
      ["mirror", "Mirror", "modify"],
      ["offset", "Offset", "modify"],
      ["linear-pattern", "Linear pattern", "modify"],
      ["circular-pattern", "Circular pattern", "modify"],
      ["blend", "Blend", "modify"],
      ["dimension", "Dimension", "constrain"]
    ];
  }

  /** The command scope active while a sketch is being edited: its commands win over the global ones. */
  public static inline final SCOPE:String = "sketch";

  /** A keymap key name ("l", "ctrl+shift+z", "Delete") as a shortcut, or null for one with no key of its own. */
  public static function shortcutOf(name:String):Null<Shortcut> {
    return Shortcut.parse(name);
  }

  /** The command a keymap action ("tool:line", "undo") runs. */
  static function commandFor(action:String):Null<String> {
    if (action.startsWith("tool:")) return "sketch.tool." + action.removePrefix("tool:");
    return switch action {
      case "construction", "delete", "undo", "redo", "copy", "paste": "sketch." + action;
      default: null;
    };
  }

  static function label(kind:String):String {
    if (kind == "") return "";
    final next = kind.indexAfter(kind.startIndex());
    return kind.slice(kind.startIndex(), next).toUpperCase() + kind.slice(next);
  }

  /** The default shortcuts of each sketch command, from the keymap the headless editor owns. */
  static function defaultShortcuts():Map<String, Array<Shortcut>> {
    final result = Map<String, Array<Shortcut>>();
    for (binding in SketchKeymap.bindings()) {
      final id = commandFor(binding[1]);
      final shortcut = shortcutOf(binding[0]);
      if (id == null || shortcut == null) continue;
      var list = result.get(id);
      if (list == null) {
        list = [];
        result.set(id, list);
      }
      list.push(shortcut);
    }
    result.set("sketch.escape", [Shortcut(UiKey.Escape)]);
    result.set("sketch.enter", [Shortcut(UiKey.Enter)]);
    return result;
  }

  public static function register(commands:CommandRegistry, host:WorkbenchHost):Void {
    final partScene = () -> host.sceneSurface as? CadPartSceneSurface;
    final controller = () -> partScene()?.sketchControllerRef();
    final viewport = host as? SketchViewportHost;
    final canEditDraft = (scene:CadPartSceneSurface) -> scene.activePart() == null ? host.canEditObjects()
      : !host.isDocumentBlocked() && !host.isSimulationActive();
    commands.register(Command("scene.create-sketch", "Create constrained sketch", () -> {
      host.runSceneEdit("Could not create sketch", () -> partScene()?.createSketch() ?? false);
    }, null, () -> host.canEditObjects() && partScene()?.canCreateSketch() == true));
    commands.register(Command("scene.create-face-sketch", "Sketch on selected face", () -> {
      host.runSceneEdit("Could not create face sketch", () -> partScene()?.createFaceSketch() ?? false);
    }, null, () -> host.canEditObjects() && partScene()?.canCreateFaceSketch() == true));
    commands.register(Command("scene.edit-sketch", "Edit selected sketch", () -> {
      host.runSceneEdit("Could not edit sketch", () -> partScene()?.beginSelectedSketchEdit() ?? false);
    }, null, () -> host.canEditObjects() && partScene()?.canBeginSelectedSketchEdit() == true));
    commands.register(Command("scene.repair-sketch-support-face",
      "Repair selected sketch support face", () -> {
        host.runSceneEdit("Could not repair sketch support face",
          () -> partScene()?.repairSelectedSketchSupportFace() ?? false);
      }, null,
        () -> host.canEditObjects() && partScene()?.canRepairSelectedSketchSupportFace() == true));
    commands.register(Command("scene.apply-sketch", "Apply sketch draft", () -> {
      host.runSceneEdit("Could not apply sketch draft", () -> partScene()?.applySelectedSketchEdit() ?? false);
    }, null, () -> {
      final scene = partScene();
      return scene != null && canEditDraft(scene) && scene.canApplySelectedSketchEdit();
    }));
    commands.register(Command("scene.cancel-sketch", "Cancel sketch draft", () -> {
      partScene()?.cancelSelectedSketchEdit();
    }, null, () -> {
      final scene = partScene();
      return scene != null && (scene.hasActiveSketchEdit() || scene.activePart()?.editingSketch == true);
    }));
    commands.register(Command("scene.add-sketch-rectangle", "Add starter rectangle to sketch", () -> {
      host.runSceneEdit("Could not add sketch rectangle", () -> controller()?.addRectangle() ?? false);
    }, null, () -> host.canEditObjects() && controller()?.canAddRectangle() == true));
    commands.register(Command("scene.clear-sketch-draft", "Clear sketch geometry", () -> {
      host.runSceneEdit("Could not clear sketch", () -> controller()?.clearDraft() ?? false);
    }, null, () -> host.canEditObjects() && controller()?.canClearDraft() == true));
    final active = () -> host.canEditObjects() && partScene()?.hasActiveSketchEdit() == true;
    final shared = () -> {
      final scene = partScene();
      return scene != null && scene.hasActiveSketchEdit() && canEditDraft(scene);
    };
    final defaults = defaultShortcuts();
    final add = (id:String, text:String, action:() -> Void, ?enabled:() -> Bool, ?checked:() -> Bool) -> {
      final list = defaults.get(id);
      final command = Command(id, text, () -> {
        action();
        host.invalidateView();
      }, list == null ? null : list[0], enabled ?? active, checked);
      if (list != null) {
        for (index in 1...list.length) command.addShortcut(list[index]);
      }
      commands.register(command, SCOPE);
    };
    for (tool in tools()) {
      final name = tool[0];
      add("sketch.tool." + name, tool[1], () -> controller()?.setTool("tool:" + name), () -> {
        final ctrl = controller();
        return shared() && ctrl != null && ctrl.supportsTool(name) && ctrl.editingDimension() == null;
      }, () -> controller()?.toolName() == name);
    }
    final allowed = (name:String, argument:String) -> {
      final ctrl = controller();
      return shared() && ctrl != null && ctrl.supportsCommand(name, argument)
        && ctrl.editingDimension() == null && ctrl.removal() == null;
    };
    for (kind in SketchConstrainer.kinds()) {
      final constraint = kind;
      add("sketch.constrain." + constraint, label(constraint), () -> controller()?.command("constrain", constraint),
        () -> allowed("constrain", constraint));
    }
    final simple = (id:String, text:String, name:String) -> add(id, text, () -> controller()?.command(name),
      () -> allowed(name, ""));
    simple("sketch.fully-define", "Fully define", "fully-define");
    simple("sketch.select-culprits", "Show conflict", "select-culprits");
    simple("sketch.resolve", "Resolve", "resolve");
    simple("sketch.remove-redundant", "Remove redundant", "remove-redundant");
    simple("sketch.delete", "Delete", "delete");
    simple("sketch.construction", "Construction", "construction");
    // Always available while sketching, even with nothing to undo: Ctrl+Z must not fall through to the document's undo, which would drop the draft.
    add("sketch.undo", "Undo", () -> controller()?.undo(), shared);
    add("sketch.redo", "Redo", () -> controller()?.redo(), shared);
    add("sketch.look-at", "Look at sketch", () -> viewport?.lookAtSketch(), shared);
    add("sketch.slice", "Slice: cut away the model in front of the sketch",
      () -> viewport?.toggleSketchSlice(), shared,
      () -> viewport?.isSketchSliced() == true);
    simple("sketch.copy", "Copy", "copy");
    simple("sketch.paste", "Paste", "paste");
    add("sketch.escape", "Cancel the gesture, then the tool, then the selection",
      () -> partScene()?.sketchInput("Escape"),
      shared);
    add("sketch.enter", "Finish the gesture", () -> partScene()?.sketchInput("Enter"), shared);
  }
}
