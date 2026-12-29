package materia.cad.ui;

import app.core.editor.ObjectKindProvider;

/** Optional CAD capability for `ObjectKindProvider`s that instantiate a `CadDocumentSession`. */
interface CadObjectKindProvider extends ObjectKindProvider {
  public function createCadSession(graph:Null<String>, width:Float, height:Float,
      depth:Float):Null<CadDocumentSession>;
}
