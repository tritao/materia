package app.editor.sketch;

import app.core.workbench.Workbench.WorkbenchHost;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import cadkit.sketch.edit.SketchConstrainer;
import cadkit.sketch.edit.SketchKeymap;
import haxeon.ui.core.Command;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiKey;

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
    if (!(host is EditorWorkbenchHost)) return;
    registerEditor(commands, host);
  }

  static function registerEditor(commands:CommandRegistry, host:EditorWorkbenchHost):Void {
    commands.register(Command("scene.create-sketch", "Create constrained sketch", () -> {
      host.runSceneEdit("Could not create sketch", () -> host.scene.createSketch());
    }, null, () -> host.canEditObjects() && host.scene.canCreateSketch()));
    commands.register(Command("scene.create-face-sketch", "Sketch on selected face", () -> {
      host.runSceneEdit("Could not create face sketch", () -> host.scene.createFaceSketch());
    }, null, () -> host.canEditObjects() && host.scene.canCreateFaceSketch()));
    commands.register(Command("scene.edit-sketch", "Edit selected sketch", () -> {
      host.runSceneEdit("Could not edit sketch", () -> host.scene.beginSelectedSketchEdit());
    }, null, () -> host.canEditObjects() && host.scene.canBeginSelectedSketchEdit()));
    commands.register(Command("scene.repair-sketch-support-face",
      "Repair selected sketch support face", () -> {
        host.runSceneEdit("Could not repair sketch support face",
          () -> app.model.SceneReferenceRepair.repairSelectedSketchSupportFace(host.scene));

      }, null,
        () -> host.canEditObjects() && app.model.SceneReferenceRepair.canRepairSelectedSketchSupportFace(host.scene)));
    commands.register(Command("scene.apply-sketch", "Apply sketch draft", () -> {
      host.runSceneEdit("Could not apply sketch draft", () -> host.scene.applySelectedSketchEdit());

    }, null,
      () -> (host.scene.part == null ? host.canEditObjects() : !host.documents.blocked() && !host.isSimulationActive())
      && host.scene.canApplySelectedSketchEdit()));
    commands.register(Command("scene.cancel-sketch", "Cancel sketch draft", () -> {
      host.scene.cancelSelectedSketchEdit();

    }, null, () -> host.scene.hasActiveSketchEdit() || host.scene.part?.editingSketch == true));
    commands.register(Command("scene.add-sketch-rectangle", "Add starter rectangle to sketch", () -> {
      host.runSceneEdit("Could not add sketch rectangle", () -> host.scene.addSketchDraftRectangle());

    }, null, () -> host.canEditObjects() && host.scene.canAddSketchDraftRectangle()));
    commands.register(Command("scene.clear-sketch-draft", "Clear sketch geometry", () -> {
      host.runSceneEdit("Could not clear sketch", () -> host.scene.clearSketchDraft());

    }, null, () -> host.canEditObjects() && host.scene.canClearSketchDraft()));
    final active = () -> host.canEditObjects() && host.scene.hasActiveSketchEdit();
    final shared = () -> host.scene.hasActiveSketchEdit() && (host.scene.part == null ? host.canEditObjects()
      : !host.documents.blocked() && !host.isSimulationActive());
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
      add("sketch.tool." + name, tool[1], () -> host.scene.sketchSetTool("tool:" + name),
        () -> shared() && host.scene.sketchSupportsTool(name) && host.scene.sketchEditingDimension() == null,
        () -> host.scene.sketchToolName() == name);
    }
    final allowed = (name:String, argument:String) -> shared() && host.scene.sketchSupportsCommand(name, argument)
      && host.scene.sketchEditingDimension() == null && host.scene.sketchRemoval() == null;
    for (kind in SketchConstrainer.kinds()) {
      final constraint = kind;
      add("sketch.constrain." + constraint, label(constraint), () -> host.scene.sketchCommand("constrain", constraint),
        () -> allowed("constrain", constraint));
    }
    final simple = (id:String, text:String, name:String) -> add(id, text, () -> host.scene.sketchCommand(name),
      () -> allowed(name, ""));
    simple("sketch.fully-define", "Fully define", "fully-define");
    simple("sketch.select-culprits", "Show conflict", "select-culprits");
    simple("sketch.resolve", "Resolve", "resolve");
    simple("sketch.remove-redundant", "Remove redundant", "remove-redundant");
    simple("sketch.delete", "Delete", "delete");
    simple("sketch.construction", "Construction", "construction");
    // Always available while sketching, even with nothing to undo: Ctrl+Z must not fall through to the document's undo, which would drop the draft.
    add("sketch.undo", "Undo", () -> host.scene.sketchUndo(), shared);
    add("sketch.redo", "Redo", () -> host.scene.sketchRedo(), shared);
    add("sketch.look-at", "Look at sketch", () -> host.perspectiveViewport?.lookAtSketch(), shared);
    add("sketch.slice", "Slice: cut away the model in front of the sketch",
      () -> host.perspectiveViewport?.toggleSlice(), shared,
      () -> host.perspectiveViewport?.isSliced() == true);
    simple("sketch.copy", "Copy", "copy");
    simple("sketch.paste", "Paste", "paste");
    add("sketch.escape", "Cancel the gesture, then the tool, then the selection",
      () -> host.scene.sketchInput("Escape"),
      shared);
    add("sketch.enter", "Finish the gesture", () -> host.scene.sketchInput("Enter"), shared);
  }
}
