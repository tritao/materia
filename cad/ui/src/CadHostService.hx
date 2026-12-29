package materia.cad.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.ui.MechanicalDrawingSession.DrawingAssemblySource;
import materia.material.MaterialDef;

/** What the open document offers the CAD workbench beyond its scene. */
interface CadHostService {
  /** Materials the document defines besides the standard ones. */
  public function customMaterials():Null<Array<MaterialDef>>;

  /** The open assembly that 2D drawings can show, or null when the document is none. */
  public function drawingAssembly():Null<DrawingAssemblySource>;

  /** Whether "Export STEP" writes the open assembly instead of the selected CAD part. */
  public function canExportAssemblyStep():Bool;
  public function exportAssemblyStep():Void;
}

/** Slot of `WorkbenchHost.extensions` holding the host's `CadHostService`. */
class CadHostServices {
  public static final HOST = ExtensionKey<CadHostService>("cad.host-service", raw -> raw as? CadHostService);
}
