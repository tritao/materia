package tests;

import app.EditorApp;
import app.core.testing.UiQuery;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.bim.ui.ArchitectureSession;
import materia.cad.ui.SceneCadAdapter;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import std.expression.Units;
import std.fs.Files;
import std.fs.TempDir;

class DesignProjectTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function refused(session:app.project.ProjectDocumentSession, ?destination:String):Bool {
    try session.save(destination) catch (_:Exception) return true;
    return false;
  }

  /** `session` has one unsaved edit of the design in `path`. Only Save As can write once the file changes on disk. */
  static function externalEdit(session:app.project.ProjectDocumentSession, path:String, copy:String):Void {
    final saved = Files.readText(path).unwrap();
    final external = saved + "\n// external note\n";
    Files.writeText(path, external).unwrap();
    check(refused(session) && refused(session, path) && session.isDirty() && session.document.canUndo
      && Files.readText(path).unwrap() == external, "Save overwrote an external comment in " + path);
    final dir = path.splitOnceLast("/");
    final alias = (dir == null ? "" : dir.before + "/") + "./" + std.fs.Path.of(path).name();
    check(refused(session, alias) && Files.readText(path).unwrap() == external, "Save As bypassed the conflict");
    final reloaded = app.project.ProjectDocumentSession(false);
    defer reloaded.dispose();
    reloaded.restoreLiveState(session.liveState());
    check(reloaded.isDirty() && refused(reloaded) && Files.readText(path).unwrap() == external,
      "Live reload forgot the text of " + path);
    Files.delete(path).unwrap();
    check(refused(session) && refused(session, alias) && session.isDirty() && Files.readText(path).isErr(),
      "Save restored a deleted " + path);
    Files.writeText(path, external).unwrap();
    session.save(copy);
    check(!session.isDirty() && session.path == copy && Files.readText(copy).unwrap() != saved
      && Files.readText(path).unwrap() == external, "Save As could not recover " + path);
    session.save();
    check(session.document.undo() && session.isDirty(), "A conflict lost the undo history of " + path);
    session.save();
    check(!session.isDirty(), "The copy did not become the saved file");
  }

  static function externalEdits():Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final base = directory + "/lug.part.hxon";
    Files.writeText(base, Embed.text("../../../../cad/examples/lug.part.hxon")).unwrap();
    final session = app.project.ProjectDocumentSession(false);
    defer session.dispose();
    function amount(target:app.project.ProjectDocumentSession, id:String, field:String, mm:Float):Void {
      final part = SceneCadAdapter.of(target.scene).part ?? throw Exception("Missing part");
      check(part.edit(id, field, Units.lengthMm(mm), part.revision).unwrap(), "Part edit refused");
    }
    session.open(base);
    amount(session, "b1", "amount", 24);
    externalEdit(session, base, directory + "/copy.part.hxon");

    session.newBuilding("Empty");
    final house = directory + "/house.hxon";
    session.save(house);
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY) ?? throw Exception("Missing building");
    editing.input(editing.accepted + "\n// edited here\n");
    editing.submit();
    check(session.isDirty() && editing.draft == editing.accepted, "Building edit refused");
    externalEdit(session, house, directory + "/house-copy.hxon");

    // In a folder of its own, as an assembly reads every part beside it.
    final cell = directory + "/cell";
    Files.createDirectory(cell).unwrap();
    final motor = cell + "/motor.assembly.hxon";
    Files.writeText(motor, Embed.text("../../../templates/motor.assembly.hxon")).unwrap();
    session.open(motor);
    final assembly = session.extensions.get(BlueprintAssemblySession.DOC_KEY) ?? throw Exception("Missing assembly");
    check(assembly.setPose("c1", 25, 0, 0).unwrap() && session.isDirty(), "Assembly edit refused");
    externalEdit(session, motor, cell + "/motor-copy.assembly.hxon");

    // Putting an overridden value back to what the base held drops the override, so the base must still hold it.
    final wide = directory + "/wide.part.hxon";
    Files.writeText(wide, 'variant "Wide" { base = "lug.part.hxon" set "42" { length = 9mm } }').unwrap();
    session.open(base);
    final field = (SceneCadAdapter.of(session.scene).part ?? throw Exception("Missing base")).current.source;
    check(field.contains("length = 8mm"), "Unexpected base length");
    final open = app.project.ProjectDocumentSession(false);
    defer open.dispose();
    open.open(wide);
    amount(session, "42", "length", 10);
    session.save();
    final before = Files.readText(wide).unwrap();
    final changed = Files.readText(base).unwrap();
    amount(open, "42", "length", 8);
    check(refused(open) && refused(open, directory + "/other.part.hxon") && open.isDirty() && open.document.canUndo
      && Files.readText(directory + "/other.part.hxon").isErr() && Files.readText(wide).unwrap() == before
      && Files.readText(base).unwrap() == changed, "A stale base dropped an override");
    open.open(wide);
    amount(open, "42", "length", 11);
    externalEdit(open, wide, directory + "/other.part.hxon");
  }

  public static function run():Void {
    externalEdits();
    examples();
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/sample.project.hxon";
    final source = Embed.text("../../../../examples.project.hxon")
      .replace("aec/arch/examples/house.hxon", "house.hxon")
      .replace("machines/xyz-stage/xyz-stage.assembly.hxon", "motor.assembly.hxon")
      .replace("cad/examples/lug.part.hxon", "lug.part.hxon");
    Files.writeText(manifest, source).unwrap();
    Files.writeText(directory + "/house.hxon", Embed.text("../../../../aec/arch/examples/house.hxon")).unwrap();
    Files.writeText(directory + "/motor.assembly.hxon", Embed.text("../../../templates/motor.assembly.hxon")).unwrap();
    final lug = Embed.text("../../../../cad/examples/lug.part.hxon");
    final partPath = directory + "/lug.part.hxon";
    Files.writeText(partPath, lug).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = EditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final frame = LayoutFrame(1320, 900);
    editor.documents.requestOpenPath(manifest);
    check(!editor.documents.blocked(), "Document project requested generator approval or failed to open");
    final building = editor.session;
    final project = building.designProject ?? throw Exception("Missing project");
    final editing = building.extensions.get(ArchitectureSession.DOC_KEY) ?? throw Exception("Wrong root");
    check(building.path == directory + "/house.hxon" && editor.workspace.isOpen("design-documents"), "Missing browser");
    editor.submit(frame);
    editing.input("Building {");
    editor.openProjectLink(project, project.links[1]);
    editor.submit(frame);
    check(editor.session.extensions.get(BlueprintAssemblySession.DOC_KEY) != null && editor.openTabs.length == 2,
      "Assembly was not opened");
    final assembly = editor.session;
    Files.writeText(partPath, 'part "Broken" {').unwrap();
    editor.openProjectLink(project, project.links[2]);
    check(editor.documents.error != null && editor.session == assembly && editor.openTabs.length == 2,
      "A broken part replaced a working tab");
    editor.documents.dismissError();
    Files.writeText(partPath, lug).unwrap();
    editor.openProjectLink(project, project.links[2]);
    editor.submit(frame);
    check(SceneCadAdapter.of(editor.session.scene).part != null && editor.session.path == partPath,
      "Part was not opened");
    browserRows(project, editor);
    editor.editProject(project, project.links[2], SetStartup(project.links[2].id));
    editor.submit(frame);
    check(project.rootId == "c1" && assembly.designProject?.rootId == "c1"
      && Files.readText(manifest).unwrap() == source.replace('root = #a1', 'root = #c1'), "Startup edit failed");
    editor.openPathInNewTab(manifest);
    check(editor.session.path == partPath && editor.openTabs.length == 3, "Startup part was not reused");
    final refreshed = editor.session.designProject ?? throw Exception("Missing refreshed project");
    editor.openProjectLink(refreshed, refreshed.links[0]);
    editor.editProject(refreshed, refreshed.links[0], SetStartup(refreshed.links[0].id));
    editor.submit(frame);
    check(editor.session == building && editing.draft == "Building {" && building.isDirty(), "Draft was replaced");
    editor.openPathInNewTab(manifest);
    check(editor.session == building && editor.openTabs.length == 3, "Duplicate project root tab");
    editor.closeTab(2);
    final current = building.designProject ?? throw Exception("Missing reopened project");
    editor.openProjectLink(current, current.links[1]);
    Files.writeText(manifest, source.replace("Pivot lug", "New label")).unwrap();
    editor.editProject(current, current.links[1], SetStartup(current.links[1].id));
    check(editor.documents.error?.contains("manifest changed") == true && current.rootId == "a1",
      "External edit was overwritten");
    editor.documents.dismissError();
    editor.openProjectLink(current, current.links[2]);
    check(editor.documents.error?.contains("manifest changed") == true && editor.openTabs.length == 2,
      "Changed project was silently used");
    editor.documents.dismissError();
    editor.openPathInNewTab(manifest);
    final reloaded = editor.session.designProject ?? throw Exception("Missing reloaded project");
    check(reloaded.links[2].label == "New label" && editing.draft == "Building {",
      "Refresh discarded the active document");
    check(assembly.designProject == editor.session.designProject, "Inactive tab kept stale links");
    check(reloaded.relativeSource(partPath) == "lug.part.hxon"
      && reloaded.relativeSource(directory + "-other/lug.part.hxon") == null, "Incorrect chooser boundary");
    editor.editProject(reloaded, reloaded.links[0], RenameLink("a1", "New building"));
    check(reloaded.links[0].label == "New building" && reloaded.links[0].id == "a1", "Rename changed identity");
    editor.openProjectLink(reloaded, reloaded.links[1]);
    editor.editProject(reloaded, reloaded.links[1], RemoveLink("b1"));
    check(editor.session == assembly && assembly.designProject == null
      && assembly.extensions.get(BlueprintAssemblySession.DOC_KEY) != null
      && reloaded.links.length == 2, "Unlink discarded the open assembly");
    editor.switchTab(0);
    editor.editProject(reloaded, reloaded.links[0], AddLink("Motor", "motor.assembly.hxon"));
    check(reloaded.links.length == 3 && reloaded.links[2].label == "Motor", "Relink failed");
    editor.openProjectLink(reloaded, reloaded.links[2]);
    check(editor.session == assembly && assembly.designProject == reloaded && editor.openTabs.length == 2,
      "Relink duplicated the assembly");
    editor.switchTab(0);
    check(editing.draft == "Building {", "Link edits discarded an unsaved draft");
    editor.openNewTab();
    check(!editor.workspace.isOpen("design-documents"), "Unrelated tab inherited the project");
    editor.switchTab(0);
    check(editor.workspace.isOpen("design-documents"), "Tab did not restore the browser");
    final startup = reloaded.rootId;
    final originalCount = reloaded.links.length;
    final tabCount = editor.openTabs.length;
    for (kind in [materia.project.authoring.ProjectModel.DocumentKind.Building, Assembly, Part]) {
      final label = "Linked " + kind;
      final command = app.persistence.DesignProject.newDocument(kind, label);
      editor.editProject(reloaded, reloaded.links[0], command);
      editor.submit(frame);
      final active = editor.session;
      final added = reloaded.links[reloaded.links.length - 1];
      check(active.designProject == reloaded && added.kind == kind && added.label == label
        && active.path == reloaded.location(added) && reloaded.rootId == startup, "Wrong linked design " + label);
      editor.editProject(reloaded, added, command);
      check(editor.documents.error != null && editor.session == active, "Duplicate changed active tab");
      editor.documents.dismissError();
      editor.switchTab(0);
    }
    final saved = app.persistence.DesignProject.inspect(manifest) ?? throw Exception("Missing expanded project");
    check(saved.item.link.id == startup && saved.project.links.length == originalCount + 3
      && editor.openTabs.length == tabCount + 3 && editing.draft == "Building {", "Linked document persistence");
    final destination = directory + "/Workshop";
    editor.showStartPage();
    editor.createProject(destination, Existing(partPath));
    final created = editor.session.designProject ?? throw Exception("Missing created project");
    check(created.name == "Workshop" && created.path == destination + ".project.hxon"
      && created.links[0].label == "lug" && created.links[0].source == "lug.part.hxon"
      && editor.session.path == partPath && !editor.workspace.isOpen("start"), "Wrong new project");
    editor.createProject(created.path, Existing(directory + "/house.hxon"));
    check(editor.documents.error != null && editor.session.designProject == created, "Overwrote a project");
    editor.documents.dismissError();
    for (kind in [materia.project.authoring.ProjectModel.DocumentKind.Building, Assembly, Part]) {
      final title = "Starter " + kind;
      final target = directory + "/" + title + ".project.hxon";
      editor.createProject(target, Template(kind));
      editor.submit(frame);
      final starter = editor.session.designProject ?? throw Exception("Missing template " + title);
      check(starter.path == target && starter.links[0].kind == kind && !editor.documents.blocked(),
        "Failed to open " + title + " " + editor.documents.error);
      check(switch kind {
        case Building: editor.session.extensions.get(ArchitectureSession.DOC_KEY) != null;
        case Assembly: editor.session.extensions.get(BlueprintAssemblySession.DOC_KEY) != null;
        case Part: SceneCadAdapter.of(editor.session.scene).part != null;
      }, "Wrong editor for " + title);
      final reopened = app.persistence.DesignProject.inspect(target) ?? throw Exception("Missing startup design");
      check(reopened.item.link.id == starter.rootId
        && reopened.project.location(reopened.item.link) == editor.session.path,
        "Template did not reopen");
    }
    check(editing.draft == "Building {" && building.isDirty(), "New project discarded unsaved edits");
  }

  /** Every design the repository's example project links opens from where the example is kept. */
  static function examples():Void {
    final manifest = TestPaths.of("examples.project.hxon");
    final project = (app.persistence.DesignProject.inspect(manifest) ?? throw Exception("Missing examples")).project;
    for (link in project.links) {
      final session = app.project.ProjectDocumentSession(false);
      defer session.dispose();
      session.openLinked(project.read(link.id));
      check(session.path == project.location(link) && !session.isDirty(), "Example did not open: " + link.label);
      final assembly = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
      check((link.kind == Assembly) == (assembly != null), "Wrong editor for " + link.label);
      if (assembly != null) check(assembly.evaluated()?.hasErrors() == false, "Example has errors: " + link.label);
    }
  }

  /** The browser's rows with the unsaved building and the assembly open behind the current part. */
  static function browserRows(project:app.persistence.DesignProject, editor:EditorApp):Void {
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final ui = haxeon.ui.core.UiContext(null, fonts);
    defer ui.dispose();
    final chosen:Array<String> = [];
    function row(simulating:Bool, label:String):haxeon.ui.core.RenderNode
      return UiQuery.require(ui.submit(app.chrome.ProjectBrowserPanel.documents(project, editor.session.path,
        link -> chosen.push(link.id), link -> haxeon.ui.widgets.text.Text("Edit " + link.label),
        haxeon.ui.theme.Theme.light().tokens, editor.openTabs, simulating),
        LayoutFrame(320, 600)), label, AccessibilityRole.Button);
    final building = project.links[0].label + " (startup) (unsaved)";
    final assembly = project.links[1].label + " (open)";
    final part = project.links[2].label;
    check(UiQuery.find(row(false, building).parent ?? row(false, building), building) != null, "Missing unsaved row");
    UiQuery.click(ui, row(false, assembly));
    check(chosen.length == 1 && chosen[0] == project.links[1].id, "A row did not open its document");
    check(!row(true, building).enabled && !row(true, assembly).enabled && row(true, part).enabled,
      "A simulation does not lock the other documents");
    UiQuery.click(ui, row(true, assembly));
    check(chosen.length == 1, "A locked row opened its document");
  }
}
