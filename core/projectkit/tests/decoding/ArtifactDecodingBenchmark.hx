import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Isolates binary decoding from disk I/O, compilation, geometry preparation and rendering. */
class ArtifactDecodingBenchmark {
  static var source:Bytes = Bytes.alloc(0);
  static function main():Void {
    source = std.fs.Files.read(std.process.Environment.arguments()[0]).unwrap();
    for (borrow in [false, true]) {
      for (round in 0...5) {
        var allocated = std.memory.Collector.allocatedBytes(), start = std.time.Clock.unixTime();
        var decoded = borrow ? SceneArtifact.decodeView(source) : SceneArtifact.decode(source);
        var decodeSeconds = std.time.Clock.unixTime() - start,
          decodeBytes = std.memory.Collector.allocatedBytes() - allocated;
        start = std.time.Clock.unixTime();
        for (part in decoded.parts) @:privateAccess SceneArtifact.validatePart(part, true);
        println(std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("borrow", std.json.JsonValue.Bool(borrow)),
          new std.json.JsonField("round", std.json.JsonValue.Integer(std.Int64.ofInt(round))),
          new std.json.JsonField("sourceBytes", std.json.JsonValue.Integer(std.Int64.ofInt(source.length))),
          new std.json.JsonField("parts", std.json.JsonValue.Integer(std.Int64.ofInt(decoded.parts.length))),
          new std.json.JsonField("decodeMilliseconds", std.json.JsonValue.Number(decodeSeconds * 1000)),
          new std.json.JsonField("allocatedBytes", std.json.JsonValue.Number(decodeBytes.toFloat())),
          new std.json.JsonField("meshValidationMilliseconds",
            std.json.JsonValue.Number((std.time.Clock.unixTime() - start) * 1000))
        ]))));
      }
    }
  }
}
