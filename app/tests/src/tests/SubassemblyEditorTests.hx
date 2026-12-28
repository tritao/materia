package tests;

import app.Main.ReferenceEditorApp;
import app.project.ProjectDocumentSession;
import app.workbench.EditorHostServices;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import machinekit.authoring.LinkedAssemblyEdit;
import machinekit.authoring.RecipeDocument;
import machinekit.recipe.ui.AssemblyLinkInspector;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionState;
import machinekit.recipe.ui.RecipeMateViewportHandler;
import machinekit.recipe.ui.RecipeScene;
import machinekit.recipe.ui.SubassemblyEdit;
import std.document.Document;
import std.fs.Files;
import std.fs.TempDir;

class SubassemblyEditorTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-5,
    message + ": " + a + " != " + b);

  static function refused<T>(result:Result<T, String>, reason:String):Void {
    switch result {
      case Ok(_): throw Exception("Accepted: " + reason);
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
    final editor = ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final frame = LayoutFrame(1320, 1400);
    editor.documents.requestOpenPath(manifest);
    final session = editor.session;
    final project = session.mechanical ?? throw Exception("Assembly did not open: " + editor.documents.error);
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
    check(AssemblyLinkInspector.selectedOwner(session, project, "") == "e3"
      && AssemblyLinkInspector.selectedOwner(session, project, "recipe-assembly:e1") == "e1", "Wrong owner");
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
    refused(SubassemblyEdit.retarget(session, project, placed, "e3", "b1"), "expected an assembly for #b1");
    refused(SubassemblyEdit.retarget(session, project, placed, "e3/c1", "b1"), "Unknown linked part");
    editor.submit(frame);
    check(UiQuery.find(editor.submit(frame), "Linked part reference") == null, "Nested part offered a replacement");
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
    final reopened = ProjectDocumentSession(false);
    defer reopened.dispose();
    check(reopened.tryOpenDesign(manifest), "Reopen");
    final again = reopened.mechanical ?? throw Exception("Missing reopened assembly");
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
      .find(link -> link.id == "d1") ?? throw Exception("Missing candidate")), "#d1");
    Files.writeText(directory + "/single.hxon", single("b2")).unwrap();
    Files.writeText(manifest, Files.readText(manifest).unwrap() + "// changed\n").unwrap();
    refused(SubassemblyEdit.retarget(session, project, current, "e1", "d1"), "manifest changed");
    check(project.current.source == current, "A refused link changed the assembly");
  }

  /** Replace top-level linked parts beside formulas, mates and a pattern. */
  @:access(app.Main.ReferenceEditorApp)
  @:access(app.ui.EditorPerspectiveViewport)
  static function replacePart(lug:String, host:UiHostContext):Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/stack.project.hxon";
    final text =
      'assembly "Stack" {
  version = 1

  // The base carries the other parts.
  linkedPart "Base" #c1 { document = "b1" } // replaceable
  linkedPart "Middle" #c2 { document = "b1" }
  linkedPart "Top" #c3 { document = "b1" }
  placement #d1 { member = "c1" x = 20mm * 2 yaw = 30deg }
  faceMate #f1 { parent = "c1" child = "c2" axis = "z" side = "max" gap = 1mm + 1mm }
  faceMate #f2 { parent = "c2" child = "c3" axis = "z" side = "max" gap = 1mm }
  linearPattern "Row" #f9 { seed = "c1" count = 3 dx = 90mm }
}
';
    Files.writeText(manifest, 'project "Stack" {\n  version = 1\n  root = "a1"\n'
      + declaration("a1", "assembly", "stack.hxon") + declaration("b1", "part", "lug.part.hxon")
      + declaration("b2", "part", "thick.part.hxon") + declaration("b3", "part", "block.part.hxon")
      + declaration("b4", "part", "broken.part.hxon") + declaration("a2", "assembly", "single.hxon")
      + "\n}\n").unwrap();
    Files.writeText(directory + "/stack.hxon", text).unwrap();
    Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
    Files.writeText(directory + "/thick.part.hxon", lug.replace("amount = 12mm", "amount = 20mm")).unwrap();
    Files.writeText(directory + "/block.part.hxon",
      'part "Block" #aa09 {\n  output = "b9"\n  block "Block" #b9 { x = 60mm y = 40mm z = 10mm }\n}\n').unwrap();
    // Valid HXON of the right kind that has no solid.
    Files.writeText(directory + "/broken.part.hxon", lug.replace('source = "a1"', 'source = "missing"')).unwrap();
    Files.writeText(directory + "/single.hxon", single("b1")).unwrap();

    final editor = ReferenceEditorApp(TestPaths.hostFonts(), directory + "/workspace.json");
    defer editor.dispose();
    final frame = LayoutFrame(1320, 1400);
    editor.documents.requestOpenPath(manifest);
    final session = editor.session;
    final project = session.mechanical ?? throw Exception("Stack did not open: " + editor.documents.error);
    final initial = project.current.source;
    function click(label:String):Void {
      editor.submit(frame);
      UiQuery.click(editor.ui, UiQuery.require(editor.submit(frame), label));
      editor.submit(frame);
    }
    function choose(document:String):Void {
      click("Linked part reference");
      click('Reference · Doc $document #$document');
    }
    function shows(label:String):Void {
      editor.submit(frame);
      _ = UiQuery.require(editor.submit(frame), label);
    }
    function heights(middle:Float, top:Float, message:String):Void {
      near(project.current.placementOrigin("c2")[2], middle, message + " c2");
      near(project.current.placementOrigin("c3")[2], top, message + " c3");
    }
    function parts(message:String, base:String, count:Int):Void {
      final view = project.current.assembly ?? throw Exception("Missing assembly view");
      check(view.occurrence("c1").part == base && view.occurrence("f9/2").part == base
        && view.partQuantity(base) == count, message);
    }
    heights(14, 27, "Initial stack");
    final free = machinekit.authoring.PlacementFreedom.describe(initial, "c1") ?? throw Exception("Free base");
    final middle = machinekit.authoring.PlacementFreedom.describe(initial, "c2") ?? throw Exception("Middle");
    check(free.freedoms.length == 6 && free.handles[0].state.match(Formula)
      && middle.freedoms.length == 5 && middle.handles[2].state.match(MateDriven("f1")),
      "Expression and mate controls were conflated");
    for (status in [free, middle]) {
      for (handle in status.handles) {
        check(handle.state.match(Editable(_))
          == (initial.placementValue(status == free ? "c1" : "c2", handle.axis) != null),
          "Handle differs from the viewport " + handle.axis);
      }
    }
    check(machinekit.authoring.PlacementFreedom.describe(initial, "f9/1") == null, "Pattern copy owns placement");

    // Retarget just the top constraint, retaining the ID, gap and all unrelated source.
    final viewport = app.ui.EditorPerspectiveViewport("scene-perspective", session.scene, host);
    editor.setPerspectiveViewport(viewport);
    editor.workspace.activate("perspective");
    editor.invalidateView();
    function pickPlane(id:String, sign:Int):Void {
      final shape = project.current.occurrenceInstance(id).shape();
      for (i in 0...shape.faces().count()) {
        if (machinekit.authoring.OuterFaces.at(shape, i, 2)?.sign != sign) continue;
        RecipeMateViewportHandler.pickFace(viewport.inputHost, RecipeScene.objectId(id), i);
        return;
      }
      throw Exception("Missing support plane on " + id);
    }
    session.scene.select("recipe:c3");
    shows("Free under mates (5) · X, Y, RX, RY, RZ");
    check(session.mechanical != null && session.canSaveAssembly(), "Expected a recipe assembly");
    for (command in ["planar", "parallel", "perpendicular"]) {
      check(!editor.commands.execute("assembly.mate-" + command)
        && RecipeMateViewportHandler.active(viewport.inputHost) == null,
        "Started a retired mate command on a recipe");
    }
    check(editor.commands.execute("assembly.mate-coaxial")
      && RecipeMateViewportHandler.active(viewport.inputHost) != null,
      "Linked assembly lost the concentric tool");
    viewport.cancelDrag();
    click("Pick parent face");
    check(RecipeMateViewportHandler.active(viewport.inputHost) != null, "Missing parent face picker");
    viewport.cancelDrag();
    check(RecipeMateViewportHandler.active(viewport.inputHost) == null && !session.document.canUndo,
      "Cancel changed the mate");
    click("Pick parent face");
    pickPlane("c3", 1);
    pickPlane("c1", -1);
    check(RecipeMateViewportHandler.active(viewport.inputHost) != null && !session.document.canUndo
      && project.current.source == initial,
      "Self or wrong side accepted as a parent");
    pickPlane("c1", 1);
    check(RecipeMateViewportHandler.active(viewport.inputHost) == null && project.current.source.document.source
      == text.replace('parent = "c2" child = "c3"', 'parent = "c1" child = "c3"'),
      "Parent pick changed unrelated fields");
    heights(14, 13, "Retargeted top");
    check(session.document.undo() && !session.document.canUndo && project.current.source == initial
      && !session.isDirty(),
      "Parent pick must undo in one step");
    heights(14, 27, "Undone parent pick");

    session.scene.select("recipe:f9/1");
    editor.submit(frame);
    check(UiQuery.find(editor.submit(frame), "Linked part reference") == null, "Pattern copy offered a replacement");
    session.scene.select("recipe:c3");
    shows("Linked part reference");
    session.scene.select("recipe:c1");
    shows("May affect 3 directly · 1 more indirectly");

    // Only the reference changes. The pattern and the mates follow the new part.
    choose("b2");
    final replaced = project.current.source;
    check(replaced.document.source == text.replace('#c1 { document = "b1" }', '#c1 { document = "b2" }'),
      "Replacement changed other source text: " + session.placementError);
    check(session.scene.selectedId == "recipe:c1" && session.isDirty(), "Replacement lost the selection");
    parts("Replacement", "b2", 3);
    near(project.current.placementOrigin("c1")[0], 40, "Replacement moved the part");
    heights(22, 35, "Replaced base");
    check(session.document.undo() && project.current.source == initial && !session.isDirty(), "Replacement undo");
    parts("Undone", "b1", 5);
    heights(14, 27, "Undone base");

    // A part without a solid fails while projecting, and leaves the redo step in place.
    check(SubassemblyEdit.retarget(session, project, initial, "c1", "b4").isErr() && project.current.source == initial
      && session.document.canRedo && session.document.redo() && project.current.source == replaced,
      "Refused replacement lost history");
    parts("Redone", "b2", 3);
    heights(22, 35, "Redone base");

    refused(SubassemblyEdit.retarget(session, project, initial, "c1", "b3"), "Stale");
    refused(SubassemblyEdit.retarget(session, project, replaced, "c1", "a2"), "expected a part for #a2");
    refused(SubassemblyEdit.retarget(session, project, replaced, "c1", "ff"), "unknown document #ff");
    refused(SubassemblyEdit.retarget(session, project, replaced, "f9/1", "b1"), "Unknown linked part");
    refused(SubassemblyEdit.retarget(session, project, replaced, "f1", "b1"), "Unknown linked part");
    check(SubassemblyEdit.retarget(session, project, replaced, "c1", "b2").match(Ok(false)), "Same part was an edit");
    check(project.current.source == replaced, "A refused replacement changed the assembly");

    // A concentric mate names faces, so it survives only on a part that has them.
    final mated = replaced.constrainCylinders(PrismaticJointTests.cylinder(project, "c1"),
      PrismaticJointTests.cylinder(project, "c3")).unwrap();
    check(project.apply(replaced, Ok(mated)).unwrap(), "Concentric mate");
    choose("b3");
    final reason = session.placementError ?? "";
    check(project.current.source == mated && reason.startsWith("Linked part · ")
      && reason.contains("Missing or ambiguous cylinder"), "Lost cylinder: " + reason);
    refused(SubassemblyEdit.retarget(session, project, mated, "c3", "b3"), "Missing or ambiguous cylinder");
    choose("b1");
    check(project.current.source.document.source == mated.document.source.replace('document = "b2"',
      'document = "b1"'), "Compatible replacement: " + session.placementError);
    near(project.current.placementOrigin("c3")[0], 40, "Concentric mate after replacement");
    heights(14, 27, "Mated stack");
    // The middle part has only face mates, which a plain block satisfies.
    check(SubassemblyEdit.retarget(session, project, project.current.source, "c2", "b3").unwrap(), "Replace middle");
    near(project.current.placementOrigin("c3")[2], 25, "Top on the block");

    session.save();
    final saved = project.current.source.document.source;
    check(!session.isDirty() && Files.readText(directory + "/stack.hxon").unwrap() == saved, "Replacement save");
    final reopened = ProjectDocumentSession(false);
    defer reopened.dispose();
    check(reopened.tryOpenDesign(manifest), "Replacement reopen");
    final again = reopened.mechanical ?? throw Exception("Missing reopened stack");
    check(again.current.source.document.source == saved && again.current.assembly?.occurrence("c2")?.part == "b3",
      "Reopen lost the replacement");
    near(again.current.placementOrigin("c3")[2], 25, "Top after reopen");
  }

  /** Insert and remove top-level linked parts beside a pattern, a nested assembly and a suppressed part. */
  @:access(app.ui.EditorPerspectiveViewport)
  @:access(app.Main.ReferenceEditorApp) static function insertAndRemove(lug:String, host:UiHostContext):Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/kit.project.hxon";
    Files.writeText(manifest, 'project "Kit" {\n  version = 1\n  root = "a1"\n'
      + declaration("a1", "assembly", "kit.hxon") + declaration("a2", "assembly", "single.hxon")
      + declaration("b1", "part", "lug.part.hxon") + declaration("b2", "part", "thick.part.hxon")
      + declaration("b4", "part", "broken.part.hxon") + "\n}\n").unwrap();
    Files.writeText(directory + "/kit.hxon",
      'assembly "Kit" {
  version = 1

  // The base stays.
  linkedPart "Base" #c1 { document = "b1" }
  linkedPart "Spare" #c2 { document = "b1" suppressed = true }
  linkedPart "Seed" #c3 { document = "b1" }
  placement #d1 { member = "c1" x = 20mm * 2 }
  placement #d2 { member = "c2" y = 80mm }
  linearPattern "Row" #f9 { seed = "c3" count = 2 dx = 90mm }
  linkedAssembly "Nested" #e1 { document = "a2" }
}
')
      .unwrap();
    Files.writeText(directory + "/single.hxon", single("b1")).unwrap();
    Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
    Files.writeText(directory + "/thick.part.hxon", lug.replace("amount = 12mm", "amount = 20mm")).unwrap();
    Files.writeText(directory + "/broken.part.hxon", lug.replace('source = "a1"', 'source = "missing"')).unwrap();

    final editor = ReferenceEditorApp(TestPaths.hostFonts(), directory + "/workspace.json");
    defer editor.dispose();
    final frame = LayoutFrame(1320, 1400);
    editor.documents.requestOpenPath(manifest);
    final session = editor.session;
    final viewport = app.ui.EditorPerspectiveViewport("scene-perspective", session.scene, host);
    _ = EditorHostServices.recipeViewportFor(viewport);
    app.core.workbench.DocumentDomain.WorkbenchDomains.active(session.workbenches(), session)
      ?.attachViewportHandles(session, viewport, session.scene);
    editor.setPerspectiveViewport(viewport);
    editor.workspace.activate("perspective");
    editor.invalidateView();
    final project = session.mechanical ?? throw Exception("Kit did not open: " + editor.documents.error);
    final initial = project.current.source;
    function shown(label:String):haxeon.ui.core.RenderNode {
      editor.submit(frame);
      return UiQuery.require(editor.submit(frame), label);
    }
    function click(label:String):Void {
      UiQuery.click(editor.ui, shown(label));
      editor.submit(frame);
    }
    function insert(document:String):Void {
      click("Insert linked part");
      click('Insert part · Doc $document #$document');
    }
    function rejected(source:RecipeDocument, message:String):Void {
      check(project.current.source == source && (session.placementError ?? "").startsWith("Linked part · "),
        message + ": " + session.placementError);
    }
    check(session.scene.items().length == 4, "Unexpected kit");
    for (id in ["recipe:e1/c1", "recipe:f9/1"]) {
      session.scene.select(id);
      editor.submit(frame);
      check(UiQuery.find(editor.submit(frame), "Remove part") == null, "Offered to remove " + id);
    }

    insert("b2");
    final abandoned = session.activeInsertion() ?? throw Exception("Missing insertion: " + session.placementError);
    viewport.preparePresentationFrame();
    check(session.scene.insertionPreview.node != null && abandoned.geometry.triangleCount() > 12,
      "Missing solid insertion preview");
    final overlap = RecipeSessionState.placementReport(session) ?? throw Exception("Missing insertion advisory");
    check(overlap.complete() && overlap.interfering.length > 0 && overlap.checkedPairs == 4,
      "Expected only new part against four existing occurrences");
    for (pair in overlap.interfering) {
      check(pair.a == abandoned.id || pair.b == abandoned.id,
        "Unrelated assembly clash leaked into insertion");
    }
    function tintCount():Int return viewport.prepareRenderView(viewport.camera.viewProjection(1.0))
      .diagnosticTintValues().length;
    check(tintCount() >= 2 && viewport.pickView(null).diagnosticTintValues().length == 0,
      "Expected red part and preview in the render view only");
    viewport.preparePresentationFrame();
    check(RecipeSessionState.placementReport(session) == overlap, "Rechecked an unchanged pose");
    abandoned.place(2, 12);
    viewport.preparePresentationFrame();
    check(RecipeSessionState.placementReport(session)?.clear() == true && tintCount() == 0,
      "Surface contact counted as penetration");
    abandoned.place(2, 11);
    viewport.preparePresentationFrame();
    final penetrating = RecipeSessionState.placementReport(session) ?? throw Exception("No report at 1 mm");
    check(penetrating.interfering.length > 0 && tintCount() >= 2, "Missed 1 mm of penetration");
    Files.writeText(directory + "/thick.part.hxon", lug).unwrap();
    click("Place part");
    rejected(initial, "Changed part file");
    Files.writeText(directory + "/thick.part.hxon", lug.replace("amount = 12mm", "amount = 20mm")).unwrap();
    click("Cancel placement");
    viewport.preparePresentationFrame();
    check(session.scene.insertionPreview.node == null && RecipeSessionState.placementReport(session) == null,
      "Cancelled preview retained its node");
    check(abandoned.commit(session).isErr() && session.activeInsertion() == null && !session.document.canUndo
      && !session.isDirty() && session.scene.items().length == 4, "Cancelled preview leaked into history");
    // The pending and committed concentric mate share the same controls. Only placement enters history.
    insert("b1");
    final mounting = session.activeInsertion() ?? throw Exception("No mounting preview");
    final cylinder = mounting.cylinders[0].pick;
    check(mounting.alignCylinder({member: "c1", name: cylinder.name, axis: cylinder.axis}, cylinder).unwrap(),
      "Could not mate two lugs");
    function enter(label:String, value:String):Void {
      click(label);
      editor.ui.key(UiEventKind.KeyDown, UiKey.A, UiModifier.Control);
      editor.ui.text(UiEventKind.TextInput, value);
      editor.submit(frame);
      editor.ui.key(UiEventKind.KeyDown, UiKey.Enter);
      editor.submit(frame);
    }
    enter("Twist (°)", "0");
    enter("Axial offset (mm)", "2");
    check(mounting.pendingMate?.twist == 0 && mounting.pendingMate?.offset == 2 && !mounting.free(2),
      "Inspector did not lock twist and offset: " + session.placementError);
    click("Enter from");
    click("Enter from · −Z");
    click("Parent end");
    click("Parent end · Exit");
    click("Child end");
    click("Child end · Trailing");
    near(mounting.pose[2], 22, "Reversed insertion with offset");
    click("Free travel");
    near(mounting.pose[2], 22, "Free travel moved the part");
    click("Free twist");
    check(mounting.free(2) && mounting.pendingMate?.twist == null && !session.isDirty() && !session.document.canUndo,
      "Pending controls leaked into the assembly");
    click("Cancel placement");
    insert("b2");
    final draft = session.activeInsertion() ?? throw Exception("No draft");
    final camera = app.core.ui.PerspectiveCamera();
    camera.setAngle(-Math.PI / 2, 0.65);
    camera.setOrthographic(true);
    camera.setTarget(0, 0, 0, 0.3);
    final handles = machinekit.recipe.ui.RecipeHandles(session, project, _ -> {});
    defer handles.dispose();
    final grip = camera.project(90 * camera.pixelSizeAt(camera.distance, 600), 0, 0, 800, 600)
      ?? throw Exception("No grip");
    viewport.preparePresentationFrame();
    final previewNode = session.scene.insertionPreview.node ?? throw Exception("Missing preview node");
    function previewCount():Int {
      final render = viewport.prepareRenderView(camera.viewProjection(1.0));
      return render.visibilityOverrideCount() - viewport.pickView(null).visibilityOverrideCount();
    }
    check(previewCount() == 1, "Preview should be visible only in the render view");
    check(draft.cylinders.length > 0, "No cylindrical faces on the lug");
    click("Mate cylinder");
    click(draft.cylinders[0].label);
    check(RecipeMateViewportHandler.active(viewport.inputHost) != null, "Inspector did not start a cylinder pick");
    check(previewCount() == 0, "Preview obscures the parent during picking");
    click("Cancel cylinder pick");
    check(RecipeMateViewportHandler.active(viewport.inputHost) == null && session.activeInsertion() == draft
      && draft.concentric == null,
      "Cancelling a cylinder pick dropped the insertion");
    final before = draft.corners()[0][0];
    check(handles.begin(camera, 800, 600, grip.x, grip.y) && handles.typeValue(UiKey.Value7),
      "Missing insertion arrow");
    near(draft.corners()[0][0], before + 7, "Moving insertion preview");
    handles.finish(false);
    near(draft.corners()[0][0], before, "Cancelled axis");
    check(handles.begin(camera, 800, 600, grip.x, grip.y) && handles.typeValue(UiKey.Value5),
      "Missing second insertion arrow");
    handles.finish(true);
    draft.place(2, 12);
    draft.place(3, 30);
    viewport.preparePresentationFrame();
    check(session.scene.insertionPreview.node?.equals(previewNode) == true && previewCount() == 1
      && previewCount() == 1, "Moving or showing the preview duplicated it");
    near(draft.transform().element(12), 0.005, "Preview x in metres");
    near(draft.transform().element(14), 0.012, "Preview z in metres");
    near(draft.transform().element(1), 0.5, "Preview yaw");
    check(project.current.source == initial && !session.isDirty() && !session.document.canUndo
      && session.scene.items().length == 4, "Insertion preview changed the assembly");
    click("Place part");
    viewport.preparePresentationFrame();
    check(session.scene.insertionPreview.node == null && RecipeSessionState.placementReport(session) == null,
      "Placed part retained its preview");
    final inserted = project.current.source;
    final object = session.scene.selectedId;
    final id = project.current.memberOf(object) ?? throw Exception("Insert did not select: "
      + session.placementError);
    check(inserted.placementValue(id, "x") == 5 && inserted.placementValue(id, "z") == 12
      && inserted.placementValue(id, "yaw") == 30 && session.activeInsertion() == null, "Lost insertion pose");
    check(initial.document.byId(id) == null && inserted.document.byId(id)?.kind == "linkedPart"
      && LinkedAssemblyEdit.target(inserted, id) == "b2" && session.scene.items().length == 5 && session.isDirty(),
      "Insert part");
    check(inserted.document.source.contains("// The base stays.")
      && inserted.document.source.contains("x = 20mm * 2"), "Insert changed other source text");
    check(session.document.undo() && project.current.source == initial && !session.isDirty()
      && session.scene.object(object) == null && session.scene.selectedId == "scene"
      && session.document.redo() && project.current.source == inserted, "Insert must be one edit");

    insert("b2");
    final staleDraft = session.activeInsertion() ?? throw Exception("Missing preview before undo");
    click("Mate cylinder");
    click(staleDraft.cylinders[0].label);
    final stalePick = RecipeMateViewportHandler.active(viewport.inputHost) ?? throw Exception("No pending pick");
    check(session.document.undo() && session.document.redo() && session.activeInsertion() == null
      && staleDraft.commit(session).isErr() && project.current.source == inserted, "Redo revived a stale insertion");

    check(RecipeMateViewportHandler.active(viewport.inputHost) == null && !stalePick.current(),
      "Stale picker captured the viewport");
    // The same part again is another occurrence with its own ID.
    insert("b2");
    click("Place part");
    check(session.scene.selectedId != object && session.scene.items().length == 6
      && project.current.assembly?.partQuantity("b2") == 2, "Second insert: " + session.placementError);
    check(session.document.undo() && project.current.source == inserted, "Second insert undo");
    session.scene.select(object);
    insert("b4");
    rejected(inserted, "Part without a solid");
    check(session.scene.selectedId == object && session.document.canRedo, "Refused insert lost selection or history");

    // Controls drawn for an older revision do nothing, not even report an error.
    final remove = shown("Remove part");
    check(session.document.undo(), "Undo under a drawn button");
    UiQuery.click(editor.ui, remove);
    check(project.current.source == initial && session.placementError == null && session.document.canRedo,
      "Stale remove button");
    click("Insert linked part");
    final option = shown("Insert part · Doc b2 #b2");
    check(session.document.redo(), "Redo under an open list");
    UiQuery.click(editor.ui, option);
    check(project.current.source == inserted && session.placementError == null, "Stale insert option");

    final part = SubassemblyEdit.parts(session)[0];
    final nested = SubassemblyEdit.candidates(session)[0];
    refused(SubassemblyEdit.insertPart(session, project, initial, part), "Stale");
    refused(SubassemblyEdit.removePart(session, project, initial, "c1"), "Stale");
    refused(SubassemblyEdit.insertPart(session, project, inserted, nested), "expected a part for #a2");
    for (other in ["e1", "e1/c1", "f9", "f9/1", "d1", "missing"])
      check(SubassemblyEdit.removePart(session, project, inserted, other).isErr(), "Removed #" + other);
    session.scene.select("recipe:c3");
    click("Remove part");
    rejected(inserted, "Pattern seed");
    check(session.scene.selectedId == "recipe:c3", "Refused removal lost the selection");

    session.scene.select(object);
    click("Remove part");
    final removed = project.current.source;
    check(removed.document.byId(id) == null && !removed.referencesPart("b2") && session.scene.object(object) == null
      && session.scene.items().length == 4 && editor.treeModel.selectionKey() == "scene",
      "Remove part: " + session.placementError);
    check(session.document.undo() && project.current.source == inserted && session.scene.object(object) != null
      && session.document.redo() && project.current.source == removed && session.document.undo(),
      "Removal must be one edit");

    // A suppressed part has only a hierarchy row. Its placement goes with it.
    final row = AssemblyLinkInspector.SUPPRESSED + "c2";
    editor.treeModel.selectKey(row);
    click("Remove part");
    final trimmed = project.current.source;
    check(trimmed.document.byId("c2") == null && trimmed.document.byId("d2") == null
      && session.scene.items().length == 5 && !editor.treeModel.isGroup(row)
      && editor.treeModel.selectionKey() == "scene", "Remove suppressed part: " + session.placementError);
    check(session.document.undo() && project.current.source == inserted && editor.treeModel.isGroup(row)
      && session.document.redo() && project.current.source == trimmed && !editor.treeModel.isGroup(row),
      "Suppressed removal history");

    session.save();
    final saved = Files.readText(directory + "/kit.hxon").unwrap();
    check(!session.isDirty() && saved == trimmed.document.source && saved.contains("x = 20mm * 2"), "Save");
    final reopened = ProjectDocumentSession(false);
    defer reopened.dispose();
    check(reopened.tryOpenDesign(manifest) && reopened.scene.items().length == 5
      && reopened.scene.object(RecipeScene.objectId(id)) != null
      && (reopened.mechanical ?? throw Exception("Missing reopened project")).current.source.document.source
      == saved, "Reopen");

    // An assembly keeps at least one part to show.
    final design = session.designProject ?? throw Exception("Missing kit project");
    reopened.openLinked(design.read("a2"));
    final lone = reopened.mechanical ?? throw Exception("Missing single assembly");
    final only = lone.current.source;
    check(SubassemblyEdit.removePart(reopened, lone, only, "c1").isErr() && lone.current.source == only
      && !reopened.document.canUndo, "Removed the last part");

    // Removal is a way out when the part no longer reads.
    Files.writeText(directory + "/thick.part.hxon", "broken {").unwrap();
    check(SubassemblyEdit.removePart(session, project, trimmed, id).match(Ok(true)), "Remove a broken link");
  }

  /** A replacement or insertion can introduce a base file that the saved assembly has never referenced. */
  static function variantLink(lug:String, insert:Bool):Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = write(directory, single("b1"), lug);
    Files.writeText(directory + "/base.part.hxon", lug).unwrap();
    Files.writeText(directory + "/other.part.hxon",
      'variant "Wide" { base = "base.part.hxon" set "42" { length = 9mm } }').unwrap();
    Files.writeText(manifest, Files.readText(manifest).unwrap().replace("\n}",
      declaration("b3", "part", "base.part.hxon") + "\n}")).unwrap();
    final editor = ReferenceEditorApp(TestPaths.hostFonts(), directory + "/workspace.json");
    defer editor.dispose();
    editor.documents.requestOpenPath(manifest);
    final tab = editor.session;
    final design = tab.designProject ?? throw Exception("Missing variant project");
    final project = tab.mechanical ?? throw Exception("Missing variant assembly");
    final source = project.current.source;
    var id = "c1";
    if (insert) {
      id = SubassemblyEdit.insertPart(tab, project, source,
        design.links.find(link -> link.id == "b2") ?? throw Exception("No variant link")).unwrap();
    }
    else {
      check(SubassemblyEdit.retarget(tab, project, source, id, "b2").unwrap(), "Variant replacement");
    }
    final volume = project.current.volume(id);
    check(tab.document.undo(), "Undo variant link");
    editor.openProjectLink(design, design.links.find(link -> link.id == "b3") ?? throw Exception("No base link"));
    final base = editor.session.scene.part ?? throw Exception("No base part");
    function resize(amount:Float):Void {
      check(base.edit("b1", "amount", std.expression.Units.lengthMm(amount), base.revision).unwrap(),
        "Edit variant base");
      editor.documents.save();
      check(editor.documents.error == null, "Save variant base");
    }
    resize(18);
    check(tab.mechanical == project && tab.document.redo(), "Unused base invalidated redo");
    resize(24);
    check(tab.assemblyRefreshError != null && tab.isDirty(), "Missed the new variant dependency");
    tab.save();
    final refreshed = tab.mechanical ?? throw Exception("Refresh lost assembly");
    check(refreshed != project && tab.assemblyRefreshError == null && !tab.isDirty()
      && Math.abs(refreshed.current.volume(id) - 2 * volume) < 0.01, "Saved link kept stale geometry");
    if (!insert) return;
    check(SubassemblyEdit.removePart(tab, refreshed, refreshed.current.source, id).unwrap(), "Remove variant part");
    resize(30);
    check(tab.mechanical == refreshed && tab.assemblyRefreshError == null, "Removed part kept its base file");
  }

  /** References that are refused before any document is read. */
  static function refusedReferences(lug:String):Void {
    final source =
      RecipeDocument.loadRegistered(Document.parse('assembly "Driven" {
  version = 1
  linkedPart "First" #c1 { document = "b1" }
  linkedPart "Second" #c2 { document = linkedPart.id_c1.document }
  linkedPart "Third" #c3 { document = "b1" suppressed = true }
}')
      .unwrap(), ["b1" => lug]).unwrap();
    check(LinkedAssemblyEdit.target(source, "c1") == "b1" && LinkedAssemblyEdit.target(source, "c2") == null,
      "Driven target");
    refused(LinkedAssemblyEdit.retarget(source, "c2", "b2"), "Edit the document expression");
    refused(LinkedAssemblyEdit.retarget(source, "c3", "b2"), "suppressed");
  }

  /** The first link of an assembly that had none, beside generated hardware. */
  static function firstLink(lug:String):Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = write(directory, Embed.text("../../../examples/lug-rows.assembly.hxon"), lug);
    Files.writeText(manifest, Files.readText(manifest).unwrap().replace('root = "a1"', 'root = "f9"')).unwrap();
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    check(session.tryOpenDesign(manifest), "Motor did not open");
    final project = session.mechanical ?? throw Exception("Missing motor");
    final base = project.current.source;
    final parts = session.scene.records().length;
    final purchases = project.current.lines().length;
    final id = SubassemblyEdit.insert(session, project, base,
      SubassemblyEdit.candidates(session).find(link -> link.id == "c1") ?? throw Exception("Missing pair"))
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
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    check(session.tryOpenDesign(manifest), "Mixed project failed to open");
    final project = session.mechanical ?? throw Exception("Missing project");
    session.scene.select("recipe:c1");
    function draft():machinekit.recipe.ui.PatternDraft return machinekit.recipe.ui.PatternDraft.create(session,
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
    final reopened = session.mechanical ?? throw Exception("Missing reopened project");
    final view = reopened.current.assembly ?? throw Exception("Missing assembly view");
    check(view.partQuantity("b1") == 3 && view.partQuantity("b2") == 1
      && view.occurrence("e1/c1").part == "b2", "Lost linked quantities");
  }

  public static function run():Void {
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    inspector(lug);
    TestEventRuntime.withEvents(events -> replacePart(lug,
      UiHostContext.detached(TestPaths.hostFonts(), events, () -> {})));
    TestEventRuntime.withEvents(events -> insertAndRemove(lug,
      UiHostContext.detached(TestPaths.hostFonts(), events, () -> {})));
    variantLink(lug, false);
    variantLink(lug, true);
    refusedReferences(lug);
    firstLink(lug);
    patternAndLink(lug);
  }
}
