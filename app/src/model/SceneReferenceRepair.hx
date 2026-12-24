package app.model;

import CadKit;
import app.CadDocumentSession;
import app.EditorScene;
import app.EditorScene.CadReferenceIssue;
import cadkit.Shape;
import cadkit.parametric.Feature;
import cadkit.parametric.ReferenceState;
import cadkit.parametric.TopologyFingerprint;
import cadkit.parametric.TopologyReference;
import cadkit.parametric.TopologyResolver;
import cadkit.parametric.features.ConstrainedSketchFeature;
import std.collections.ReadonlyArray;

/**
  An edit that stopped because it made a reference ambiguous (a face it split, an element it repeated), kept so the
  user can say which element the reference means and apply the edit with that choice (plans/TOPOLOGICAL_NAMING.md, TN7).
*/
class PendingReferenceChoice {
  public final id:String;
  public final label:String;
  public final redo:CadDocumentSession->Void;
  public final undo:CadDocumentSession->Void;
  public final featureId:Int;
  public final referenceIndex:Int;
  public final before:TopologyFingerprint;
  public final candidates:ReadonlyArray<TopologyFingerprint>;
  public final message:String;

  public function new(id:String,
      label:String,
      redo:CadDocumentSession->Void,
      undo:CadDocumentSession->Void,
      featureId:Int,
      referenceIndex:Int,
      before:TopologyFingerprint,
      candidates:ReadonlyArray<TopologyFingerprint>,
      message:String) {
    this.id = id;
    this.label = label;
    this.redo = redo;
    this.undo = undo;
    this.featureId = featureId;
    this.referenceIndex = referenceIndex;
    this.before = before;
    this.candidates = candidates;
    this.message = message;
  }
}

/** Names topology references, and repairs the ones an edit broke or made ambiguous. */
@:access(app.EditorScene) class SceneReferenceRepair {
  public static function selectedReferenceIssues(scene:EditorScene):Array<CadReferenceIssue> {
    var issues:Array<CadReferenceIssue> = [];
    var feature = scene.activeSketchEdit != null ? null : scene.selectedCadFeature(scene.selectedId);
    if (feature == null) return issues;
    for (index in 0...feature.topologyReferenceCount()) {
      var reference = feature.topologyReferenceAt(index);
      var what = referenceLabel(feature, reference, index);
      var candidates = [for (candidate in reference.candidates()) candidateText(scene, scene.selectedId, candidate)];
      var message:Null<String> = null;
      var broken = true;
      if (reference.state == ReferenceState.Ambiguous) message = candidates.length
        > 0 ? '$what now matches ${candidates.length} elements (it was split or repeated). Choose the one it means.'
        : '$what is ambiguous. Select a replacement.';
      else if (reference.state
        == ReferenceState.Unresolved) message = '$what is no longer in the model. Select a replacement.';
      else if (reference.state
        == ReferenceState.Deleted) message = '$what was made by a feature that is gone. Select a replacement.';
      else if (reference.isResolved()
        && reference.resolvedBy() == cadkit.parametric.TopologyResolution.ResolutionMethod.Geometry) {
        message = '$what was found again by its shape only. Check it is still the one you meant.';
        broken = false;
      }
      if (message != null) issues.push({
        index: index,
        message: message,
        candidates: candidates,
        broken: broken,
        kind: reference.kind == CadKit.ShapeKind.Edge ? "edge" : "face",
        pickable: broken && pickedReplacement(scene, index) != null
      });
    }
    return issues;
  }

  static function referenceLabel(feature:Feature, reference:TopologyReference, index:Int):String {
    if ((feature is ConstrainedSketchFeature) && (cast(feature,
      ConstrainedSketchFeature)).supportFaceReference == reference) return "The sketch's support face";
    var kind = reference.kind
      == CadKit.ShapeKind.Edge ? "edge" : reference.kind == CadKit.ShapeKind.Face ? "face" : "vertex";
    return feature.topologyReferenceCount() == 1 ? 'The selected $kind' : 'Selected $kind ${index + 1}';
  }

  public static function repairSelectedReference(scene:EditorScene, referenceIndex:Int, candidateIndex:Int):Bool {
    var feature = scene.selectedCadFeature(scene.selectedId);
    if (feature == null || scene.activeSketchEdit != null
      || referenceIndex < 0 || referenceIndex >= feature.topologyReferenceCount()) return false;
    var candidates = feature.topologyReferenceAt(referenceIndex).candidates();
    if (candidateIndex < 0 || candidateIndex >= candidates.length) return false;
    return applyReferenceRepair(scene, referenceIndex, candidates[candidateIndex]);
  }

  public static function repairSelectedReferenceWithPick(scene:EditorScene, referenceIndex:Int):Bool {
    var replacement = pickedReplacement(scene, referenceIndex);
    return replacement != null && applyReferenceRepair(scene, referenceIndex, replacement);
  }

  /**
    The picked face or edge as a replacement for reference `referenceIndex`, named as its producer names it: the pick
    is on the part's output, the reference may point into an earlier feature. Null when the pick is the wrong kind or
    is not on the producer.
  */
  static function pickedReplacement(scene:EditorScene, referenceIndex:Int):Null<TopologyFingerprint> {
    var feature = scene.activeSketchEdit != null ? null : scene.selectedCadFeature(scene.selectedId);
    if (feature == null || referenceIndex < 0 || referenceIndex >= feature.topologyReferenceCount()) return null;
    var reference = feature.topologyReferenceAt(referenceIndex);
    var picked:Null<TopologyFingerprint> = null;
    if (reference.kind == CadKit.ShapeKind.Face) picked = scene.selectedCadFaceFingerprint;
    else if (reference.kind == CadKit.ShapeKind.Edge && scene.selectedCadEdgeIndex >= 0) {
      var output = scene.requireCadSession(scene.selectedId).document.outputFeatureOrNull();
      var shape = output == null ? null : output.currentShape();
      if (shape != null && scene.selectedCadEdgeIndex < shape.subshapeCount(CadKit.ShapeKind.Edge)) {
        var edge = shape.subshape(CadKit.ShapeKind.Edge, scene.selectedCadEdgeIndex);
        picked = TopologyFingerprint.capture(edge);
        edge.close();
      }
    }
    var producer = reference.remapTargetFeature().currentShape();
    if (picked == null || producer == null) return null;
    var resolution = TopologyResolver.resolve(producer, picked, reference.kind);
    if (resolution.state != ReferenceState.Resolved) return null;
    var element = producer.subshape(reference.kind, resolution.index);
    var replacement = TopologyFingerprint.capture(element);
    element.close();
    return replacement;
  }

  /** Retarget the selected feature's reference `referenceIndex` to `replacement`, as one undoable edit. */
  static function applyReferenceRepair(scene:EditorScene, referenceIndex:Int, replacement:TopologyFingerprint):Bool {
    var id = scene.selectedId;
    var feature = scene.selectedCadFeature(id);
    if (feature == null) return false;
    var reference = feature.topologyReferenceAt(referenceIndex);
    var beforeFingerprint = reference.fingerprintData();
    var beforeState = reference.state;
    var featureId = feature.id.toInt();
    function referenceIn(owner:CadDocumentSession):TopologyReference {
      var current = owner.document.featureById(featureId);
      if (current == null
        || referenceIndex >= current.topologyReferenceCount()) throw "the repaired feature is no longer available";
      return current.topologyReferenceAt(referenceIndex);
    }
    return scene.applyCadEdit(id, "Repair reference", owner -> {
      referenceIn(owner).retarget(replacement);
      owner.document.recompute();
    }, owner -> {
      // Undo restores the broken identity and leaves the prior result visible, like the support-face repair.
      cadkit.parametric.TopologyReferenceChange.apply(referenceIn(owner), beforeFingerprint, beforeState);
    });
  }

  /** A candidate for people: its name in words, then where it is ("box 2 › top (piece) · planar face at …"). */
  static function candidateText(scene:EditorScene, id:String,
      candidate:TopologyFingerprint):String return candidate.name == null ? candidate.describe() : elementLabel(scene,
    id,
    candidate.name) + " \u00B7 " + candidate.describe();

  public static function elementLabel(scene:EditorScene, id:String, name:String):String {
    var text = cadkit.ElementNames.label(name);
    var item = scene.object(id);
    if (item == null || !EditorScene.isCadKind(item.kind)) return text;
    var document = scene.requireCadSession(id).document;
    var counts:Map<String, Int> = [];
    for (index in 0...document.featureCount()) {
      var feature = document.featureAt(index);
      var type = feature.serializationType();
      var seen:Null<Int> = counts.get(type);
      var ordinal:Int = seen == null ? 1 : seen + 1;
      counts.set(type, ordinal);
      var shown = feature.name != "" && feature.label != "" ? feature.label : type + " " + ordinal;
      text = text.replace(cadkit.parametric.Document.tagOf(feature) + " \u203A ", shown + " \u203A ");
    }
    return text;
  }

  public static function selectedElementLabel(scene:EditorScene):Null<String> {
    var item = scene.object(scene.selectedId);
    if (item == null || !EditorScene.isCadKind(item.kind)) return null;
    var output = scene.requireCadSession(scene.selectedId).document.outputFeatureOrNull();
    var shape = output == null ? null : output.currentShape();
    if (shape == null) return null;
    if (scene.selectedCadEdgeIndex >= 0
      && scene.selectedCadEdgeIndex < shape.subshapeCount(CadKit.ShapeKind.Edge)) return elementLabel(scene,
      scene.selectedId,
      shape.elementName(CadKit.ShapeKind.Edge, scene.selectedCadEdgeIndex));
    if (scene.selectedCadFaceIndex >= 0
      && scene.selectedCadFaceIndex < shape.subshapeCount(CadKit.ShapeKind.Face)) return elementLabel(scene,
      scene.selectedId,
      shape.elementName(CadKit.ShapeKind.Face, scene.selectedCadFaceIndex));
    return null;
  }

  public static function selectedSketchSupportStatus(scene:EditorScene):Null<String> {
    var candidate = scene.selectedCadFeature(scene.selectedId);
    if (candidate == null || !(candidate is ConstrainedSketchFeature)) return null;
    var sketch = cast(candidate, ConstrainedSketchFeature);
    var reference:Null<TopologyReference> = sketch.supportFaceReference;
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

  public static function canRepairSelectedSketchSupportFace(scene:EditorScene):Bool {
    var face = scene.selectedCadFace;
    if (scene.activeSketchEdit != null
      || face == null || face.surfaceKind() != CadKit.SurfaceKind.Plane) return false;
    var candidate = scene.selectedCadFeature(scene.selectedId);
    if (candidate == null || !(candidate is ConstrainedSketchFeature)) return false;
    var sketch = cast(candidate, ConstrainedSketchFeature);
    var reference:Null<TopologyReference> = sketch.supportFaceReference;
    if (reference == null || (reference.state != ReferenceState.Deleted
      && reference.state != ReferenceState.Ambiguous && reference.state != ReferenceState.Unresolved)) return false;
    var fingerprint = scene.selectedCadFaceFingerprint;
    if (fingerprint == null) return false;
    var replacement:Null<Shape> = null;
    var resolved = false;
    try {
      replacement = sketch.resolveSupportFace(fingerprint);
      resolved = true;
    } catch (_:Exception) {
      // The picked face does not resolve, so it cannot replace the support.
    }
    if (replacement != null) replacement.close();
    return resolved;
  }

  public static function repairSelectedSketchSupportFace(scene:EditorScene):Bool {
    if (!canRepairSelectedSketchSupportFace(scene)) return false;
    var id = scene.selectedId;
    var candidate = scene.selectedCadFeature(id);
    if (candidate == null) return false;
    var sketch = cast(candidate, ConstrainedSketchFeature);
    var replacement:Null<TopologyFingerprint> = scene.selectedCadFaceFingerprint;
    if (replacement == null) return false;
    final replacementFace = replacement;
    var reference:Null<TopologyReference> = sketch.supportFaceReference;
    if (reference == null) return false;
    var beforeFingerprint = reference.fingerprintData();
    var beforeState = reference.state;
    var featureId = sketch.id.toInt();
    return scene.applyCadEdit(id, "Repair sketch support face", owner -> {
      var current = owner.document.featureById(featureId);
      if (current == null
        || !(current is ConstrainedSketchFeature)) throw "selected constrained sketch is no longer available";
      var currentSketch = cast(current, ConstrainedSketchFeature);
      currentSketch.repairSupportFace(replacementFace);
      owner.document.recompute();
    }, owner -> {
      var current = owner.document.featureById(featureId);
      if (current == null
        || !(current is ConstrainedSketchFeature)) throw "selected constrained sketch is no longer available";
      var currentSketch = cast(current, ConstrainedSketchFeature);
      // Undo may restore an unresolved authored reference. Keep the prior published
      // result visible and leave recomputation to an explicit repair or later edit.
      currentSketch.restoreSupportFaceReference(beforeFingerprint, beforeState);
    });
  }

  public static function offeringChoice(scene:EditorScene, id:String,
      label:String, redo:CadDocumentSession->Void, undo:CadDocumentSession->Void):CadDocumentSession->Void {
        return (owner:CadDocumentSession) -> {
          var brokenBefore = owner.document.brokenReferences();
          try {
            redo(owner);
          } catch (error:Exception) {
            for (reference in owner.document.brokenReferences()) {
              if (reference.state != ReferenceState.Ambiguous
                || reference.candidates().length == 0 || brokenBefore.indexOf(reference) >= 0) continue;
              var feature = reference.feature;
              var index = -1;
              for (candidate in 0...feature.topologyReferenceCount()) if (feature.topologyReferenceAt(candidate)
                == reference) index = candidate;
              var what = referenceLabel(feature, reference, index);
              scene.pendingChoice = new PendingReferenceChoice(id,
                label,
                redo,
                undo,
                feature.id.toInt(),
                index,
                reference.fingerprintData(),
                reference.candidates(),
                '$label makes ${what.charAt(0).toLowerCase() + what.substr(1)} match ${reference.candidates().length} elements. Choose the one it means.');
              break;
            }
            throw error;
          }
        };
      }

  public static function pendingReferenceChoice(scene:EditorScene):Null<{message:String, candidates:Array<String>}> {
    var choice = scene.pendingChoice;
    if (choice == null) return null;
    return {
      message: choice.message,
      candidates: [for (candidate in choice.candidates) candidateText(scene, choice.id, candidate)]
    };
  }

  public static function resolvePendingReferenceChoice(scene:EditorScene, candidate:Int):Bool {
    var choice = scene.pendingChoice;
    if (choice == null || candidate < 0 || candidate >= choice.candidates.length) return false;
    final activeChoice = choice;
    scene.pendingChoice = null;
    var replacement = activeChoice.candidates[candidate];
    function referenceIn(owner:CadDocumentSession):TopologyReference {
      var feature = owner.document.featureById(activeChoice.featureId);
      if (feature == null || activeChoice.referenceIndex < 0
        || activeChoice.referenceIndex >= feature.topologyReferenceCount())
        throw "the edited feature is no longer available";
      return feature.topologyReferenceAt(activeChoice.referenceIndex);
    }
    // Clear what the failed attempt left behind, then apply the edit, retargeting the reference where it is ambiguous.
    try scene.requireCadSession(activeChoice.id).perform(activeChoice.undo) catch (_:Exception) {
      // The undo sets the old values before it recomputes; a recompute that fails here runs again in the edit below.
    }
    return scene.applyCadEdit(activeChoice.id, activeChoice.label, owner -> {
      try {
        activeChoice.redo(owner);
      } catch (error:Exception) {
        var reference = referenceIn(owner);
        if (reference.state != ReferenceState.Ambiguous) throw error;
        reference.retarget(replacement);
        owner.document.recompute();
      }
    }, owner -> {
      activeChoice.undo(owner);
      cadkit.parametric.TopologyReferenceChange.apply(referenceIn(owner), activeChoice.before, ReferenceState.Remapped);
    });
  }

  public static function cancelPendingReferenceChoice(scene:EditorScene):Void {
    var choice = scene.pendingChoice;
    scene.pendingChoice = null;
    if (choice == null) return;
    try {
      scene.requireCadSession(choice.id).perform(choice.undo);
      scene.syncCadSession(choice.id);
    } catch (_:Exception) {
      // The failed edit was already reported; cancelling only puts back what can be put back.
    }
  }
}
