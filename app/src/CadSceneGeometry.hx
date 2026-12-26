package app;

import cadkit.Mesh;
import cadkit.Shape;
import cadkit.threads.Threads;
import nativekit.scene.GeometryData;

/** Converts CadKit's millimetre mesh convention into SceneKit metres. */
class CadSceneGeometry {
  public static inline var METRES_PER_MILLIMETRE:Float = 0.001;
  /** Smallest scene size along an axis, in metres: a flat shape (a sketch profile) still has a serializable depth. */
  public static inline var MIN_SCENE_SIZE:Float = 0.000001;

  /** A shape's scene size in metres from its exact bounds; flat axes get MIN_SCENE_SIZE. */
  public static function dimensionsOf(shape:Shape, scale:Float = METRES_PER_MILLIMETRE):CadModelDimensions {
    var bounds = shape.bounds(), minimum = bounds.get_min(), maximum = bounds.get_max();
    inline function size(low:Float, high:Float):Float return Math.max((high - low) * scale,
      MIN_SCENE_SIZE);
    return {
      width: size(minimum.get_x(), maximum.get_x()),
      height: size(minimum.get_y(), maximum.get_y()),
      depth: size(minimum.get_z(), maximum.get_z())
    };
  }

  /** Keep a source-owned shape in its authored frame while centring the display mesh. */
  public static function preview(shape:Shape, id:String, label:String, key:String,
      meshes:Map<String, GeometryData>):SceneObjectData {
    final bounds = shape.bounds();
    final low = bounds.get_min(), high = bounds.get_max();
    final center = [
      (low.get_x() + high.get_x()) / 2,
      (low.get_y() + high.get_y()) / 2,
      (low.get_z() + high.get_z()) / 2
    ];
    final size = dimensionsOf(shape);
    meshes.set(key, fromMesh(shape.tessellate(0.08, 0.4), shape, center));
    final scale = METRES_PER_MILLIMETRE;
    return new SceneObjectData {
      id, label, type = "cad-preview", meshSnapshot = key,
      x = center[0] * scale, y = center[1] * scale, z = center[2] * scale,
      width = size.width, height = size.height, depth = size.depth,
      red = 0.54, green = 0.62, blue = 0.71, visible = true, mass = 0.0, dynamicBody = false, collisionEnabled = false
    };
  }

  public static function mountingPlate(widthMetres:Float,
      heightMetres:Float,
      thicknessMetres:Float,
      holeDiameterMetres:Float):GeometryData {
    var plate = CadPlateModel.create(widthMetres, heightMetres, thicknessMetres, holeDiameterMetres);
    defer plate.close();
    return plate.geometry();
  }

  public static function mountingPlateGraph(graph:String):GeometryData {
    var plate = CadPlateModel.decode(graph);
    defer plate.close();
    return plate.geometry();
  }

  /**
   * Build SceneKit `GeometryData` directly from a Manifold `FastPreviewMesh` (`cadkit.Mesh` +
   * `CadKit.Bounds`) with zero OCCT shape calls or edge-classification overhead.
   */
  public static function fromFastPreviewMesh(mesh:Mesh, bounds:CadKit.Bounds, watertight:Bool,
      ?origin:Array<Float>, scale:Float = METRES_PER_MILLIMETRE):GeometryData {
    if (mesh.vertexCount <= 0
      || mesh.vertices.length != mesh.vertexCount * 24) throw "CadKit returned an inconsistent fast-preview mesh";
    final low = bounds.get_min(), high = bounds.get_max();
    final minimum = [low.get_x(), low.get_y(), low.get_z()];
    final maximum = [high.get_x(), high.get_y(), high.get_z()];
    final edges = mesh.edgeSegments.length == 0 ? null : mesh.edgeSegments;
    final edgeIds = edges == null ? null : mesh.edgeIds;
    final part:materia.project.SceneArtifact.SceneArtifactPart = {
      threads: [],
      details: [],
      closed: watertight,
      id: "cad",
      name: "cad",
      red: 0.7,
      green: 0.7,
      blue: 0.7,
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      vertices: mesh.vertices,
      normals: mesh.normals,
      indices: mesh.indices,
      edgeSegments: edges,
      edgeIds: edgeIds,
      faceRanges: [for (range in mesh.faceRanges) {
        faceIndex: range.faceIndex, firstIndex: range.firstIndex, indexCount: range.indexCount
      }]
    };
    return origin == null ? CadPreviewGeometry.fromArtifact(part,
      minimum, maximum, scale, false, true) : CadPreviewGeometry.fromArtifact(part,
      minimum,
      maximum,
      scale,
      true,
      false,
      origin);
  }

  /**
   * `origin`, when given, is the point the geometry is expressed about (a project part is centred on its full bounds, so
   * an earlier, smaller shape of it must use the same point), and `scale` converts model units to metres.
   */
  public static function fromMesh(mesh:Mesh,
      ?source:Shape, ?origin:Array<Float>, scale:Float = METRES_PER_MILLIMETRE):GeometryData {
    var minimum = [1e300, 1e300, 1e300], maximum = [-1e300, -1e300, -1e300];
    if (mesh.vertexCount <= 0
      || mesh.vertices.length != mesh.vertexCount * 24) throw "CadKit returned an inconsistent tessellation";
    for (index in 0...mesh.vertexCount) for (axis in 0...3) {
      var value = mesh.vertices.getDouble(index * 24 + axis * 8);
      if (!Math.isFinite(value)) throw "CadKit returned a non-finite vertex";
      minimum[axis] = Math.min(minimum[axis], value);
      maximum[axis] = Math.max(maximum[axis], value);
    }
    if (source != null) {
      var bounds = source.bounds(), low = bounds.get_min(), high = bounds.get_max();
      var sourceMinimum = [low.get_x(), low.get_y(), low.get_z()];
      var sourceMaximum = [high.get_x(), high.get_y(), high.get_z()];
      for (axis in 0...3) {
        minimum[axis] = Math.min(minimum[axis], sourceMinimum[axis]);
        maximum[axis] = Math.max(maximum[axis], sourceMaximum[axis]);
      }
    }
    var part:materia.project.SceneArtifact.SceneArtifactPart = {
      threads: source == null
        ? [] : Threads.renderData(source),
      details: source == null ? [] : cadkit.threads.Details.renderData(source),
      closed: source != null && source.hasSolidBoundary(),
      id: "cad",
      name: "cad",
      red: 0.7,
      green: 0.7,
      blue: 0.7,
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      vertices: mesh.vertices,
      normals: mesh.normals,
      indices: mesh.indices,
      edgeSegments: mesh.edgeSegments,
      edgeIds: mesh.edgeIds,
      faceRanges: [for (range in mesh.faceRanges) {
        faceIndex: range.faceIndex, firstIndex: range.firstIndex, indexCount: range.indexCount
      }]
    };
    return origin == null ? CadPreviewGeometry.fromArtifact(part,
      minimum, maximum, scale, false, true) : CadPreviewGeometry.fromArtifact(part,
      minimum,
      maximum,
      scale,
      true,
      false,
      origin);
  }

}
