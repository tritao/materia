package materia.cad.ui;

import CadKit;
import materia.cad.ElementNames;
import materia.cad.Shape;
import materia.cad.parametric.Document;
import materia.cad.parametric.Feature;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.parametric.TopologyReference;
import materia.cad.parametric.TopologyReferenceChange;
import materia.cad.parametric.TopologyResolution.ResolutionMethod;
import materia.cad.parametric.TopologyResolver;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.ui.CadObjectKinds.CadObjectSceneSurface;
import materia.cad.ui.CadObjectKinds.CadReferenceIssue;
import materia.cad.ui.CadObjectKinds.PendingReferenceChoiceView;
import std.collections.ReadonlyArray;

/** Specification for an ambiguous topology-reference edit waiting on a user choice. */
typedef PendingReferenceChoiceSpec = {
  final id:String;
  final label:String;
  final redo:(CadDocumentSession) -> Void;
  final undo:(CadDocumentSession) -> Void;
  final featureId:Int;
  final referenceIndex:Int;
  final before:TopologyFingerprint;
  final candidates:ReadonlyArray<TopologyFingerprint>;
  final message:String;
}

/**
  An edit that stopped because it made a reference ambiguous (a face it split, an element it repeated), kept so the
  user can say which element the reference means and apply the edit with that choice (plans/TOPOLOGICAL_NAMING.md, TN7).
 */
class PendingReferenceChoice {
  public final id:String;
  public final label:String;
  public final redo:(CadDocumentSession) -> Void;
  public final undo:(CadDocumentSession) -> Void;
  public final featureId:Int;
  public final referenceIndex:Int;
  public final before:TopologyFingerprint;
  public final candidates:ReadonlyArray<TopologyFingerprint>;
  public final message:String;

  public function new(spec:PendingReferenceChoiceSpec) {
    id = spec.id;
    label = spec.label;
    redo = spec.redo;
    undo = spec.undo;
    featureId = spec.featureId;
    referenceIndex = spec.referenceIndex;
    before = spec.before;
    candidates = spec.candidates;
    message = spec.message;
  }
}

/** Minimal scene hooks needed to inspect and repair CAD topology references. */
interface CadReferenceRepairSurface extends CadObjectSceneSurface {
  public function hasActiveCadSketchDraft():Bool;
  @:borrowed public function selectedCadFaceShape():Null<Shape>;
  public function selectedCadFaceFingerprintValue():Null<TopologyFingerprint>;
  public function applyCadEdit(id:String, label:String, redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):Bool;
  public function syncCadSession(id:String):Void;
  public function pendingChoiceState():Null<PendingReferenceChoice>;
  public function setPendingChoiceState(choice:Null<PendingReferenceChoice>):Void;
}

/** Names topology references, and repairs the ones an edit broke or made ambiguous. */
class CadReferenceRepair {
  public static function selectedReferenceIssues(scene:CadReferenceRepairSurface):Array<CadReferenceIssue> {
    final issues:Array<CadReferenceIssue> = [];
    final feature = scene.hasActiveCadSketchDraft() ? null : scene.selectedCadFeature(scene.selectedId);
    if (feature == null) return issues;
    for (index in 0...feature.topologyReferenceCount()) {
      final reference = feature.topologyReferenceAt(index);
      final what = referenceLabel(feature, reference, index);
      final candidates = [for (candidate in reference.candidates()) candidateText(scene, scene.selectedId, candidate)];
      var message:Null<String> = null;
      var broken = true;
      if (reference.state == ReferenceState.Ambiguous) {
        message = candidates.length > 0
          ? '$what now matches ${candidates.length} elements (it was split or repeated). Choose the one it means.'
          : '$what is ambiguous. Select a replacement.';
      } else if (reference.state == ReferenceState.Unresolved) {
        message = '$what is no longer in the model. Select a replacement.';
      } else if (reference.state == ReferenceState.Deleted) {
        message = '$what was made by a feature that is gone. Select a replacement.';
      } else if (reference.isResolved() && reference.resolvedBy() == ResolutionMethod.Geometry) {
        message = '$what was found again by its shape only. Check it is still the one you meant.';
        broken = false;
      }
      if (message != null) {
        issues.push({
          index: index,
          message: message,
          candidates: candidates,
          broken: broken,
          kind: reference.kind == CadKit.ShapeKind.Edge ? "edge" : "face",
          pickable: broken && pickedReplacement(scene, index) != null
        });
      }
    }
    return issues;
  }

  static function referenceLabel(feature:Feature, reference:TopologyReference, index:Int):String {
    if ((feature is ConstrainedSketchFeature) && feature.supportFaceReference == reference) {
      return "The sketch's support face";
    }
    final kind = if (reference.kind == CadKit.ShapeKind.Edge) "edge"
      else if (reference.kind == CadKit.ShapeKind.Face) "face" else "vertex";
    return feature.topologyReferenceCount() == 1 ? 'The selected $kind' : 'Selected $kind ${index + 1}';
  }

  public static function repairSelectedReference(scene:CadReferenceRepairSurface, referenceIndex:Int,
      candidateIndex:Int):Bool {
    final feature = scene.selectedCadFeature(scene.selectedId);
    if (feature == null || scene.hasActiveCadSketchDraft()
      || referenceIndex < 0 || referenceIndex >= feature.topologyReferenceCount()) {
      return false;
    }
    final candidates = feature.topologyReferenceAt(referenceIndex).candidates();
    if (candidateIndex < 0 || candidateIndex >= candidates.length) return false;
    return applyReferenceRepair(scene, referenceIndex, candidates[candidateIndex]);
  }

  public static function repairSelectedReferenceWithPick(scene:CadReferenceRepairSurface, referenceIndex:Int):Bool {
    final replacement = pickedReplacement(scene, referenceIndex);
    return replacement != null && applyReferenceRepair(scene, referenceIndex, replacement);
  }

  /**
    The picked face or edge as a replacement for reference `referenceIndex`, named as its producer names it: the pick
    is on the part's output, the reference may point into an earlier feature. Null when the pick is the wrong kind or
    is not on the producer.
   */
  static function pickedReplacement(scene:CadReferenceRepairSurface, referenceIndex:Int):Null<TopologyFingerprint> {
    final feature = scene.hasActiveCadSketchDraft() ? null : scene.selectedCadFeature(scene.selectedId);
    if (feature == null || referenceIndex < 0 || referenceIndex >= feature.topologyReferenceCount()) return null;
    final reference = feature.topologyReferenceAt(referenceIndex);
    var picked:Null<TopologyFingerprint> = null;
    if (reference.kind == CadKit.ShapeKind.Face) picked = scene.selectedCadFaceFingerprintValue();
    else if (reference.kind == CadKit.ShapeKind.Edge && scene.selectedCadEdgeIndex >= 0) {
      final output = scene.cadSession(scene.selectedId).document.outputFeatureOrNull();
      final shape = output?.currentShape();
      if (shape != null && scene.selectedCadEdgeIndex < shape.subshapeCount(CadKit.ShapeKind.Edge)) {
        final edge = shape.subshape(CadKit.ShapeKind.Edge, scene.selectedCadEdgeIndex);
        picked = TopologyFingerprint.capture(edge);
        edge.close();
      }
    }
    final producer = reference.remapTargetFeature().currentShape();
    if (picked == null || producer == null) return null;
    final resolution = TopologyResolver.resolve(producer, picked, reference.kind);
    if (resolution.state != ReferenceState.Resolved) return null;
    final element = producer.subshape(reference.kind, resolution.index);
    final replacement = TopologyFingerprint.capture(element);
    element.close();
    return replacement;
  }

  /** Retarget the selected feature's reference `referenceIndex` to `replacement`, as one undoable edit. */
  static function applyReferenceRepair(scene:CadReferenceRepairSurface, referenceIndex:Int,
      replacement:TopologyFingerprint):Bool {
    final id = scene.selectedId;
    final feature = scene.selectedCadFeature(id);
    if (feature == null) return false;
    final reference = feature.topologyReferenceAt(referenceIndex);
    final beforeFingerprint = reference.fingerprintData();
    final beforeState = reference.state;
    final featureId = feature.id.toInt();
    function referenceIn(owner:CadDocumentSession):TopologyReference {
      final current = owner.document.featureById(featureId);
      if (current == null || referenceIndex >= current.topologyReferenceCount()) {
        throw "the repaired feature is no longer available";
      }
      return current.topologyReferenceAt(referenceIndex);
    }
    return scene.applyCadEdit(id, "Repair reference", owner -> {
      referenceIn(owner).retarget(replacement);
      owner.document.recompute();
    }, owner -> {
      // Undo restores the broken identity and leaves the prior result visible, like the support-face repair.
      TopologyReferenceChange.apply(referenceIn(owner), beforeFingerprint, beforeState);
    });
  }

  /** A candidate for people: its name in words, then where it is ("box 2 › top (piece) · planar face at …"). */
  static function candidateText(scene:CadReferenceRepairSurface, id:String,
      candidate:TopologyFingerprint):String
    return candidate.name == null ? candidate.describe()
      : elementLabel(scene, id, candidate.name) + " \u00B7 " + candidate.describe();

  public static function elementLabel(scene:CadReferenceRepairSurface, id:String, name:String):String {
    var text = ElementNames.label(name);
    if (!scene.isCadPart(id)) return text;
    final document = scene.cadSession(id).document;
    final counts:Map<String, Int> = [];
    for (index in 0...document.featureCount()) {
      final feature = document.featureAt(index);
      final type = feature.serializationType();
      final seen:Null<Int> = counts.get(type);
      final ordinal:Int = seen == null ? 1 : seen + 1;
      counts.set(type, ordinal);
      final shown = feature.name != "" && feature.label != "" ? feature.label : type + " " + ordinal;
      text = text.replace(Document.tagOf(feature) + " \u203A ", shown + " \u203A ");
    }
    return text;
  }

  public static function selectedElementLabel(scene:CadReferenceRepairSurface):Null<String> {
    if (!scene.isCadPart(scene.selectedId)) return null;
    final output = scene.cadSession(scene.selectedId).document.outputFeatureOrNull();
    final shape = output?.currentShape();
    if (shape == null) return null;
    if (scene.selectedCadEdgeIndex >= 0
      && scene.selectedCadEdgeIndex < shape.subshapeCount(CadKit.ShapeKind.Edge)) {
      return elementLabel(scene, scene.selectedId,
        shape.elementName(CadKit.ShapeKind.Edge, scene.selectedCadEdgeIndex));
    }
    if (scene.selectedCadFaceIndex >= 0
      && scene.selectedCadFaceIndex < shape.subshapeCount(CadKit.ShapeKind.Face)) {
      return elementLabel(scene, scene.selectedId,
        shape.elementName(CadKit.ShapeKind.Face, scene.selectedCadFaceIndex));
    }
    return null;
  }

  public static function selectedSketchSupportStatus(scene:CadReferenceRepairSurface):Null<String> {
    final sketch = scene.selectedCadFeature(scene.selectedId) as? ConstrainedSketchFeature;
    if (sketch == null) return null;
    final reference:Null<TopologyReference> = sketch.supportFaceReference;
    if (reference == null) return null;
    return switch (reference.state) {
      case ReferenceState.Deleted:
        "Sketch support face was deleted. Select a replacement planar face.";
      case ReferenceState.Ambiguous:
        "Sketch support face is ambiguous. Select a replacement planar face.";
      case ReferenceState.Unresolved:
        "Sketch support face is unresolved. Select a replacement planar face.";
      case ReferenceState.Resolved, ReferenceState.Remapped, ReferenceState.Closed:
        null;
    };
  }

  public static function canRepairSelectedSketchSupportFace(scene:CadReferenceRepairSurface):Bool {
    final face = scene.selectedCadFaceShape();
    if (scene.hasActiveCadSketchDraft() || face == null || face.surfaceKind() != CadKit.SurfaceKind.Plane) {
      return false;
    }
    final sketch = scene.selectedCadFeature(scene.selectedId) as? ConstrainedSketchFeature;
    if (sketch == null) return false;
    final reference:Null<TopologyReference> = sketch.supportFaceReference;
    if (reference == null || (reference.state != ReferenceState.Deleted
      && reference.state != ReferenceState.Ambiguous && reference.state != ReferenceState.Unresolved)) {
      return false;
    }
    final fingerprint = scene.selectedCadFaceFingerprintValue();
    if (fingerprint == null) return false;
    var replacement:Null<Shape> = null;
    var resolved = false;
    try {
      replacement = sketch.resolveSupportFace(fingerprint);
      resolved = true;
    } catch (_:Exception) {
      // The picked face does not resolve, so it cannot replace the support.
    }
    replacement?.close();
    return resolved;
  }

  public static function repairSelectedSketchSupportFace(scene:CadReferenceRepairSurface):Bool {
    if (!canRepairSelectedSketchSupportFace(scene)) return false;
    final id = scene.selectedId;
    final sketch = scene.selectedCadFeature(id) as? ConstrainedSketchFeature;
    if (sketch == null) return false;
    final replacement:Null<TopologyFingerprint> = scene.selectedCadFaceFingerprintValue();
    if (replacement == null) return false;
    final replacementFace = replacement;
    final reference:Null<TopologyReference> = sketch.supportFaceReference;
    if (reference == null) return false;
    final beforeFingerprint = reference.fingerprintData();
    final beforeState = reference.state;
    final featureId = sketch.id.toInt();
    return scene.applyCadEdit(id, "Repair sketch support face", owner -> {
      final current = owner.document.featureById(featureId);
      final currentSketch = current as? ConstrainedSketchFeature
        ?? throw Exception("selected constrained sketch is no longer available");
      currentSketch.repairSupportFace(replacementFace);
      owner.document.recompute();
    }, owner -> {
      final current = owner.document.featureById(featureId);
      final currentSketch = current as? ConstrainedSketchFeature
        ?? throw Exception("selected constrained sketch is no longer available");
      // Undo may restore an unresolved authored reference. Keep the prior published
      // result visible and leave recomputation to an explicit repair or later edit.
      currentSketch.restoreSupportFaceReference(beforeFingerprint, beforeState);
    });
  }

  public static function offeringChoice(scene:CadReferenceRepairSurface, id:String,
      label:String, redo:(CadDocumentSession) -> Void, undo:(CadDocumentSession) -> Void):(CadDocumentSession) -> Void {
    return (owner:CadDocumentSession) -> {
      final brokenBefore = owner.document.brokenReferences();
      try {
        redo(owner);
      } catch (error:Exception) {
        for (reference in owner.document.brokenReferences()) {
          if (reference.state != ReferenceState.Ambiguous
            || reference.candidates().length == 0 || brokenBefore.contains(reference)) {
            continue;
          }
          final feature = reference.feature;
          var index = -1;
          for (candidate in 0...feature.topologyReferenceCount()) {
            if (feature.topologyReferenceAt(candidate) == reference) index = candidate;
          }
          final what = referenceLabel(feature, reference, index);
          final lowerWhat = what == "" ? "" : {final next = what.indexAfter(what.startIndex());
          what.slice(what.startIndex(), next).toLowerCase() + what.slice(next);
          };
          scene.setPendingChoiceState(PendingReferenceChoice({
            id: id,
            label: label,
            redo: redo,
            undo: undo,
            featureId: feature.id.toInt(),
            referenceIndex: index,
            before: reference.fingerprintData(),
            candidates: reference.candidates(),
            message: '$label makes $lowerWhat match ${reference.candidates().length} elements. Choose the one it means.'
          }));
          break;
        }
        throw error;
      }
    };
  }

  public static function pendingReferenceChoice(scene:CadReferenceRepairSurface):Null<PendingReferenceChoiceView> {
    final choice = scene.pendingChoiceState();
    if (choice == null) return null;
    return {
      message: choice.message,
      candidates: [for (candidate in choice.candidates) candidateText(scene, choice.id, candidate)]
    };
  }

  public static function resolvePendingReferenceChoice(scene:CadReferenceRepairSurface, candidate:Int):Bool {
    final choice = scene.pendingChoiceState();
    if (choice == null || candidate < 0 || candidate >= choice.candidates.length) return false;
    final activeChoice = choice;
    scene.setPendingChoiceState(null);
    final replacement = activeChoice.candidates[candidate];
    function referenceIn(owner:CadDocumentSession):TopologyReference {
      final feature = owner.document.featureById(activeChoice.featureId);
      if (feature == null || activeChoice.referenceIndex < 0
        || activeChoice.referenceIndex >= feature.topologyReferenceCount()) {
        throw "the edited feature is no longer available";
      }
      return feature.topologyReferenceAt(activeChoice.referenceIndex);
    }
    // Clear what the failed attempt left behind, then apply the edit, retargeting the reference where it is ambiguous.
    try scene.cadSession(activeChoice.id).perform(activeChoice.undo) catch (_:Exception) {
      // The undo sets the old values before it recomputes; a recompute that fails here runs again in the edit below.
    }
    return scene.applyCadEdit(activeChoice.id, activeChoice.label, owner -> {
      try {
        activeChoice.redo(owner);
      } catch (error:Exception) {
        final reference = referenceIn(owner);
        if (reference.state != ReferenceState.Ambiguous) throw error;
        reference.retarget(replacement);
        owner.document.recompute();
      }
    }, owner -> {
      activeChoice.undo(owner);
      TopologyReferenceChange.apply(referenceIn(owner), activeChoice.before, ReferenceState.Remapped);
    });
  }

  public static function cancelPendingReferenceChoice(scene:CadReferenceRepairSurface):Void {
    final choice = scene.pendingChoiceState();
    scene.setPendingChoiceState(null);
    if (choice == null) return;
    try {
      scene.cadSession(choice.id).perform(choice.undo);
      scene.syncCadSession(choice.id);
    } catch (_:Exception) {
      // The failed edit was already reported; cancelling only puts back what can be put back.
    }
  }
}
