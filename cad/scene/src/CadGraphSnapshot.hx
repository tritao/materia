package materia.cad.scene;

import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;

/**
 * Single internal snapshot codec boundary for legacy `materia.cad.parametric.Document` scene graphs
 * (`CadPartModel`, `CadPlateModel`, `CadBracketModel`, `CadImportedModel`, `CadExtrusionModel`).
 *
 * Authored user CAD parts use `.part.hxon` (`DocumentHxon`); keeping `DocumentCodec` isolated here
 * prevents direct JSON feature-graph codec imports from spreading across `materia.cad.scene` and `app`.
 */
class CadGraphSnapshot {
  /** Encode an in-memory `Document` scene graph to its internal JSON snapshot string. */
  public static function encode(document:Document):String return DocumentCodec.encode(document);

  /** Decode an internal JSON snapshot string back into a live evaluated `Document`. */
  public static function decode(graph:String):Document return DocumentCodec.decode(graph);
}
