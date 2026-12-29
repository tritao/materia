package materia.cad;

import CadKit;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;

private typedef MeshData = {
  vertices:Bytes,
  normals:Bytes,
  indices:Bytes,
  edgeSegments:Bytes,
  edgeIds:Bytes,
  vertexCount:Int,
  indexCount:Int,
  faceRanges:Array<materia.cad.MeshFaceRange>,
  linearDeflection:Float
}

/** Bulk tessellation streams owned by Haxeon. Buffers use native ABI layout. */
class Mesh {
  public final vertices:Bytes;
  public final normals:Bytes;
  public final indices:Bytes;
  /** Consecutive pairs of 3D points in the same units as vertices. */
  public final edgeSegments:Bytes;
  public final edgeIds:Bytes;
  public final vertexCount:Int;
  public final indexCount:Int;
  public final faceRanges:Array<materia.cad.MeshFaceRange>;
  /** Maximum linear tessellation deflection, in the mesh's length units. */
  public final linearDeflection:Float;

  private function new(data:MeshData) {
    this.vertices = data.vertices;
    this.normals = data.normals;
    this.indices = data.indices;
    this.edgeSegments = data.edgeSegments;
    this.edgeIds = data.edgeIds;
    this.vertexCount = data.vertexCount;
    this.indexCount = data.indexCount;
    this.faceRanges = data.faceRanges;
    this.linearDeflection = data.linearDeflection;
  }

  public static function fromShape(shape:CadKit.ShapeHandle, options:CadKit.MeshOptions, linearDeflection:Float):Mesh {
    final native = CadKit.shapeTessellateChecked(shape, options);
    defer native.close();
    return fromNativeHandle(native.borrow(), linearDeflection);
  }

  /** Copy bulk vertex, normal, index, edge, and face-range streams out of an existing native `cad_mesh` handle. */
  public static function fromNativeHandle(native:CadKit.MeshHandle, linearDeflection:Float = 0.0):Mesh {
    final vertices = CadKit.meshCopyVerticesBytesChecked(native);
    final normals = CadKit.meshCopyNormalsBytesChecked(native);
    final indices = CadKit.meshCopyIndicesBytesChecked(native);
    final edgeSegments = CadKit.meshCopyEdgeSegmentsBytesChecked(native);
    final edgeIds = CadKit.meshCopyEdgeIdsBytesChecked(native);
    final vertexCount = CadKit.meshVertexCountChecked(native);
    final indexCount = CadKit.meshIndexCountChecked(native);
    final faceRangeCount = CadKit.meshFaceRangeCountChecked(native);
    final faceRanges:Array<materia.cad.MeshFaceRange> = [];
    for (index in 0...faceRangeCount) {
      final nativeRange = CadKit.meshFaceRangeAtChecked(native, index);
      faceRanges.push(materia.cad.MeshFaceRange(nativeRange.get_faceIndex(),
        nativeRange.get_firstIndex(),
        nativeRange.get_indexCount()));
    }
    return Mesh({
      vertices: vertices,
      normals: normals,
      indices: indices,
      edgeSegments: edgeSegments,
      edgeIds: edgeIds,
      vertexCount: vertexCount,
      indexCount: indexCount,
      faceRanges: faceRanges,
      linearDeflection: linearDeflection
    });
  }

  static inline final FORMAT = 0x4d455301;

  /**
   * The mesh as bytes, exactly: counts, deflection, the five streams as they are, the face ranges. For the persistent
   * tessellation cache; `fromBytes` gives back a mesh equal in every field.
   */
  public function toBytes():Bytes {
    final out = BytesBuffer();
    out.addInt32(FORMAT);
    out.addInt32(vertexCount);
    out.addInt32(indexCount);
    out.addDouble(linearDeflection);
    for (stream in [vertices, normals, indices, edgeSegments, edgeIds]) {
      out.addInt32(stream.length);
      out.add(stream);
    }
    out.addInt32(faceRanges.length);
    for (range in faceRanges) {
      out.addInt32(range.faceIndex);
      out.addInt32(range.firstIndex);
      out.addInt32(range.indexCount);
    }
    return out.getBytes();
  }

  /** From `toBytes`; anything else (wrong format, short, trailing bytes) throws. */
  public static function fromBytes(bytes:Bytes):Mesh {
    var pos = 0;
    function readInt32():Int {
      if (pos + 4 > bytes.length) throw "stored mesh is truncated";
      final value = bytes.getInt32(pos);
      pos += 4;
      return value;
    }
    function readDouble():Float {
      if (pos + 8 > bytes.length) throw "stored mesh is truncated";
      final value = bytes.getDouble(pos);
      pos += 8;
      return value;
    }
    if (readInt32() != FORMAT) throw "stored mesh has the wrong format";
    final vertexCount = readInt32();
    final indexCount = readInt32();
    final linearDeflection = readDouble();
    final streams:Array<Bytes> = [];
    for (_ in 0...5) {
      final length = readInt32();
      if (length < 0 || length > bytes.length - pos) throw "stored mesh has a bad stream length";
      streams.push(bytes.sub(pos, length));
      pos += length;
    }
    final count = readInt32();
    if (count < 0 || count > bytes.length) throw "stored mesh has a bad face range count";
    final ranges:Array<materia.cad.MeshFaceRange> = [];
    for (_ in 0...count) ranges.push(materia.cad.MeshFaceRange(readInt32(), readInt32(), readInt32()));
    if (pos != bytes.length) throw "stored mesh has trailing bytes";
    return Mesh({
      vertices: streams[0],
      normals: streams[1],
      indices: streams[2],
      edgeSegments: streams[3],
      edgeIds: streams[4],
      vertexCount: vertexCount,
      indexCount: indexCount,
      faceRanges: ranges,
      linearDeflection: linearDeflection
    });
  }

  /** This mesh with its face ranges numbered in order, for one whose ranges name something else, such as an op. */
  internal function withNumberedFaces():Mesh {
    return Mesh({
      vertices: vertices,
      normals: normals,
      indices: indices,
      edgeSegments: edgeSegments,
      edgeIds: edgeIds,
      vertexCount: vertexCount,
      indexCount: indexCount,
      faceRanges: [for (i in 0...faceRanges.length)
        materia.cad.MeshFaceRange(i, faceRanges[i].firstIndex, faceRanges[i].indexCount)],
      linearDeflection: linearDeflection
    });
  }

  /** Return the index range for a face from the tessellated shape snapshot. */
  public function rangeFor(face:Face):Null<materia.cad.MeshFaceRange> {
    if (face.index < 0 || face.index >= faceRanges.length) return null;
    final range = faceRanges[face.index];
    if (range.faceIndex != face.index) return null;
    return range;
  }

  /**
   * Merge one or more rigidly transformed `Mesh`es into a single combined `Mesh` and exact
   * axis-aligned `CadKit.Bounds` (zero native OCCT/Manifold handle allocations).
   *
   * Each item's pose follows `BlueprintPose` column convention: local X/Y/Z axes in world coords
   * are `(xx, xy, xz)`, `(yx, yy, yz)`, `(zx, zy, zz)` with translation `(ox, oy, oz)`.
   */
  public static function mergeTransformed(items:Array<{
    mesh:Mesh,
    ox:Float,
    oy:Float,
    oz:Float,
    xx:Float,
    xy:Float,
    xz:Float,
    yx:Float,
    yy:Float,
    yz:Float,
    zx:Float,
    zy:Float,
    zz:Float
  }>):{
    mesh:Mesh,
    bounds:CadKit.Bounds
  } {
    var totalVertices = 0;
    var totalIndices = 0;
    var totalEdgeBytes = 0;
    var totalEdgeIdBytes = 0;
    var maxDeflection = 0.0;
    for (item in items) {
      totalVertices += item.mesh.vertexCount;
      totalIndices += item.mesh.indexCount;
      totalEdgeBytes += item.mesh.edgeSegments.length;
      totalEdgeIdBytes += item.mesh.edgeIds.length;
      if (item.mesh.linearDeflection > maxDeflection) maxDeflection = item.mesh.linearDeflection;
    }

    final vertices = Bytes.alloc(totalVertices * 24);
    final normals = Bytes.alloc(totalVertices * 24);
    final indices = Bytes.alloc(totalIndices * 4);
    final edgeSegments = Bytes.alloc(totalEdgeBytes);
    final edgeIds = Bytes.alloc(totalEdgeIdBytes);
    final faceRanges:Array<materia.cad.MeshFaceRange> = [];

    var minX = Math.POSITIVE_INFINITY, minY = Math.POSITIVE_INFINITY, minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY, maxY = Math.NEGATIVE_INFINITY, maxZ = Math.NEGATIVE_INFINITY;
    var vertexOffset = 0;
    var indexOffset = 0;
    var edgeByteOffset = 0;
    var edgeIdByteOffset = 0;
    var edgeIdBase = 0;
    var faceOffset = 0;

    for (item in items) {
      final m = item.mesh;
      final ox = item.ox, oy = item.oy, oz = item.oz;
      final xx = item.xx, xy = item.xy, xz = item.xz;
      final yx = item.yx, yy = item.yy, yz = item.yz;
      final zx = item.zx, zy = item.zy, zz = item.zz;

      for (v in 0...m.vertexCount) {
        final srcOff = v * 24;
        final dstOff = (vertexOffset + v) * 24;
        final lx = m.vertices.getDouble(srcOff);
        final ly = m.vertices.getDouble(srcOff + 8);
        final lz = m.vertices.getDouble(srcOff + 16);
        final wx = ox + xx * lx + yx * ly + zx * lz;
        final wy = oy + xy * lx + yy * ly + zy * lz;
        final wz = oz + xz * lx + yz * ly + zz * lz;
        vertices.setDouble(dstOff, wx);
        vertices.setDouble(dstOff + 8, wy);
        vertices.setDouble(dstOff + 16, wz);
        if (wx < minX) minX = wx;
        if (wy < minY) minY = wy;
        if (wz < minZ) minZ = wz;
        if (wx > maxX) maxX = wx;
        if (wy > maxY) maxY = wy;
        if (wz > maxZ) maxZ = wz;

        final nx = m.normals.getDouble(srcOff);
        final ny = m.normals.getDouble(srcOff + 8);
        final nz = m.normals.getDouble(srcOff + 16);
        normals.setDouble(dstOff, xx * nx + yx * ny + zx * nz);
        normals.setDouble(dstOff + 8, xy * nx + yy * ny + zy * nz);
        normals.setDouble(dstOff + 16, xz * nx + yz * ny + zz * nz);
      }

      for (i in 0...m.indexCount) {
        final srcOff = i * 4;
        final dstOff = (indexOffset + i) * 4;
        indices.setInt32(dstOff, m.indices.getInt32(srcOff) + vertexOffset);
      }

      final endpointCount = (m.edgeSegments.length / 24).toInt();
      for (e in 0...endpointCount) {
        final srcOff = e * 24;
        final dstOff = edgeByteOffset + srcOff;
        final lx = m.edgeSegments.getDouble(srcOff);
        final ly = m.edgeSegments.getDouble(srcOff + 8);
        final lz = m.edgeSegments.getDouble(srcOff + 16);
        edgeSegments.setDouble(dstOff, ox + xx * lx + yx * ly + zx * lz);
        edgeSegments.setDouble(dstOff + 8, oy + xy * lx + yy * ly + zy * lz);
        edgeSegments.setDouble(dstOff + 16, oz + xz * lx + yz * ly + zz * lz);
      }
      edgeByteOffset += m.edgeSegments.length;

      final idCount = (m.edgeIds.length / 4).toInt();
      var maxLocalEdgeId = -1;
      for (k in 0...idCount) {
        final srcOff = k * 4;
        final localId = m.edgeIds.getInt32(srcOff);
        if (localId > maxLocalEdgeId) maxLocalEdgeId = localId;
        edgeIds.setInt32(edgeIdByteOffset + srcOff, localId + edgeIdBase);
      }
      edgeIdByteOffset += m.edgeIds.length;
      if (maxLocalEdgeId >= 0) edgeIdBase += maxLocalEdgeId + 1;

      var maxLocalFace = -1;
      for (range in m.faceRanges) {
        if (range.faceIndex > maxLocalFace) maxLocalFace = range.faceIndex;
        faceRanges.push(materia.cad.MeshFaceRange(range.faceIndex + faceOffset, range.firstIndex + indexOffset,
          range.indexCount));
      }
      if (maxLocalFace >= 0) faceOffset += maxLocalFace + 1;

      vertexOffset += m.vertexCount;
      indexOffset += m.indexCount;
    }

    if (totalVertices == 0) {
      minX = 0.0;
      minY = 0.0;
      minZ = 0.0;
      maxX = 0.0;
      maxY = 0.0;
      maxZ = 0.0;
    }
    final bounds = CadKit.Bounds();
    bounds.set_min(Geometry.vec3(minX, minY, minZ));
    bounds.set_max(Geometry.vec3(maxX, maxY, maxZ));
    return {
      mesh: Mesh({
        vertices: vertices,
        normals: normals,
        indices: indices,
        edgeSegments: edgeSegments,
        edgeIds: edgeIds,
        vertexCount: totalVertices,
        indexCount: totalIndices,
        faceRanges: faceRanges,
        linearDeflection: maxDeflection
      }),
      bounds: bounds
    };
  }
}
