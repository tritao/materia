package cadkit;

import CadKit;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;

/** Bulk tessellation streams owned by Haxeon. Buffers use native ABI layout. */
class Mesh {
  public final vertices:Bytes;
  public final normals:Bytes;
  public final indices:Bytes;
  /** Consecutive pairs of 3D points in the same units as vertices. */
  public final edgeSegments:Bytes;
  public final edgeIds:Bytes;
  public final vertexCount:Int;
  /** Maximum linear tessellation deflection, in the mesh's length units. */
  public final linearDeflection:Float;
  public final indexCount:Int;
  public final faceRanges:Array<cadkit.MeshFaceRange>;

  private function new(vertices:Bytes,
      normals:Bytes,
      indices:Bytes,
      edgeSegments:Bytes,
      edgeIds:Bytes,
      vertexCount:Int,
      indexCount:Int,
      faceRanges:Array<cadkit.MeshFaceRange>,
      linearDeflection:Float) {
    this.vertices = vertices;
    this.normals = normals;
    this.indices = indices;
    this.edgeSegments = edgeSegments;
    this.edgeIds = edgeIds;
    this.vertexCount = vertexCount;
    this.linearDeflection = linearDeflection;
    this.indexCount = indexCount;
    this.faceRanges = faceRanges;
  }

  public static function fromShape(shape:CadKit.ShapeHandle, options:CadKit.MeshOptions, linearDeflection:Float):Mesh {
    var native = CadKit.shapeTessellateChecked(shape, options);
    defer native.close();
    return fromNativeHandle(native.borrow(), linearDeflection);
  }

  /** Copy bulk vertex, normal, index, edge, and face-range streams out of an existing native `cad_mesh` handle. */
  public static function fromNativeHandle(native:CadKit.MeshHandle, linearDeflection:Float = 0.0):Mesh {
    var vertices = CadKit.meshCopyVerticesBytesChecked(native);
    var normals = CadKit.meshCopyNormalsBytesChecked(native);
    var indices = CadKit.meshCopyIndicesBytesChecked(native);
    var edgeSegments = CadKit.meshCopyEdgeSegmentsBytesChecked(native);
    var edgeIds = CadKit.meshCopyEdgeIdsBytesChecked(native);
    var vertexCount = CadKit.meshVertexCountChecked(native);
    var indexCount = CadKit.meshIndexCountChecked(native);
    var faceRangeCount = CadKit.meshFaceRangeCountChecked(native);
    var faceRanges:Array<cadkit.MeshFaceRange> = [];
    for (index in 0...faceRangeCount) {
      var nativeRange = CadKit.meshFaceRangeAtChecked(native, index);
      faceRanges.push(new cadkit.MeshFaceRange(nativeRange.get_faceIndex(),
        nativeRange.get_firstIndex(),
        nativeRange.get_indexCount()));
    }
    return new Mesh(vertices,
      normals,
      indices,
      edgeSegments,
      edgeIds,
      vertexCount,
      indexCount,
      faceRanges,
      linearDeflection);
  }

  static inline final FORMAT = 0x4d455301;

  /**
   * The mesh as bytes, exactly: counts, deflection, the five streams as they are, the face ranges. For the persistent
   * tessellation cache; `fromBytes` gives back a mesh equal in every field.
   */
  public function toBytes():Bytes {
    var out = new BytesBuffer();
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
      var value = bytes.getInt32(pos);
      pos += 4;
      return value;
    }
    function readDouble():Float {
      if (pos + 8 > bytes.length) throw "stored mesh is truncated";
      var value = bytes.getDouble(pos);
      pos += 8;
      return value;
    }
    if (readInt32() != FORMAT) throw "stored mesh has the wrong format";
    var vertexCount = readInt32(), indexCount = readInt32(), linearDeflection = readDouble();
    var streams:Array<Bytes> = [];
    for (_ in 0...5) {
      var length = readInt32();
      if (length < 0 || length > bytes.length - pos) throw "stored mesh has a bad stream length";
      streams.push(bytes.sub(pos, length));
      pos += length;
    }
    var count = readInt32();
    if (count < 0 || count > bytes.length) throw "stored mesh has a bad face range count";
    var ranges:Array<cadkit.MeshFaceRange> = [];
    for (_ in 0...count) ranges.push(new cadkit.MeshFaceRange(readInt32(), readInt32(), readInt32()));
    if (pos != bytes.length) throw "stored mesh has trailing bytes";
    return new Mesh(streams[0],
      streams[1],
      streams[2],
      streams[3],
      streams[4],
      vertexCount,
      indexCount,
      ranges,
      linearDeflection);
  }

  /** Return the index range for a face from the tessellated shape snapshot. */
  public function rangeFor(face:Face):Null<cadkit.MeshFaceRange> {
    if (face.index < 0 || face.index >= faceRanges.length) return null;
    var range = faceRanges[face.index];
    if (range.faceIndex != face.index) return null;
    return range;
  }

}
