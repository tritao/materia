package app.editor;

import app.Main.ReferenceEditorApp;
import cadkit.sketch.edit.SketchConstrainer;
import cadkit.sketch.edit.SketchKeymap;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiKey;

/** The sketch tool, constraint and repair commands: what the sketch panel's buttons run (and what a command palette lists). */
@:access(app.Main.ReferenceEditorApp) class SketchCommands {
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
  public static inline var SCOPE:String = "sketch";

  /** A keymap key name ("l", "ctrl+shift+z", "Delete") as a shortcut, or null for one with no key of its own. */
  public static function shortcutOf(name:String):Null<Shortcut> {
    return Shortcut.parse(name);
  }

  /** The command a keymap action ("tool:line", "undo") runs. */
  static function commandFor(action:String):Null<String> {
    if (action.startsWith("tool:")) return "sketch.tool." + action.substr(5);
    return switch action {
      case "construction", "delete", "undo", "redo", "copy", "paste": "sketch." + action;
      default: null;
    };
  }

  static function label(kind:String):String {
    return kind.charAt(0).toUpperCase() + kind.substr(1);
  }

  /** The default shortcuts of each sketch command, from the keymap the headless editor owns. */
  static function defaultShortcuts():Map<String, Array<Shortcut>> {
    var result = new Map<String, Array<Shortcut>>();
    for (binding in SketchKeymap.bindings()) {
      var id = commandFor(binding[1]);
      var shortcut = shortcutOf(binding[0]);
      if (id == null || shortcut == null) continue;
      var list = result.get(id);
      if (list == null) {
        list = [];
        result.set(id, list);
      }
      list.push(shortcut);
    }
    result.set("sketch.escape", [new Shortcut(UiKey.Escape)]);
    result.set("sketch.enter", [new Shortcut(UiKey.Enter)]);
    return result;
  }

  public static function install(app:ReferenceEditorApp):Void {
    var active = () -> app.canEditObjects() && app.scene.hasActiveSketchEdit();
    var shared = () -> app.scene.hasActiveSketchEdit() && (app.scene.part == null ? app.canEditObjects()
      : !app.documents.blocked() && !app.simulation.isActive());
    var defaults = defaultShortcuts();
    var add = (id:String, text:String, action:Void->Void, ?enabled:Void->Bool, ?checked:Void->Bool) -> {
      var list = defaults.get(id);
      var command = new Command(id, text, () -> {
        action();
        app.invalidateView();
      }, list == null ? null : list[0], enabled == null ? active : enabled, checked);
      if (list != null) for (index in 1...list.length) command.addShortcut(list[index]);
      app.commands.register(command, SCOPE);
    };
    for (tool in tools()) {
      var name = tool[0];
      add("sketch.tool." + name, tool[1], () -> app.scene.sketchSetTool("tool:" + name),
        () -> shared() && app.scene.sketchSupportsTool(name) && app.scene.sketchEditingDimension() == null,
        () -> app.scene.sketchToolName() == name);
    }
    var allowed = (name:String, argument:String) -> shared() && app.scene.sketchSupportsCommand(name, argument)
      && app.scene.sketchEditingDimension() == null && app.scene.sketchRemoval() == null;
    for (kind in SketchConstrainer.kinds()) {
      var constraint = kind;
      add("sketch.constrain." + constraint, label(constraint), () -> app.scene.sketchCommand("constrain", constraint),
        () -> allowed("constrain", constraint));
    }
    var simple = (id:String, text:String, name:String) -> add(id, text, () -> app.scene.sketchCommand(name),
      () -> allowed(name, ""));
    simple("sketch.fully-define", "Fully define", "fully-define");
    simple("sketch.select-culprits", "Show conflict", "select-culprits");
    simple("sketch.resolve", "Resolve", "resolve");
    simple("sketch.remove-redundant", "Remove redundant", "remove-redundant");
    simple("sketch.delete", "Delete", "delete");
    simple("sketch.construction", "Construction", "construction");
    // Always available while sketching, even with nothing to undo: Ctrl+Z must not fall through to the document's undo, which would drop the draft.
    add("sketch.undo", "Undo", () -> app.scene.sketchUndo(), shared);
    add("sketch.redo", "Redo", () -> app.scene.sketchRedo(), shared);
    add("sketch.look-at", "Look at sketch", () -> {
      if (app.perspectiveViewport != null) app.perspectiveViewport.lookAtSketch();
    }, shared);
    add("sketch.slice", "Slice: cut away the model in front of the sketch", () -> {
      if (app.perspectiveViewport != null) app.perspectiveViewport.toggleSlice();
    }, shared, () -> app.perspectiveViewport != null && app.perspectiveViewport.isSliced());
    simple("sketch.copy", "Copy", "copy");
    simple("sketch.paste", "Paste", "paste");
    add("sketch.escape", "Cancel the gesture, then the tool, then the selection", () -> app.scene.sketchInput("Escape"),
      shared);
    add("sketch.enter", "Finish the gesture", () -> app.scene.sketchInput("Enter"), shared);
  }
}
