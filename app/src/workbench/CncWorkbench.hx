package app.workbench;

import app.core.workbench.Workbench;
import app.core.workbench.WorkbenchDescriptor;

import app.Main.ReferenceEditorApp;
import app.editor.commands.MachiningCommands;
import app.editor.machine.HobberScenePanel;
import app.editor.machine.StockSimulationKind;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import hobber.session.HobbingSessionProvider;
import machinekit.process.foam.WireCutSessionProvider;
import machinekit.process.guard.EnclosureGuardSessionProvider;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import machinekit.process.pressbrake.SheetStockSessionProvider;
import machinekit.process.program.MachineDigitalProgramSessionProvider;
import machinekit.process.program.MachineProgramSessionProvider;
import toolpathkit.motion.CncSessionProvider;
import toolpathkit.motion.PrintSessionProvider;

/** Built-in CNC / Machining workbench: stock cutting, printing, wire-cut, press-brake, and hobbing providers. */
class CncWorkbench {
  static final stockKind = StockSimulationKind();

  public static function create():Workbench {
    return DeclaredWorkbench(WorkbenchDescriptor("cnc", "CNC", Machining,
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
      ]), MachiningCommands.register, [stockKind], [
        SheetStockSessionProvider(),
        CncSessionProvider(),
        PressBrakeSessionProvider(),
        PrintSessionProvider(),
        WireCutSessionProvider(),
        MachineProgramSessionProvider(),
        MachineDigitalProgramSessionProvider(),
        HobbingSessionProvider(),
        EnclosureGuardSessionProvider()
      ], [DockPanelDescriptor("cnc", "CNC", true, true, IconName.Terminal)], (_workspace, contents, host) -> {
        if (host is ReferenceEditorApp) {
          contents.push(DockPanelContent.observing("cnc", _ -> {
            final _ = host.printerRevision;
            final hasPrinter = host.printerLink.active() || host.printerLink.error != null
              || host.printerLink.errorMessage() != null;
            return host.cncPanel.build(host.simulation,
              host.appearance.theme.tokens,
              hasPrinter ? host.printerLink.summary() : null,
              hasPrinter ? host.printerLink : null,
              () -> {
                host.printerRevision++;
                host.invalidateView();
              });
          }));
        }
      }, null,
        (host, availableWidth) -> host is ReferenceEditorApp ? HobberScenePanel.build(host, availableWidth) : null,
        null, null, null, null, null, null, null, host -> {
      if (host is ReferenceEditorApp && host.workspace.isOpen("cnc")) {
        host.cncPanel.update(host.simulation, host.session);
      }
    });
  }
}
