package tests;

import app.Main.ReferenceEditorApp;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import std.fs.Files;

class DesignHostTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  public static function run():Void {
    final directory = "build/design-host-tests";
    Files.createDirectory(directory).unwrap();
    RecipeSceneSmoke.run(directory + "/assembly.hxd");
    final path = directory + "/building.hxd";
    final source = Embed.text("../../../../aec/archkit/examples/house.hxd");
    Files.writeText(path, source).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(cast TestPaths.font());
    final editor = new ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final session = editor.session;
    final manifest = directory + "/materia.project.hxd";
    final generatorSource =
      'project "Example" { version = 1 manifest = "haxeon.toml" defaultEntrypoint = "preview" entrypoint "preview" { module = "Preview" function = "preview" } }';
    Files.writeText(manifest, generatorSource).unwrap();
    editor.documents.requestOpenPath(manifest);
    check(editor.documents.needsTrustConfirmation(), "Missing manifest confirmation");
    Files.writeText(manifest, generatorSource.replace("Preview", "Changed")).unwrap();
    editor.documents.resolveTrust(true);
    check(editor.documents.error?.contains("manifest changed") == true, "Changed manifest passed approval");
    editor.documents.dismissError();
    session.open(path);
    editor.documentChanged();
    final frame = new LayoutFrame(1320, 900);
    editor.submit(frame);
    final editing = session.architecture ?? throw new Exception("Missing building session");
    check(editor.workspace.isOpen("floor-plan"), "Missing plan panel");
    editor.workspace.activate("hxd-source");
    editor.submit(frame);
    final index = new app.HxdCodeIndex("// café\n" + source);
    final root = index.definition("1") ?? throw new Exception("Missing indexed building");
    check(root.header.start == 8, "Navigation lost Unicode offsets");
    final before = editing.accepted;
    editing.input(before.replace("Riverside", "Hillside"));
    editing.submit();
    check(session.isDirty() && editing.accepted.contains("Hillside"), "Building edit failed");
    session.document.undo();
    check(editing.accepted == before, "Building undo failed");
    session.document.redo();
    session.save();
    final saved = Files.readText(path).unwrap();
    check(saved.contains("Hillside") && !session.isDirty(), "Building save failed");
    editing.input("Building {");
    var refused = false;
    try session.save() catch (_:Exception) refused = true;
    check(refused && Files.readText(path).unwrap() == saved, "Invalid draft overwrote the file");
    editor.openNewTab();
    editor.submit(frame);
    check(editor.session != session && editor.session.architecture == null, "New tab reused building");
    final reloaded = new ReferenceEditorApp(fonts, directory + "/reload.json");
    defer reloaded.dispose();
    reloaded.restoreLiveState(editor.liveState());
    check(reloaded.openTabs.length == 2 && reloaded.activeTabIndex == 1, "Reload lost inactive tabs");
    reloaded.switchTab(0);
    check(reloaded.session.architecture?.draft == "Building {" && reloaded.session.isDirty(), "Reload lost draft");
    editor.closeTab(0);
    check(editor.documents.blocked(), "Closing dirty tab bypassed confirmation");
    editor.documents.resolve("cancel");
    editor.submit(frame);
    check(editor.session == session && editing.draft == "Building {", "Cancel lost the draft");
    editor.closeTab(0);
    editor.documents.resolve("discard");
    check(editor.openTabs.length == 1 && editor.session != session, "Discard closed wrong tab");
  }
}
