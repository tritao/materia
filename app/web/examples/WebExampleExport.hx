import app.editor.chrome.ExampleCatalog;
import app.project.MateriaProjectRunner;
import machinekit.catalog.SupplierLibraries;
import materia.project.AtomicWrite;
import materia.project.FileAccess;
import materia.project.JsonText;
import projectkit.scene.PreparedProjectCache;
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

  static final VALLDER_EXAMPLES = ["mill", "bench-mill", "enclosed-bench-mill", "flexspline-hobber"];

  static function hasVallderAssets():Bool return SupplierLibraries.isInstalled("vallder");

  public static function main():Int {
    var rawArgs = std.process.Environment.arguments();
    var skipMissingOptional = false;
    var args:Array<String> = [];
    for (arg in rawArgs) {
      if (arg == "--skip-missing-optional") skipMissingOptional = true;
      else args.push(arg);
    }
    if (args.length < 1) throw "Usage: WebExampleExport OUTPUT_DIRECTORY [ID,...] [--skip-missing-optional]";
    FileAccess.createDirectory(args[0]);
    destination = FileAccess.canonical(args[0]).toString();
    FileAccess.createDirectory(destination + "/objects");
    var only = args.length > 1 ? args[1].split(",") : null;
    var hasVallder = hasVallderAssets();
    var published:Array<JsonValue> = [];
    var skipped = 0;
    for (entry in ExampleCatalog.entries) {
      if (only != null && !only.contains(entry.id)) continue;
      if (skipMissingOptional && !hasVallder && VALLDER_EXAMPLES.contains(entry.id)) {
        println('Skipping browser example "${entry.id}": optional asset ${SupplierLibraries.vallder()} not installed');
        skipped++;
        continue;
      }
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
        case DocumentProject(_) | DesignFile(_):
          // Modular ADR-006 HXON projects and multi-file design documents are loaded from their document tree rather
          // than a single .mtrg blob.
          continue;
        case Script(_):
        // This setup is already compiled into the guest and needs no downloads.
        case WorkerRackToTable | WorkerGallery:
          var path = entry.id
            == "worker-gallery" ? "app/examples/worker-gallery.materia" : "app/examples/worker-rack-to-table.materia";
          source = "/" + path;
          var content = FileAccess.read(path);
          files.push(fileJson(asset(content, source, ".materia")));
          var root = JsonText.parse(content.toString(), path).asObject();
          var objects = root?.array("objects");
          var assets = new Map<String, Bool>();
          if (objects != null) {
            for (object in objects) {
              // Character data is nested under the human component in saved documents.
              collectAssets(object, assets);
            }
          }
          for (assetPath in assets.keys())
            files.push(fileJson(asset(FileAccess.read(assetPath), "/" + assetPath, ".glb")));
      }
      published.push(JsonValue.Object(JsonObject.of([
        new JsonField("id", JsonValue.Text(entry.id)),
        new JsonField("title", JsonValue.Text(entry.title)),
        new JsonField("source", JsonValue.Text(source)),
        new JsonField("files", JsonValue.List(files))
      ])));
    }
    if (only != null && published.length + skipped != only.length) throw "Unknown example selection";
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
