package materia.cad.scene;

import NativeKitScene;
import materia.project.scene.PortableCadGeometry;

import materia.project.SceneArtifact.SceneArtifactPart;
import nativekit.scene.GeometryData;

import materia.project.scene.PortableCadGeometry.PreparedCadGeometry;

/** Converts a code-generated CAD tessellation artifact into SceneKit geometry. */
class CadPreviewGeometry {
  /** Build generated geometry directly from the validated binary artifact. */
  public static function fromArtifact(part:SceneArtifactPart,
      minimum:Array<Float>,
      maximum:Array<Float>,
      scale:Float,
      centered:Bool = true,
      includeTopology:Bool = false,
      ?origin:Array<Float>):GeometryData {
    return fromPrepared(part,
      prepare(part, minimum, maximum, scale, centered, origin),
      scale,
      centered,
      includeTopology,
      origin);
  }

  /** The expensive per-vertex conversion is independent of native geometry ownership. */
  public static function prepare(part:SceneArtifactPart,
      minimum:Array<Float>,
      maximum:Array<Float>,
      scale:Float,
      centered:Bool = true,
      ?origin:Array<Float>):PreparedCadGeometry {
    return PortableCadGeometry.prepare(part, minimum, maximum, scale, centered, origin);
  }

  /** Reconstruct fresh native geometry from portable streams and the validated source artifact. */
  public static function fromPrepared(part:SceneArtifactPart,
      prepared:PreparedCadGeometry,
      scale:Float,
      centered:Bool = true,
      includeTopology:Bool = false,
      ?origin:Array<Float>):GeometryData {
    final minimum = prepared.minimum;
    final maximum = prepared.maximum;
    if (prepared.positions.length != part.vertexCount * 12
      || prepared.normals.length != part.vertexCount * 12) {
      throw "Prepared CAD streams have invalid sizes";
    }
    final positions = prepared.positions;
    final normals = prepared.normals;
    final centerX = if (origin != null) origin[0] else if (centered)(minimum[0] + maximum[0]) * 0.5 else 0.0;
    final centerY = if (origin != null) origin[1] else if (centered)(minimum[1] + maximum[1]) * 0.5 else 0.0;
    final centerZ = if (origin != null) origin[2] else if (centered)(minimum[2] + maximum[2]) * 0.5 else 0.0;
    final geometry = CadGeometryData(part.threads ?? [],
      [centerX, centerY, centerZ], scale, part.details);
    geometry.setClosed(part.closed == true);
    if (includeTopology) {
      for (index in 0...part.vertexCount) {
        final source = index * 24;
        geometry.addVertex((part.vertices.getDouble(source) - centerX) * scale,
          (part.vertices.getDouble(source + 8) - centerY) * scale,
          (part.vertices.getDouble(source + 16) - centerZ) * scale);
      }
    }
    for (triangle in 0...(part.indexCount / 3).toInt()) {
      final offset = triangle * 12;
      final first = part.indices.getInt32(offset);
      final second = part.indices.getInt32(offset + 4);
      final third = part.indices.getInt32(offset + 8);
      if (first < 0 || second < 0 || third < 0 || first >= part.vertexCount
        || second >= part.vertexCount || third >= part.vertexCount) {
        throw "CAD mesh has an out-of-range triangle index";
      }
      if (includeTopology) geometry.addTriangle(first, second, third);
    }
    geometry.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, positions, part.vertexCount, 12);
    geometry.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normals, part.vertexCount, 12);
    if (!includeTopology) geometry.setIndexBuffer(part.indices, part.indexCount);
    for (range in part.faceRanges) {
      if (range.firstIndex < 0 || range.indexCount < 0 || range.firstIndex % 3 != 0 || range.indexCount % 3 != 0
        || range.firstIndex + range.indexCount > part.indexCount) {
        throw "CAD mesh has an invalid face range";
      }
      geometry.addSubelement((range.firstIndex / 3).toInt(), (range.indexCount / 3).toInt(), range.faceIndex);
    }
    final edges = part.edgeSegments;
    final edgeIds = part.edgeIds;
    if (edges != null && edges.length % 48 != 0) throw "CAD mesh has invalid edges";
    if (edgeIds != null && edgeIds.length != 0
      && (edges == null || edgeIds.length != (edges.length / 48).toInt() * 4)) {
      throw "CAD mesh has invalid edge IDs";
    }
    final featureEdges = materia.cad.MeshFeatureEdges.classify(part.vertices,
      part.normals,
      part.indices,
      part.vertexCount,
      part.indexCount,
      edges,
      edgeIds);
    // Each edge's size on screen to draw fully: sub-pixel steps and edges under a couple of pixels long fade instead of
    // drawing full lines (app/plans/EDGE_SIGNIFICANCE.md, EDGE_DENSITY.md).
    final strokeFaces:Array<Int> = [];
    final steps = materia.cad.MeshFeatureEdges.sizes({
      vertices: part.vertices,
      indices: part.indices,
      vertexCount: part.vertexCount,
      indexCount: part.indexCount,
      triangleFaces: materia.cad.MeshFeatureEdges.triangleFaces(part.indexCount,
        [for (range in part.faceRanges) range.faceIndex],
        [for (range in part.faceRanges) range.firstIndex], [for (range in part.faceRanges) range.indexCount]),
      edgeSegments: edges,
      edgeIds: edgeIds
    }, strokeFaces);
    if (edges != null) {
      for (index in 0...(edges.length / 48).toInt()) {
        final offset = index * 48;
        for (axis in 0...6) {
          if (!finite(edges.getDouble(offset
            + axis * 8))) {
            throw "CAD mesh has a non-finite edge endpoint";
          }
        }
        geometry.addCadStroke([
          (edges.getDouble(offset) - centerX) * scale,
          (edges.getDouble(offset + 8) - centerY) * scale,
          (edges.getDouble(offset + 16) - centerZ) * scale,
          (edges.getDouble(offset + 24) - centerX) * scale,
          (edges.getDouble(offset + 32) - centerY) * scale,
          (edges.getDouble(offset + 40) - centerZ) * scale
        ],
          edgeIds == null || edgeIds.length == 0 ? -1 : edgeIds.getInt32(index * 4),
          featureEdges[index],
          steps[index] * Math.abs(scale),
          strokeFaces.length == steps.length * 2 ? strokeFaces[index * 2] : -1,
          strokeFaces.length == steps.length * 2 ? strokeFaces[index * 2 + 1] : -1);
      }
    }
    geometry.setBounds((minimum[0] - centerX) * scale,
      (minimum[1] - centerY) * scale,
      (minimum[2] - centerZ) * scale,
      (maximum[0] - centerX) * scale,
      (maximum[1] - centerY) * scale,
      (maximum[2] - centerZ) * scale);
    return geometry;
  }

  static inline function finite(value:Float):Bool return value.isFinite();
}
