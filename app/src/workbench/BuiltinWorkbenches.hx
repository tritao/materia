package app.workbench;

import app.bim.ArchitectureWorkbench;
import app.editor.ObjectKindProvider;
import app.editor.ObjectKindRegistry;
import app.editor.commands.AssemblyCommands;
import app.editor.commands.CadCommands;
import app.editor.commands.MachiningCommands;
import app.editor.commands.SimulationCommands;
import app.editor.extrusion.ExtrusionObjectKind;
import app.editor.machine.HumanWorkerKind;
import app.editor.sketch.SketchCommands;
import app.simulation.CncSessionProvider;
import app.simulation.LaserProfileSessionProvider;
import app.simulation.PrintSessionProvider;
import app.simulation.SheetStockSessionProvider;
import app.simulation.StockSimulationSession;
import app.simulation.WireCutSessionProvider;
import app.simulation.WorkforceSessionProvider;
import app.workbench.Workbench.WorkbenchHost;
import cadkit.sketch.edit.SketchConstrainer;
import haxeon.ui.core.CommandRegistry;
import hobber.session.HobbingSessionProvider;
import machinekit.process.guard.EnclosureGuardSessionProvider;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import machinekit.process.program.MachineDigitalProgramSessionProvider;
import machinekit.process.program.MachineProgramSessionProvider;
import processkit.session.MissionSessionProvider;
import processkit.session.RobotMotionSessionProvider;
import processkit.session.SessionProvider;
import processkit.session.SimulatedToolsSessionProvider;
import std.Observable;
import std.collections.ReadonlyArray;

/** The workbenches the editor ships with, the same on the desktop and in the browser. */
class BuiltinWorkbenches {
  /**
   * The workbenches every document has. The editor itself lays out their panels. A simulation asks the session
   * providers in the order they have here, and some use what an earlier one shared: the sheets come before the tools that
   * hold them, and the machines before the missions that tend them.
   */
  public static function registerDefaults(registry:WorkbenchRegistry):Void {
    registry.register(new BuiltinWorkbench(new WorkbenchDescriptor("cad", "CAD", Cad,
      "Model parts from features, sheet metal and imported STEP files", true, [
        "scene.create-part",
        "scene.create-plate",
        "scene.create-bracket",
        "scene.import-step",
        "scene.export-step",
        "scene.add-face-hole",
        "scene.create-extrusion",
        "scene.create-pocket",
        "scene.create-vertical-fillet",
        "scene.create-sheet-base",
        "scene.create-sheet-flange",
        "scene.export-sheet-dxf",
        "scene.export-sheet-svg",
        "scene.roll-back-to-feature",
        "scene.roll-forward"
      ]), CadCommands.register, [
        "cad-part",
        "cad-plate",
        "cad-bracket",
        "cad-step",
        "cad-preview"
      ]));
    registry.register(new BuiltinWorkbench(new WorkbenchDescriptor("sketch", "Sketch", Sketch,
      "Draw and constrain the profiles of part features", true, sketchCommands()), SketchCommands.register));
    registry.register(new BuiltinWorkbench(new WorkbenchDescriptor("assembly", "Assembly", Assembly,
      "Join parts and mount extrusion accessories", true, [
        "assembly.mate-planar",
        "assembly.mate-coaxial",
        "assembly.mate-parallel",
        "assembly.mate-perpendicular",
        "assembly.check-interference",
        "assembly.convert-to-joint",
        "assembly.export-step",
        "assembly.export-stl",
        "assembly.export-bom-json",
        "assembly.export-bom-csv",
        "assembly.export-mjcf",
        "assembly.export-drawing-pdf",
        "assembly.export-drawing-svg",
        "assembly.export-drawing-dxf",
        "assembly.export-bundle",
        "extrusion.browse",
        "extrusion.frame-edit",
        "extrusion.mount-selected",
        "extrusion.detach",
        "motedis.browse"
      ]), AssemblyCommands.register, [ExtrusionObjectKind.KIND]));
    registry.register(new BuiltinWorkbench(new WorkbenchDescriptor("cnc", "CNC", Machining,
      "Run machining programs and prints, and cut stock", true, [
        "scene.create-stock-simulation",
        "printer.connect",
        "printer.settings",
        "printer.reconnect",
        "printer.disconnect",
        "printer.upload",
        "printer.send",
        "printer.install-config",
        "printer.pause",
        "printer.resume",
        "printer.cancel",
        "printer.confirm",
        "printer.dismiss-confirmation",
        "printer.dismiss-error",
        "printer.mirror"
      ], [
        Cad,
        Assembly
      ]), MachiningCommands.register, [StockSimulationSession.KIND], [
        new SheetStockSessionProvider(),
        new CncSessionProvider(),
        new PressBrakeSessionProvider(),
        new PrintSessionProvider(),
        new WireCutSessionProvider(),
        new MachineProgramSessionProvider(),
        new MachineDigitalProgramSessionProvider(),
        new HobbingSessionProvider(),
        new EnclosureGuardSessionProvider()
      ]));
    registry.register(new BuiltinWorkbench(new WorkbenchDescriptor("simulation", "Simulation", Simulation,
      "Run the scene's machines, robots and workers", true, [
        "sim.play",
        "sim.preview",
        "sim.pause",
        "sim.toggle",
        "sim.step",
        "sim.stop",
        "sim.reset",
        "sim.rebuild",
        "sim.retry-mission",
        "sim.emergency-stop",
        "scene.create-worker",
        "scene.worker-add-step",
        "scene.worker-remove-step",
        "scene.worker-step-up",
        "scene.worker-step-down"
      ], [
        Cad,
        Assembly
      ]), SimulationCommands.register, [HumanWorkerKind.KIND], [
        new RobotMotionSessionProvider(),
        new SimulatedToolsSessionProvider(),
        new MissionSessionProvider(),
        new LaserProfileSessionProvider(),
        new WorkforceSessionProvider()
      ]));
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

/**
 * A workbench whose panels the editor provides: beside its descriptor, active state and commands, it brings the object kinds
 * of the editor it is about and what builds its part of a simulation.
 */
private class BuiltinWorkbench implements Workbench implements Observable {
  final description:WorkbenchDescriptor;
  final register:(CommandRegistry, WorkbenchHost) -> Void;
  final kinds:Array<String>;
  final providers:Array<SessionProvider>;
  var enabled:Bool;

  public function new(description:WorkbenchDescriptor, register:(CommandRegistry, WorkbenchHost) -> Void,
      ?kinds:Array<String>,
      ?providers:Array<SessionProvider>) {
    this.description = description;
    this.register = register;
    this.kinds = kinds ?? [];
    this.providers = providers ?? [];
    enabled = description.defaultEnabled;
  }

  public function descriptor():WorkbenchDescriptor return description;
  public function active():Bool return enabled;
  public function setActive(enabled:Bool):Void this.enabled = enabled;
  public function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void register(commands, host);
  public function sessionProviders():ReadonlyArray<SessionProvider> return providers;
  public function objectKindProviders():Array<ObjectKindProvider> return kinds.map(ObjectKindRegistry.require);
}
