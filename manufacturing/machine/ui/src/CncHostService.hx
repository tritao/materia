package materia.machine.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.platform.event.EventPump;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;

/** What the host offers the CNC workbench for a real printer, beyond its `SimulationHostService`. */
interface CncHostService {
  /** Event pump that printer links report on, or null when running headless. */
  public function printerEventPump():Null<EventPump>;

  /** Whether `document` is still open in one of the host's tabs. */
  public function isDocumentOpen(document:MachineDocumentSurface):Bool;
}

/** Slot of `WorkbenchHost.extensions` holding the host's `CncHostService`. */
class CncHostServices {
  public static final HOST = ExtensionKey<CncHostService>("cnc.host-service", raw -> raw as? CncHostService);
}
