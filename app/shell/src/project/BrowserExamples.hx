package app.project;

import materia.project.scene.PreparedProjectCache;
#if wasm
import materia.project.FileAccess;
import materia.project.JsonText;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.json.Json;

typedef BrowserExampleFile = {
  var url:String;
  var sha256:String;
  var bytes:Int;
  var path:String;
};
typedef BrowserExample = {
  var id:String;
  var source:String;
  var files:Array<BrowserExampleFile>;
};

/** Browser host policy: a tiny index selects immutable resources, never executable project sources. */
class BrowserExamples {
  @:processWide("the examples the site ships, read once by configure; a page runs on one thread")
  static final entries:Map<String, BrowserExample> = [];
  public static function configure():Void {
    var response = MateriaWebFiles.materia_examples_catalog();
    if (response.status != 0) return;
    var root = JsonText.parse(response.data.toString(), "the example catalogue").asObject();
    var examples = root == null ? null : root.array("examples");
    if (root == null || root.int("version") != 1 || examples == null) throw "Unsupported browser example catalog";
    for (rawEntry in examples) {
      var value = rawEntry.asObject();
      var id = value == null ? null : value.string("id");
      var source = value == null ? null : value.string("source");
      var rawFiles = value == null ? null : value.array("files");
      if (id == null || source == null || rawFiles == null) throw "Invalid browser example";
      var entry:BrowserExample = {id: id, source: source, files: []};
      if (app.chrome.ExampleCatalog.find(entry.id) == null
        || entries.exists(entry.id)) {
        throw "Unknown or duplicate browser example";
      }
      for (rawFile in rawFiles) {
        var raw = rawFile.asObject();
        var url = raw == null ? null : raw.string("url");
        var sha256 = raw == null ? null : raw.string("sha256");
        var bytes = raw == null ? null : raw.int("bytes");
        var path = raw == null ? null : raw.string("path");
        if (url == null || sha256 == null || bytes == null || path == null) throw "Invalid browser resource fields";
        var file:BrowserExampleFile = {url: url, sha256: sha256, bytes: bytes, path: path};
        if (!validDigest(file.sha256) || file.bytes <= 0 || file.bytes > 150000000
          || !file.url.startsWith("objects/" + file.sha256) || !(file.path.startsWith("/files/examples/")
          || file.path.startsWith("/app/examples/") || file.path.startsWith("/sim/anim/assets/"))
          || file.path.contains("..")) {
          throw "Invalid browser example resource";
        }
        entry.files.push(file);
      }
      if (entry.source != "" && [for (file in entry.files) if (file.path
        == entry.source) file].length != 1) {
        throw "Browser example source is missing";
      }
      entries.set(entry.id, entry);
    }
  }
  static function validDigest(value:String):Bool {
    if (value == null || value.byteLength() != 64) return false;
    for (cp in value.codePoints()) {
      final isDigit = cp >= 48 && cp <= 57;
      final isHexLower = cp >= 97 && cp <= 102;
      if (!isDigit && !isHexLower) return false;
    }
    return true;
  }
  public static function has(id:String):Bool return entries.exists(id);
  public static function source(id:String):String {
    var entry = entries.get(id);
    if (entry == null) throw "Browser example is not published";
    return entry.source;
  }
  public static function missing(id:String):Array<BrowserExampleFile> {
    var entry = entries.get(id);
    if (entry == null) throw "Browser example is not published";
    return [for (file in entry.files) if (!stored(file)) file];
  }
  static function stored(file:BrowserExampleFile):Bool {
    try {
      var metadata = switch std.fs.Files.metadata(file.path) {
        case Ok(m): m;
        case Err(_): null;
      };
      if (metadata == null || metadata.size.toInt() != file.bytes) return false;
      return PreparedProjectCache.hex(Sha256.digest(FileAccess.read(file.path))) == file.sha256;
    } catch (_:Exception) return false;
  }
}
#end
