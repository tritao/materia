package materia.machine.ui;

import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import materia.component.extensions.ExtensionCapability;
import materia.sim.runtime.SessionProvider;

/**
 * A process program attached to a document, which the CNC panel lists until the simulation runs it. A machining job
 * (`CncJobCapability`) comes before it.
 */
interface CncListedProgram extends ExtensionCapability {
  function programSource():Null<String>;
  /** The heading over the listing. */
  function programTitle():String;
  /** Whether a printer runs the program: its heading then stays over the running program, and the printer's block shows. */
  function printed():Bool;
  /** What to tell when the simulation was built without the program, or null when that needs no word. */
  function skippedNotice():Null<String>;
}

/** The real printer's block of a host's CNC panel. */
interface CncPrinterSection {
  /** Counts what the printer has had to tell; a view that reads it is described again when it changes. */
  function revision():Int;
  /** The block, or null for none. `printing` says that the document has a print program. */
  function view(printing:Bool, tokens:ThemeTokens):Null<View>;
}

/** Contributed to the CNC workbench, adds the real printer's controls to each host's CNC panel. */
class PrinterControlsCapability implements WorkbenchCapability {
  public function new(public final create:(WorkbenchHost) -> CncPrinterSection) {}
}

/**
 * Contributed to the CNC workbench, adds the simulation session providers of a machining process. The workbench starts
 * `stocks` before the machining program's own provider and `processes` after it, in the order they were contributed.
 */
class CncProcessCapability implements WorkbenchCapability {
  public function new(public final processes:Array<SessionProvider>, ?stocks:Array<SessionProvider>) {
    this.stocks = stocks ?? [];
  }

  public final stocks:Array<SessionProvider>;
}
