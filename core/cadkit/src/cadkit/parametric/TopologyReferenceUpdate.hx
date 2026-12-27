package cadkit.parametric;

import cadkit.Shape;
import cadkit.parametric.TopologyResolution.ResolutionMethod;

/** Owned, prepared replacement for one topology reference during recompute. */
class TopologyReferenceUpdate implements std.Disposable {
  /** How the element was found (`NotFound` when it was not). */
  public final method:ResolutionMethod;
  /** When ambiguous: the candidate elements, captured from the shape it was resolved against. */
  public final candidates:Array<TopologyFingerprint>;
  public private(set) var published:Bool;

  public function new(public final reference:TopologyReference,
      public final current:Null<Shape>,
      public final fingerprint:TopologyFingerprint,
      public final state:ReferenceState,
      public final fallbackAmbiguous:Bool,
      public final skipped:Bool = false,
      ?method:ResolutionMethod,
      ?candidates:Array<TopologyFingerprint>) {
    this.method = method ?? ResolutionMethod.NotFound;
    this.candidates = candidates ?? [];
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
