package tests;

import app.EditorApp;
import app.Present;
import app.core.testing.ContextView;
import app.core.testing.UiQuery;
import app.headless.ProjectSourceLoader;
import app.persistence.SceneCodec;
import haxeon.ui.LayoutFrame;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.widgets.text.Text;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.sim.ui.MissionPanel;
import materia.machine.sim.ui.SensorConfiguration;
import materia.project.CanonicalJson;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.ProjectVariants;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

@:access(app.EditorApp) class MissionJobsTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function refuses(action:() -> Void):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, "invalid job metadata is rejected");
  }

  public static function main():Int {
    try {
      TestPaths.fromRepository(run);
      println("Mission jobs: presets, persistence, shared views, failure and simulation lock passed");
      return 0;
    } catch (error:Exception) {
      println("Mission jobs failed: " + error);
      return 1;
    }
  }

  static function run():Void {
    final relativeSource = "app/tests/fixtures/project-variants/materia.jobs.project.hxon";
    final manifest = materia.project.scene.RepositoryFiles.resolve(relativeSource);
    final manifestText = std.fs.Files.readText(manifest).unwrap();
    final root = ProjectVariants.parse(manifestText);
    final jobs = root.variants;
    check(jobs.length == 5, "one welding project exposes five jobs");
    check(ProjectVariants.entrypoint(root, null) == "cell", "default job preserves the full weldment");
    for (variantId in [
      "complete",
      "single-seam",
      "tube-post",
      "woven-seam",
      "multipass"
    ]) {
      final requirement = ProjectSourceLoader.executionRequirement(relativeSource, variantId);
      check(requirement.entrypoint == ProjectVariants.entrypoint(root, variantId),
        "loader selects the requested entrypoint");
    }
    refuses(() -> ProjectVariants.selected(root, "missing"));
    refuses(() -> ProjectVariants.parse(manifestText.replace('version = 1',
      'version = 1 variant "complete" { label = "Dup" entrypoint = "cell" summary = "Dup" }')));
    final plain =
      ProjectVariants.parse('project "Example" { version = 1 manifest = "haxeon.toml" defaultEntrypoint = "preview" entrypoint "preview" { module = "Preview" function = "preview" } }');
    check(plain.variants.length == 0, "projects need no variants");
    check(ProjectVariants.entrypoint(plain, null) == "preview",
      "a project without variants opens its default entrypoint");

    final directory = "build/mission-jobs-" + std.random.Random.fromEntropy().int(100000000);
    std.fs.Files.createDirectory(directory).unwrap();
    // A source that can be inspected but cannot build exercises replacement failure without invoking a compiler.
    final source = directory + "/materia.project.hxon";
    std.fs.Files.writeText(source,
      manifestText.replace('manifest = "haxeon.toml"', 'manifest = "missing-haxeon.toml"')).unwrap();
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    final editor = EditorApp(fonts, directory + "/workspace.json", null, {demo: true});
    final generated = MachineScene {
      objects = editor.scene.records(),
      geometryBySnapshot = Map(),
      assemblyDefinition = null,
      assemblyState = null,
      localCentersByDefinition = Map(),
      metresPerUnit = 1.0,
      physical = {metresPerUnit: 1.0, parts: []},
      recipeDocument = null,
      projectVariant = "single-seam",
      missions = null
    };
    editor.session.openGeneratedProject(generated, source);
    editor.documentChanged();
    final controller = editor.projectVariants;
    controller.update();
    check(controller.snapshot().selected == "single-seam", "controller reads installed selection");
    check(controller.snapshot().variants.length == 5, "controller exposes project jobs");
    final saved = directory + "/selected.materia";
    editor.session.save(saved);
    final record = SceneCodec.decodeProjectRoot(CanonicalJson.parseJson(std.fs.Files.readText(saved).unwrap()));
    check(record != null && record.variantId == "single-seam", "saved documents retain job selection");
    final frame = LayoutFrame(800, 600);
    final panel = editor.ui.submit(MissionPanel()
      .build(Present.of(editor.missionController as? materia.machine.sim.ui.MissionController),
      editor.appearance.theme.tokens),
      frame);
    check(UiQuery.find(panel, "Configuration") == null, "mission panel does not select project scenes");
    final overlay =
      editor.ui.submit(ContextView(context -> editor.viewportWithControls(context, Text("Scene"), 800)),
      frame);
    check(UiQuery.find(overlay, "Configuration") != null
      && UiQuery.find(overlay, "Show mission", AccessibilityRole.Button) == null
      && UiQuery.find(overlay, "Show steps", AccessibilityRole.Button) == null,
      "project overlay selects welding configurations without inventing a mission");

    final originalDocument = editor.session.document;
    controller.select("multipass");
    check(controller.isLoading() && !controller.snapshot().switchAllowed, "job preparation locks switching");
    check(editor.session.document == originalDocument && editor.session.projectVariant == "single-seam",
      "loading retains the installed scene");
    final deadline = std.time.Clock.unixTime() + 10.0;
    while (controller.isLoading() && std.time.Clock.unixTime() < deadline) {
      controller.tick();
      std.time.Clock.sleep(0.005);
    }
    check(!controller.isLoading() && controller.snapshot().error != null, "failed preparation is reported");
    check(editor.session.document == originalDocument && editor.session.projectVariant == "single-seam",
      "failed job preserves document and selection");
    check(materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
      editor.scene,
      Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT))),
      "simulation fixture builds: " + materia.machine.sim.ui.ApplicationSimulation.of(editor).error);
    check(!controller.snapshot().switchAllowed, "paused simulation locks job switching");
    controller.select("complete");
    check(!controller.isLoading(), "locked selection starts no build");
    materia.machine.sim.ui.ApplicationSimulation.of(editor).clear();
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
    final editor = EditorApp(null, directory + "/integration-workspace.json");
    final first = MachineArtifacts.sourceLoader().load(manifest, SkipExtensions, null, null, "single-seam");
    editor.session.openGeneratedProject(first, manifest);
    editor.documentChanged();
    final firstMissions = materia.machine.sim.ui.MachineArtifactState.existing(editor.session)?.missions;
    check(editor.session.projectVariant == "single-seam" && firstMissions != null, "real seam job installs");
    final original = editor.session.document;
    final originalMission = CanonicalJson.write(Present.of(firstMissions)[0]);
    editor.projectVariants.select("multipass");
    check(editor.session.document == original, "real job retains current document during preparation");
    final deadline = std.time.Clock.unixTime() + 240.0;
    while (editor.projectVariants.isLoading() && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.01);
    }
    check(!editor.projectVariants.isLoading() && editor.projectVariants.snapshot().error == null,
      "real job replacement succeeds: " + editor.projectVariants.snapshot().error);
    final replacedMissions = materia.machine.sim.ui.MachineArtifactState.existing(editor.session)?.missions;
    check(editor.session.projectVariant == "multipass"
      && editor.session.document != original
      && CanonicalJson.write(Present.of(replacedMissions)[0]) != originalMission,
      "replacement installs selected process and mission");
    final file = directory + "/real-job.materia";
    editor.session.save(file);
    editor.session.newDocument();
    editor.session.open(file);
    editor.documentChanged();
    check(editor.session.projectVariant == "multipass"
      && materia.machine.sim.ui.MachineArtifactState.existing(editor.session)?.missions != null,
      "reopening saved document regenerates the selected job");
    editor.dispose();
    std.fs.Files.delete(file).unwrap();
    println("Real welding job switch and saved-document reopen passed");
  }
}
