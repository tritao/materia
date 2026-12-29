package materia.cad.ui;

import app.core.ui.DraftInput;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.FaceSketchWriter;
import materia.cad.parametric.FaceTopologyQuery;
import materia.cad.parametric.HxonBlockWriter;
import materia.cad.ui.PartFeatureDraft.PartDraftFields;
import materia.cad.ui.PartFeatureDraft.PartFeatureInput;
import materia.cad.ui.PartPushPullDraft.PartFacePick;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.InferenceKind;
import materia.spatial.SpatialInference3D.InferenceLock;
import materia.spatial.SpatialInference3D.InferenceResult;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;
import std.document.StructureEdit;

/**
 * A live offset of one flat face's outer boundary, inward (negative) or outward (positive), in the part's own millimetres.
 * It commits a sketch of the offset outline attached to the face, ready to pull into a wall or push into a recess.
 */
class PartFaceOffsetDraft implements std.Observable implements PartFeatureInput {
  public final id:String;
  public final kind:String = "face offset";
  public private(set) var signedOffsetMm:Float = 0.0;
  /** The inference cue of a snapped drag, or null for a free one. */
  public private(set) var snapCue:Null<String> = null;
  public private(set) var inference:Null<InferenceResult> = null;
  /** The offset outline, or null while the offset is not valid. */
  public private(set) var contour:Null<FaceLoop> = null;
  var problem:String = "";
  final number:Int;

  function new(public final face:PartFacePick, alloc:{id:String, number:Int}) {
    id = alloc.id;
    number = alloc.number;
    setOffset(0.0);
  }

  public static function open(session:HxonDocumentSession, faceIndex:Int):Result<PartFaceOffsetDraft, String> {
    final doc = session.partDocument;
    if (doc == null) return Err("Missing part");
    final face = try PartFacePick.of(session, faceIndex);
    // Refuse at once an outline that no distance can offset.
    _ = try FaceTopologyQuery.offsetLoop(face.profile.outer, 0.0);
    final labels = session.sceneTree().map(node -> node.label);
    return Ok(PartFaceOffsetDraft(face, HxonBlockWriter.nextId(doc, "f", labels, "Face offset")));
  }

  /** Set an exact offset; false when the outline cannot be offset that far. */
  public function setOffset(signedMm:Float):Bool {
    inference = null;
    snapCue = null;
    return place(signedMm);
  }

  /** Apply a typed offset such as `3mm` or `-2.5`; false when it is not a distance the outline allows. */
  public function typeOffset(text:String, defaultUnit:String = "mm"):Bool {
    final command = DraftInput.parseVcb(text);
    final offset = command == null ? null : DraftInput.vcbMillimetres(command, defaultUnit);
    return offset != null && setOffset(offset);
  }

  /** Move the outline to the cursor: its distance from the original boundary, snapped to hovered geometry. */
  public function updateFromDragRay(rayOrigin:Vec3, rayDir:Vec3, candidates:ReadonlyArray<SnapFeature>, tolWorld:Float,
      gridStep:Float = 0.0):Bool {
    final profile = face.profile;
    final hit = SpatialInference3D.resolvePoint(rayOrigin, rayDir, null,
      InferenceLock.OnPlane(profile.origin, profile.normal), candidates, tolWorld);
    final snapped = hit.kind != InferenceKind.OnFace;
    var offset = FaceTopologyQuery.signedDistance(profile.outer.points, profile.toLocal(hit.point));
    if (!snapped && gridStep > 0.0) offset = Math.fround(offset / gridStep) * gridStep;
    inference = hit;
    snapCue = snapped ? hit.label : null;
    return place(offset);
  }

  function place(signedMm:Float):Bool {
    if (!Math.isFinite(signedMm)) return false;
    signedOffsetMm = signedMm.roundTo(6);
    return switch FaceTopologyQuery.offsetLoop(face.profile.outer, signedOffsetMm) {
      case Ok(loop):
        contour = loop;
        problem = "";
        true;
      case Err(reason):
        contour = null;
        problem = reason;
        false;
    };
  }

  public function flip():Void _ = setOffset(-signedOffsetMm);

  public function text():String return PartDraftFields.lengthText(signedOffsetMm);

  /** The offset outline in part coordinates, for drawing it over the model. */
  public function contourWorld():Array<Vec3> {
    final loop = contour;
    return loop == null ? [] : [for (point in loop.points) face.profile.toWorld(point)];
  }

  public function candidate(doc:DocumentHxon):Result<String, String> {
    final loop = contour;
    if (loop == null) return Err(problem);
    if (signedOffsetMm == 0.0) return Err("Drag the outline or type an offset");
    final sketch = FaceSketchWriter.drawn(face.sketchBlock('Face offset $number', id), id, [loop]).build(true);
    return Ok((try doc.hxon.restructure([StructureEdit.Insert(doc.hxon.document.roots[0], sketch)])).source);
  }
}
