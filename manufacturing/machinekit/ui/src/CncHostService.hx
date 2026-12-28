package machinekit.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import processkit.moonraker.PrinterLink;
import simkit.ui.SimulationControlSurface.MachineDocumentSurface;

/** What the host offers the CNC workbench for a real printer, beyond its `SimulationHostService`. */
interface CncHostService {
  /** Makes the unconnected link to the printer, which reports on the host's event loop. Called once per host. */
  public function createPrinterLink():PrinterLink;

  /** Whether `document` is still open in one of the host's tabs. */
  public function isDocumentOpen(document:MachineDocumentSurface):Bool;
}

/** Slot of `WorkbenchHost.extensions` holding the host's `CncHostService`. */
class CncHostServices {
  public static final HOST = ExtensionKey<CncHostService>("cnc.host-service", raw -> raw as? CncHostService);
}
