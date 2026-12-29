package materia.cad.parametric;

import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.FaceTopologyQuery.FaceEdge;
import materia.cad.parametric.FaceTopologyQuery.FaceLoop;
import materia.cad.parametric.FaceTopologyQuery.FaceProfileInfo;
import materia.cad.sketch.FaceWorkplane;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;
import std.json.Json;

/** Writes face loops as the points and curves of a face-attached `constrained` sketch block. */
class FaceSketchWriter {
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

/**
 * A flat face of any solid of a part, ready to carry a face-attached sketch: its outline in the frame the sketch will
 * have when the source is compiled again, and the fields that attach the sketch to it.
 */
class FaceSketchTarget {
  function new(public final solidId:String, public final faceName:String, public final profile:FaceProfileInfo,
      final normal:Vector) {}

  /** `shape` is the solid that block `solidId` of `doc` made, and `index` one of its faces. */
  public static function of(doc:DocumentHxon, shape:Shape, solidId:String,
      index:Int):Result<FaceSketchTarget, String> {
    try {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane) return Err("The face is not flat");
      final normal = Vector.fromNative(face.faceNormal()).normalized();
      final name = shape.elementName(CadKit.ShapeKind.Face, index);
      final plane = FaceWorkplane.resolve(shape, HxonFaceSupport.recipe(normal, name, "max", false),
        FaceWorkplane.xForNormal(normal), 0, false, EvaluationContext(doc.document));
      final mm = doc.document.metresPerUnit * 1000.0;
      final profile = try FaceTopologyQuery.extractFaceProfile(shape, ByIndex(index), {mmPerUnit: mm, frame: plane});
      return Ok(FaceSketchTarget(solidId, name, profile, normal));
    } catch (failure:Exception) {
      return Err(failure.message);
    }
  }

  /** The face's outline and holes as a sketch that follows its edges, so that it moves with the solid. */
  public function outline(label:String, id:String):String {
    final loops = [profile.outer];
    for (hole in profile.holes) loops.push(hole);
    return FaceSketchWriter.projected(attached(label, id), id, solidId, loops).build(true);
  }

  /** A sketch of `loops` at fixed face coordinates. */
  public function drawn(label:String, id:String, loops:ReadonlyArray<FaceLoop>):String
    return FaceSketchWriter.drawn(attached(label, id), id, loops).build(true);

  function attached(label:String, id:String):HxonBlockWriter
    return HxonBlockWriter.block("constrained", label, id).ref("support", solidId)
      .rawFields('face_axis = [${normal.x}, ${normal.y}, ${normal.z}] face_name = ${Json.print(Text(faceName))}');
}
