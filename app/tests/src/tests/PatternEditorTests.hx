package tests;

import app.Main.ReferenceEditorApp;
import machinekit.recipe.ui.RecipeProject;
import machinekit.recipe.ui.RecipeProject.RecipeProjection;
import machinekit.recipe.ui.PatternDraft;
import machinekit.recipe.ui.PatternDraft.PatternGhosts;
import app.project.ProjectDocumentSession;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import machinekit.authoring.PatternEdit;
import machinekit.authoring.PatternEdit.PatternSpec;
import machinekit.authoring.RecipeDocument;

/** The pattern inspector and the source edits behind it. */
@:access(tests.RevoluteJointTests)
class PatternEditorTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function load(source:String, lug:String):RecipeDocument
    return RecipeDocument.loadRegistered(std.document.Document.parse(source).unwrap(), ["b1" => lug]).unwrap();

  static function slots(view:RecipeProjection, id:String):String return [for (entry in (view.assembly
    ?? throw Exception("Missing view")).occurrences()) if (entry.occurrenceId.startsWith(id + "/"))
    entry.occurrenceId].join(",");

  /** Formulas and comments survive, unchanged edits write nothing and suppression follows the slots. */
  static function sourceEdits(example:String, lug:String):Void {
    final text = example.replace("dx = 45mm", "/* keep me */ dx = 20mm + 25mm");
    final source = load(text, lug);
    final state = PatternEdit.read(source, "f1");
    check(!state.spec.fields.exists("dx") && state.locked.get("dx") == "45" && state.spec.fields.get("count") == "5",
      "Formula not locked");
    check(state.spec.fields.get("space") == "world", "A legacy pattern is not in world space");
    check(PatternEdit.propose(source, state.spec).unwrap() == source, "An unchanged edit rewrote the source");

    state.spec.fields.set("count", "4");
    state.spec.fields.set("dx", "1");
    state.spec.fields.set("dy", "7");
    final edited = PatternEdit.propose(source, state.spec).unwrap().document.source;
    check(edited.contains("/* keep me */ dx = 20mm + 25mm") && edited.contains("count = 4")
      && edited.contains("dy = 7mm") && edited.contains("suppress = [2]")
      && edited.contains("// Three copies, 90 degrees apart") && !edited.contains("space ="),
      "Edit lost source: " + edited);

    final legacy = PatternEdit.read(source, "f1");
    legacy.spec.fields.remove("space");
    check(PatternEdit.propose(source, legacy.spec).unwrap() == source, "A spec without space rewrote the source");
    legacy.spec.fields.set("space", "seed");
    final local = PatternEdit.propose(source, legacy.spec).unwrap().document.source;
    check(local.contains('space = "seed"') && local.contains("/* keep me */ dx = 20mm + 25mm"),
      "Seed space lost source: " + local);
    for (space in ["world", "seed"]) {
      final added = PatternEdit.propose(source, {
        id: null,
        kind: "linearPattern",
        seed: "c1",
        fields: ["space" => space, "count" => "2", "dy" => "-80"],
        suppressed: []
      }).unwrap().document.source;
      check(added.contains("space =") == (space == "seed"), "New pattern space: " + added);
    }

    state.spec.fields.set("count", "2");
    final shrunk = PatternEdit.propose(source, state.spec).unwrap();
    check(!shrunk.document.source.contains("suppress ="), "Kept a slot beyond the count");

    final driven = load(example.replace("suppress = [2]", "suppress = [1 + 1]"), lug);
    final locked = PatternEdit.read(driven, "f1");
    check(locked.spec.suppressed == null, "Editable formula suppression");
    locked.spec.fields.set("dx", "30");
    check(PatternEdit.propose(driven, locked.spec).unwrap().document.source.contains("suppress = [1 + 1]"),
      "Lost formula suppression");

    final ring = PatternEdit.read(source, "f2");
    ring.spec.fields.set("angle", "180");
    check(PatternEdit.preview(source, ring.spec).match(Err(_)) && PatternEdit.propose(source, ring.spec).match(Err(_)),
      "Accepted a copy on the seed");
    ring.spec.fields.set("angle", "ninety");
    check(PatternEdit.preview(source, ring.spec).match(Err(_)), "Accepted text for an angle");
  }

  static function jointed(lug:String):Void {
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon");
    final project = RecipeProject("jointed", RevoluteJointTests.mated(pair, lug, "c2"));
    defer project.close();
    final seated = RevoluteJointTests.seated(project.current.source);
    final made = seated.makeRevolute(seated.coaxialMates()[0]).unwrap();
    check(PatternEdit.refusal(made, "c1") == null && PatternEdit.jointed(made, "c1"), "Refused a jointed seed");
    check(PatternEdit.refusal(made, "c2") == null && !PatternEdit.jointed(made, "c2"), "Refused the parent");
    final spec:PatternSpec = {
      id: null,
      kind: "linearPattern",
      seed: "c1",
      fields: ["count" => "2", "dx" => "50"],
      suppressed: []
    };
    // Omitted and explicit world space are both refused.
    for (space in [null, "world"]) {
      if (space != null) spec.fields.set("space", space);
      check(PatternEdit.preview(made, spec).match(Err(_)) && PatternEdit.propose(made, spec).match(Err(_)),
        "Patterned a jointed seed in world space");
    }
    spec.fields.set("space", "seed");
    check(PatternEdit.preview(made, spec).match(Ok(_))
      && PatternEdit.propose(made, spec).unwrap().document.source.contains('space = "seed"'),
      "Refused a jointed seed in seed space");
  }

  static function editorInteraction(example:String, lug:String):Void {
    scoped var temp = std.fs.TempDir.create().unwrap();
    final directory = std.fs.Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/pattern.project.hxon";
    final path = directory + "/patterns.hxon";
    std.fs.Files.writeText(manifest, Embed.text("../../../../pattern-lugs.project.hxon")
      .replace("app/examples/pattern-lugs.assembly.hxon", "patterns.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    std.fs.Files.writeText(path, example).unwrap();
    std.fs.Files.writeText(directory + "/lug.part.hxon", lug).unwrap();

    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final frame = LayoutFrame(1320, 2000);
    editor.documents.requestOpenPath(manifest);
    final session = editor.session;
    final project = session.mechanical ?? throw Exception("Assembly did not open");
    final original = project.current.source;

    function click(label:String):Void {
      final ui = editor.submit(frame);
      UiQuery.click(editor.ui, UiQuery.require(ui, label));
      editor.submit(frame);
    }
    function type(label:String, value:String):Void {
      click(label);
      editor.ui.key(UiEventKind.KeyDown, UiKey.A, UiModifier.Control);
      editor.ui.text(UiEventKind.TextInput, value);
      editor.submit(frame);
    }
    function offered(label:String):Bool return UiQuery.find(editor.submit(frame), label) != null;
    function select(id:String):Void {
      session.scene.select(id);
      editor.submit(frame);
    }

    click("Check interference");
    check(session.interferenceReport() != null && !session.document.canUndo, "Missing Inspector interference command");
    final accepted = project.current;
    select("recipe:f1/3");
    click("Row lug · #c1");
    check(session.scene.selectedId == "recipe:c1", "Relation did not select the seed");
    click("Show 3 copies · #f1");
    check(editor.treeModel.selectionKey() == "recipe-pattern:f1" && project.current == accepted
      && !session.isDirty() && !session.document.canUndo, "Relation navigation edited the assembly");

    // Creating previews without touching the document; Cancel leaves no trace.
    select("recipe:c1");
    click("Add circular pattern");
    check(session.patternDraft != null, "No draft");
    click("Cancel pattern");
    check(session.patternDraft == null && project.current.source == original && !session.isDirty(), "Cancel");

    click("Add linear pattern");
    type("Step Y (mm)", "-80");
    type("Step X (mm)", "0");
    var draft = session.patternDraft ?? throw Exception("Lost the draft");
    final outlines = PatternGhosts.corners(draft);
    check(outlines.length == 2 && project.current.source == original && !session.isDirty()
      && session.scene.records().length == 8, "Preview changed the document");
    final previewed = outlines[1][0];
    click("Apply pattern");
    final made = project.current.source;
    check(session.patternDraft == null && slots(project.current, "f3") == "f3/1,f3/2"
      && session.scene.records().length == 10 && session.scene.selectedId == "recipe:c1", "Apply");
    final low = project.current.occurrenceInstance("f3/2").shape().bounds().get_min();
    check(Math.abs(low.get_x() - previewed[0]) < 1e-5 && Math.abs(low.get_y() - previewed[1]) < 1e-5,
      "Preview does not match the result");
    check(session.document.undo() && project.current.source == original && session.document.redo()
      && project.current.source == made, "Creation must be one edit");

    // Editing from a copy. Suppressing it moves the selection to the seed; the others keep their slots.
    select("recipe:f1/3");
    click("Edit pattern Row #f1");
    click("Suppress slot 3");
    click("Apply pattern");
    final suppressed = project.current.source;
    check(slots(project.current, "f1") == "f1/1,f1/4" && session.scene.selectedId == "recipe:c1", "Suppress");
    check(session.document.undo() && project.current.source == made && session.document.redo()
      && project.current.source == suppressed, "Suppression must be one edit");

    check(offered("Show 2 copies · #f1") && !offered("Show 3 copies · #f1"), "Stale relation after redo");

    // With every copy suppressed the group stays selectable and can restore them.
    editor.submit(frame);
    editor.treeModel.selectKey("recipe-pattern:f1");
    click("Edit pattern Row #f1");
    click("Suppress slot 1");
    click("Suppress slot 4");
    click("Apply pattern");
    check(slots(project.current, "f1") == "" && editor.treeModel.selectionKey() == "recipe-pattern:f1",
      "Lost the empty pattern: " + editor.treeModel.selectionKey());
    click("Edit pattern Row #f1");
    click("Restore slot 4");
    click("Apply pattern");
    check(slots(project.current, "f1") == "f1/4", "Restore");

    // A draft does not outlive its selection or revision.
    select("recipe:c2");
    click("Edit pattern Ring #f2");
    final stale = session.patternDraft ?? throw Exception("No draft");
    select("recipe:c1");
    check(!offered("Apply pattern") && !stale.live(session), "Draft followed the selection");
    select("recipe:c2");
    click("Edit pattern Ring #f2");
    draft = session.patternDraft ?? throw Exception("No draft");
    final before = project.current.source;
    check(project.apply(before, before.setPlacement("c2", "z", 9)).unwrap(), "Seed edit");
    final current = project.current.source;
    check(!draft.apply(session) && !stale.apply(session) && project.current.source == current, "Stale apply");
    editor.submit(frame);
    check(!offered("Apply pattern") && !draft.live(session), "Stale draft survived");
    check(session.document.undo() && project.current.source == before && !draft.live(session)
      && session.document.redo(),
      "Undo revived a cancelled draft");

    session.save();
    final reopened = ProjectDocumentSession(false);
    defer reopened.dispose();
    check(reopened.tryOpenDesign(manifest), "Reopen");
    final again = reopened.mechanical ?? throw Exception("Missing reopened assembly");
    check(slots(again.current, "f1") == "f1/4" && slots(again.current, "f3") == "f3/1,f3/2"
      && again.current.source.document.source == current.document.source, "Reopen lost the edits");

    // In seed space the step turns with the seed, in the preview as in the result.
    final unturned = again.current.source;
    check(again.apply(unturned, unturned.setPlacement("c1", "yaw", 90)).unwrap(), "Turn the seed");
    reopened.scene.select("recipe:c1");
    final local = PatternDraft.create(reopened, "linearPattern", "c1", "");
    reopened.patternDraft = local;
    local.set("space", "seed");
    final ghost = PatternGhosts.corners(local)[1];
    check(local.apply(reopened), "Apply in seed space");
    final corner = again.current.occurrenceInstance("f4/2").shape().bounds().get_min();
    var x = ghost[0][0];
    var y = ghost[0][1];
    for (point in ghost) {
      x = Math.min(x, point[0]);
      y = Math.min(y, point[1]);
    }
    check(Math.abs(corner.get_x() - x) < 1e-5 && Math.abs(corner.get_y() - y) < 1e-5,
      "Seed space preview does not match the result");
    tiltedRings(reopened, again);
  }

  static function vertices(project:RecipeProject, id:String):Array<Array<Float>> {
    final found = project.current.occurrenceInstance(id).shape().vertices();
    final result:Array<Array<Float>> = [];
    for (index in 0...found.count()) {
      final vertex = found.at(index);
      defer vertex.close();
      final p = vertex.position();
      result.push([p.get_x(), p.get_y(), p.get_z()]);
    }
    return result;
  }

  /** Every ghost box of a tilted circular pattern must carry the seed's CAD vertices onto the committed copy. */
  static function tiltedRings(session:ProjectDocumentSession, project:RecipeProject):Void {
    final source = project.current.source;
    check(project.apply(source, source.setPlacement("c1", "pitch", 30)).unwrap(), "Tilt the seed");
    for (entry in [{space: "world", axis: "x"}, {space: "seed", axis: "y"}]) {
      session.scene.select("recipe:c1");
      final draft = PatternDraft.create(session, "circularPattern", "c1", "");
      session.patternDraft = draft;
      for (key => value in [
        "space" => entry.space,
        "axis" => entry.axis,
        "angle" => "70",
        "centerX" => "25",
        "centerY" => "-40",
        "centerZ" => "15"
      ]) {
        draft.set(key, value);
      }
      draft.toggle(2);
      final pattern = switch draft.preview {
        case Ok(value): value;
        case Err(reason): throw Exception(reason);
      };
      final boxes = PatternGhosts.corners(draft);
      check(pattern.slots.join(",") == "1,3" && boxes.length == 2, "Wrong previewed slots");

      // The seed's vertices as fractions of its box; each ghost box is that box after the slot's rigid motion.
      final bounds = project.current.occurrenceInstance("c1").shape().bounds();
      final min = bounds.get_min();
      final max = bounds.get_max();
      final low = [min.get_x(), min.get_y(), min.get_z()];
      final high = [max.get_x(), max.get_y(), max.get_z()];
      final fractions = [for (p in vertices(project, "c1"))
        [for (axis in 0...3)(p[axis] - low[axis]) / (high[axis] - low[axis])]];
      check(fractions.length > 0 && draft.apply(session), "Apply a tilted ring in " + entry.space + " space");

      for (index => slot in pattern.slots) {
        final box = boxes[index];
        final made = vertices(project, pattern.path(slot));
        check(made.length == fractions.length, "Copy has different CAD topology");
        for (u in fractions) {
          final expected = [for (axis in 0...3) box[0][axis] + u[0] * (box[1][axis] - box[0][axis])
            + u[1] * (box[2][axis] - box[0][axis]) + u[2] * (box[4][axis] - box[0][axis])];
          check(made.exists(p -> Math.abs(p[0] - expected[0]) < 1e-5 && Math.abs(p[1] - expected[1]) < 1e-5
            && Math.abs(p[2] - expected[2]) < 1e-5),
            'Preview of ${entry.space} slot $slot does not match the result');
        }
      }
    }
  }

  public static function run():Void {
    final example = Embed.text("../../../examples/pattern-lugs.assembly.hxon");
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    sourceEdits(example, lug);
    jointed(lug);
    editorInteraction(example, lug);
  }
}
