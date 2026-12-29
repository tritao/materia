import app.headless.MateriaProjectRunner;
import app.persistence.ExampleCatalogData;
import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.machine.catalog.SupplierLibraries;
import materia.process.SuctionArtifact;
import materia.process.WeldingArtifact;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.AtomicWrite;
import materia.project.FileAccess;
import materia.project.JsonText;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedProjectCache;
import materia.toolpath.foam.WireCuttingArtifact;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.printing.PrintingArtifact;
import std.Int64;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Publish the example catalog as immutable, independently downloadable example resources. */
class WebExampleExport {
  static var destination:String = "";
  static function asset(bytes:Bytes, path:String,
      extension:String):{url:String, sha256:String, bytes:Int, path:String} {
    if (bytes.length == 0 || bytes.length > 150000000) throw "Example resource exceeds its size limit";
    final digest = PreparedProjectCache.hex(Sha256.digest(bytes));
    final object = "objects/" + digest + extension;
    AtomicWrite.bytes(destination + "/" + object, bytes);
    return {
      url: object,
      sha256: digest,
      bytes: bytes.length,
      path: path == "" ? "/files/examples/" + digest + extension : path
    };
  }

  static final VALLDER_EXAMPLES = ["flexspline-hobber"];

  static function hasVallderAssets():Bool return SupplierLibraries.isInstalled("vallder");

  public static function main():Int {
    final rawArgs = std.process.Environment.arguments();
    var skipMissingOptional = false;
    final args:Array<String> = [];
    for (arg in rawArgs) {
      if (arg == "--skip-missing-optional") skipMissingOptional = true;
      else args.push(arg);
    }
    if (args.length < 1) throw "Usage: WebExampleExport OUTPUT_DIRECTORY [ID,...] [--skip-missing-optional]";
    FileAccess.createDirectory(args[0]);
    destination = FileAccess.canonical(args[0]).toString();
    FileAccess.createDirectory(destination + "/objects");
    final only = args.length > 1 ? args[1].split(",") : null;
    final hasVallder = hasVallderAssets();
    final published:Array<JsonValue> = [];
    var skipped = 0;
    for (entry in ExampleCatalogData.entries) {
      if (only != null && !only.contains(entry.id)) continue;
      if (skipMissingOptional && !hasVallder && VALLDER_EXAMPLES.contains(entry.id)) {
        println('Skipping browser example "${entry.id}": optional asset ${SupplierLibraries.vallder()} not installed');
        skipped++;
        continue;
      }
      println("Publishing browser example: " + entry.id);
      final files:Array<JsonValue> = [];
      var source = "";
      function fileJson(record:{url:String, sha256:String, bytes:Int, path:String}):JsonValue
        return JsonValue.Object(JsonObject.of([
          JsonField("url", JsonValue.Text(record.url)),
          JsonField("sha256", JsonValue.Text(record.sha256)),
          JsonField("bytes", JsonValue.Integer(Int64.ofInt(record.bytes))),
          JsonField("path", JsonValue.Text(record.path))
        ]));
      switch entry.kind {
        case Project(path):
          final record = asset(MateriaProjectRunner.exportArtifact(path,
            ValidateExtensions([
              SheetBendingArtifact.validator(),
              WireCuttingArtifact.validator(),
              ScrewdrivingArtifact.validator(),
              SuctionArtifact.validator(),
              MachiningArtifact.validator(),
              PrintingArtifact.validator(),
              WeldingArtifact.validator()
            ]), entry.variantId), "", ".mtrg");
          files.push(fileJson(record));
          source = record.path;
        case DocumentProject(_) | DesignFile(_):
          // Modular ADR-006 HXON projects and multi-file design documents are loaded from their document tree rather
          // than a single .mtrg blob.
          continue;
        case Script(_):
        // This setup is already compiled into the guest and needs no downloads.
        case WorkerRackToTable | WorkerGallery:
          final path = entry.kind.match(WorkerGallery)
            ? ExampleCatalogData.WORKER_GALLERY : ExampleCatalogData.WORKER_RACK_TO_TABLE;
          source = "/" + path;
          final content = FileAccess.read(path);
          files.push(fileJson(asset(content, source, ".materia")));
          final root = JsonText.parse(content.toString(), path).asObject();
          final objects = root?.array("objects");
          final assets = Map<String, Bool>();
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
        JsonField("id", JsonValue.Text(entry.id)),
        JsonField("title", JsonValue.Text(entry.title)),
        JsonField("source", JsonValue.Text(source)),
        JsonField("files", JsonValue.List(files))
      ])));
    }
    if (only != null && published.length + skipped != only.length) throw "Unknown example selection";
    AtomicWrite.text(destination + "/catalog.json",
      Json.print(JsonValue.Object(JsonObject.of([
        JsonField("version", JsonValue.Integer(Int64.ofInt(1))),
        JsonField("examples", JsonValue.List(published))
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
            case Text(s) if (entry.name == "asset" && s.startsWith("sim/anim/assets/")):
              assets.set(s, true);
            case _:
              collectAssets(entry.value, assets);
          }
        }
      case _:
    }
  }
}
