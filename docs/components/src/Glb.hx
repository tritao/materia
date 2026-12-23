import std.bytes.Bytes;
import std.json.Json;
import std.json.JsonValue;
/**
 * A minimal binary glTF 2.0 writer: one mesh whose primitives are PBR triangles (optionally with texture
 * coordinates and textures) and unlit lines. Positions, normals and coordinates are 32-bit floats and indices
 * 32-bit integers; images are referenced by URI, relative to the GLB.
 */
class Glb {
  final views:Array<{bytes:Bytes, target:Int}> = [];
  final accessors:Array<JsonValue> = [];
  final primitives:Array<JsonValue> = [];
  final materials:Array<JsonValue> = [];
  final images:Array<JsonValue> = [];
  final textures:Array<JsonValue> = [];
  final imageIndex:Map<String, Int> = [];
  var unlit = false;

  /** Bounds of everything added, as stored (32-bit), in glTF axes. */
  public final min = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];

  public final max = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];

  public function new() {}

  /** A metallic-roughness material; `color` is linear RGB. Returns its index. */
  public function material(color:Array<Float>,
      metallic:Float, roughness:Float, ?colorImage:String, ?normalImage:String):Int {
    var pbr = new JsonBuilder().put("baseColorFactor", JsonBuilder.numbers([color[0], color[1], color[2], 1.0]))
      .number("metallicFactor", metallic)
      .number("roughnessFactor", roughness);
    if (colorImage != null) pbr.put("baseColorTexture", textureReference(colorImage));
    var material = new JsonBuilder().put("pbrMetallicRoughness", pbr.build());
    if (normalImage != null) material.put("normalTexture", textureReference(normalImage));
    materials.push(material.build());
    return materials.length - 1;
  }

  /** An unlit material of linear RGBA `color`, for lines. */
  public function unlitMaterial(color:Array<Float>):Int {
    unlit = true;
    materials.push(new JsonBuilder().put("pbrMetallicRoughness",
      new JsonBuilder().put("baseColorFactor", JsonBuilder.numbers(color)).build())
      .put("extensions", new JsonBuilder().put("KHR_materials_unlit", new JsonBuilder().build()).build())
      .build());
    return materials.length - 1;
  }

  /** Triangles: flat xyz positions and normals, optional flat uv, three indices per triangle. */
  public function triangles(positions:Array<Float>,
      normals:Array<Float>,
      uvs:Null<Array<Float>>,
      indices:Array<Int>,
      material:Int):Void {
    if (indices.length == 0) return;
    var attributes = new JsonBuilder().number("POSITION", vectors(positions, true))
      .number("NORMAL", vectors(normals, false));
    if (uvs != null) attributes.number("TEXCOORD_0", coordinates(uvs));
    var bytes = Bytes.alloc(indices.length * 4);
    for (index in 0...indices.length) bytes.setInt32(index * 4, indices[index]);
    accessors.push(accessor(view(bytes, 34963), 5125, indices.length, "SCALAR").build());
    primitives.push(new JsonBuilder().put("attributes", attributes.build())
      .number("indices", accessors.length - 1)
      .number("material", material)
      .build());
  }

  /** Line segments: flat xyz, two points per segment. */
  public function lines(points:Array<Float>, material:Int):Void {
    if (points.length == 0) return;
    primitives.push(new JsonBuilder().put("attributes",
      new JsonBuilder().number("POSITION", vectors(points, true)).build())
      .number("mode", 1)
      .number("material", material)
      .build());
  }

  public function bytes():Bytes {
    var binaryLength = 0;
    var bufferViews:Array<JsonValue> = [];
    for (entry in views) {
      bufferViews.push(new JsonBuilder().number("buffer", 0)
        .number("byteOffset", binaryLength)
        .number("byteLength", entry.bytes.length)
        .number("target", entry.target)
        .build());
      binaryLength += entry.bytes.length;
    }
    var gltf = new JsonBuilder().put("asset",
      new JsonBuilder().text("version", "2.0").text("generator", "Materia docs/components").build())
      .number("scene", 0)
      .put("scenes", JsonValue.List([new JsonBuilder().put("nodes", JsonBuilder.numbers([0])).build()]))
      .put("nodes", JsonValue.List([new JsonBuilder().number("mesh", 0).build()]))
      .put("meshes", JsonValue.List([new JsonBuilder().put("primitives", JsonValue.List(primitives)).build()]))
      .put("materials", JsonValue.List(materials))
      .put("buffers", JsonValue.List([new JsonBuilder().number("byteLength", binaryLength).build()]))
      .put("bufferViews", JsonValue.List(bufferViews))
      .put("accessors", JsonValue.List(accessors));
    if (unlit) gltf.put("extensionsUsed", JsonBuilder.texts(["KHR_materials_unlit"]));
    if (images.length > 0) {
      // Repeat in both directions with trilinear filtering: thread textures tile along their helix.
      var sampler = new JsonBuilder().number("magFilter", 9729)
        .number("minFilter", 9987)
        .number("wrapS", 10497)
        .number("wrapT", 10497);
      gltf.put("images", JsonValue.List(images))
        .put("textures", JsonValue.List(textures))
        .put("samplers", JsonValue.List([sampler.build()]));
    }
    var text = Json.print(gltf.build());
    while (Bytes.ofString(text).length % 4 != 0) text += " ";
    var json = Bytes.ofString(text);
    var total = 12 + 8 + json.length + 8 + binaryLength;
    var out = Bytes.alloc(total);
    out.setInt32(0, 0x46546C67); // "glTF"
    out.setInt32(4, 2);
    out.setInt32(8, total);
    out.setInt32(12, json.length);
    out.setInt32(16, 0x4E4F534A); // "JSON"
    out.blit(20, json, 0, json.length);
    out.setInt32(20 + json.length, binaryLength);
    out.setInt32(24 + json.length, 0x004E4942); // "BIN\0"
    var offset = 28 + json.length;
    for (entry in views) {
      out.blit(offset, entry.bytes, 0, entry.bytes.length);
      offset += entry.bytes.length;
    }
    return out;
  }

  function textureReference(uri:String):JsonValue return new JsonBuilder().number("index", texture(uri)).build();

  function texture(uri:String):Int {
    var image = imageIndex.get(uri);
    if (image == null) {
      images.push(new JsonBuilder().text("uri", uri).build());
      textures.push(new JsonBuilder().number("sampler", 0).number("source", images.length - 1).build());
      image = images.length - 1;
      imageIndex.set(uri, image);
    }
    return image;
  }

  function view(bytes:Bytes, target:Int):Int {
    views.push({bytes: bytes, target: target});
    return views.length - 1;
  }

  /** An accessor's description so far; the caller may add its bounds. */
  static function accessor(bufferView:Int, componentType:Int, count:Int, type:String):JsonBuilder
    return new JsonBuilder().number("bufferView", bufferView)
      .number("componentType", componentType)
      .number("count", count)
      .text("type", type);

  function vectors(values:Array<Float>, bounded:Bool):Int {
    var count = (values.length / 3).toInt();
    var bytes = Bytes.alloc(count * 12);
    var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (index in 0...values.length) {
      bytes.setFloat(index * 4, values[index]);
      // Bounds must be the stored 32-bit values, so read each one back.
      var stored = bytes.getFloat(index * 4), axis = index % 3;
      if (stored < low[axis]) low[axis] = stored;
      if (stored > high[axis]) high[axis] = stored;
    }
    var described = accessor(view(bytes, 34962), 5126, count, "VEC3");
    if (bounded) {
      described.put("min", JsonBuilder.numbers(low)).put("max", JsonBuilder.numbers(high));
      for (axis in 0...3) {
        if (low[axis] < min[axis]) min[axis] = low[axis];
        if (high[axis] > max[axis]) max[axis] = high[axis];
      }
    }
    accessors.push(described.build());
    return accessors.length - 1;
  }

  function coordinates(values:Array<Float>):Int {
    var bytes = Bytes.alloc(values.length * 4);
    for (index in 0...values.length) bytes.setFloat(index * 4, values[index]);
    accessors.push(accessor(view(bytes, 34962), 5126, (values.length / 2).toInt(), "VEC2").build());
    return accessors.length - 1;
  }
}
