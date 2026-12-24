package tests;

import app.Main.ReferenceEditorApp;
import app.ProjectDocumentSession;
import app.SubassemblyEdit;
import app.editor.SubassemblyInspector;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import machinekit.authoring.LinkedAssemblyEdit;
import std.fs.Files;
import std.fs.TempDir;

class SubassemblyEditorTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-5,
    message + ": " + a + " != " + b);

  static function refused<T>(result:Result<T, String>, reason:String):Void {
    switch result {
      case Ok(_): throw new Exception("Accepted: " + reason);
      case Err(message): check(message.contains(reason), 'Expected "$reason" in: $message');
    }
  }

  static function declaration(id:String, kind:String, source:String):String
    return '\n  document "Doc $id" #$id {\n    kind = "$kind"\n    source = "$source"\n  }';

  static function single(part:String):String
    return 'assembly "Single" {\n  version = 1\n  linkedPart "Only" #c1 { document = "$part" }\n}\n';

  /** The nested-parts example plus assemblies that its root does not load. */
  static function write(directory:String, rows:String, lug:String):String {
    final manifest = directory + "/nested.project.hxon";
    final links = declaration("d1", "assembly", "single.hxon") + declaration("b2", "part", "other.part.hxon")
      + declaration("c9", "assembly", "cycle.hxon") + declaration("f9", "assembly", "motor.hxon");
    Files.writeText(manifest, Embed.text("../../../../nested-parts.project.hxon")
      .replace("app/examples/lug-rows.assembly.hxon", "rows.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")
      .replace("\n}", links + "\n}")).unwrap();
    Files.writeText(directory + "/rows.hxon", rows).unwrap();
    Files.writeText(directory + "/pair.hxon", Embed.text("../../../examples/lug-pair.assembly.hxon")).unwrap();
    Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
    Files.writeText(directory + "/other.part.hxon", lug).unwrap();
    Files.writeText(directory + "/single.hxon", single("b2")).unwrap();
    Files.writeText(directory + "/cycle.hxon",
      'assembly "Loop" {\n  version = 1\n  linkedAssembly "Back" #e1 { document = "a1" }\n}\n').unwrap();
    Files.writeText(directory + "/motor.hxon", Embed.text("../../../templates/motor.assembly.hxon")).unwrap();
    return manifest;
  }

  /** Insert, place and repoint through the inspector, then save and reopen. */
  static function inspector(lug:String):Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    // A comment and a formula that no edit may touch.
    final rows = Embed.text("../../../examples/lug-rows.assembly.hxon")
      .replace("member = \"e2\" y = 40mm", "member = \"e2\" y = 20mm * 2");
    final manifest = write(directory, rows, lug);
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = new ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final frame = new LayoutFrame(1320, 1400);
    editor.documents.requestOpenPath(manifest);
    final session = editor.session;
    final project = session.mechanical ?? throw new Exception("Assembly did not open: " + editor.documents.error);
    final initial = project.current.source;
    check(!initial.referencesPart("d1") && !initial.referencesPart("b2"), "Fixture already loads the new links");

    function click(label:String):Void {
      editor.submit(frame);
      final ui = editor.submit(frame);
      UiQuery.click(editor.ui, UiQuery.require(ui, label));
      editor.submit(frame);
    }
    function type(label:String, value:String):Void {
      click(label);
      editor.ui.key(UiEventKind.KeyDown, UiKey.A, UiModifier.Control);
      editor.ui.text(UiEventKind.TextInput, value);
      editor.submit(frame);
      editor.ui.key(UiEventKind.KeyDown, UiKey.Enter);
      editor.submit(frame);
    }

    click("Insert assembly · Doc d1 #d1");
    final inserted = project.current.source;
    check(inserted != initial && session.scene.records().length == 5 && session.scene.selectedId == "recipe:e3/c1"
      && inserted.referencesPart("d1") && inserted.referencesPart("b2") && session.isDirty(),
      "Insert: " + session.placementError);
    check(session.document.undo() && project.current.source == initial && session.scene.records().length == 4
      && session.document.redo() && project.current.source == inserted, "Insert must be one edit");

    session.scene.select("recipe:e3/c1");
    check(SubassemblyInspector.selectedOwner(session, project, "") == "e3"
      && SubassemblyInspector.selectedOwner(session, project, "recipe-assembly:e1") == "e1", "Wrong owner");
    type("Linked assembly X (mm)", "120");
    near(project.current.placementOrigin("e3/c1")[0], 120, "typed x " + session.placementError);
    type("Linked assembly Yaw (°)", "90");
    near(project.current.placementPose("e3/c1").location.plane.xDirection.y, 1, "typed yaw");
    final placed = project.current.source;
    check(session.document.undo() && session.document.redo() && project.current.source == placed, "Placement history");

    refused(SubassemblyEdit.place(session, project, initial, "e3", "x", 1), "Stale");
    refused(SubassemblyEdit.insert(session, project, initial, SubassemblyEdit.candidates(session)[0]), "Stale");
    refused(SubassemblyEdit.retarget(session, project, initial, "e3", "c1"), "Stale");
    refused(SubassemblyEdit.retarget(session, project, placed, "e3", "c9"), "assembly cycle #a1 → #c9 → #a1");
    refused(SubassemblyEdit.retarget(session, project, placed, "e3", "f9"), "unsupported");
    refused(SubassemblyEdit.retarget(session, project, placed, "e3", "ff"), "unknown document #ff");
    // e2 gets its y from a formula.
    refused(SubassemblyEdit.place(session, project, placed, "e2", "y", 1), "driven");
    check(LinkedAssemblyEdit.placementValue(placed, "e2", "y") == null
      && LinkedAssemblyEdit.placementValue(placed, "e2", "x") == 0, "Formula protection");
    check(project.current.source == placed, "A refused edit changed the assembly");

    session.scene.select("recipe:e3/c1");
    click("Linked assembly reference");
    click("Reference · Pair #c1");
    final repointed = project.current.source;
    check(LinkedAssemblyEdit.target(repointed, "e3") == "c1" && session.scene.records().length == 6
      && !repointed.referencesPart("d1") && !repointed.referencesPart("b2"), "Repoint: " + session.placementError);
    near(project.current.placementOrigin("e3/c1")[0], 120, "Repoint moved the link");
    check(session.document.undo() && project.current.source == placed && session.document.redo(), "Repoint history");

    session.save();
    final saved = Files.readText(directory + "/rows.hxon").unwrap();
    check(!session.isDirty() && saved == project.current.source.document.source && saved.contains("20mm * 2")
      && saved.contains("// Both rows are the whole of"), "Save lost source text");
    final reopened = new ProjectDocumentSession(null, false);
    defer reopened.dispose();
    check(reopened.tryOpenDesign(manifest), "Reopen");
    final again = reopened.mechanical ?? throw new Exception("Missing reopened assembly");
    check(reopened.scene.records().length == 6, "Reopen lost parts");
    near(again.current.placementOrigin("e2/c1")[1], 40, "formula after reopen");

    // A link that breaks on disk can be repointed and saved. The save checks the new links, not the old ones.
    check(SubassemblyEdit.retarget(session, project, project.current.source, "e3", "d1").match(Ok(true)),
      "Repoint to the single part");
    session.save();
    Files.writeText(directory + "/single.hxon", "broken {").unwrap();
    check(SubassemblyEdit.retarget(session, project, project.current.source, "e3", "c1").match(Ok(true)),
      "Repoint away from a broken link: " + session.placementError);
    session.save();
    // Opening a project reads every listed document, so the broken one must be repaired before a reopen.
    Files.writeText(directory + "/single.hxon", single("b2")).unwrap();
    check(reopened.tryOpenDesign(manifest), "Reopen after repair");
    Files.writeText(directory + "/single.hxon", "broken {").unwrap();

    // A dependency that is broken on disk is refused, as is a changed manifest.
    final current = project.current.source;
    refused(SubassemblyEdit.insert(session, project, current, SubassemblyEdit.candidates(session)
      .find(link -> link.id == "d1") ?? throw new Exception("Missing candidate")), "#d1");
    Files.writeText(directory + "/single.hxon", single("b2")).unwrap();
    Files.writeText(manifest, Files.readText(manifest).unwrap() + "// changed\n").unwrap();
    refused(SubassemblyEdit.retarget(session, project, current, "e1", "d1"), "manifest changed");
    check(project.current.source == current, "A refused link changed the assembly");
  }

  /** The first link of an assembly that had none, beside generated hardware. */
  static function firstLink(lug:String):Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = write(directory, Embed.text("../../../examples/lug-rows.assembly.hxon"), lug);
    Files.writeText(manifest, Files.readText(manifest).unwrap().replace('root = "a1"', 'root = "f9"')).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    check(session.tryOpenDesign(manifest), "Motor did not open");
    final project = session.mechanical ?? throw new Exception("Missing motor");
    final base = project.current.source;
    final parts = session.scene.records().length;
    final purchases = project.current.lines().length;
    final id = SubassemblyEdit.insert(session, project, base,
      SubassemblyEdit.candidates(session).find(link -> link.id == "c1") ?? throw new Exception("Missing pair"))
      .unwrap();
    check(session.scene.records().length == parts + 2 && project.current.lines().length == purchases
      && project.current.source.document.source.contains('linkedAssembly "Pair" #$id'), "First link");
    check(session.document.undo() && project.current.source == base && session.scene.records().length == parts
      && session.document.redo(), "First link history");
    session.save();
    check(session.tryOpenDesign(manifest) && session.scene.records().length == parts + 2, "First link reopen");
  }

  /** A change of linked sources invalidates an outstanding pattern preview, even on the same seed. */
  static function patternAndLink(lug:String):Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final rows = single("b1").replace("\n}", '\n  linkedAssembly "Row" #e1 { document = "c1" }\n}');
    final manifest = write(directory, rows, lug);
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    check(session.tryOpenDesign(manifest), "Mixed project failed to open");
    final project = session.mechanical ?? throw new Exception("Missing project");
    session.scene.select("recipe:c1");
    function draft():app.PatternDraft return app.PatternDraft.create(session,
      machinekit.authoring.OccurrencePattern.LINEAR, "c1", "");
    final old = draft();
    session.patternDraft = old;
    check(old.live(session) && old.preview.isOk(), "Invalid initial preview");
    check(SubassemblyEdit.retarget(session, project, project.current.source, "e1", "d1").unwrap(), "Retarget");
    final changed = project.current.source;
    session.scene.select("recipe:c1");
    check(!old.live(session) && !old.apply(session) && project.current.source == changed, "Stale draft committed");
    final fresh = draft();
    session.patternDraft = fresh;
    fresh.set("count", "4");
    fresh.toggle(2);
    check(fresh.apply(session) && session.scene.records().length == 4, "Mixed pattern failed");
    check(session.document.undo() && project.current.source == changed && session.document.redo(), "History");
    session.save();
    check(session.tryOpenDesign(manifest), "Mixed reopen");
    final reopened = session.mechanical ?? throw new Exception("Missing reopened project");
    final view = reopened.current.assembly ?? throw new Exception("Missing assembly view");
    check(view.partQuantity("b1") == 3 && view.partQuantity("b2") == 1
      && view.occurrence("e1/c1").part == "b2", "Lost linked quantities");
  }

  public static function run():Void {
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    inspector(lug);
    firstLink(lug);
    patternAndLink(lug);
  }
}
