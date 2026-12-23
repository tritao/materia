package tests;

import app.Main.ReferenceEditorApp;
import app.Present;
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
    final manifest = directory + "/sample.project.hxd";
    final source = Embed.text("../../../../examples.project.hxd")
      .replace("aec/archkit/examples/house.hxd", "house.hxd")
      .replace("manufacturing/machinekit/tests/authoring/motor-mount.hxd", "motor.hxd")
      .replace("core/cadkit/examples/lug.part.hxd", "lug.part.hxd");
    Files.writeText(manifest, source).unwrap();
    Files.writeText(directory + "/house.hxd", Embed.text("../../../../aec/archkit/examples/house.hxd")).unwrap();
    Files.writeText(directory + "/motor.hxd",
      Embed.text("../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxd")).unwrap();
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxd");
    final partPath = directory + "/lug.part.hxd";
    Files.writeText(partPath, lug).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(cast TestPaths.font());
    final editor = new ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final frame = new LayoutFrame(1320, 900);
    editor.documents.requestOpenPath(manifest);
    check(!editor.documents.blocked(), "Document project requested generator approval or failed to open");
    final building = editor.session;
    final project = building.designProject ?? throw new Exception("Missing project");
    final editing = building.architecture ?? throw new Exception("Wrong root");
    check(building.path == directory + "/house.hxd" && editor.workspace.isOpen("design-documents"), "Missing browser");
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
    editor.openProjectLink(project, project.links[0]);
    editor.submit(frame);
    check(editor.session == building && editing.draft == "Building {" && building.isDirty(), "Draft was replaced");
    editor.openPathInNewTab(manifest);
    check(editor.session == building && editor.openTabs.length == 3, "Duplicate project root tab");
    editor.closeTab(2);
    Files.writeText(manifest, source.replace("Pivot lug", "New label")).unwrap();
    editor.openProjectLink(project, project.links[2]);
    check(editor.documents.error?.contains("manifest changed") == true && editor.openTabs.length == 2,
      "Changed project was silently used");
    editor.documents.dismissError();
    editor.openPathInNewTab(manifest);
    check(Present.of(editor.session.designProject?.links)[2].label == "New label" && editing.draft == "Building {",
      "Refresh discarded the active document");
    check(assembly.designProject == editor.session.designProject, "Inactive tab kept stale links");
    editor.openNewTab();
    check(!editor.workspace.isOpen("design-documents"), "Unrelated tab inherited the project");
    editor.switchTab(0);
    check(editor.workspace.isOpen("design-documents"), "Tab did not restore the browser");
  }

  /** The browser's rows with the unsaved building and the assembly open behind the current part. */
  static function browserRows(project:app.DesignProject, editor:ReferenceEditorApp):Void {
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(cast TestPaths.font());
    final ui = new haxeon.ui.core.UiContext(null, fonts);
    defer ui.dispose();
    final chosen:Array<String> = [];
    function row(simulating:Bool, label:String):haxeon.ui.core.RenderNode
      return UiQuery.require(ui.submit(app.editor.ProjectBrowserPanel.documents(project, editor.session.path,
        link -> chosen.push(link.id), haxeon.ui.theme.Theme.light().tokens, editor.openTabs, simulating),
        new LayoutFrame(320, 600)), label, AccessibilityRole.Button);
    final building = project.links[0].label + " (unsaved)";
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
