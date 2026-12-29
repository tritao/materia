package materia.cad.parametric;

import materia.cad.Shape;
import materia.cad.parametric.TopologyResolution.ResolutionMethod;

/** Prepared replacement data for constructing a `TopologyReferenceUpdate`. */
typedef TopologyReferenceUpdateData = {
  reference:TopologyReference,
  current:Null<Shape>,
  fingerprint:TopologyFingerprint,
  state:ReferenceState,
  fallbackAmbiguous:Bool,
  ?skipped:Bool,
  ?method:ResolutionMethod,
  ?candidates:Array<TopologyFingerprint>
}

/** Owned, prepared replacement for one topology reference during recompute. */
class TopologyReferenceUpdate implements std.Disposable {
  @:borrowed public final reference:TopologyReference;
  public final current:Null<Shape>;
  public final fingerprint:TopologyFingerprint;
  public final state:ReferenceState;
  public final fallbackAmbiguous:Bool;
  public final skipped:Bool;
  /** How the element was found (`NotFound` when it was not). */
  public final method:ResolutionMethod;
  /** When ambiguous: the candidate elements, captured from the shape it was resolved against. */
  public final candidates:Array<TopologyFingerprint>;
  public private(set) var published:Bool;

  public function new(data:TopologyReferenceUpdateData) {
    this.reference = data.reference;
    this.current = data.current;
    this.fingerprint = data.fingerprint;
    this.state = data.state;
    this.fallbackAmbiguous = data.fallbackAmbiguous;
    this.skipped = data.skipped ?? false;
    this.method = data.method ?? ResolutionMethod.NotFound;
    this.candidates = data.candidates ?? [];
    published = false;
  }

  /** Release a prepared shape if publication did not consume it. */
  public function dispose():Void {
    if (published) return;
    current?.close();
    published = true;
  }

  public function markPublished():Void published = true;
}
