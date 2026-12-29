package materia.cad.scene;

import materia.cad.Mesh;
import materia.cad.Shape;
import materia.cad.threads.Threads;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.SurfaceDetailRenderData;
import materia.project.ThreadRenderData;
import materia.project.scene.SceneObjectData;
import nativekit.scene.GeometryData;
import std.bytes.Bytes;

/** Centered SceneKit mesh snapshot with its model-space center (mm) and scene-space extents (m). */
typedef CenteredSceneMesh = {
  final key:String;
  final mesh:GeometryData;
  final center:Array<Float>;
  final size:Array<Float>;
}

/** Float RGB tint for `CadSceneGeometry.meshRecord`. */
typedef SceneRgbColor = {
  red:Float,
  green:Float,
  blue:Float
}

/** Optional visibility and unit scale for `CadSceneGeometry.meshRecord`. */
typedef MeshRecordOptions = {
  ?visible:Bool,
  ?scale:Float
}

/** Parameters for `CadSceneGeometry.staticRecordMm`. */
typedef StaticRecordSpec = {
  id:String,
  label:String,
  type:String,
  xMm:Float,
  yMm:Float,
  zMm:Float,
  widthMm:Float,
  heightMm:Float,
  depthMm:Float,
  red:Float,
  green:Float,
  blue:Float,
  ?meshSnapshot:String,
  ?rotation:Array<Float>,
  ?visible:Bool,
  ?scale:Float
}

/** World-frame placement specification for `CadSceneGeometry.placedRecord`. */
typedef PlacedRecordSpec = {
  id:String,
  label:String,
  worldXMm:Float,
  worldYMm:Float,
  worldZMm:Float,
  ?worldRotation:Array<Float>,
  ?meshSnapshot:String,
  ?scale:Float
}

/** Converts CadKit's millimetre mesh convention into SceneKit metres and `SceneObjectData` records. */
class CadSceneGeometry {
  public static inline final METRES_PER_MILLIMETRE:Float = 0.001;
  /** Smallest scene size along an axis, in metres: a flat shape (a sketch profile) still has a serializable depth. */
  public static inline final MIN_SCENE_SIZE:Float = 0.000001;

  /** Compute model-space center and clamped scene-space dimensions (in metres) from CadKit bounds. */
  public static function boundsFrame(bounds:CadKit.Bounds,
      scale:Float = METRES_PER_MILLIMETRE):{
        center:Array<Float>,
        size:Array<Float>
      } {
    final minimum = bounds.get_min(), maximum = bounds.get_max();
    inline function size(low:Float, high:Float):Float return Math.max((high - low) * scale, MIN_SCENE_SIZE);
    return {
      center: [
        (minimum.get_x() + maximum.get_x()) * 0.5,
        (minimum.get_y() + maximum.get_y()) * 0.5,
        (minimum.get_z() + maximum.get_z()) * 0.5
      ],
      size: [
        size(minimum.get_x(), maximum.get_x()),
        size(minimum.get_y(), maximum.get_y()),
        size(minimum.get_z(), maximum.get_z())
      ]
    };
  }

  /** A shape's scene size in metres from its exact bounds; flat axes get MIN_SCENE_SIZE. */
  public static function dimensionsOf(shape:Shape, scale:Float = METRES_PER_MILLIMETRE):CadModelDimensions {
    final size = boundsFrame(shape.bounds(), scale).size;
    return {width: size[0], height: size[1], depth: size[2]};
  }

  /** Tessellate and center an OCCT `Shape` into a reusable `CenteredSceneMesh`. */
  public static function centeredShape(shape:Shape, key:String, deflection:Float = 0.08,
      angle:Float = 0.4, scale:Float = METRES_PER_MILLIMETRE):CenteredSceneMesh {
    final frame = boundsFrame(shape.bounds(), scale);
    return {
      key: key,
      mesh: fromMesh(shape.tessellate(deflection, angle), shape, frame.center, scale),
      center: frame.center,
      size: frame.size
    };
  }

  /** Center a Manifold fast-preview `Mesh` + `Bounds` into a reusable `CenteredSceneMesh`. */
  public static function centeredFastPreviewMesh(mesh:Mesh, bounds:CadKit.Bounds, watertight:Bool,
      key:String, scale:Float = METRES_PER_MILLIMETRE):CenteredSceneMesh {
    final frame = boundsFrame(bounds, scale);
    return {
      key: key,
      mesh: fromFastPreviewMesh(mesh, bounds, watertight, frame.center, scale),
      center: frame.center,
      size: frame.size
    };
  }

  /** Build a static `cad-preview` `SceneObjectData` record from a `CenteredSceneMesh` and float RGB tint. */
  public static function meshRecord(id:String, label:String, item:CenteredSceneMesh,
      color:SceneRgbColor, ?options:MeshRecordOptions):SceneObjectData {
    final visible = options?.visible ?? true;
    final scale = options?.scale ?? METRES_PER_MILLIMETRE;
    return SceneObjectData {
      id,
      label,
      type = "cad-preview",
      meshSnapshot = item.key,
      x = item.center[0] * scale,
      y = item.center[1] * scale,
      z = item.center[2] * scale,
      width = item.size[0],
      height = item.size[1],
      depth = item.size[2],
      red = color.red,
      green = color.green,
      blue = color.blue,
      visible,
      mass = 0.0,
      dynamicBody = false,
      collisionEnabled = false
    };
  }

  /** Build a static `cad-preview` `SceneObjectData` record from a `CenteredSceneMesh` and `0xRRGGBB` color. */
  public static function tintedMeshRecord(id:String, label:String, item:CenteredSceneMesh,
      color:Int, visible:Bool = true, scale:Float = METRES_PER_MILLIMETRE):SceneObjectData {
    return meshRecord(id, label, item, {
      red: ((color >> 16) & 255) / 255.0,
      green: ((color >> 8) & 255) / 255.0,
      blue: (color & 255) / 255.0
    }, {
      visible: visible,
      scale: scale
    });
  }

  /** Build a static visual `SceneObjectData` from millimetre center coordinates and extents. */
  public static function staticRecordMm(spec:StaticRecordSpec):SceneObjectData {
    final visible = spec.visible ?? true;
    final scale = spec.scale ?? METRES_PER_MILLIMETRE;
    return SceneObjectData {
      id = spec.id,
      label = spec.label,
      type = spec.type,
      meshSnapshot = spec.meshSnapshot,
      x = spec.xMm * scale,
      y = spec.yMm * scale,
      z = spec.zMm * scale,
      width = spec.widthMm * scale,
      height = spec.heightMm * scale,
      depth = spec.depthMm * scale,
      red = spec.red,
      green = spec.green,
      blue = spec.blue,
      visible,
      rotation = spec.rotation,
      mass = 0.0,
      dynamicBody = false,
      collisionEnabled = false
    };
  }

  /** Z-up yaw rotation quaternion `[x, y, z, w]` for `degrees`. */
  public static function yawQuaternion(degrees:Float):Array<Float> {
    final half = (degrees * Math.PI / 180.0) * 0.5;
    return [0.0, 0.0, Math.sin(half), Math.cos(half)];
  }

  /** Hamilton product `a * b` of two `[x, y, z, w]` quaternions. */
  public static function multiplyQuat(a:Array<Float>, b:Array<Float>):Array<Float> {
    final ax = a[0];
    final ay = a[1];
    final az = a[2];
    final aw = a[3];
    final bx = b[0];
    final by = b[1];
    final bz = b[2];
    final bw = b[3];
    return [
      aw * bx + ax * bw + ay * bz - az * by,
      aw * by - ax * bz + ay * bw + az * bx,
      aw * bz + ax * by - ay * bx + az * bw,
      aw * bw - ax * bx - ay * by - az * bz
    ];
  }

  /**
   * Clone a local `SceneObjectData` record into a world frame at `(worldXMm, worldYMm, worldZMm)`,
   * composing optional world rotation with any local rotation and remapping `meshSnapshot`.
   */
  public static function placedRecord(local:SceneObjectData, spec:PlacedRecordSpec):SceneObjectData {
    final scale = spec.scale ?? METRES_PER_MILLIMETRE;
    final worldRotation = spec.worldRotation;
    final localRot = local.rotation;
    final combinedRotation = if (localRot != null && worldRotation != null) multiplyQuat(worldRotation, localRot)
      else if (localRot != null) localRot.copy()
      else if (worldRotation != null) worldRotation.copy()
      else null;
    return SceneObjectData {
      id = spec.id,
      label = spec.label,
      type = local.type,
      x = spec.worldXMm * scale,
      y = spec.worldYMm * scale,
      z = spec.worldZMm * scale,
      width = local.width,
      height = local.height,
      depth = local.depth,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 0.0,
      red = local.red,
      green = local.green,
      blue = local.blue,
      appearance = local.appearance,
      materialId = local.materialId,
      visible = local.visible,
      rotation = combinedRotation,
      meshSnapshot = spec.meshSnapshot
    };
  }

  /** Keep a source-owned shape in its authored frame while centring the display mesh. */
  public static function preview(shape:Shape, id:String, label:String, key:String,
      meshes:Map<String, GeometryData>):SceneObjectData {
    final item = centeredShape(shape, key);
    meshes.set(item.key, item.mesh);
    return meshRecord(id, label, item, {red: 0.54, green: 0.62, blue: 0.71});
  }

  public static function mountingPlate(widthMetres:Float,
      heightMetres:Float,
      thicknessMetres:Float,
      holeDiameterMetres:Float):GeometryData {
    final plate = CadPlateModel.create(widthMetres, heightMetres, thicknessMetres, holeDiameterMetres);
    defer plate.close();
    return plate.geometry();
  }

  public static function mountingPlateGraph(graph:String):GeometryData {
    final plate = CadPlateModel.decode(graph);
    defer plate.close();
    return plate.geometry();
  }

  /**
   * Build SceneKit `GeometryData` directly from a Manifold `FastPreviewMesh` (`materia.cad.Mesh` +
   * `CadKit.Bounds`) with zero OCCT shape calls or edge-classification overhead.
   */
  public static function fromFastPreviewMesh(mesh:Mesh, bounds:CadKit.Bounds, watertight:Bool,
      ?origin:Array<Float>, scale:Float = METRES_PER_MILLIMETRE):GeometryData {
    if (mesh.vertexCount <= 0
      || mesh.vertices.length != mesh.vertexCount * 24) {
      throw "CadKit returned an inconsistent fast-preview mesh";
    }
    final low = bounds.get_min();
    final high = bounds.get_max();
    final minimum = [low.get_x(), low.get_y(), low.get_z()];
    final maximum = [high.get_x(), high.get_y(), high.get_z()];
    final edges = mesh.edgeSegments.length == 0 ? null : mesh.edgeSegments;
    final edgeIds = edges == null ? null : mesh.edgeIds;
    return buildArtifactGeometry(mesh, {
      minimum: minimum,
      maximum: maximum,
      closed: watertight,
      threads: [],
      details: [],
      edges: edges,
      edgeIds: edgeIds,
      origin: origin,
      scale: scale
    });
  }

  /**
   * `origin`, when given, is the point the geometry is expressed about (a project part is centred on its full bounds, so
   * an earlier, smaller shape of it must use the same point), and `scale` converts model units to metres.
   */
  public static function fromMesh(mesh:Mesh,
      ?source:Shape, ?origin:Array<Float>, scale:Float = METRES_PER_MILLIMETRE):GeometryData {
    final minimum = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final maximum = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    if (mesh.vertexCount <= 0
      || mesh.vertices.length != mesh.vertexCount * 24) {
      throw "CadKit returned an inconsistent tessellation";
    }
    for (index in 0...mesh.vertexCount) {
      for (axis in 0...3) {
        final value = mesh.vertices.getDouble(index * 24 + axis * 8);
        if (!Math.isFinite(value)) throw "CadKit returned a non-finite vertex";
        minimum[axis] = Math.min(minimum[axis], value);
        maximum[axis] = Math.max(maximum[axis], value);
      }
    }
    if (source != null) {
      final bounds = source.bounds();
      final low = bounds.get_min();
      final high = bounds.get_max();
      final sourceMinimum = [low.get_x(), low.get_y(), low.get_z()];
      final sourceMaximum = [high.get_x(), high.get_y(), high.get_z()];
      for (axis in 0...3) {
        minimum[axis] = Math.min(minimum[axis], sourceMinimum[axis]);
        maximum[axis] = Math.max(maximum[axis], sourceMaximum[axis]);
      }
    }
    return buildArtifactGeometry(mesh, {
      minimum: minimum,
      maximum: maximum,
      closed: source != null && source.hasSolidBoundary(),
      threads: source == null ? [] : Threads.renderData(source),
      details: source == null ? [] : materia.cad.threads.Details.renderData(source),
      edges: mesh.edgeSegments,
      edgeIds: mesh.edgeIds,
      origin: origin,
      scale: scale
    });
  }

  static function buildArtifactGeometry(mesh:Mesh, spec:ArtifactGeometrySpec):GeometryData {
    final part:SceneArtifactPart = {
      threads: spec.threads,
      details: spec.details,
      closed: spec.closed,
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
      edgeSegments: spec.edges,
      edgeIds: spec.edgeIds,
      faceRanges: [for (range in mesh.faceRanges) {
        faceIndex: range.faceIndex, firstIndex: range.firstIndex, indexCount: range.indexCount
      }]
    };
    return spec.origin == null ? CadPreviewGeometry.fromArtifact(part,
      spec.minimum, spec.maximum, spec.scale, false, true) : CadPreviewGeometry.fromArtifact(part,
      spec.minimum,
      spec.maximum,
      spec.scale,
      true,
      false,
      spec.origin);
  }
}

private typedef ArtifactGeometrySpec = {
  minimum:Array<Float>,
  maximum:Array<Float>,
  closed:Bool,
  threads:Array<ThreadRenderData>,
  details:Array<SurfaceDetailRenderData>,
  edges:Null<Bytes>,
  edgeIds:Null<Bytes>,
  origin:Null<Array<Float>>,
  scale:Float
}
