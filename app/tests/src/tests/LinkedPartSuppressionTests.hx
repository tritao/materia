package tests;

import app.Main.ReferenceEditorApp;
import app.editor.cad.AssemblyLinkInspector;
import haxeon.ui.LayoutFrame;
import std.fs.Files;
import std.fs.TempDir;

class LinkedPartSuppressionTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  /** Keep a replacement across suppression and restore, without changing either part document. */
  static function options():Void {
    final session = new app.project.ProjectDocumentSession();
    defer session.dispose();
    session.openLinked(app.project.DesignProject.inspect(TestPaths.of("lug-options.project.hxon"))
      ?? throw new Exception("Missing options project"));
    final project = session.mechanical ?? throw new Exception("Missing options assembly");
    final initial = project.current.source;
    check(session.scene.items().length == 2 && project.current.assembly?.partQuantity("b1") == 1,
      "Optional part counted at open");
    final volume = project.current.volume("c2");
    check(app.blueprint.SubassemblyEdit.retarget(session, project, initial, "c2", "b1").unwrap()
      && project.current.volume("c2") > volume && project.current.assembly?.partQuantity("b1") == 2,
      "Replacement did not change the drilled lug");
    for (state in [true, false]) {
      final base = project.current.source;
      check(project.apply(base, machinekit.authoring.LinkedPartSuppression.set(base, "c2", state)).unwrap()
        && project.current.assembly?.partQuantity("b1") == (state ? 1 : 2), "Lost replacement on suppression toggle");
    }
    check(session.document.undo() && session.document.undo() && session.document.undo()
      && project.current.source == initial && !session.isDirty(), "Failed to undo the three independent edits");
  }

  public static function run():Void {
    options();
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/pair.project.hxon";
    final path = directory + "/pair.hxon";
    final source = Embed.text("../../../examples/lug-pair.assembly.hxon").replace("x = 50mm", "x = 25mm * 2");
    Files.writeText(manifest, Embed.text("../../../../linked-parts.project.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    Files.writeText(path, source).unwrap();
    Files.writeText(directory + "/lug.part.hxon",
      Embed.text("../../../../core/cadkit/examples/lug.part.hxon")).unwrap();

    final editor = new ReferenceEditorApp(TestPaths.hostFonts(), directory + "/workspace.json");
    defer editor.dispose();
    final frame = new LayoutFrame(1320, 1400);
    editor.documents.requestOpenPath(manifest);
    final session = editor.session;
    final project = session.mechanical ?? throw new Exception("Could not open pair");
    final row = AssemblyLinkInspector.SUPPRESSED + "c2";
    function click(label:String):Void {
      editor.submit(frame);
      UiQuery.click(editor.ui, UiQuery.require(editor.submit(frame), label));
      editor.submit(frame);
    }
    function checkPair(active:Bool):Void {
      final count = active ? 2 : 1;
      check(session.scene.items().length == count && (session.scene.object("recipe:c2") != null) == active
        && project.current.assembly?.partQuantity("b1") == count, "Scene and quantities disagree");
      check(editor.treeModel.isGroup(row) != active, "Suppressed hierarchy entry out of sync");
    }

    session.scene.select("recipe:c2");
    click("Suppress part");
    checkPair(false);
    check(editor.treeModel.selectionKey() == row && Files.readText(path).unwrap() == source,
      "Suppression lost selection or wrote before Save");
    final suppressed = project.current.source.document.source;
    check(suppressed.contains("x = 25mm * 2") && suppressed.contains("// Both occurrences"),
      "Lost authored placement or comment");
    check(session.document.undo() && !session.isDirty() && project.current.source.document.source == source,
      "Suppression undo");
    checkPair(true);
    check(session.document.redo(), "Suppression redo");
    checkPair(false);
    session.save();

    final reopened = new app.project.ProjectDocumentSession();
    defer reopened.dispose();
    reopened.openLinked(app.project.DesignProject.inspect(manifest) ?? throw new Exception("Missing project"));
    check(reopened.scene.items().length == 1 && (reopened.mechanical
      ?? throw new Exception("Missing reopened project")).current.source.document.source == suppressed,
      "Saved suppression lost on reopen");

    editor.treeModel.selectKey(row);
    click("Restore part");
    checkPair(true);
    check(session.scene.selectedId == "recipe:c2" && session.document.undo() && !session.isDirty(),
      "Restore must select the part and undo in one step");
    checkPair(false);
  }
}
