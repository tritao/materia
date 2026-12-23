package app.workbench;

import app.ArchitectureWorkbench;
import app.editor.SketchCommands;
import cadkit.sketch.edit.SketchConstrainer;
import std.Observable;

/** The workbenches the editor ships with. */
class BuiltinWorkbenches {
  /** The workbenches every document has. The editor itself installs their commands and panels. */
  public static function registerDefaults(registry:WorkbenchRegistry):Void {
    for (descriptor in [
      new WorkbenchDescriptor("cad", "CAD", Cad, "Model parts from features, sheet metal and imported STEP files", true,
        [
          "scene.create-part",
          "scene.create-plate",
          "scene.create-bracket",
          "scene.import-step",
          "scene.export-step",
          "scene.add-face-hole",
          "scene.create-pocket",
          "scene.create-vertical-fillet",
          "scene.create-sheet-base",
          "scene.create-sheet-flange",
          "scene.roll-back-to-feature",
          "scene.roll-forward"
        ]),
      new WorkbenchDescriptor("sketch", "Sketch", Sketch, "Draw and constrain the profiles of part features", true,
        sketchCommands()),
      new WorkbenchDescriptor("assembly", "Assembly", Assembly, "Join parts and mount extrusion accessories", true, [
        "assembly.convert-to-joint",
        "scene.create-extrusion",
        "extrusion.browse",
        "extrusion.frame-edit",
        "extrusion.mount-selected",
        "extrusion.detach"
      ]),
      new WorkbenchDescriptor("simulation", "Simulation", Simulation, "Run the scene's machines, robots and workers",
        true, [
          "sim.play",
          "sim.preview",
          "sim.pause",
          "sim.toggle",
          "sim.step",
          "sim.stop",
          "sim.reset",
          "sim.rebuild",
          "sim.retry-mission",
          "sim.emergency-stop"
        ])
    ]) registry.register(new DescribedWorkbench(descriptor));
  }

  public static function standard():WorkbenchRegistry {
    final registry = new WorkbenchRegistry();
    registerDefaults(registry);
    return registry;
  }

  /** New instances of the workbenches each building document has. */
  public static function architecture():Array<ArchitectureWorkbench> return [new app.plugins.LgsWorkbench()];

  static function sketchCommands():Array<String> {
    final ids = [for (tool in SketchCommands.tools()) "sketch.tool." + tool[0]];
    for (kind in SketchConstrainer.kinds()) ids.push("sketch.constrain." + kind);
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
    ]) ids.push("sketch." + name);
    return ids;
  }
}

/** A workbench whose interface the editor provides: it has a descriptor and an active state, and no hooks. */
private class DescribedWorkbench implements Workbench implements Observable {
  final description:WorkbenchDescriptor;
  var enabled:Bool;

  public function new(description:WorkbenchDescriptor) {
    this.description = description;
    enabled = description.defaultEnabled;
  }

  public function descriptor():WorkbenchDescriptor return description;
  public function active():Bool return enabled;
  public function setActive(enabled:Bool):Void this.enabled = enabled;
}
