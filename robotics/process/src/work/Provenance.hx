package materia.process.work;

/** Traces a WorkSurface back to the design element (and derivation kind) it came from. */
class Provenance {

  public function new(public final designElementId:String, public final sourceKind:SourceKind) {
    if (designElementId == null) throw "Provenance requires a design element id";
    if (sourceKind == null) throw "Provenance requires a source kind";
  }
}
