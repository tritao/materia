package app.workbench;

import app.editor.commands.MachiningCommands;
import app.simulation.CncSessionProvider;
import app.simulation.PrintSessionProvider;
import app.simulation.SheetStockSessionProvider;
import app.simulation.StockSimulationSession;
import app.simulation.WireCutSessionProvider;
import hobber.session.HobbingSessionProvider;
import machinekit.process.guard.EnclosureGuardSessionProvider;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import machinekit.process.program.MachineDigitalProgramSessionProvider;
import machinekit.process.program.MachineProgramSessionProvider;

/** Built-in CNC / Machining workbench: stock cutting, printing, wire-cut, press-brake, and hobbing providers. */
class CncWorkbench {
  public static function create():Workbench {
    return new DeclaredWorkbench(new WorkbenchDescriptor("cnc", "CNC", Machining,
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
      ]);
  }
}
