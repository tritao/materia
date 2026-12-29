package materia.project.scene;

import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.project.JsonText;
import std.Int64;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;
import std.crypto.Sha256;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Validated portable binary data shared by cache storage and worker messages. */
class PreparedSceneCodec {
  static inline final LIMIT:Int = 150000000;
  public static function decode(bytes:Bytes,
      parts:Array<materia.project.SceneArtifact.SceneArtifactPart>):Array<PreparedProjectPart> {
    if (bytes.length > LIMIT) throw "Prepared cache is too large";
    if (bytes.length < 40 || bytes.getInt32(0) != 0x5052544d) throw "Invalid prepared cache header";
    final end = bytes.length - 32;
    final digest = Sha256.digest(Bytes.view(bytes, 0, end));
    for (i in 0...32) {
      if (bytes.get(end + i) != digest.get(i)) throw "Prepared cache checksum mismatch";
    }
    final length = bytes.getInt32(4);
    if (length <= 0 || length > end - 8) throw "Invalid prepared cache metadata";
    final entries = JsonText.parse(bytes.getString(8, length), "the prepared cache metadata").asList();
    if (entries == null || entries.length != parts.length) throw "Prepared cache part count mismatch";
    var offset = 8 + length;
    final result:Array<PreparedProjectPart> = [];
    for (i in 0...parts.length) {
      final source = parts[i];
      final entry = entries[i].asObject();
      if (entry == null || entry.string("id") != source.id) throw "Prepared cache part identity mismatch";
      final hullCountOpt = entry.int("hullCount");
      if (hullCountOpt == null) throw "Invalid prepared hull count";
      final hullCount:Int = hullCountOpt;
      if (hullCount < 12 || hullCount > materia.spatial.ConvexHullVertices.MAX_VERTICES * 3
        || hullCount % 3 != 0) {
        throw "Invalid prepared hull count";
      }
      final size = source.vertexCount * 12;
      if (size <= 0 || size > ((end - offset - (21 + hullCount) * 8) / 2).toInt()) throw "Invalid prepared streams";
      function numbers(count:Int):Array<Float> {
        final values:Array<Float> = [];
        for (_ in 0...count) {
          values.push(bytes.getDouble(offset));
          offset += 8;
        }
        return values;
      }
      final minimum = numbers(3);
      final maximum = numbers(3);
      final scalars = numbers(3);
      finiteArray(minimum, 3);
      finiteArray(maximum, 3);
      for (axis in 0...3) {
        if (minimum[axis] > maximum[axis]) throw "Invalid prepared bounds";
      }
      final materialId = entry.string("materialId");
      var physical:AssemblyPhysicalPart = {
        id: source.id,
        materialId: materialId ?? "",
        volume: scalars[0],
        density: scalars[1],
        collisionErrorRatio: scalars[2],
        centerOfMass: numbers(3),
        inertia: numbers(9),
        collisionHull: numbers(hullCount),
        collisionWarning: entry.string("collisionWarning")
      };
      physical = ProjectScenePreparation.restoreAuthoredMass(source, physical);
      final positions = Bytes.view(bytes, offset, size);
      final normals = Bytes.view(bytes, offset + size, size);
      offset += size * 2;
      if (physical.id != source.id || materialId == null || !Math.isFinite(physical.volume) || physical.volume
        < 0 || !Math.isFinite(physical.density) || physical.density <= 0) {
        throw "Invalid prepared physical properties";
      }
      finiteArray(physical.centerOfMass, 3);
      finiteArray(physical.inertia, 9);
      if (physical.collisionHull == null || physical.collisionHull.length % 3 != 0 || physical.collisionHull.length
        > materia.spatial.ConvexHullVertices.MAX_VERTICES * 3) {
        throw "Invalid prepared collision hull";
      }
      finiteArray(physical.collisionHull, physical.collisionHull.length);
      final errorRatio = physical.collisionErrorRatio;
      if (errorRatio == null || !Math.isFinite(errorRatio)) throw "Invalid prepared hull error";
      result.push({
        id: source.id,
        geometry: {minimum: minimum, maximum: maximum, positions: positions, normals: normals},
        physical: physical
      });
    }
    if (offset != end) throw "Trailing prepared cache data";
    return result;
  }

  public static function encode(parts:Array<PreparedProjectPart>):Bytes {
    final entries:Array<JsonValue> = [for (part in parts) {
      final hull = part.physical.collisionHull;
      if (hull == null) throw "Missing collision hull";
      JsonValue.Object(JsonObject.of([
        JsonField("id", JsonValue.Text(part.id)),
        JsonField("materialId",
          part.physical.materialId == null ? JsonValue.Null : JsonValue.Text(part.physical.materialId)),
        JsonField("collisionWarning",
          part.physical.collisionWarning == null ? JsonValue.Null : JsonValue.Text(part.physical.collisionWarning)),
        JsonField("hullCount", JsonValue.Integer(Int64.ofInt(hull.length)))
      ]));
    }];
    final metadata = Bytes.ofString(Json.print(JsonValue.List(entries)));
    final output = BytesBuffer();
    output.addInt32(0x5052544d);
    output.addInt32(metadata.length);
    output.add(metadata);
    for (part in parts) {
      final errorRatio = part.physical.collisionErrorRatio;
      final hull = part.physical.collisionHull;
      if (errorRatio == null || hull == null) throw "Missing collision properties";
      // Preserve every float64 bit, including small inertias and signed zero. JSON is only for labels.
      for (values in [
        part.geometry.minimum,
        part.geometry.maximum,
        [part.physical.volume, part.physical.density, errorRatio],
        part.physical.centerOfMass,
        part.physical.inertia,
        hull
      ]) {
        for (value in values) output.addDouble(value);
      }
      output.add(part.geometry.positions);
      output.add(part.geometry.normals);
    }
    final payload = output.getBytes();
    if (payload.length > LIMIT - 32) throw "Prepared data is too large";
    final bytes = Bytes.alloc(payload.length + 32);
    bytes.blit(0, payload, 0, payload.length);
    bytes.blit(payload.length, Sha256.digest(payload), 0, 32);
    return bytes;
  }

  static function finiteArray(values:Array<Float>, length:Int):Void {
    if (values == null || values.length != length) throw "Invalid prepared numeric array";
    for (value in values) {
      if (!Math.isFinite(value)) throw "Non-finite prepared value";
    }
  }

}
