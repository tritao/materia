package tests;

import app.Main.ReferenceEditorApp;
import app.ProjectDocumentSession;
import app.RecipeProject;
import app.RecipeProject.RecipeProjection;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.PlacementFrames;
import machinekit.authoring.AssemblyRelations;
import machinekit.authoring.RecipeDocument;
import materia.assembly.AssemblyFrames;
import std.expression.Units;

/** The read-only ProjectKit view of a recipe assembly: linked-only, recipe-only and mixed. */
class AssemblyViewTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  static function load(source:String, ?lug:String):RecipeDocument {
    final parsed = switch std.document.Document.parse(source) {
      case Ok(value): value;
      case Err(problem): throw new Exception(problem.describe(source));
    };
    return RecipeDocument.loadRegistered(parsed, lug == null ? null : ["b1" => lug]).unwrap();
  }

  /** Every published world frame, rebuilt from definition and state, matches its accepted CAD instance. */
  public static function verify(view:RecipeProjection):Void {
    final published = view.assembly ?? throw new Exception("Missing assembly view");
    final state = new AssemblyState(published.definition(), published.state());
    for (entry in published.occurrences()) {
      final id = entry.occurrenceId;
      final expected = PlacementFrames.toAssemblyFrame(view.placementPose(id));
      final actual = state.worldPose(id);
      check(Math.abs(expected.x - actual.x) < 1e-5 && Math.abs(expected.y - actual.y) < 1e-5
        && Math.abs(expected.z - actual.z) < 1e-5, "Published translation of #" + id);
      final a = AssemblyFrames.toRotationMatrix(expected), b = AssemblyFrames.toRotationMatrix(actual);
      for (i in 0...9) check(Math.abs(a[i] - b[i]) < 1e-6, "Published orientation of #" + id);
      check(view.occurrenceInstance(entry.path).shape().volume() == view.volume(id), "Instance lookup of #" + id);
    }
  }

  static function ids(view:RecipeProjection):Array<String> return [for (entry in (view.assembly
    ?? throw new Exception("Missing view")).occurrences()) entry.occurrenceId];

  static function purchases(view:RecipeProjection):String return [for (line in view.lines())
    line.partNumber + " x" + line.quantity].join(", ");

  static function linkedOnly(pair:String, lug:String):Void {
    final project = new RecipeProject("linked", load(pair, lug));
    defer project.close();
    verify(project.current);
    final published = project.current.assembly ?? throw new Exception("Missing view");
    final definition = published.definition();
    check(definition.definitions.length == 1 && definition.definitions[0].id == "linked:b1"
      && definition.occurrences.length == 2 && definition.joints.length == 0, "Linked part not shared");
    check(definition.occurrences[0].initialPose.x == -50 && published.state().rootPoses.length == 2,
      "Lost authored placement or root poses");
    check(ids(project.current).join(",") == "c1,c2" && published.occurrence("c2").part == "b1"
      && published.occurrence("c2").source.id == "c2" && published.occurrence("c2").directed.length == 0,
      "Wrong occurrence lookup");
    check(project.current.occurrenceInstance("c1").definitionId.value
      == project.current.occurrenceInstance("c2").definitionId.value, "Geometry not shared");
    check(project.current.lines().length == 0, "Linked geometry entered the purchase BOM");

    // Consumers receive copies.
    definition.occurrences.pop();
    published.state().rootPoses.pop();
    published.occurrences().pop();
    final exposed = published.occurrence("c2").source;
    final authored = project.current.source.document.byId("c2") ?? throw new Exception("Missing source occurrence");
    final label = exposed.labels.pop();
    check(label != null && published.occurrence("c2").source.labels[0] == label
      && authored.labels[0] == label, "View exposed source labels");
    check(published.definition().occurrences.length == 2 && published.state().rootPoses.length == 2
      && published.occurrences().length == 2, "Reading mutated the view");
    check(project.current.source.document.source == pair, "Reading mutated the source");

    // A tilted parent gives the concentric child a solved orientation that differs from its authored one.
    var face = -1;
    var index = 0;
    while (face < 0 && index < 64) {
      try {
        _ = project.current.cylinder("recipe:c2", index);
        face = index;
      } catch (_:Exception) {}
      index++;
    }
    check(face >= 0, "No cylinder on the lug");
    final base = project.current.source;
    final mated = base.setPlacement("c2", "pitch", 30).unwrap().setPlacement("c2", "yaw", 20).unwrap();
    check(project.apply(base, Ok(mated)).unwrap(), "Tilt rejected");
    final parentPick = project.current.cylinder("recipe:c2", face);
    final childPick = project.current.cylinder("recipe:c1", face);
    final previous = project.current;
    final coaxial = mated.constrainCylinders(parentPick, childPick).unwrap();
    check(project.apply(mated, Ok(coaxial)).unwrap(), "Concentric mate rejected");
    verify(project.current);
    final next = project.current.assembly ?? throw new Exception("Missing view");
    final rule = next.occurrence("c1").directed;
    check(rule.length == 1 && rule[0].parent == "c2" && rule[0].orientation && rule[0].axes.length == 2
      && !rule[0].axes.contains(parentPick.axis), "Missing directed concentric record");
    check(next.definition().joints.length == 0 && (next.definition().mates?.length ?? 0) == 0,
      "Directed rule published as an editable constraint");
    var stale = false;
    try previous.occurrenceInstance("c1") catch (_:Exception) stale = true;
    check(stale, "A replaced revision still served CAD handles");

    // Failed refreshes keep the accepted view.
    final accepted = project.current;
    final source = coaxial.document.source;
    final missing = RecipeDocument.load(coaxial.binding,
      source.replace(coaxial.coaxialMates()[0].parentFace, "missing")).unwrap();
    switch project.apply(coaxial, Ok(missing)) {
      case Ok(_): throw new Exception("Accepted a missing face");
      case Err(reason): check(reason.contains("Missing or ambiguous"), "Wrong face diagnostic: " + reason);
    }
    check(project.current == accepted, "Failed refresh replaced the view");
    verify(project.current);
    check(RecipeDocument.load(base.binding, pair.replace('document = "b1"', 'document = "zz"')).isErr(),
      "Accepted an invalid link");
    final cycle = pair.replace("version = 1",
      'version = 1
      faceMate #f1 { parent = "c1" child = "c2" axis = "z" side = "max" gap = 1mm }
      faceMate #f2 { parent = "c2" child = "c1" axis = "z" side = "max" gap = 1mm }');
    switch RecipeDocument.load(base.binding, cycle) {
      case Ok(_): throw new Exception("Accepted cyclic drivers");
      case Err(reason): check(reason.contains("Cycle"), "Wrong cycle diagnostic: " + reason);
    }

    // Opposing dependencies on different coordinates are legal. Traversal must stop at the starting path.
    final opposing = cycle.replace('child = "c1" axis = "z"', 'child = "c1" axis = "y"');
    final loop = new RecipeProject("opposing", load(opposing, lug));
    defer loop.close();
    final graph = (loop.current.assembly ?? throw new Exception("Missing relations")).relations;
    check(graph.downstream("c1").join(",") == "c2" && graph.downstream("c2").join(",") == "c1",
      "Opposing axes repeated the starting occurrence");
    impact(graph, "c1", "c2", "");

    var reject = false;
    final guarded = new RecipeProject("guarded", base, _ -> reject ? Err("Injected publication failure") : Ok());
    defer guarded.close();
    final kept = guarded.current;
    reject = true;
    check(guarded.apply(base, base.setPlacement("c2", "z", 5)).isErr() && guarded.current == kept
      && !kept.isClosed() && !guarded.document.canUndo, "Injected failure replaced the view");
    verify(kept);
  }

  static function impact(graph:AssemblyRelations, path:String, direct:String, transitive:String):Void {
    final found = graph.impact(path);
    check(found.direct.join(",") == direct && found.transitive.join(",") == transitive,
      'Impact of #$path: ${found.direct.join(",")} then ${found.transitive.join(",")}');
  }

  /** #c2 is mated to #c1 twice, and #c3 depends on #c1 both directly and through #c2. */
  static function impacts(lug:String):Void {
    final project = new RecipeProject("impact",
      load('assembly "Impact" {
      version = 1
      linkedPart "Base" #c1 { document = "b1" }
      linkedPart "Middle" #c2 { document = "b1" }
      linkedPart "Top" #c3 { document = "b1" }
      linkedPart "Cap" #c4 { document = "b1" }
      linearPattern "Row" #f9 { seed = "c2" count = 4 dx = 90mm suppress = [2] }
      faceMate #e1 { parent = "c1" child = "c2" axis = "z" side = "max" gap = 1mm }
      faceMate #e2 { parent = "c1" child = "c2" axis = "y" side = "max" gap = 1mm }
      faceMate #e3 { parent = "c2" child = "c3" axis = "z" side = "max" gap = 1mm }
      faceMate #e4 { parent = "c1" child = "c3" axis = "y" side = "max" gap = 1mm }
      faceMate #e5 { parent = "c3" child = "c4" axis = "z" side = "max" gap = 1mm }
    }',
      lug));
    defer project.close();
    final graph = (project.current.assembly ?? throw new Exception("Missing relations")).relations;
    impact(graph, "c1", "c2,c3", "c4,f9/1,f9/3");
    impact(graph, "c2", "c3,f9/1,f9/3", "c4");
    impact(graph, "f9/1", "", "");
  }

  static function recipeOnly(mount:String):Void {
    final project = new RecipeProject("recipe", load(mount));
    defer project.close();
    final view = project.current;
    verify(view);
    final published = view.assembly ?? throw new Exception("Missing view");
    final definition = published.definition();
    final graph = published.relations;
    check(graph.all.length == 5 && graph.usedBy("c2").length == 4 && graph.dependsOn("c2")[0].id == "d1"
      && graph.downstream("c1").join(",") == "c2,c3,c4,c5,c6", "Fixed mates were not traced from source");
    check(definition.occurrences.length == 6 && definition.joints.length == 5
      && published.state().rootPoses.length == 0, "Lost machine joints");
    for (component in definition.definitions) check(component.connectors.length > 0, "Lost machine connectors");
    for (entry in published.occurrences()) check(entry.part == null && entry.directed.length == 0,
      "Recipe occurrence marked as linked or directed");
  }

  static function mixed(lug:String, motor:String):Void {
    // Each child and its mate are declared ahead of the parent they depend on.
    final text = motor.replace("version = 1\n",
      'version = 1
  linkedPart "Stacked lug" #f2 { document = "b1" }
  linkedPart "Seated lug" #f1 { document = "b1" }
  faceMate #a8 { parent = "f1" child = "f2" axis = "z" side = "max" gap = 1mm }
  faceMate #a9 { parent = "c2" child = "f1" axis = "z" side = "max" gap = 2mm }
  placement #e1 { member = "c1" x = 10mm yaw = 30deg }
');
    final project = new RecipeProject("mixed", load(text, lug));
    defer project.close();
    final hardware = new RecipeProject("hardware", load(motor));
    defer hardware.close();
    verify(project.current);
    final published = project.current.assembly ?? throw new Exception("Missing view");
    final definition = published.definition();
    check(definition.occurrences.length == 4 && definition.joints.length == 1
      && definition.definitions.filter(entry -> entry.id == "linked:b1").length == 1, "Wrong mixed definition");
    final graph = published.relations;
    check(graph.dependsOn("f2")[0].id == "a8" && graph.usedBy("c2")[0].id == "a9"
      && graph.downstream("c2").join(",") == "f1,f2" && graph.downstream("c1").join(",") == "c2,f1,f2",
      "Missing mixed dependencies");
    final detached = graph.downstream("c2");
    detached.pop();
    check(graph.downstream("c2").length == 2 && project.current.source.document.source == text
      && !project.document.canUndo, "Inspection changed the projection or history");
    final mates = project.current.source.document.roots[0].children.filter(block -> block.kind == "faceMate"
      || block.kind == "fixedMate");
    check(mates.length == 3, "Expected three mates to reorder");
    final first = mates[0].range();
    final last = mates[2].range();
    final reversed = text.substring(0, first.start) + text.substring(last.start, last.end)
      + text.substring(first.end, last.start) + text.substring(first.start, first.end) + text.substring(last.end);
    final swapped = new RecipeProject("reordered", load(reversed, lug));
    defer swapped.close();
    final other = (swapped.current.assembly ?? throw new Exception("Missing assembly")).relations;
    check(other.all.map(rule -> rule.id).join(",") == graph.all.map(rule -> rule.id).join(",")
      && other.downstream("c1").join(",") == "c2,f1,f2" && purchases(swapped.current) == purchases(project.current),
      "Relations or BOM depended on declaration order");
    for (id in ids(project.current)) for (axis in 0...3)
      check(Math.abs(swapped.current.placementOrigin(id)[axis] - project.current.placementOrigin(id)[axis]) < 1e-6,
      "Reordering moved " + id);
    final seated = published.occurrence("f1").directed, stacked = published.occurrence("f2").directed;
    check(seated.length == 1 && seated[0].parent == "c2" && seated[0].relation == "a9" && stacked.length == 1
      && stacked[0].parent == "f1" && !stacked[0].orientation && stacked[0].axes.join("") == "z",
      "Missing directed face records");
    check(published.state().rootPoses.length == 2, "Only linked parts take root poses");
    final before = purchases(project.current);
    _ = published.definition();
    _ = published.state();
    check(before != "" && before == purchases(project.current) && before == purchases(hardware.current),
      "Linked parts changed purchase quantities: " + before);
  }

  static function session(pair:String, lug:String):Void {
    scoped var temp = std.fs.TempDir.create().unwrap();
    final directory = std.fs.Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/pair.project.hxon";
    std.fs.Files.writeText(manifest, Embed.text("../../../../linked-parts.project.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    std.fs.Files.writeText(directory + "/pair.hxon", pair).unwrap();
    std.fs.Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    check(session.tryOpenDesign(manifest), "Linked assembly did not open");
    final project = session.mechanical ?? throw new Exception("Missing assembly");
    check(session.mechanicalDocumentId() == "a1", "Wrong manifest document ID");
    final source = project.current.source;
    check(project.apply(source, source.setPlacement("c2", "z", 5)).unwrap(), "Placement edit failed");
    verify(project.current);
    session.document.undo();
    verify(project.current);
    check(project.current.source == source && !session.document.canUndo, "Reading entered history");
  }

  /** Continue from a saved, open assembly with its part in the active tab. */
  public static function sharedPartEdit(editor:ReferenceEditorApp, assembly:ProjectDocumentSession,
      partSession:ProjectDocumentSession, manifest:String):Void {
    final mechanical = assembly.mechanical ?? throw new Exception("Missing assembly");
    final expected = ids(mechanical.current);
    final volume = mechanical.current.volume("c1");
    final part = partSession.scene.part ?? throw new Exception("Missing part");
    function refreshed(factor:Float):Void {
      editor.documents.save();
      final current = (assembly.mechanical ?? throw new Exception("Lost assembly")).current;
      verify(current);
      check(ids(current).join(",") == expected.join(",") && Math.abs(current.volume("c1") - volume * factor) < 0.01
        && Math.abs(current.volume("c2") - current.volume("c1")) < 0.01 && current.lines().length == 0,
        "Shared part edit changed identity, sharing or purchases");
    }
    check(part.edit("b1", "amount", Units.lengthMm(27), part.revision).unwrap(), "Edit shared part");
    refreshed(1.5);
    partSession.document.undo();
    refreshed(1);
    final reopened = new ProjectDocumentSession(null, false);
    defer reopened.dispose();
    check(reopened.tryOpenDesign(manifest), "Reopen failed");
    final saved = reopened.mechanical ?? throw new Exception("Missing reopened assembly");
    verify(saved.current);
    check(ids(saved.current).join(",") == expected.join(","), "Identity changed on reopen");
  }

  public static function run():Void {
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon");
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    linkedOnly(pair, lug);
    impacts(lug);
    recipeOnly(Embed.text("../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxon"));
    mixed(lug, Embed.text("../../../templates/motor.assembly.hxon"));
    session(pair, lug);
  }
}
