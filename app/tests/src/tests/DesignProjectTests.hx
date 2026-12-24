package tests;

import app.Main.ReferenceEditorApp;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import std.fs.Files;
import std.fs.TempDir;

class DesignProjectTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  public static function run():Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/sample.project.hxon";
    final source = Embed.text("../../../../examples.project.hxon")
      .replace("aec/archkit/examples/house.hxon", "house.hxon")
      .replace("manufacturing/machinekit/tests/authoring/motor-mount.hxon", "motor.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon");
    Files.writeText(manifest, source).unwrap();
    Files.writeText(directory + "/house.hxon", Embed.text("../../../../aec/archkit/examples/house.hxon")).unwrap();
    Files.writeText(directory + "/motor.hxon",
      Embed.text("../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxon")).unwrap();
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    final partPath = directory + "/lug.part.hxon";
    Files.writeText(partPath, lug).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = new ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final frame = new LayoutFrame(1320, 900);
    editor.documents.requestOpenPath(manifest);
    check(!editor.documents.blocked(), "Document project requested generator approval or failed to open");
    final building = editor.session;
    final project = building.designProject ?? throw new Exception("Missing project");
    final editing = building.architecture ?? throw new Exception("Wrong root");
    check(building.path == directory + "/house.hxon" && editor.workspace.isOpen("design-documents"), "Missing browser");
    editor.submit(frame);
    editing.input("Building {");
    editor.openProjectLink(project, project.links[1]);
    editor.submit(frame);
    check(editor.session.mechanical != null && editor.openTabs.length == 2, "Assembly was not opened");
    final assembly = editor.session;
    Files.writeText(partPath, 'part "Broken" {').unwrap();
    editor.openProjectLink(project, project.links[2]);
    check(editor.documents.error != null && editor.session == assembly && editor.openTabs.length == 2,
      "A broken part replaced a working tab");
    editor.documents.dismissError();
    Files.writeText(partPath, lug).unwrap();
    editor.openProjectLink(project, project.links[2]);
    editor.submit(frame);
    check(editor.session.scene.part != null && editor.session.path == partPath, "Part was not opened");
    browserRows(project, editor);
    editor.editProject(project, project.links[2], SetStartup(project.links[2].id));
    editor.submit(frame);
    check(project.rootId == "c1" && assembly.designProject?.rootId == "c1"
      && Files.readText(manifest).unwrap() == source.replace('root = "a1"', 'root = "c1"'), "Startup edit failed");
    editor.openPathInNewTab(manifest);
    check(editor.session.path == partPath && editor.openTabs.length == 3, "Startup part was not reused");
    final refreshed = editor.session.designProject ?? throw new Exception("Missing refreshed project");
    editor.openProjectLink(refreshed, refreshed.links[0]);
    editor.editProject(refreshed, refreshed.links[0], SetStartup(refreshed.links[0].id));
    editor.submit(frame);
    check(editor.session == building && editing.draft == "Building {" && building.isDirty(), "Draft was replaced");
    editor.openPathInNewTab(manifest);
    check(editor.session == building && editor.openTabs.length == 3, "Duplicate project root tab");
    editor.closeTab(2);
    final current = building.designProject ?? throw new Exception("Missing reopened project");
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
    final reloaded = editor.session.designProject ?? throw new Exception("Missing reloaded project");
    check(reloaded.links[2].label == "New label" && editing.draft == "Building {",
      "Refresh discarded the active document");
    check(assembly.designProject == editor.session.designProject, "Inactive tab kept stale links");
    check(reloaded.relativeSource(partPath) == "lug.part.hxon"
      && reloaded.relativeSource(directory + "-other/lug.part.hxon") == null, "Incorrect chooser boundary");
    editor.editProject(reloaded, reloaded.links[0], RenameLink("a1", "New building"));
    check(reloaded.links[0].label == "New building" && reloaded.links[0].id == "a1", "Rename changed identity");
    editor.openProjectLink(reloaded, reloaded.links[1]);
    editor.editProject(reloaded, reloaded.links[1], RemoveLink("b1"));
    check(editor.session == assembly && assembly.designProject == null && assembly.mechanical != null
      && reloaded.links.length == 2, "Unlink discarded the open assembly");
    editor.switchTab(0);
    editor.editProject(reloaded, reloaded.links[0], AddLink("Motor", "motor.hxon"));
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
    for (kind in [projectkit.authoring.ProjectModel.DocumentKind.Building, Assembly, Part]) {
      final label = "Linked " + kind;
      final command = app.DesignProject.newDocument(kind, label);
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
    final saved = app.DesignProject.inspect(manifest) ?? throw new Exception("Missing expanded project");
    check(saved.item.link.id == startup && saved.project.links.length == originalCount + 3
      && editor.openTabs.length == tabCount + 3 && editing.draft == "Building {", "Linked document persistence");
    final destination = directory + "/Workshop";
    editor.showStartPage();
    editor.createProject(destination, Existing(partPath));
    final created = editor.session.designProject ?? throw new Exception("Missing created project");
    check(created.name == "Workshop" && created.path == destination + ".project.hxon"
      && created.links[0].label == "lug" && created.links[0].source == "lug.part.hxon"
      && editor.session.path == partPath && !editor.workspace.isOpen("start"), "Wrong new project");
    editor.createProject(created.path, Existing(directory + "/house.hxon"));
    check(editor.documents.error != null && editor.session.designProject == created, "Overwrote a project");
    editor.documents.dismissError();
    for (kind in [projectkit.authoring.ProjectModel.DocumentKind.Building, Assembly, Part]) {
      final title = "Starter " + kind;
      final target = directory + "/" + title + ".project.hxon";
      editor.createProject(target, Template(kind));
      editor.submit(frame);
      final starter = editor.session.designProject ?? throw new Exception("Missing template " + title);
      check(starter.path == target && starter.links[0].kind == kind && !editor.documents.blocked(),
        "Failed to open " + title + " " + editor.documents.error);
      check(switch kind {
        case Building: editor.session.architecture != null;
        case Assembly: editor.session.mechanical != null;
        case Part: editor.session.scene.part != null;
      }, "Wrong editor for " + title);
      final reopened = app.DesignProject.inspect(target) ?? throw new Exception("Missing startup design");
      check(reopened.item.link.id == starter.rootId
        && reopened.project.location(reopened.item.link) == editor.session.path,
        "Template did not reopen");
    }
    check(editing.draft == "Building {" && building.isDirty(), "New project discarded unsaved edits");
  }

  /** The browser's rows with the unsaved building and the assembly open behind the current part. */
  static function browserRows(project:app.DesignProject, editor:ReferenceEditorApp):Void {
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final ui = new haxeon.ui.core.UiContext(null, fonts);
    defer ui.dispose();
    final chosen:Array<String> = [];
    function row(simulating:Bool, label:String):haxeon.ui.core.RenderNode
      return UiQuery.require(ui.submit(app.editor.ProjectBrowserPanel.documents(project, editor.session.path,
        link -> chosen.push(link.id), link -> new haxeon.ui.widgets.text.Text("Edit " + link.label),
        haxeon.ui.theme.Theme.light().tokens, editor.openTabs, simulating),
        new LayoutFrame(320, 600)), label, AccessibilityRole.Button);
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
