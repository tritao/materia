package materia.cad.scene;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.project.SurfaceDetailRenderData;
import materia.project.ThreadRenderData;
import nativekit.scene.GeometryData;

/** Local display interval; nominal thread dimensions stay in the model's millimetres. */
class CadThreadGeometry {
  public final frame:Plane;
  public final length:Float;
  public final pitch:Float;
  public final diameter:Float;
  public function new(public final source:ThreadRenderData, center:Array<Float>, scale:Float) {
    frame = Plane(Vector((source.origin[0] - center[0]) * scale,
      (source.origin[1] - center[1]) * scale,
      (source.origin[2] - center[2]) * scale),
      Vector(source.xDirection[0], source.xDirection[1], source.xDirection[2]),
      Vector(source.direction[0], source.direction[1], source.direction[2]));
    length = source.length * scale;
    pitch = source.spec.pitch * CadSceneGeometry.METRES_PER_MILLIMETRE;
    diameter = source.spec.majorDiameter * CadSceneGeometry.METRES_PER_MILLIMETRE;
  }
}

/** A cosmetic detail's face frame and size in the scene's units, and its radii in millimetres for the texture. */
class CadDetailGeometry {
  public final frame:Plane;
  public final length:Float;
  public final radiusMm:Float;
  public final radiusEndMm:Float;
  public final surfaceMm:Float;
  /** A display's picture size in the scene's units. */
  public final width:Float;
  public final height:Float;
  public function new(public final source:SurfaceDetailRenderData, center:Array<Float>, scale:Float) {
    frame = Plane(Vector((source.origin[0] - center[0]) * scale,
      (source.origin[1] - center[1]) * scale,
      (source.origin[2] - center[2]) * scale),
      Vector(source.xDirection[0], source.xDirection[1], source.xDirection[2]),
      Vector(source.direction[0], source.direction[1], source.direction[2]));
    length = source.length * scale;
    final millimetres = scale / CadSceneGeometry.METRES_PER_MILLIMETRE;
    radiusMm = source.radius * millimetres;
    radiusEndMm = source.radiusEnd * millimetres;
    surfaceMm = source.surface * millimetres;
    width = source.width * scale;
    height = source.height * scale;
  }
}

/** Base triangles and their derived semantic display data share one geometry lifetime. */
class CadGeometryData extends GeometryData {
  public final threads:Array<CadThreadGeometry>;
  public final details:Array<CadDetailGeometry>;
  final cadStrokes:Array<{points:Array<Float>, id:Int, feature:Bool, step:Float, faceA:Int, faceB:Int}> = [];
  var edgeMode:CadEdgeMode = Feature;
  /** `step` is the size the edge needs on screen to draw fully, in scene units: a step's height or half
      the edge's own extent, 0 to always draw fully (see MeshFeatureEdges.sizes). `faceA` and `faceB` are the B-rep faces
      the edge bounds, as `addSubelement` numbers them (-1 unknown): the renderer draws a point of the edge where a pixel
      around it shows one of them. */
  public function addCadStroke(points:Array<Float>, id:Int, feature:Bool, step:Float = 0.0, faceA:Int = -1,
      faceB:Int = -1):Void {
    cadStrokes.push({points: points, id: id, feature: feature, step: step, faceA: faceA, faceB: faceB});
    if (showsStroke(feature)) {
      super.addStrokeSegment({
        startX: points[0],
        startY: points[1],
        startZ: points[2],
        endX: points[3],
        endY: points[4],
        endZ: points[5],
        edgeIndex: id,
        step: step,
        faceA: faceA,
        faceB: faceB
      });
    }
  }
  inline function showsStroke(feature:Bool):Bool return edgeMode == All || (edgeMode == Feature && feature);

  /** Reuse the picked mesh's exact tessellation for the selection overlay. */
  public function edgeSegments(index:Int):Array<Array<Float>>
    return [for (stroke in cadStrokes) if (stroke.id == index) stroke.points];

  public function setEdgeMode(mode:CadEdgeMode):Void {
    if (edgeMode == mode) return;
    edgeMode = mode;
    clearStrokeSegments();
    for (stroke in cadStrokes) {
      if (showsStroke(stroke.feature)) {
        final p = stroke.points;
        super.addStrokeSegment({
          startX: p[0],
          startY: p[1],
          startZ: p[2],
          endX: p[3],
          endY: p[4],
          endZ: p[5],
          edgeIndex: stroke.id,
          step: stroke.step,
          faceA: stroke.faceA,
          faceB: stroke.faceB
        });
      }
    }
  }

  public function new(threads:Array<ThreadRenderData>,
      center:Array<Float>,
      scale:Float,
      ?details:Array<SurfaceDetailRenderData>) {
    super();
    this.threads = threads == null ? [] : [for (thread in threads) CadThreadGeometry(thread, center, scale)];
    this.details = details == null ? [] : [for (detail in details) CadDetailGeometry(detail, center, scale)];
  }
}
