package materia.cad.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.scene.CadSessionModel;

/** The CAD models of a scene and their undoable edits, for domains that build on CAD parts. */
interface CadEditSurface {
  public function cadModelFor(id:String):Null<CadSessionModel>;
  public function applyCadEdit(id:String, label:String, redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):Bool;
}

class CadEditSurfaces {
  public static final KEY = ExtensionKey<CadEditSurface>("cad.edit-surface", raw -> raw as? CadEditSurface);
}
