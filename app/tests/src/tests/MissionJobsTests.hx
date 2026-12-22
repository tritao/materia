package tests;

import app.GeneratedAssemblyScene;
import app.Main.ReferenceEditorApp;
import app.ProjectSourceLoader;
import app.ProjectVariants;
import app.SceneCodec;
import app.editor.ExampleCatalog;
import app.editor.MissionPanel;
import cadkit.parametric.DocumentCodec;
import haxeon.ui.LayoutFrame;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.widgets.text.Text;
import materia.project.CanonicalJson;
import std.json.Json;

@:access(app.Main.ReferenceEditorApp) class MissionJobsTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function refuses(action:Void->Void):Void {
    var failed = false;
    try action() catch (_:Dynamic) failed = true;
    check(failed, "invalid job metadata is rejected");
  }

  public static function main():Int {
    try {
      TestPaths.fromRepository(run);
      println("Mission jobs: presets, persistence, shared views, failure and simulation lock passed");
      return 0;
    } catch (error:Dynamic) {
      println("Mission jobs failed: " + error);
      return 1;
    }
  }

  static function run():Void {
    var manifest = app.RepositoryFiles.resolve("machinekit/examples/robot-welder/materia.project.json");
    var root:Dynamic = DocumentCodec.parseJson(std.fs.Files.readText(manifest).unwrap());
    var jobs = ProjectVariants.decode(root);
    check(jobs.length == 5, "one welding project exposes five jobs");
    check(ProjectVariants.entrypoint(root, null) == "cell", "default job preserves the full weldment");
    for (id in [
      "robot-welder",
      "robot-welder-seam",
      "robot-welder-post",
      "robot-welder-weave",
      "robot-welder-multipass"
    ]) {
      var entry:app.editor.ExampleCatalog.ExampleEntry = cast ExampleCatalog.find(id);
      check(entry != null && entry.variantId != null, "Start preset identifies a job");
      var source = switch entry.kind {
        case Project(path):
          path;
        default:
          throw "Not a project";
      };
      check(source == "machinekit/examples/robot-welder/materia.project.json", "presets share one source");
      var requirement = ProjectSourceLoader.executionRequirement(source, entry.variantId);
      check(requirement.entrypoint == ProjectVariants.entrypoint(root, entry.variantId),
        "loader selects the requested entrypoint");
    }
    refuses(() -> ProjectVariants.selected(root, "missing"));
    var duplicate:Dynamic = DocumentCodec.fromJson(DocumentCodec.toJsonValue(root));
    var duplicateJobs:Array<Dynamic> = duplicate.variants;
    duplicateJobs.push(duplicateJobs[0]);
    refuses(() -> ProjectVariants.decode(duplicate));
    check(ProjectVariants.decode({}).length == 0, "projects need no variants");
    check(ProjectVariants.entrypoint({defaultEntrypoint: "plain"}, null) == "plain",
      "a project without variants opens its default entrypoint");

    var directory = "build/mission-jobs-" + std.random.Random.fromEntropy().int(100000000);
    std.fs.Files.createDirectory(directory).unwrap();
    // A source that can be inspected but cannot build exercises replacement failure without invoking a compiler.
    var rootObj = DocumentCodec.toJsonValue(root).asObject();
    if (rootObj == null) throw "expected JSON object";
    var brokenFields = [for (f in rootObj) if (f.name != "build") f];
    brokenFields.push(new std.json.JsonField("build", std.json.JsonValue.Object(std.json.JsonObject.of([
      new std.json.JsonField("system", std.json.JsonValue.Text("haxeon")),
      new std.json.JsonField("manifest", std.json.JsonValue.Text("missing-haxeon.json"))
    ]))));
    var source = directory + "/materia.project.json";
    std.fs.Files.writeText(source,
      Json.print(std.json.JsonValue.Object(std.json.JsonObject.of(brokenFields)))).unwrap();
    var fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    var editor = new ReferenceEditorApp(fonts, directory + "/workspace.json", null, null, null, null, null, null, true);
    var generated:GeneratedAssemblyScene = {
      objects: editor.scene.records(),
      geometryBySnapshot: new Map(),
      assemblyDefinition: null,
      assemblyState: null,
      localCentersByDefinition: new Map(),
      metresPerUnit: 1.0,
      physical: null,
      recipeDocument: null,
      projectVariant: "single-seam",
      missions: null
    };
    editor.session.openGeneratedProject(generated, source);
    editor.documentChanged();
    var controller = editor.projectVariants;
    controller.update();
    check(controller.snapshot().selected == "single-seam", "controller reads installed selection");
    check(controller.snapshot().variants.length == 5, "controller exposes project jobs");
    var saved = directory + "/selected.materia";
    editor.session.save(saved);
    var record = SceneCodec.decodeProjectRoot(DocumentCodec.parseJson(std.fs.Files.readText(saved).unwrap()));
    check(record != null && record.variantId == "single-seam", "saved documents retain job selection");
    var frame = new LayoutFrame(800, 600);
    var panel = editor.ui.submit(new MissionPanel().build(editor.missionController, editor.appearance.theme.tokens),
      frame);
    check(UiQuery.find(panel, "Configuration") == null, "mission panel does not select project scenes");
    var overlay =
      editor.ui.submit(new ContextView(context -> editor.viewportWithControls(context, new Text("Scene"), 800)),
      frame);
    check(UiQuery.find(overlay, "Configuration") != null
      && UiQuery.find(overlay, "Show mission", AccessibilityRole.Button) == null
      && UiQuery.find(overlay, "Show steps", AccessibilityRole.Button) == null,
      "project overlay selects welding configurations without inventing a mission");

    var originalDocument = editor.session.document;
    controller.select("multipass");
    check(controller.isLoading() && !controller.snapshot().switchAllowed, "job preparation locks switching");
    check(editor.session.document == originalDocument && editor.session.projectVariant == "single-seam",
      "loading retains the installed scene");
    var deadline = std.time.Clock.unixTime() + 10.0;
    while (controller.isLoading() && std.time.Clock.unixTime() < deadline) {
      controller.tick();
      std.time.Clock.sleep(0.005);
    }
    check(!controller.isLoading() && controller.snapshot().error != null, "failed preparation is reported");
    check(editor.session.document == originalDocument && editor.session.projectVariant == "single-seam",
      "failed job preserves document and selection");
    check(editor.simulation.rebuild(editor.sensors, editor.scene, editor.session),
      "simulation fixture builds: " + editor.simulation.error);
    check(!controller.snapshot().switchAllowed, "paused simulation locks job switching");
    controller.select("complete");
    check(!controller.isLoading(), "locked selection starts no build");
    editor.simulation.clear();
    controller.select("complete");
    controller.cancel();
    controller.tick();
    check(!controller.isLoading() && editor.session.document == originalDocument,
      "cancelled job cannot replace the scene");
    editor.dispose();
    fonts.dispose();
    std.fs.Files.delete(saved).unwrap();
    std.fs.Files.delete(source).unwrap();
    if (std.process.Environment.variable("MISSION_JOBS_INTEGRATION") == "1") integration(manifest, directory);
  }

  static function integration(manifest:String, directory:String):Void {
    var editor = new ReferenceEditorApp(null, directory + "/integration-workspace.json");
    var first = ProjectSourceLoader.load(manifest, null, null, "single-seam");
    editor.session.openGeneratedProject(first, manifest);
    editor.documentChanged();
    check(editor.session.projectVariant == "single-seam" && editor.session.missions != null, "real seam job installs");
    var original = editor.session.document;
    var originalMission = CanonicalJson.write(editor.session.missions[0]);
    editor.projectVariants.select("multipass");
    check(editor.session.document == original, "real job retains current document during preparation");
    var deadline = std.time.Clock.unixTime() + 240.0;
    while (editor.projectVariants.isLoading() && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.01);
    }
    check(!editor.projectVariants.isLoading() && editor.projectVariants.snapshot().error == null,
      "real job replacement succeeds: " + editor.projectVariants.snapshot().error);
    check(editor.session.projectVariant == "multipass"
      && editor.session.document != original && CanonicalJson.write(editor.session.missions[0]) != originalMission,
      "replacement installs selected process and mission");
    var file = directory + "/real-job.materia";
    editor.session.save(file);
    editor.session.newDocument();
    editor.session.open(file);
    editor.documentChanged();
    check(editor.session.projectVariant == "multipass" && editor.session.missions != null,
      "reopening saved document regenerates the selected job");
    editor.dispose();
    std.fs.Files.delete(file).unwrap();
    println("Real welding job switch and saved-document reopen passed");
  }
}
