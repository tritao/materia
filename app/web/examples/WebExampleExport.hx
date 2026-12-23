import app.MateriaProjectRunner;
import app.PreparedProjectCache;
import app.editor.ExampleCatalog;
import materia.project.AtomicWrite;
import std.Int64;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Publish the desktop catalog as immutable, independently downloadable example resources. */
class WebExampleExport {
  static var destination:String = "";
  static function asset(bytes:Bytes, path:String,
      extension:String):{url:String, sha256:String, bytes:Int, path:String} {
    if (bytes.length == 0 || bytes.length > 150000000) throw "Example resource exceeds its size limit";
    var digest = PreparedProjectCache.hex(Sha256.digest(bytes));
    var object = "objects/" + digest + extension;
    AtomicWrite.bytes(destination + "/" + object, bytes);
    return {
      url: object,
      sha256: digest,
      bytes: bytes.length,
      path: path == "" ? "/files/examples/" + digest + extension : path
    };
  }

  public static function main():Int {
    var args = std.process.Environment.arguments();
    if (args.length < 1) throw "Usage: WebExampleExport OUTPUT_DIRECTORY [ID,...]";
    std.fs.Files.createDirectory(args[0]).unwrap();
    destination = std.fs.Files.canonical(args[0]).unwrap().toString();
    std.fs.Files.createDirectory(destination + "/objects").unwrap();
    var only = args.length > 1 ? args[1].split(",") : null;
    var published:Array<JsonValue> = [];
    for (entry in ExampleCatalog.entries) {
      if (only != null && only.indexOf(entry.id) < 0) continue;
      println("Publishing browser example: " + entry.id);
      var files:Array<JsonValue> = [];
      var source = "";
      function fileJson(record:{url:String, sha256:String, bytes:Int, path:String}):JsonValue
        return JsonValue.Object(JsonObject.of([
          new JsonField("url", JsonValue.Text(record.url)),
          new JsonField("sha256", JsonValue.Text(record.sha256)),
          new JsonField("bytes", JsonValue.Integer(Int64.ofInt(record.bytes))),
          new JsonField("path", JsonValue.Text(record.path))
        ]));
      switch entry.kind {
        case Project(path):
          var record = asset(MateriaProjectRunner.exportArtifact(path, entry.variantId), "", ".mtrg");
          files.push(fileJson(record));
          source = record.path;
        case Script(_):
        // This setup is already compiled into the guest and needs no downloads.
        case WorkerRackToTable | WorkerGallery:
          var path = entry.id
            == "worker-gallery" ? "app/examples/worker-gallery.materia" : "app/examples/worker-rack-to-table.materia";
          source = "/" + path;
          var content = std.fs.Files.read(path).unwrap();
          files.push(fileJson(asset(content, source, ".materia")));
          var root = Json.parse(content.toString()).unwrap().asObject();
          var objects = root == null ? null : root.array("objects");
          var assets = new Map<String, Bool>();
          if (objects != null) for (object in objects) {
            // Character data is nested under the human component in saved documents.
            collectAssets(object, assets);
          }
          for (path in assets.keys()) files.push(fileJson(asset(std.fs.Files.read(path).unwrap(), "/" + path, ".glb")));
      }
      published.push(JsonValue.Object(JsonObject.of([
        new JsonField("id", JsonValue.Text(entry.id)),
        new JsonField("title", JsonValue.Text(entry.title)),
        new JsonField("source", JsonValue.Text(source)),
        new JsonField("files", JsonValue.List(files))
      ])));
    }
    if (only != null && published.length != only.length) throw "Unknown example selection";
    AtomicWrite.text(destination + "/catalog.json",
      Json.print(JsonValue.Object(JsonObject.of([
        new JsonField("version", JsonValue.Integer(Int64.ofInt(1))),
        new JsonField("examples", JsonValue.List(published))
      ]))));
    println('Published ${published.length} browser examples to $destination');
    return 0;
  }

  static function collectAssets(value:JsonValue, assets:Map<String, Bool>):Void {
    switch value {
      case List(items):
        for (item in items) collectAssets(item, assets);
      case Object(obj):
        for (entry in obj) {
          switch entry.value {
            case Text(s) if (entry.name == "asset" && s.startsWith("sim/animkit/assets/")):
              assets.set(s, true);
            case _:
              collectAssets(entry.value, assets);
          }
        }
      case _:
    }
  }
}
