package cadkit.ui;

import app.core.ui.DraftInput;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.DocumentHxonSchema.HxonPartExtrude;
import cadkit.parametric.FaceTopologyQuery;
import cadkit.parametric.HxonBlockWriter;
import cadkit.parametric.HxonFaceSupport;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ProfileFeature;
import cadkit.parametric.features.SketchFeature;
import cadkit.sketch.FaceWorkplane;
import cadkit.ui.PartFeatureDraft.PartDraftFields;
import cadkit.ui.PartFeatureDraft.PartFeatureInput;
import spatialkit.SpatialInference3D;
import spatialkit.SpatialInference3D.DragInferenceResult;
import spatialkit.SpatialInference3D.InferenceKind;
import spatialkit.SpatialInference3D.SnapFeature;
import spatialkit.Vec2;
import spatialkit.Vec3;
import std.collections.ReadonlyArray;
import std.document.StructureEdit;
import std.expression.Units;

/** A flat face picked on a part's output solid, ready to carry a face-attached sketch. */
class PartFacePick {
  /**
   * `solidId` is the `#id` of the block that owns the solid; `profile` is the face in the frame the attached sketch will
   * have when the file is reopened.
   */
  function new(public final solidId:String, public final support:HxonFaceSupport, public final profile:FaceProfileInfo,
      public final solidVolumeMm3:Float) {}

  public static function of(session:HxonDocumentSession, faceIndex:Int):Result<PartFacePick, String> {
    final doc = session.partDocument;
    if (doc == null) return Err("Missing part");
    final output = doc.document.outputFeature();
    final node = session.sceneTree().find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
    if (node == null) return Err("Give the supporting solid a persistent ID first");
    try {
      final support = HxonFaceSupport(doc, faceIndex, FaceWorkplane.xForNormal);
      final shape = doc.result();
      final mm = doc.document.metresPerUnit * 1000.0;
      final profile = try FaceTopologyQuery.extractFaceProfile(shape, ByIndex(faceIndex), {
        mmPerUnit: mm,
        frame: support.plane
      });
      return Ok(PartFacePick(node.id, support, profile, shape.volume() * mm * mm * mm));
    } catch (failure:Exception) {
      return Err(failure.message);
    }
  }

  /** A `constrained` block attached to this face, without any geometry yet. */
  public function sketchBlock(label:String, id:String):HxonBlockWriter
    return HxonBlockWriter.block("constrained", label, id).ref("support", solidId).rawFields(support.fields());
}

/** Writes face loops as the points and curves of a `constrained` sketch block. */
internal class FaceOutlineWriter {
  /**
   * Follow the face's own edges: every line and arc runs between the points of a `projectEdge`, so the outline moves with the
   * solid. Falls back to plain coordinates when an edge has no unique persistent name.
   */
  public static function projected(block:HxonBlockWriter, sketchId:String, solidId:String,
      loops:ReadonlyArray<FaceLoop>):HxonBlockWriter {
    if (loops.exists(loop -> loop.edges.exists(edge -> edge.elementName == null))) return drawn(block, sketchId, loops);
    var number = 0;
    for (loop in loops) {
      for (edge in loop.edges) {
        number++;
        final source = '${sketchId}_e$number';
        final from = source + (edge.againstEdge ? ".b" : ".a");
        final to = source + (edge.againstEdge ? ".a" : ".b");
        final geometry = edge.curve.match(LineEdge) ? "line" : "circle";
        final name = edge.elementName ?? "";
        block.rawFields(HxonBlockWriter.block("projectEdge", null, source).ref("source", solidId)
          .text("edge_geometry", geometry).text("edge_name", name).build());
        curve(block, sketchId, number, edge, {center: source + ".c", start: from, end: to});
        if (edge.curve.match(CircleEdge(_, _))) {
          block.rawFields(HxonBlockWriter.block("pointOn", null, '${sketchId}_r$number').ref("point", source + ".r")
            .ref("entity", '${sketchId}_c$number').build());
        }
      }
    }
    return block;
  }

  /** Draw the loops at fixed coordinates. */
  public static function drawn(block:HxonBlockWriter, sketchId:String,
      loops:ReadonlyArray<FaceLoop>):HxonBlockWriter {
    var number = 0;
    for (loop in loops) {
      final first = number + 1;
      final count = loop.edges.length;
      for (edge in loop.edges) {
        number++;
        final center = '${sketchId}_m$number';
        final start = '${sketchId}_p$number';
        final end = '${sketchId}_p${number - first + 1 == count ? first : number + 1}';
        switch edge.curve {
          case ArcEdge(at, _, _):
            point(block, center, at);
            point(block, start, edge.start);
          case CircleEdge(at, _):
            point(block, center, at);
          case LineEdge | FreeformEdge:
            point(block, start, edge.start);
        }
        curve(block, sketchId, number, edge, {center: center, start: start, end: end});
      }
    }
    return block;
  }

  static function point(block:HxonBlockWriter, id:String, at:Vec2):Void
    block.rawFields(HxonBlockWriter.block("point", null, id).lengthMm("x", at.x.roundTo(6) + 0.0)
      .lengthMm("y", at.y.roundTo(6) + 0.0).build());

  static function curve(block:HxonBlockWriter, sketchId:String, number:Int, edge:FaceEdge,
      points:{center:String, start:String, end:String}):Void {
    final id = '${sketchId}_c$number';
    block.rawFields(switch edge.curve {
      case ArcEdge(_, _, clockwise):
        HxonBlockWriter.block("arc", null, id).ref("center", points.center).ref("start", points.start)
          .ref("end", points.end).bool("clockwise", clockwise).build();
      case CircleEdge(_, radius):
        HxonBlockWriter.block("circle", null, id).ref("center", points.center)
          .lengthMm("radius", radius.roundTo(6)).build();
      case LineEdge | FreeformEdge:
        HxonBlockWriter.block("line", null, id).ref("start", points.start).ref("end", points.end).build();
    });
  }
}

/** The extrusion whose end cap is being pulled: its depth can simply be changed. */
typedef PushPullEdit = {
  final id:String;
  final amountMm:Float;
  /** +1 when pulling the face outward deepens the extrusion (a pad), -1 when it makes it shallower (a pocket floor). */
  final sign:Float;
}

/** Block ids and labels reserved for the features a push/pull may add. */
private typedef PushPullIds = {
  final sketch:{id:String, number:Int};
  final pad:{id:String, number:Int};
  final pocket:{id:String, number:Int};
}

/**
 * A live push/pull of one flat face. Positive distances grow the solid and negative ones cut into it. Pulling the end cap
 * of the last extrusion changes that extrusion's depth; any other pull adds a sketch of the face outline and a pad or pocket
 * of it. All coordinates are the part's own, in millimetres.
 */
class PartPushPullDraft implements std.Observable implements PartFeatureInput {
  /** The furthest a drag snaps onto a through cut; walls thinner than four times this snap from a quarter of their thickness. */
  public static inline final THROUGH_SNAP_MM:Float = 2.0;
  static inline final MIN_DISTANCE_MM:Float = 1e-4;

  public final id:String;
  /** The feature the current distance writes: the edited extrusion, or the pad or pocket it would add. */
  public var targetId:String {
    get return if (editsInPlace) edit?.id ?? "" else if (signedDistanceMm < 0.0) ids.pocket.id else ids.pad.id;
  }
  public final kind:String = "push/pull";
  public private(set) var signedDistanceMm:Float = 0.0;
  /** The cut goes through the whole wall behind the face. */
  public private(set) var throughAll:Bool = false;
  /** Why the distance is what it is: `"Through Cut"`, `"Flush"`, or null for a free drag. */
  public private(set) var snapCue:Null<String> = null;
  /** The latest cursor inference, for its guide line. */
  public private(set) var inference:Null<DragInferenceResult> = null;

  /** Whether the current distance is written by changing the pulled extrusion's own depth. */
  public var editsInPlace:Bool {
    get {
      final target = edit;
      if (target == null) return false;
      if (throughAll) return target.sign < 0.0;
      return target.amountMm + target.sign * signedDistanceMm > MIN_DISTANCE_MM;
    }
  }

  function new(public final face:PartFacePick, public final edit:Null<PushPullEdit>, final ids:PushPullIds) {
    id = edit?.id ?? ids.pad.id;
  }

  public static function open(session:HxonDocumentSession, faceIndex:Int):Result<PartPushPullDraft, String> {
    final doc = session.partDocument;
    if (doc == null) return Err("Missing part");
    final face = try PartFacePick.of(session, faceIndex);
    if (!face.profile.isExact) return Err("This face has a freeform edge, which a sketch cannot copy exactly");
    final labels = session.sceneTree().map(node -> node.label);
    return Ok(PartPushPullDraft(face, capOf(session, doc, face), {
      sketch: HxonBlockWriter.nextId(doc, "f", labels, "Face outline"),
      pad: HxonBlockWriter.nextId(doc, "b", labels, "Pad"),
      pocket: HxonBlockWriter.nextId(doc, "b", labels, "Pocket")
    }));
  }

  /** The last extrusion, when `face` is its end cap and its depth is a plain number. */
  static function capOf(session:HxonDocumentSession, doc:DocumentHxon, face:PartFacePick):Null<PushPullEdit> {
    final data = doc.part.extrude.find(item -> item.header.id == face.solidId);
    if (data == null || data.symmetric || data.through_all || Math.abs(data.draft.value) > 1e-9) return null;
    if (doc.faceIndex().owners.get(face.profile.faceIndex) != face.solidId) return null;
    final amount = data.amount?.value;
    if (amount == null || session.inspectorRow(face.solidId, "amount")?.isEditableLiteral != true) return null;
    final plane = sketchPlane(doc, data);
    if (plane == null) return null;
    final pocket = data.operation == "pocket";
    final along = extrudeDirection(data, plane.normal);
    if (along == null) return null;
    final mm = doc.document.metresPerUnit * 1000.0;
    final origin = plane.origin.scale(mm);
    final direction = Vec3(along.x, along.y, along.z);
    final sign = pocket ? -1.0 : 1.0;
    final depth = face.profile.origin.sub(Vec3(origin.x, origin.y, origin.z)).dot(direction);
    if (face.profile.normal.dot(direction) * sign < 1.0 - 1e-8
      || Math.abs(depth - amount) > 1e-5 * Math.max(1.0, amount)) {
      return null;
    }
    return {id: face.solidId, amountMm: amount, sign: sign};
  }

  /** The unit direction an extrusion grows or cuts in, or null for the operations a pull does not edit. */
  static function extrudeDirection(data:HxonPartExtrude, normal:Vector):Null<Vector> {
    if (data.operation == "pocket") return normal.scale(-1.0);
    if (data.operation == "pad") return normal;
    if (data.operation != "new" || data.mode != null || data.direction.length != 3) return null;
    return Vector(data.direction[0], data.direction[1], data.direction[2]).normalized()
      .scale(data.reversed ? -1.0 : 1.0);
  }

  static function sketchPlane(doc:DocumentHxon, data:HxonPartExtrude):Null<Plane> {
    final source = doc.featureByBlockId(data.source);
    if (source is ConstrainedSketchFeature) return source.workplane();
    if (source is ProfileFeature) return source.plane;
    return source is SketchFeature ? source.plane : null;
  }

  /** Set an exact distance. A cut at least as deep as the wall becomes a through cut; nothing else snaps. */
  public function setDistance(signedMm:Float):Void {
    inference = null;
    place(signedMm, null, 1e-6);
  }

  /** Apply a typed distance such as `25`, `-2.5` or `1in`; false when it is not a distance. */
  public function typeDistance(text:String, defaultUnit:String = "mm"):Bool {
    final command = DraftInput.parseVcb(text);
    final distance = command == null ? null : DraftInput.vcbMillimetres(command, defaultUnit);
    if (distance == null) return false;
    setDistance(distance);
    return true;
  }

  /**
   * Follow the cursor ray along the face normal. Hovered geometry in `candidates` pulls the face flush to its height;
   * otherwise a cut that nearly reaches the far side of the wall goes through it.
   */
  public function updateFromDragRay(rayOrigin:Vec3, rayDir:Vec3, candidates:ReadonlyArray<SnapFeature>, tolWorld:Float,
      gridStep:Float = 0.0):Void {
    final drag = SpatialInference3D.projectDragAlongAxis(face.profile.origin, face.profile.normal, rayOrigin, rayDir,
      candidates, tolWorld, gridStep);
    inference = drag;
    final flush = drag.kind == InferenceKind.FlushHeight;
    final wall = face.profile.oppositeFaceDistanceMm ?? 0.0;
    // An exact flush height just short of the far side is deliberate, so only free drags reach for it.
    place(drag.value, flush ? drag.label : null, flush ? 1e-6 : Math.min(THROUGH_SNAP_MM, wall * 0.25));
  }

  function place(signedMm:Float, cue:Null<String>, tolerance:Float):Void {
    if (!Math.isFinite(signedMm)) return;
    final wall = face.profile.oppositeFaceDistanceMm;
    throughAll = wall != null && signedMm < 0.0 && -signedMm >= wall - tolerance;
    signedDistanceMm = throughAll && wall != null ? -wall : signedMm.roundTo(6);
    snapCue = throughAll ? "Through Cut" : cue;
  }

  /** Push instead of pull by the same distance, or the other way round. */
  public function flip():Void setDistance(-signedDistanceMm);

  /** Cut through the wall behind the face; false when nothing opposes it. */
  public function cutThrough():Bool {
    final wall = face.profile.oppositeFaceDistanceMm;
    if (wall == null) return false;
    setDistance(-wall);
    return true;
  }

  public function text():String return PartDraftFields.lengthText(signedDistanceMm);

  public function candidate(doc:DocumentHxon):Result<String, String> {
    if (Math.abs(signedDistanceMm) < MIN_DISTANCE_MM) return Err("Drag the face or type a distance");
    final target = edit;
    if (target != null && editsInPlace) return editDepth(doc, target);
    final sketchId = ids.sketch.id;
    final profile = face.profile;
    if (throughAll && profile.areaMm2 * -signedDistanceMm >= face.solidVolumeMm3 * (1.0 - 1e-6))
      return Err("That cut would remove the whole part");
    final loops = [profile.outer];
    for (hole in profile.holes) loops.push(hole);
    final outline = FaceOutlineWriter.projected(face.sketchBlock('Face outline ${ids.sketch.number}', sketchId),
      sketchId, face.solidId, loops);
    final staged = try doc.hxon.restructure([
      StructureEdit.Insert(doc.hxon.document.roots[0], outline.build(true))
    ]);
    final cut = signedDistanceMm < 0.0;
    final alloc = cut ? ids.pocket : ids.pad;
    final extrude = HxonBlockWriter.block("extrude", '${cut ? "Pocket" : "Pad"} ${alloc.number}', alloc.id)
      .ref("source", sketchId).text("operation", cut ? "pocket" : "pad");
    // Cutting through everything would also cut whatever lies behind this wall.
    if (throughAll && profile.clearBeyondOpposite) extrude.bool("through_all", true);
    else extrude.lengthMm("amount", Math.abs(signedDistanceMm).roundTo(6));
    return HxonPartAuthoring.appendOutputTo(staged, alloc.id, extrude.build());
  }

  function editDepth(doc:DocumentHxon, target:PushPullEdit):Result<String, String> {
    if (throughAll && face.profile.clearBeyondOpposite) {
      final through = try doc.hxon.setField(target.id, "through_all", "true");
      return Ok((try through.removeField(target.id, "amount")).source);
    }
    final amount = (target.amountMm + target.sign * signedDistanceMm).roundTo(6);
    return Ok((try doc.hxon.editField(target.id, "amount", Units.lengthMm(amount))).source);
  }
}
