package materia.cad.parametric;

import CadKit;
import materia.cad.Edge;
import materia.cad.ElementNames;
import materia.cad.Face;
import materia.cad.Shape;
import materia.cad.Vertex;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.TopologyResolution.ResolutionMethod;
import materia.project.Patterns;
import std.collections.ReadonlyArray;

/** A document-owned topology selection that can be remapped after recompute. */
class TopologyReference implements std.Disposable {
  public final kind:CadKit.ShapeKind;
  public private(set) var state:ReferenceState;

  @:borrowed private final remapFeature:Feature;
  /** Explicit geometric intent used only when identity/history cannot resolve the topology. */
  private final fallbackSelection:Null<SelectionRecipe>;
  private var current:Null<Shape>;
  private var fingerprint:TopologyFingerprint;
  private var fallbackAmbiguous:Bool;
  private var stateGenerationValue:Int;
  private var resolvedByValue:ResolutionMethod;
  private var candidatesValue:Array<TopologyFingerprint>;

  public function new(@:borrowed public final feature:Feature,
      topology:Null<Shape>,
      ?savedKind:CadKit.ShapeKind,
      ?savedFingerprint:TopologyFingerprint,
      ?remapFeature:Feature,
      ?fallbackSelection:SelectionRecipe) {
    this.remapFeature = remapFeature ?? feature;
    this.fallbackSelection = fallbackSelection;
    if (topology == null) {
      if (savedKind == null
        || savedFingerprint == null) {
        throw ParametricError("unresolved topology references need fingerprint data");
      }
      this.kind = savedKind;
      this.current = null;
      this.fingerprint = savedFingerprint;
    } else {
      this.kind = topology.kind();
      this.current = topology;
      this.fingerprint = TopologyFingerprint.capture(topology);
    }
    if (kind != CadKit.ShapeKind.Face && kind != CadKit.ShapeKind.Edge && kind
      != CadKit.ShapeKind.Vertex) {
      throw ParametricError("topology references require faces, edges, or vertices");
    }
    this.state = current == null ? ReferenceState.Unresolved : ReferenceState.Resolved;
    this.fallbackAmbiguous = false;
    this.stateGenerationValue = 0;
    this.resolvedByValue = current == null ? ResolutionMethod.NotFound : ResolutionMethod.Identity;
    this.candidatesValue = [];
    feature.registerTopologyReference(this);
  }

  public static function fromFingerprint(feature:Feature,
      kind:CadKit.ShapeKind,
      fingerprint:TopologyFingerprint,
      ?remapFeature:Feature,
      ?fallbackSelection:SelectionRecipe):TopologyReference {
    return TopologyReference(feature, null, kind, fingerprint, remapFeature, fallbackSelection);
  }

  public static function fromShape(feature:Feature,
      topology:Shape,
      ?remapFeature:Feature,
      ?fallbackSelection:SelectionRecipe):TopologyReference {
    return TopologyReference(feature, topology, null, null, remapFeature, fallbackSelection);
  }

  public static function fromFace(feature:Feature, face:Face, ?remapFeature:Feature):TopologyReference {
    return TopologyReference(feature, face.cloneShape(), null, null, remapFeature);
  }

  public static function fromEdge(feature:Feature, edge:Edge, ?remapFeature:Feature):TopologyReference {
    return TopologyReference(feature, edge.cloneShape(), null, null, remapFeature);
  }

  public static function fromVertex(feature:Feature, vertex:Vertex, ?remapFeature:Feature):TopologyReference {
    return TopologyReference(feature, vertex.cloneShape(), null, null, remapFeature);
  }

  public function isResolved():Bool {
    return (state == ReferenceState.Resolved || state == ReferenceState.Remapped) && current != null;
  }

  public function stateGeneration():Int {
    return stateGenerationValue;
  }

  /** The reference owns the returned shape; callers must not close it directly. */
  @:borrowed public function currentShape():Null<Shape> {
    return current;
  }

  public function fingerprintData():TopologyFingerprint {
    return fingerprint;
  }

  /** Feature whose result is used when this reference is refreshed after recompute. */
  @:borrowed public function remapTargetFeature():Feature return remapFeature;

  /** Rebind this document-owned reference to an explicitly selected topology. */
  public function rebind(topology:Shape):Void {
    if (topology == null
      || topology.kind() != kind) {
      throw ParametricError("replacement topology has the wrong kind");
    }
    restore(topology, TopologyFingerprint.capture(topology), ReferenceState.Resolved);
  }

  /** Restore a saved reference state while applying an authored undo/redo change. */
  public function restore(topology:Null<Shape>, savedFingerprint:TopologyFingerprint, nextState:ReferenceState):Void {
    if (state == ReferenceState.Closed) throw ParametricError("closed topology references cannot be restored");
    if (savedFingerprint == null
      || savedFingerprint.kind != kind) {
      throw ParametricError("saved topology fingerprint has the wrong kind");
    }
    final needsTopology = nextState == ReferenceState.Resolved || nextState == ReferenceState.Remapped;
    if (needsTopology
      != (topology != null)) {
      throw ParametricError("resolved topology references require a replacement shape");
    }
    if (topology != null
      && topology.kind() != kind) {
      throw ParametricError("replacement topology has the wrong kind");
    }
    if (nextState == ReferenceState.Closed) throw ParametricError("closed topology references cannot be restored");

    final next = topology?.cloneShape();
    current?.close();
    current = next;
    fingerprint = savedFingerprint;
    fallbackAmbiguous = false;
    stateGenerationValue++;
    state = nextState;
  }

  /**
    Resolve against a staged or committed shape, recording failure state. Operation history plays no part: it only
    relates one evaluation's inputs to its outputs, so across recomputes the element is found by its name, then its
    geometry (plans/TOPOLOGICAL_NAMING.md, TN-D2).
   */
  public function resolveFor(result:Shape):Shape {
    if (state == ReferenceState.Closed) throw ParametricError("closed topology references cannot be resolved");
    final resolution = TopologyResolver.resolve(result, fingerprint, kind, current);
    fallbackAmbiguous = resolution.state == ReferenceState.Ambiguous;
    resolvedByValue = resolution.method;
    candidatesValue = capturedCandidates(result, resolution);
    if (resolution.state == ReferenceState.Resolved) return result.subshape(kind, resolution.index);
    if (fallbackSelection != null) {
      final selected = fallbackSelection.resolve(result);
      for (index in 1...selected.length) selected[index].close();
      resolvedByValue = ResolutionMethod.Selection;
      return selected[0];
    }
    if (fallbackAmbiguous) {
      markAmbiguous();
      // Name what it could mean, so an edit rolled back on this error still tells the user what happened.
      final choices = [for (candidate in candidatesValue) candidate.describe()];
      throw ParametricError("topology reference is Ambiguous"
        + (choices.length > 0 ? " between " + choices.join(" and ") : ""),
        ReferenceState.Ambiguous);
    }
    if (creatorRemoved()) {
      markDeleted();
      throw ParametricError("topology reference is Deleted: the feature that made it is gone",
        ReferenceState.Deleted);
    }
    markUnresolved();
    throw ParametricError("topology reference could not be matched with sufficient confidence",
      ReferenceState.Unresolved);
  }

  public function prepareRemap(result:Null<Shape>):TopologyReferenceUpdate {
    if (state == ReferenceState.Closed) {
      return TopologyReferenceUpdate({
        reference: this,
        current: null,
        fingerprint: fingerprint,
        state: state,
        fallbackAmbiguous: fallbackAmbiguous,
        skipped: true
      });
    }

    var next:Null<Shape> = null;
    var nextState:ReferenceState = ReferenceState.Unresolved;
    var nextFingerprint = fingerprint;
    var nextAmbiguous = false;
    var method:ResolutionMethod = ResolutionMethod.NotFound;
    var candidates:Array<TopologyFingerprint> = [];
    try {
      if (result != null) {
        final resolution = TopologyResolver.resolve(result, fingerprint, kind, current);
        if (resolution.state == ReferenceState.Resolved) {
          next = result.subshape(kind, resolution.index);
          method = resolution.method;
        } else if (resolution.state == ReferenceState.Ambiguous) {
          nextAmbiguous = true;
          candidates = capturedCandidates(result, resolution);
        }

        if (next == null && fallbackSelection != null) {
          try {
            final selected = fallbackSelection.resolve(result);
            if (selected.length > 0) {
              next = selected[0];
              method = ResolutionMethod.Selection;
              for (index in 1...selected.length) selected[index].close();
            }
          } catch (error:Exception) {
            if (error is ParametricError) {
              nextAmbiguous = error.referenceState == ReferenceState.Ambiguous;
            } else {
              throw error;
            }
          }
        }
      }

      if (next != null) {
        nextFingerprint = TopologyFingerprint.capture(next);
        nextState = ReferenceState.Remapped;
        candidates = [];
      } else {
        nextState = if (nextAmbiguous) ReferenceState.Ambiguous else if (creatorRemoved()) ReferenceState.Deleted
          else ReferenceState.Unresolved;
      }
      return TopologyReferenceUpdate({
        reference: this,
        current: next,
        fingerprint: nextFingerprint,
        state: nextState,
        fallbackAmbiguous: nextAmbiguous,
        skipped: false,
        method: method,
        candidates: candidates
      });
    } catch (error:Exception) {
      next?.close();
      throw error;
    }
  }

  /** How the last resolution found the element (`NotFound` when it did not). */
  public function resolvedBy():ResolutionMethod return resolvedByValue;

  /**
    When ambiguous: the elements it could not choose between, best first, captured from the shape it was resolved
    against (a failed recompute discards that shape, so they are kept as fingerprints with their names). A repair
    UI offers them; `retarget` to one. Empty otherwise.
   */
  public function candidates():ReadonlyArray<TopologyFingerprint> return candidatesValue;

  /**
    Point this reference at `replacement` (one of `candidates()`, or a face or edge the user picked), as one undoable
    document change. The reference is pending until the next recompute finds the element, by its name first.
   */
  public function retarget(replacement:TopologyFingerprint):Void {
    if (state == ReferenceState.Closed) throw ParametricError("closed topology references cannot be retargeted");
    if (replacement == null
      || replacement.kind != kind) {
      throw ParametricError("replacement topology has the wrong kind");
    }
    final owner = feature.document;
    if (owner == null) throw ParametricError("retargeting a topology reference requires an attached feature");
    final change = TopologyReferenceChange(this, fingerprint, state, replacement);
    change.redo();
    owner.recordDocumentChange(change);
  }

  function capturedCandidates(result:Shape, resolution:TopologyResolution):Array<TopologyFingerprint> {
    final captured:Array<TopologyFingerprint> = [];
    for (index in resolution.candidates) {
      final element = result.subshape(kind, index);
      defer element.close();
      captured.push(TopologyFingerprint.capture(element));
    }
    return captured;
  }

  /**
    Whether the feature whose tag starts the element's name no longer exists or is suppressed: the element was not
    lost by an edit, its maker was removed (`Deleted` rather than `Unresolved`).
   */
  function creatorRemoved():Bool {
    final name = fingerprint.name;
    final owner = feature.document;
    if (name == null || owner == null) return false;
    final tag = ElementNames.creatorTag(name);
    if (tag == "") return false;
    final creator = owner.featureByTag(tag);
    // A named step is never taken out of its document; an `f<id>` with no feature is one that was.
    if (creator == null) return Patterns.compile("^f[0-9]+$").isMatch(tag);
    return !creator.active;
  }

  /** Publish a prepared remap without native calls; the document retires the old shape afterward. */
  public function validateRemapUpdate(update:TopologyReferenceUpdate):Void {
    if (update.reference != this
      || update.published) {
      throw ParametricError("topology remap update does not belong to this reference");
    }
  }

  public function publishRemap(update:TopologyReferenceUpdate):Void {
    if (update.skipped) {
      update.markPublished();
      return;
    }
    current = update.current;
    fingerprint = update.fingerprint;
    fallbackAmbiguous = update.fallbackAmbiguous;
    resolvedByValue = update.method;
    candidatesValue = update.candidates.copy();
    if (state != update.state) stateGenerationValue++;
    state = update.state;
    update.markPublished();
  }

  public function remap():ReferenceState {
    final update = prepareRemap(remapFeature.currentShape());
    final previous = current;
    publishRemap(update);
    previous?.close();
    return state;
  }

  public function close():Void {
    if (state == ReferenceState.Closed) return;
    current?.close();
    current = null;
    state = ReferenceState.Closed;
  }

  public function dispose():Void {
    close();
  }

  private function markUnresolved():Void {
    current?.close();
    current = null;
    setState(ReferenceState.Unresolved);
  }

  private function markAmbiguous():Void {
    current?.close();
    current = null;
    setState(ReferenceState.Ambiguous);
  }

  private function markDeleted():Void {
    current?.close();
    current = null;
    setState(ReferenceState.Deleted);
  }

  private function setState(next:ReferenceState):Void {
    if (state != next) stateGenerationValue++;
    state = next;
  }
}
