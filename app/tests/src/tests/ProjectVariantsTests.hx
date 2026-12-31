package tests;

import app.Present;
import app.core.testing.UiQuery;
import app.core.testing.ContextView;
import app.headless.ProjectSourceLoader;
import app.EditorApp;
import materia.machine.artifacts.MachineArtifacts;
import materia.project.scene.ProjectVariants;
import app.core.workbench.DocumentDomain.WorkbenchDomains;
import app.chrome.DocumentTabBar;
import app.persistence.SceneCodec;
import haxeon.ui.LayoutFrame;
import haxeon.ui.widgets.text.Text;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.machine.sim.ui.MissionPanel;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

@:access(app.EditorApp) @:access(app.chrome.DocumentTabBar) class ProjectVariantsTests {
  static function check(ok:Bool, label:String):Void {
    if (!ok) throw label;
  }
  static function rejects(action:() -> Void, label:String):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    check(rejected, label);
  }
  public static function main():Int {
    try {
      TestPaths.fromRepository(run);
      println("Project variants: schema, configuration UI, switching, persistence, artifact roundtrip and legacy migration passed");
      return 0;
    } catch (error:Exception) {
      println("Project variants failed: " + error);
      return 1;
    }
  }
  /** The files of a document variant are named wherever the editor names the open document. */
  static function documentVariant(editor:EditorApp, directory:String):Void {
    final base = directory + "/stack.hxon";
    final wide = directory + "/tall.hxon";
    std.fs.Files.writeText(base,
      std.fs.Files.readText(materia.project.scene.RepositoryFiles.resolve("aec/arch/examples/stack.hxon"))
      .unwrap()).unwrap();
    std.fs.Files.writeText(wide, 'variant "Tall" { base = "stack.hxon" set "c1" { height = 3400mm } }').unwrap();
    editor.documents.requestOpenPath(base);
    check(editor.statusRuntimeLabel() == "Building", "an ordinary building has no stack");
    editor.documents.requestOpenPath(wide);
    check(editor.documents.error == null, "the variant opens: " + editor.documents.error);
    check(editor.statusRuntimeLabel() == "Building · Stack + Tall", "the status bar names the stack");
    final opened:Array<String> = [];
    final sections = WorkbenchDomains.active(editor.session.workbenches(), editor.session)
      ?.projectSections(editor.session, id -> opened.push(id)) ?? [];
    final items = sections.find(section -> section.id == "sec-variant")?.items ?? [];
    check([for (item in items) item.label].join(" / ") == "Stack (stack.hxon) / Tall (tall.hxon)",
      "the project browser lists the files");
    check(items[0].blocked != null && !items[0].active, "the base is read-only here");
    check(items[1].blocked == null && items[1].active, "the variant takes the edits");
    items[1].onSelect();
    check(opened.join(",") == "hxon-source", "the active file opens its code");
    check(DocumentTabBar.accessibleName(editor.openTabs[0]).endsWith(" · Stack + Tall"), "its tooltip names the stack");
  }

  static function run():Void {
    final source =
      materia.project.scene.RepositoryFiles.resolve("app/tests/fixtures/project-variants/materia.project.hxon");
    final sourceText = std.fs.Files.readText(source).unwrap();
    final root = ProjectVariants.parse(sourceText);
    check(root.variants.length == 4, "all fixture variants decode");
    check(root.variants.filter(v -> v.id == "demo")[0].kind == "configuration",
      "variants default to configurations");
    check(ProjectVariants.entrypoint(root, null) == "small", "default variant resolves");
    check(ProjectSourceLoader.executionRequirement(source, "large").entrypoint == "large",
      "loader resolves variant independently of missions");
    rejects(() -> ProjectVariants.selected(root, "unknown"), "unknown variant rejected");
    rejects(() -> ProjectVariants.parse(sourceText.replace('version = 1', 'version = 1 jobs = []')),
      "unknown fields rejected");
    rejects(() -> ProjectVariants.parse(sourceText.replace('kind = "study"', 'kind = "mission"')),
      "runtime mission is not a scene variant kind");
    rejects(() -> ProjectVariants.parse(sourceText.replace('variant "large"', 'variant "small"')),
      "duplicate variants rejected");
    rejects(() -> ProjectVariants.parse(sourceText.replace('defaultVariant = "small"', 'defaultVariant = "missing"')),
      "missing default rejected");
    rejects(() -> ProjectVariants.parse(sourceText.replace('entrypoint = "small"', 'entrypoint = "missing"')),
      "missing entrypoint rejected");
    check(ProjectVariants.entrypoint(ProjectVariants.parse('project "Example" { version = 1 manifest = "haxeon.toml" defaultEntrypoint = "preview" entrypoint "preview" { module = "Preview" function = "preview" } }'),
      null) == "preview",
      "projects without variants remain valid");
    final mill = ProjectVariants.parse('project "Mill" {\n'
      + '  version = 1\n'
      + '  manifest = "haxeon.toml"\n'
      + '  defaultEntrypoint = "small"\n'
      + '  defaultVariant = "small"\n'
      + '  entrypoint "small" { module = "MillProject" function = "small" }\n'
      + '  entrypoint "compact-vmc" { module = "MillProject" function = "large" }\n'
      + '  entrypoint "drill-tap" { module = "DrillTapScene" function = "scene" }\n'
      + '  entrypoint "spindle-drive" { module = "MillMotorStudy" function = "preview" }\n'
      + '  variant "small" { label = "Small" entrypoint = "small" summary = "Small mill" }\n'
      + '  variant "compact-vmc" { label = "Compact VMC" entrypoint = "compact-vmc" summary = "Compact VMC" }\n'
      + '  variant "drill-tap" { label = "Drill-tap VMC" entrypoint = "drill-tap" summary = "Drill-tap VMC" }\n'
      + '  variant "spindle-drive" { label = "Spindle drive study" entrypoint = "spindle-drive" kind = "study" summary = "Study" }\n'
      + '}');
    final millConfigs = mill.variants.filter(v -> v.kind == "configuration");
    check(millConfigs.length == 3 && millConfigs[0].id == "small" && millConfigs[1].id == "compact-vmc"
      && millConfigs[2].id == "drill-tap",
      "mill exposes Small, Compact VMC, and Drill-tap VMC configurations");
    check(!mill.variants.any(v -> v.kind == "demo"), "mill has no demo scene category");
    check(!mill.variants.any(v -> v.id == "enclosed"),
      "enclosed bench mill is outside the Small/VMC chooser");
    final bench = ProjectVariants.parse('project "Bench mill" {\n'
      + '  version = 1\n'
      + '  manifest = "haxeon.toml"\n'
      + '  defaultEntrypoint = "bench"\n'
      + '  defaultVariant = "bench"\n'
      + '  entrypoint "bench" { module = "BenchMillPreview" function = "mill" }\n'
      + '  entrypoint "enclosed" { module = "BenchMillPreview" function = "enclosed" }\n'
      + '  variant "bench" { label = "Open bench mill" entrypoint = "bench" summary = "Open mill" }\n'
      + '  variant "enclosed" { label = "Enclosed cell" entrypoint = "enclosed" summary = "Enclosed mill" }\n'
      + '}');
    final benchVariants = bench.variants;
    check(benchVariants.length == 2 && benchVariants[0].id == "bench" && benchVariants[1].id == "enclosed",
      "bench project owns open and enclosed machines");
    check(ProjectVariants.entrypoint(bench, null) == "bench", "bench project defaults to the bench mill");
    rejects(() -> ProjectVariants.selected(bench, "small"), "bench project cannot select the Small/VMC design");

    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(materia.project.scene.RepositoryFiles.resolve("haxeon/packages/ui/assets/fonts/IBMPlexSans-Regular.ttf"));
    final dir =
      materia.project.scene.RepositoryFiles.resolve("build/project-variants-"
      + std.random.Random.fromEntropy().int(100000000));
    std.fs.Files.createDirectory(dir).unwrap();
    final editor = EditorApp(fonts, dir + "/workspace.json", null, {demo: true});
    final small = MachineArtifacts.sourceLoader().load(source, SkipExtensions, null, null, "small");
    check(small.projectVariant == "small" && small.missions == null,
      "configuration load invents no missions");
    final links:Array<materia.project.SceneSourceMap.SceneNavigation> = [{
      occurrence: "machine",
      label: "Open mold",
      variant: "large",
      target: "missing-target"
    }];
    small.navigation = links;
    editor.session.openGeneratedProject(small, source);
    editor.documentChanged();
    var original = editor.session.document;
    final smallGeometry = editor.scene.records()[0].width;
    final frame = LayoutFrame(800, 600);
    var ui = editor.ui.submit(ContextView(context -> editor.viewportWithControls(context, Text("Scene"), 800)),
      frame);
    check(UiQuery.find(ui, "Configuration") != null && UiQuery.find(ui, "Study") != null
      && UiQuery.find(ui, "Demo") == null,
      "project selector separates configurations and studies without a demo chooser");
    check(UiQuery.find(ui, "Active: small") != null && UiQuery.find(ui, "Variant fixture small") != null,
      "the active variant is named and described");
    check(UiQuery.find(ui, "large: Variant fixture large") == null, "other variants are described on request");
    editor.projectVariants.comparing = true;
    ui = editor.ui.submit(ContextView(context -> editor.viewportWithControls(context, Text("Scene"), 800)),
      frame);
    check(UiQuery.find(ui, "large: Variant fixture large") != null, "other variants are described before loading");
    editor.projectVariants.comparing = false;
    var stops = 0;
    ui = editor.ui.submit(ContextView(_ -> app.chrome.ProjectVariantView.build(editor.projectVariants,
      editor.appearance.theme.tokens, true, () -> stops++)), frame);
    UiQuery.click(editor.ui, UiQuery.require(ui, "Stop to switch variants"));
    check(stops == 1, "a locked list offers Stop");
    check(UiQuery.find(ui, "Mission job") == null, "configuration UI has no mission-job selector");
    final mission = editor.ui.submit(MissionPanel()
      .build(Present.of(editor.missionController as? materia.machine.sim.ui.MissionController),
      editor.appearance.theme.tokens),
      frame);
    check(UiQuery.find(mission, "Configuration") == null, "mission panel does not manage project configurations");
    check(Present.of(editor.missionController as? materia.machine.sim.ui.MissionController).snapshot().mission == null,
      "plain machine does not have a synthetic mission");
    final link = editor.projectVariants.navigation("project:machine");
    if (link == null) throw "Missing generated scene navigation";
    editor.projectVariants.navigate(link);
    final invalidDeadline = std.time.Clock.unixTime() + 180;
    while (editor.projectVariants.isLoading() && std.time.Clock.unixTime() < invalidDeadline) {
      editor.tick();
      std.time.Clock.sleep(0.01);
    }
    final invalid = editor.projectVariants.snapshot();
    check(!invalid.loading && invalid.error != null
      && invalid.error.contains("Linked project occurrence is missing") && editor.session.document == original,
      "A missing linked target preserves the installed machine");
    final attempts = invalid.attempt;
    final failedUi =
      editor.ui.submit(ContextView(context -> editor.viewportWithControls(context, Text("Scene"), 800)),
      frame);
    check(UiQuery.find(failedUi, "Try again") != null, "a failed load offers another attempt");
    check(UiQuery.find(failedUi, "Choose configuration…") == null,
      "an installed configuration leaves no placeholder to choose");
    editor.projectVariants.retry();
    check(editor.projectVariants.isLoading() && editor.projectVariants.snapshot().error == null
      && editor.projectVariants.snapshot().attempt == attempts + 1,
      "trying again repeats the failed load and mounts a new list");
    editor.projectVariants.cancel();
    check(editor.projectVariants.snapshot().selected == "small", "a cancelled load keeps the installed variant");
    links[0].target = "machine";
    editor.session.openGeneratedProject(small, source);
    editor.documentChanged();
    original = editor.session.document;
    editor.projectVariants.navigate(links[0]);
    check(editor.projectVariants.isLoading()
      && editor.session.document == original && editor.session.projectVariant == "small",
      "preparation preserves installed scene and selection");
    final pending = editor.projectVariants.snapshot();
    check(UiQuery.find(editor.submit(frame), "Opening large") != null,
      "variant loading is visible in shared editor chrome without its chooser");
    check(!pending.switchAllowed && pending.status.startsWith("Opening large · "),
      "pending selection reports target and locks chooser");
    final loadingUi =
      editor.ui.submit(ContextView(context -> editor.viewportWithControls(context, Text("Scene"), 800)),
      frame);
    check(UiQuery.find(loadingUi, "Loading project selection") != null && UiQuery.find(loadingUi, "Cancel") != null,
      "chooser shows live progress and cancellation while preparing");
    var deadline = std.time.Clock.unixTime() + 180;
    while (editor.projectVariants.isLoading() && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.01);
    }
    check(!editor.projectVariants.isLoading() && editor.projectVariants.snapshot().error == null,
      "variant installs: " + editor.projectVariants.snapshot().error);
    check(editor.session.projectVariant == "large" && editor.session.document != original,
      "variant installation updates document and selection together");
    check(editor.scene.selectedId == "project:machine",
      "Scene navigation selects its declared target after installation");
    check(editor.scene.records()[0].width != smallGeometry, "switch changes actual geometry");
    final saved = dir + "/selected.materia";
    editor.session.save(saved);
    final record:Null<app.persistence.ProjectSceneRecord> =
      SceneCodec.decodeProject(std.fs.Files.readText(saved).unwrap());
    check(record != null && record.version == 2 && record.variantId == "large",
      "configuration saves its variantId");
    editor.session.newDocument();
    editor.session.open(saved);
    editor.documentChanged();
    check(editor.session.projectVariant == "large",
      "saved configuration regenerates selected geometry");
    final savedRoot = CanonicalJson.parseJsonObject(std.fs.Files.readText(saved).unwrap());
    final savedProject = savedRoot.object("project") ?? throw "Saved workspace has no project record";
    final removedProject = [for (field in savedProject) field];
    removedProject.push(JsonField("jobId", JsonValue.Text("large")));
    final removed = JsonObject.of([for (field in savedRoot)
      field.name == "project" ? JsonField("project", JsonValue.Object(JsonObject.of(removedProject))) : field]);
    rejects(() -> SceneCodec.decodeProjectRoot(removed), "a saved jobId is refused");
    final artifact = MachineArtifacts.runner().exportArtifact(source, SkipExtensions, "large");
    final decoded = SceneArtifact.decodeView(artifact);
    final portable:Null<materia.project.SceneArtifact.SceneArtifactProject> = decoded.project;
    check(portable != null && portable.variant == "large",
      "portable artifact retains variant semantics");
    if (portable == null) throw "Missing portable project metadata";
    final sources = portable.sources;
    final navigation = portable.navigation;
    check(sources != null
      && sources.features[0].id == "fixture-body" && navigation != null && navigation[0].variant == "small",
      "Portable export preserves generated source links and return navigation");
    final artifactPath = dir + "/large.mtrg";
    std.fs.Files.write(artifactPath, artifact).unwrap();
    check(MachineArtifacts.sourceLoader().load(artifactPath, SkipExtensions, null, null,
      "large").projectVariant == "large",
      "artifact reload retains variant");
    rejects(() -> MachineArtifacts.sourceLoader().load(artifactPath, SkipExtensions, null, null, "small"),
      "prebuilt artifact cannot switch source geometry");
    final installed = editor.session.document;
    editor.projectVariants.select("small");
    editor.projectVariants.requestCancel();
    final cancelling = editor.projectVariants.loadingStatus();
    check(cancelling != null && cancelling.cancelling && editor.projectVariants.isLoading(),
      "variant cancel remains visibly pending until completion");
    deadline = std.time.Clock.unixTime() + 180;
    while (editor.projectVariants.isLoading() && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.01);
    }
    check(!editor.projectVariants.isLoading() && editor.projectVariants.snapshot().error == null
      && editor.session.document == installed && editor.session.projectVariant == "large",
      "cancelled variant preserves the installed scene without an error");
    final back = editor.projectVariants.navigation("project:machine");
    if (back == null) throw "Missing return navigation";
    editor.projectVariants.navigate(back);
    deadline = std.time.Clock.unixTime() + 180;
    while (editor.projectVariants.isLoading() && std.time.Clock.unixTime() < deadline) {
      editor.tick();
      std.time.Clock.sleep(0.01);
    }
    check(editor.session.projectVariant == "small" && editor.scene.selectedId == "project:machine",
      "Return navigation restores the source variant and casting selection");
    editor.session.openGeneratedProject(MachineArtifacts.sourceLoader().load(artifactPath, SkipExtensions),
      artifactPath);
    editor.documentChanged();
    check(editor.projectVariants.navigation("project:machine") == null,
      "A standalone artifact offers no unavailable source-variant action");
    documentVariant(editor, dir);
    editor.dispose();
    fonts.dispose();
  }
}
