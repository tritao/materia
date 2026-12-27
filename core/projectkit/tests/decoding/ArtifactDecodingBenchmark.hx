import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Isolates binary decoding from disk I/O, compilation, geometry preparation and rendering. */
class ArtifactDecodingBenchmark {
  static var source:Bytes = Bytes.alloc(0);
  static function main():Void {
    source = std.fs.Files.read(std.process.Environment.arguments()[0]).unwrap();
    for (borrow in [false, true]) {
      for (round in 0...5) {
        final allocated = std.memory.Collector.allocatedBytes();
        var start = std.time.Clock.unixTime();
        final decoded = borrow ? SceneArtifact.decodeView(source) : SceneArtifact.decode(source);
        final decodeSeconds = std.time.Clock.unixTime() - start;
        final decodeBytes = std.memory.Collector.allocatedBytes() - allocated;
        start = std.time.Clock.unixTime();
        for (part in decoded.parts) @:privateAccess SceneArtifact.validatePart(part, true);
        println(std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("borrow", std.json.JsonValue.Bool(borrow)),
          std.json.JsonField("round", std.json.JsonValue.Integer(std.Int64.ofInt(round))),
          std.json.JsonField("sourceBytes", std.json.JsonValue.Integer(std.Int64.ofInt(source.length))),
          std.json.JsonField("parts", std.json.JsonValue.Integer(std.Int64.ofInt(decoded.parts.length))),
          std.json.JsonField("decodeMilliseconds", std.json.JsonValue.Number(decodeSeconds * 1000)),
          std.json.JsonField("allocatedBytes", std.json.JsonValue.Number(decodeBytes.toFloat())),
          std.json.JsonField("meshValidationMilliseconds",
            std.json.JsonValue.Number((std.time.Clock.unixTime() - start) * 1000))
        ]))));
      }
    }
  }
}
