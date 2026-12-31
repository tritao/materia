package app.chrome;

import app.persistence.ExampleCatalogData;
import app.persistence.ExampleCatalogData.ExampleCategory;
import app.persistence.ExampleCatalogData.ExampleEntry;
import app.project.ExampleLoadJob;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.RepositoryFiles;
#if wasm
import app.project.BrowserExamples;
#end
import app.EditorAppHost;
import materia.sim.ui.SetupScriptRegistry;
import std.collections.ReadonlyArray;

/** Opens the examples of ExampleCatalogData in the editor, and tells which of them can open here. */
class ExampleCatalog {
  /** The Start page's categories in the order it lists them. */
  public static final categories:ReadonlyArray<ExampleCategory> = ExampleCatalogData.categories;

  public static final entries:ReadonlyArray<ExampleEntry> = ExampleCatalogData.entries;

  /** The project the editor was launched with, at `variantId` when given (else the project's default). */
  public static function launchEntry(projectPath:String, ?variantId:String):ExampleEntry
    return ExampleCatalogData.launchEntry(projectPath, variantId);

  /** Entries that can actually open on this machine. */
  public static function available():Array<ExampleEntry> return [for (entry in entries) if (isAvailable(entry)) entry];

  public static function find(id:String):Null<ExampleEntry> return ExampleCatalogData.find(id);

  static function isAvailable(entry:ExampleEntry):Bool {
    #if wasm
    return BrowserExamples.has(entry.id);
    #else
    return switch (entry.kind) {
      case Project(path) | DocumentProject(path) | DesignFile(path):
        RepositoryFiles.exists(path);
      case Script(reference):
        SetupScriptRegistry.references().contains(reference);
      case WorkerRackToTable:
        RepositoryFiles.exists(ExampleCatalogData.WORKER_RACK_TO_TABLE);
      case WorkerGallery:
        RepositoryFiles.exists(ExampleCatalogData.WORKER_GALLERY);
    };
    #end
  }

  /**
   * Starts opening an example. Projects prepare asynchronously; browser examples acquire missing resources
   * first. The caller applies a completed job with finish(). Native local demos open immediately.
   */
  public static function begin(app:EditorAppHost, entry:ExampleEntry):Null<ExampleLoadJob> {
    #if wasm
    if (BrowserExamples.has(entry.id)) return ExampleLoadJob(entry, app.session.artifactValidation());
    #end
    switch (entry.kind) {
      case Project(_):
        return ExampleLoadJob(entry, app.session.artifactValidation());
      default:
        open(app, entry);
        return null;
    }
  }

  /** Replaces the current document with a built project example. */
  public static function finish(app:EditorAppHost,
      entry:ExampleEntry, generated:Null<MachineScene>):Void {
    var path = switch (entry.kind) {
      case Project(projectPath):
        projectPath;
      default:
        open(app, entry);
        return;
    };
    #if wasm
    if (BrowserExamples.has(entry.id)) path = BrowserExamples.source(entry.id);
    #else
    path = RepositoryFiles.resolve(path);
    #end
    if (generated == null) throw Exception("Project loading produced no scene");
    app.session.openGeneratedProject(generated, path);
    app.documentChanged();
    showModel(app);
    app.log((entry.id == ExampleCatalogData.LAUNCH_PROJECT_ID ? "Opened project: " : "Opened example: ") + entry.title);
  }

  /** Replaces the current document with the example, blocking until it is built (headless use). */
  public static function open(app:EditorAppHost, entry:ExampleEntry):Void {
    switch (entry.kind) {
      case Project(path):
        finish(app, entry, MachineArtifacts.sourceLoader().load(RepositoryFiles.resolve(path),
          app.session.artifactValidation(), null, null, entry.variantId));
        return;
      case DocumentProject(path):
        final resolved = RepositoryFiles.resolve(path);
        final selection = app.persistence.DesignProject.inspect(resolved);
        if (selection == null) throw Exception('Not a design project: $resolved');
        app.session.openLinked(selection);
        app.documentChanged();
        showModel(app);
      case DesignFile(path):
        app.session.openExample(RepositoryFiles.resolve(path));
        app.documentChanged();
        showModel(app);
      case Script(reference):
        final scripted = app.session.openScript(reference);
        app.playback.configure(scripted.backend, scripted.timestep);
        app.documentChanged();
        showModel(app);
      case WorkerRackToTable:
        app.enableWorkerDemo(0, true);
        app.enterSimulationMode();
        showModel(app);
      case WorkerGallery:
        app.enableWorkerDemo(0, true, ExampleCatalogData.WORKER_GALLERY);
        app.enterSimulationMode();
        showModel(app);
    }
    app.log("Opened example: " + entry.title);
  }

  static function showModel(app:EditorAppHost):Void {
    final viewport = app.perspectiveViewport;
    if (viewport == null) return;
    app.workspace.activate("perspective");
    app.scene.select("scene");
    viewport.frameSelected();
  }
}
