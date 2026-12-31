import materia.ExtensionHost;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

function summarizePart():String {
  final source = ExtensionHost.currentPartSource();
  final lineCount = source.isEmpty() ? 0 : source.split("\n").length;
  final byteCount = source.byteLength();
  _ = ExtensionHost.log('part_summary: $lineCount lines, $byteCount bytes');
  return Json.print(JsonValue.Object(JsonObject.of([
    JsonField("extensionId", JsonValue.Text(ExtensionHost.extensionId())),
    JsonField("lines", JsonValue.Integer(Int64.ofInt(lineCount))),
    JsonField("bytes", JsonValue.Integer(Int64.ofInt(byteCount)))
  ])));
}

function main():Void {}
