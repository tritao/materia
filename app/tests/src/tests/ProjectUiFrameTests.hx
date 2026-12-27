package tests;

import app.Main.ReferenceEditorApp;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;

/** Project extension state is prepared by the owner, before tracked Inspector builds. */
@:access(app.Main.ReferenceEditorApp) @:access(app.project.ProjectDocumentSession)
class ProjectUiFrameTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  public static function run():Void {
    final directory = "build/project-ui-frame-tests";
    std.fs.Files.createDirectory(directory).unwrap();
    final manifest = std.fs.Files.canonical(directory).unwrap().toString() + "/materia.project.hxon";
    final plainSource =
      'project "Example" { version = 1 manifest = "haxeon.toml" defaultEntrypoint = "preview" entrypoint "preview" { module = "Preview" function = "preview" } }';
    std.fs.Files.writeText(manifest, plainSource.replace('version = 1',
      'version = 1 uiExtension { kind = "unsupported" protocol = "materia.project-ui.v1" command = "ui-extension" manifest = "haxeon.toml" }'))
      .unwrap();
    final fonts = FontCollection.create();
    fonts.add(TestPaths.font());
    final editor = ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer {
      editor.dispose();
      fonts.dispose();
    }
    editor.workspace.close("start");
    editor.workspace.activate("inspector");
    final frame = LayoutFrame(1320, 900);
    editor.submit(frame);
    // No geometry generation is needed: even assigning the null extension in the old
    // lazy panel builder failed the Observable write guard inside its tracked scope.
    editor.session.projectReference = manifest;
    editor.submit(frame);
    check(editor.projectUiReference == manifest, "project extension reference is prepared before building");
    check(editor.projectUiError == "Unsupported project UI extension", "extension errors become panel state");
    editor.submit(frame);

    final plain = std.fs.Files.canonical(directory).unwrap().toString() + "/plain.project.hxon";
    std.fs.Files.writeText(plain, plainSource).unwrap();
    editor.session.projectReference = plain;
    editor.submit(frame);
    check(editor.projectUiError == null && editor.projectUiExtension == null,
      "replacement clears extension error state");
    editor.session.projectReference = null;
    editor.submit(frame);
    check(editor.projectUiReference == null, "closing the project clears its prepared extension reference");
    println("Project UI frame preparation tests passed");
  }
}
