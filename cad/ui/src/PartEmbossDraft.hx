package materia.cad.ui;

import materia.cad.modeling.Plane;
import materia.cad.modeling.StrokeText;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.FaceSketchWriter;
import materia.cad.parametric.FaceTopologyQuery;
import materia.cad.parametric.FaceTopologyQuery.FaceLoop;
import materia.cad.parametric.HxonBlockWriter;
import materia.cad.ui.PartFeatureDraft.PartDraftFields;
import materia.cad.ui.PartFeatureDraft.PartFeatureInput;
import materia.cad.ui.PartPushPullDraft.PartFacePick;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;
import std.document.StructureEdit;

/** Block ids reserved for the lettering's sketch and the pad or pocket of it. */
private typedef EmbossIds = {
  final sketch:{id:String, number:Int};
  final pad:{id:String, number:Int};
  final pocket:{id:String, number:Int};
}

/**
 * Live lettering on one flat face. A positive depth raises it (a pad) and a negative one engraves it (a pocket). It
 * commits a face-attached sketch of the closed letter outlines and one extrusion of it. All lengths are millimetres.
 */
class PartEmbossDraft implements std.Observable implements PartFeatureInput {
  public static inline final DEFAULT_LABEL:String = "REV A";
  public static inline final MAX_CHARACTERS:Int = 64;
  static inline final MIN_DEPTH_MM:Float = 1e-4;

  public final id:String;
  public final kind:String = "emboss text";
  public var label:String = DEFAULT_LABEL;
  public var heightText:String = "6 mm";
  public var strokeText:String = "0.8 mm";
  public var depthText:String = "1 mm";

  /** The feature the current depth writes: the pad or the pocket. */
  public var targetId:String {
    get return signedDepthMm < 0.0 ? ids.pocket.id : ids.pad.id;
  }
  public var signedDepthMm:Float {
    get return PartDraftFields.lengthMm(depthText) ?? 0.0;
  }

  /** The outlines of the last lettering asked for: a drag only changes the depth. */
  @:unobservable var cachedKey:String = "";
  @:unobservable var cached:Array<FaceLoop> = [];

  function new(public final face:PartFacePick, final ids:EmbossIds) {
    id = ids.pad.id;
  }

  public static function open(session:HxonDocumentSession, faceIndex:Int):Result<PartEmbossDraft, String> {
    final doc = session.partDocument;
    if (doc == null) return Err("Missing part");
    final face = try PartFacePick.of(session, faceIndex);
    final labels = session.sceneTree().map(node -> node.label);
    return Ok(PartEmbossDraft(face, {
      sketch: HxonBlockWriter.nextId(doc, "f", labels, "Lettering outline"),
      pad: HxonBlockWriter.nextId(doc, "b", labels, "Emboss"),
      pocket: HxonBlockWriter.nextId(doc, "b", labels, "Engrave")
    }));
  }

  public function setDepth(signedMm:Float):Void {
    if (Math.isFinite(signedMm)) depthText = PartDraftFields.lengthText(signedMm);
  }

  /** Raise instead of engrave by the same depth, or the other way round. */
  public function flip():Void setDepth(-signedDepthMm);

  /** The letters' closed outlines on the face, centred on the middle of its boundary. */
  public function loops():Result<Array<FaceLoop>, String> {
    final height = PartDraftFields.lengthMm(heightText);
    final stroke = PartDraftFields.lengthMm(strokeText);
    if (height == null || height <= 0.0) return Err("Enter a positive font height");
    if (stroke == null || stroke <= 0.0) return Err("Enter a positive stroke width");
    final text = label.trim();
    if (text == "") return Err("Enter the label text");
    if (text.codePointCount() > MAX_CHARACTERS) return Err('A label holds at most $MAX_CHARACTERS characters');
    final key = '$height/$stroke/$text';
    if (key == cachedKey) return Ok(cached);
    final found = try outlines(text, height, stroke, centre(face.profile.outer.points));
    cached = found;
    cachedKey = key;
    return Ok(found);
  }

  static function centre(points:ReadonlyArray<Vec2>):Vec2 {
    var minX = points[0].x;
    var maxX = minX;
    var minY = points[0].y;
    var maxY = minY;
    for (point in points) {
      minX = Math.min(minX, point.x);
      maxX = Math.max(maxX, point.x);
      minY = Math.min(minY, point.y);
      maxY = Math.max(maxY, point.y);
    }
    return Vec2((minX + maxX) * 0.5, (minY + maxY) * 0.5);
  }

  /**
   * The kernel fuses the letters' stroke ribbons, and the outlines are read back off the top of that solid, so
   * overlapping strokes leave closed loops that never cross.
   */
  static function outlines(text:String, height:Float, stroke:Float, at:Vec2):Result<Array<FaceLoop>, String> {
    try {
      final lettering = StrokeText.solid(text, height, stroke, 0.0, 1.0, {x: at.x, y: at.y - height * 0.5});
      defer lettering.close();
      final frame = Plane(Vector(0.0, 0.0, 1.0), Vector.X(), Vector.Z());
      final found:Array<FaceLoop> = [];
      for (index in 0...lettering.shape.subshapeCount(CadKit.ShapeKind.Face)) {
        final side = lettering.shape.subshape(CadKit.ShapeKind.Face, index);
        defer side.close();
        if (side.surfaceKind() != CadKit.SurfaceKind.Plane
          || Vector.fromNative(side.faceNormal()).normalized().z < 0.999) {
          continue;
        }
        final profile = try FaceTopologyQuery.extractFaceProfile(lettering.shape, ByIndex(index),
          {mmPerUnit: 1.0, frame: frame});
        found.push(profile.outer);
        for (hole in profile.holes) found.push(hole);
      }
      return found.length == 0 ? Err("The label has no lettering") : Ok(found);
    } catch (failure:Exception) {
      return Err(failure.message);
    }
  }

  public function candidate(doc:DocumentHxon):Result<String, String> {
    final depth = signedDepthMm;
    if (Math.abs(depth) < MIN_DEPTH_MM) return Err("Drag the handle or type a depth");
    final found = try loops();
    final sketchId = ids.sketch.id;
    final outline = FaceSketchWriter.drawn(face.sketchBlock('Lettering outline ${ids.sketch.number}', sketchId),
      sketchId, found);
    final staged = try doc.hxon.restructure([
      StructureEdit.Insert(doc.hxon.document.roots[0], outline.build(true))
    ]);
    final cut = depth < 0.0;
    final alloc = cut ? ids.pocket : ids.pad;
    final extrude = HxonBlockWriter.block("extrude", '${cut ? "Engrave" : "Emboss"} ${alloc.number}', alloc.id)
      .ref("source", sketchId).text("operation", cut ? "pocket" : "pad")
      .lengthMm("amount", Math.abs(depth).roundTo(6));
    return HxonPartAuthoring.appendOutputTo(staged, alloc.id, extrude.build());
  }
}
