package tests;

import app.Main.ReferenceEditorApp;
import app.blueprint.RecipeProject;
import app.blueprint.RecipeProject.RecipeProjection;
import app.project.ProjectDocumentSession;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.PlacementFrames;
import machinekit.authoring.AssemblyRelations;
import machinekit.authoring.LinkedAssemblyEdit;
import machinekit.authoring.LinkedPartSuppression;
import machinekit.authoring.PatternEdit;
import machinekit.authoring.RecipeDocument;
import machinekit.authoring.RecipeStructureCopy;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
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
      sameFrame(PlacementFrames.toAssemblyFrame(view.placementPose(id)), state.worldPose(id), id);
      if (entry.part == null) {
        final instance = view.occurrenceInstance(entry.path);
        for (name in instance.connectorNames()) {
          sameFrame(PlacementFrames.toAssemblyFrame(instance.connector(name)), state.worldConnector(id, name),
            id + "/" + name);
        }
      }
      check(view.occurrenceInstance(entry.path).shape().volume() == view.volume(id), "Instance lookup of #" + id);
    }
  }

  static function sameFrame(expected:AssemblyFrame, actual:AssemblyFrame, id:String):Void {
    check(Math.abs(expected.x - actual.x) < 1e-5 && Math.abs(expected.y - actual.y) < 1e-5
      && Math.abs(expected.z - actual.z) < 1e-5, "Published translation of #" + id);
    final a = AssemblyFrames.toRotationMatrix(expected), b = AssemblyFrames.toRotationMatrix(actual);
    for (i in 0...9) check(Math.abs(a[i] - b[i]) < 1e-6, "Published orientation of #" + id);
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
      } catch (_:Exception) {
        // Skip non-cylindrical faces while finding a cylinder on c2.
      }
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
    for (entry in published.occurrences()) {
      check(entry.part == null && entry.directed.length == 0,
        "Recipe occurrence marked as linked or directed");
    }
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
      && definition.definitions.count(entry -> entry.id == "linked:b1") == 1, "Wrong mixed definition");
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
    final bytes = text.utf8Bytes();
    final fStart = bytes.textIndex(first.start), fEnd = bytes.textIndex(first.end);
    final lStart = bytes.textIndex(last.start), lEnd = bytes.textIndex(last.end);
    final reversed = text.slice(text.startIndex(), fStart) + text.slice(lStart, lEnd)
      + text.slice(fEnd, lStart) + text.slice(fStart, fEnd) + text.slice(lEnd);
    final swapped = new RecipeProject("reordered", load(reversed, lug));
    defer swapped.close();
    final other = (swapped.current.assembly ?? throw new Exception("Missing assembly")).relations;
    check(other.all.map(rule -> rule.id).join(",") == graph.all.map(rule -> rule.id).join(",")
      && other.downstream("c1").join(",") == "c2,f1,f2" && purchases(swapped.current) == purchases(project.current),
      "Relations or BOM depended on declaration order");
    for (id in ids(project.current)) {
      for (axis in 0...3) {
        check(Math.abs(swapped.current.placementOrigin(id)[axis] - project.current.placementOrigin(id)[axis]) < 1e-6,
          "Reordering moved " + id);
      }
    }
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

  static function refused(result:Result<RecipeDocument, String>, reason:String):Void {
    switch result {
      case Ok(_): throw new Exception("Accepted: " + reason);
      case Err(message): check(message.contains(reason), 'Expected "$reason" in: $message');
    }
  }

  static function suppression(pair:String, lug:String, motor:String):Void {
    final project = new RecipeProject("suppression", load(pair, lug));
    defer project.close();
    final base = project.current.source;
    final placed = project.current.placementOrigin("c2");
    check(!LinkedPartSuppression.suppressed(base, "c2")
      && LinkedPartSuppression.set(base, "c2", false).unwrap() == base, "An active part was edited");
    final hidden = LinkedPartSuppression.set(base, "c2", true).unwrap();
    final right = '"Right lug" #c2 { document = "b1" ';
    check(hidden.document.source == pair.replace(right, right + "suppressed = true "),
      "Suppression rewrote other source: " + hidden.document.source);
    check(LinkedPartSuppression.suppressed(hidden, "c2") && !LinkedPartSuppression.suppressed(hidden, "c1")
      && LinkedPartSuppression.set(hidden, "c2", true).unwrap() == hidden, "Wrong suppressed state");
    check(project.apply(base, Ok(hidden)).unwrap(), "Suppression rejected");
    verify(project.current);
    final published = project.current.assembly ?? throw new Exception("Missing view");
    check(ids(project.current).join(",") == "c1" && published.partQuantity("b1") == 1
      && project.current.memberOf("recipe:c2") == null, "Suppressed part was projected");
    check(RecipeStructureCopy.of(hidden).unwrap().equivalent(), "Structural copy lost the suppressed part");
    check(PatternEdit.refusal(hidden, "c2")?.contains("suppressed") == true, "Offered to pattern a suppressed part");

    // The last active occurrence stays, whether it is authored here or under a linked assembly.
    refused(LinkedPartSuppression.set(hidden, "c1", true), "Keep at least one part active");
    // The placement of a suppressed part is still authored, and applies once it is restored.
    final moved = hidden.setPlacement("c2", "z", 5).unwrap();
    final restored = LinkedPartSuppression.set(moved, "c2", false).unwrap();
    check(project.apply(hidden, Ok(moved)).unwrap() && ids(project.current).join(",") == "c1"
      && project.apply(moved, Ok(restored)).unwrap(), "Placement or restore rejected");
    verify(project.current);
    final origin = project.current.placementOrigin("c2");
    check(ids(project.current).join(",") == "c1,c2" && Math.abs(origin[0] - placed[0]) < 1e-6
      && Math.abs(origin[1] - placed[1]) < 1e-6 && Math.abs(origin[2] - 5) < 1e-6,
      "Restoring lost identity or placement");
    final again = LinkedPartSuppression.set(restored, "c2", true).unwrap();
    check(LinkedPartSuppression.set(again, "c2", false).unwrap().document.source == restored.document.source,
      "Toggling drifted the source");

    // A formula is evaluated, follows its inputs and is never overwritten.
    final formula = "suppressed = !linkedPart.id_c2.suppressed";
    final driven = load(pair.replace('#c1 { document = "b1" ', '#c1 { document = "b1" $formula '), lug);
    check(LinkedPartSuppression.suppressed(driven, "c1"), "Formula was not evaluated");
    refused(LinkedPartSuppression.set(driven, "c1", false), "Edit the suppressed expression in HXON");
    final swapped = LinkedPartSuppression.set(driven, "c2", true).unwrap();
    check(!LinkedPartSuppression.suppressed(swapped, "c1") && swapped.document.source.contains(formula),
      "Formula did not follow its input");

    for (id in ["c9", "d1", "e1/c1"]) {
      refused(LinkedPartSuppression.set(base, id, true), "Unknown linked part #" + id);
      check(!LinkedPartSuppression.suppressed(base, id), "Unknown part is suppressed");
    }
    refused(RecipeDocument.load(base.binding, hidden.document.source.replace(right, right.replace("b1", "zz"))),
      "Unknown project part #zz");
    check(RecipeDocument.load(base.binding, hidden.document.source.replace("suppressed = true", "suppressed = 1"))
      .isErr(), "Accepted a numeric suppression");

    // Generated hardware keeps an assembly publishable, and its purchases, without any linked part.
    final hardware = new RecipeProject("hardware", load(motor));
    defer hardware.close();
    final bare = new RecipeProject("bare", load(motor.replace("version = 1\n",
      'version = 1\n  linkedPart "Lug" #f1 { document = "b1" suppressed = true }\n'), lug));
    defer bare.close();
    verify(bare.current);
    check(ids(bare.current).join(",") == ids(hardware.current).join(",")
      && purchases(bare.current) == purchases(hardware.current), "Suppressed part changed the hardware");
  }

  /** A relation that needs a suppressed part is refused under its own ID. Nothing is suppressed with it. */
  static function suppressedDependencies(lug:String):Void {
    final source =
      load('assembly "Dependencies" {
      version = 1
      linkedPart "Base" #c1 { document = "b1" }
      linkedPart "Seated" #c2 { document = "b1" }
      linkedPart "Shaft" #c3 { document = "b1" }
      linkedPart "Seed" #c4 { document = "b1" }
      linkedPart "Free" #c5 { document = "b1" }
      faceMate #e1 { parent = "c1" child = "c2" axis = "z" side = "max" }
      coaxialMate #e2 { parent = "c5" child = "c3" axis = "z" parentFace = "a" childFace = "b" }
      linearPattern "Row" #f9 { seed = "c4" count = 3 dx = 90mm }
    }',
      lug);
    for (id => reason in [
      "c1" => "Mate #e1 needs suppressed part #c1",
      "c2" => "Mate #e1 needs suppressed part #c2",
      "c3" => "Mate #e2 needs suppressed part #c3",
      "c4" => "Pattern #f9 needs suppressed seed #c4",
      "c5" => "Mate #e2 needs suppressed part #c5"
    ]) {
      refused(LinkedPartSuppression.set(source, id, true), reason);
    }
    final issues:Array<componentkit.ComponentDiagnostic> = [];
    final text = source.document.source.replace('#c4 { document = "b1" }', '#c4 { document = "b1" suppressed = true }');
    check(RecipeDocument.load(source.binding, text, issues).isErr() && issues.length == 1
      && issues[0].code == "assembly.suppressed" && issues[0].id == "f9", "Wrong suppressed seed diagnostic");
  }

  static function nestedSuppression(pair:String, lug:String):Void {
    final half = pair.replace('#c2 { document = "b1" }', '#c2 { document = "b1" suppressed = true }');
    final none = half.replace('#c1 { document = "b1" }', '#c1 { document = "b1" suppressed = true }');
    final row =
      'assembly "Row" {
      version = 1
      linkedAssembly "First" #e1 { document = "a2" }
      linkedAssembly "Second" #e2 { document = "a2" }
      linkedPart "Loose" #c9 { document = "b1" }
    }';
    function open(source:String, nested:String):Result<RecipeDocument, String>
      return RecipeDocument.loadRegistered(std.document.Document.parse(source).unwrap(), ["a2" => nested, "b1" => lug]);
    function expect(nested:String, paths:String):Void {
      final project = new RecipeProject("nested", open(row, nested).unwrap());
      defer project.close();
      verify(project.current);
      check(ids(project.current).join(",") == paths, "Wrong nested paths: " + ids(project.current).join(","));
    }
    expect(pair, "e1/c1,e1/c2,e2/c1,e2/c2,c9");
    expect(half, "e1/c1,e2/c1,c9");
    expect(none, "c9");
    refused(LinkedPartSuppression.set(open(row, none).unwrap(), "c9", true), "Keep at least one part active");
    refused(removed(open(row, none).unwrap(), "c9", ["a2" => none, "b1" => lug]), "Keep at least one part active");
    for (id in ["e1", "e1/c1"])
      refused(removed(open(row, pair).unwrap(), id, ["a2" => pair, "b1" => lug]), "Unknown linked part #" + id);
    refused(open(row, half.replace('#c2 { document = "b1"', '#c2 { document = "zz"')), "unknown project part #zz");
    check(open(row.replace('#e1 { document = "a2" }', '#e1 { document = "a2" suppressed = true }'), pair).isErr(),
      "Accepted a suppressed linked assembly");
  }

  static function inserted(source:RecipeDocument, name:String, document:String,
      parts:Map<String, String>):Result<RecipeDocument, String> {
    final proposal = try LinkedAssemblyEdit.insertPart(source, name, document);
    return LinkedAssemblyEdit.publish(source, proposal, parts);
  }

  static function removed(source:RecipeDocument, id:String,
      parts:Map<String, String>):Result<RecipeDocument, String> {
    final proposal = try LinkedAssemblyEdit.removePart(source, id);
    return LinkedAssemblyEdit.publish(source, proposal, parts);
  }

  static function partEdits(pair:String, lug:String, motor:String):Void {
    final parts = ["b1" => lug];
    final project = new RecipeProject("part edits", load(pair, lug));
    defer project.close();
    final base = project.current.source;
    final added = inserted(base, "Left lug", "b1", parts).unwrap();
    final last = "x = 50mm }\n";
    check(added.document.source == pair.replace(last, last + '  linkedPart "Left lug 2" #e1 { document = "b1" }\n'),
      "Insertion rewrote other source: " + added.document.source);
    check(project.apply(base, Ok(added)).unwrap() && ids(project.current).join(",") == "c1,c2,e1",
      "Inserted part was not projected");
    verify(project.current);
    check(removed(added, "e1", parts).unwrap().document.source == pair, "Insertion and removal drifted the source");
    refused(inserted(base, "Ghost", "zz", parts), "Unknown project part #zz");

    // The part goes with its placement. The comment and the other placement stay.
    final less = removed(added, "c2", parts).unwrap();
    final kept = added.document.source.replace('  linkedPart "Right lug" #c2 { document = "b1" }\n', "")
      .replace('  placement #d2 { member = "c2" x = 50mm }\n', "");
    check(less.document.source == kept, "Wrong removal: " + less.document.source);
    check(project.apply(added, Ok(less)).unwrap() && ids(project.current).join(",") == "c1,e1",
      "Removed part was projected");
    verify(project.current);
    check(project.document.undo() && project.current.source == added && project.document.undo()
      && project.current.source == base && project.document.redo() && project.document.redo()
      && project.current.source == less, "Wrong part edit history");
    refused(removed(less, "c2", parts), "Unknown linked part #c2");

    // A suppressed part can go. What is left must still show something.
    final spare =
      load('assembly "Spare" {
      version = 1
      linkedPart "Base" #c1 { document = "b1" }
      linkedPart "Spare" #c2 { document = "b1" suppressed = true } // for the long mast
      placement #d1 { member = "c1" x = 20mm * 2 }
      placement #d2 { member = #c2 x = 5mm }
    }',
      lug);
    refused(removed(spare, "c1", parts), "Keep at least one part active");
    final single = removed(spare, "c2", parts).unwrap();
    check(single.document.byId("c2") == null && single.document.byId("d2") == null
      && single.document.source.contains("// for the long mast") && single.document.source.contains("20mm * 2"),
      "Removal lost a comment or formula: " + single.document.source);
    check(LinkedAssemblyEdit.removePart(single, "c1").isErr(), "Proposed an empty assembly");
    final empty = std.document.Document.parse('assembly "Empty" { version = 1 }').unwrap();
    refused(LinkedAssemblyEdit.publish(single, {id: "c1", document: empty}, parts), "Keep at least one part active");

    // Generated hardware keeps the assembly when its last link goes, if the file still opens without links.
    final hardware = load(motor);
    final mixed = inserted(hardware, "Lug", "b1", parts).unwrap();
    check(removed(mixed, "e1", parts).unwrap().document.source == motor, "Hardware changed with its last link");
    final shared = load(motor.replace("version = 1\n",
      'version = 1\n  defaults linkedPart { document = "b1" }\n  linkedPart "Lug" #f1 {}\n'), lug);
    refused(removed(shared, "f1", parts), "Unknown block linkedPart in defaults");
  }

  /** A part that anything else names stays, whether by ID, by path or in a branch that is not taken. */
  static function removalDependencies(lug:String):Void {
    final source =
      load('assembly "Dependencies" {
      version = 1
      linkedPart "Base" #c1 { document = "b1" }
      linkedPart "Seated" #c2 { document = "b1" }
      linkedPart "Shaft" #c3 { document = "b1" }
      linkedPart "Seed" #c4 { document = "b1" }
      linkedPart "Bore" #c5 { document = "b1" }
      linkedPart "Leader" #c6 { document = "b1" }
      linkedPart "Follower" #c7 { document = if (true) "b1" else linkedPart.id_c6.document }
      linkedPart "Datum" #c8 { document = "b1" }
      linkedPart "Offset" #c9 { document = "b1" }
      linkedPart "Chosen" #c10 { document = "b1" }
      linkedPart "Alternative" #c11 { document = "b1" }
      linkedPart "Same ID as the project part" #b1 { document = "b1" }
      faceMate #e1 { parent = "c1" child = "c2" axis = "z" side = "max" }
      coaxialMate #e2 { parent = #c5 child = "c3" axis = "z" parentFace = "a" childFace = "b" }
      linearPattern "Row" #f9 { seed = "c4" count = 3 dx = 90mm }
      placement #d8 { member = "c8" x = 5mm }
      placement #d9 { member = "c9" x = placement.id_d8.x * 2 }
      placement #d10 { member = if (linkedPart.id_c1.document == "b1") "c10" else "c11" x = 9mm }
    }',
      lug);
    for (id => reason in [
      "c1" => "#e1 needs #c1 as its parent",
      "c2" => "#e1 needs #c2 as its child",
      "c3" => "#e2 needs #c3 as its child",
      "c4" => "#f9 needs #c4 as its seed",
      "c5" => "#e2 needs #c5 as its parent",
      "c6" => "linkedPart.id_c6 was deleted",
      "c8" => "placement.id_d8 was deleted",
      "c10" => "Placement #d10 chooses its member by expression",
      "c11" => "#d10 needs #c11 as its member"
    ]) {
      refused(removed(source, id, ["b1" => lug]), reason);
    }
    for (id in ["c99", "d8", "e1", "f9", "f9/1", "#c9", ""])
      refused(removed(source, id, ["b1" => lug]), "Unknown linked part #" + id);
    check(removed(source, "b1", ["b1" => lug]).isOk(), "Mistook a document comparison for a part reference");
    // Once the dependent part is gone, the one it was placed from can follow.
    final free = removed(source, "c9", ["b1" => lug]).unwrap();
    check(removed(free, "c8", ["b1" => lug]).unwrap().placementValue("c7", "x") == 0, "Kept a stale dependency");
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
    final session = new ProjectDocumentSession(false);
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
    final reopened = new ProjectDocumentSession(false);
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
    suppression(pair, lug, Embed.text("../../../templates/motor.assembly.hxon"));
    suppressedDependencies(lug);
    nestedSuppression(pair, lug);
    partEdits(pair, lug, Embed.text("../../../templates/motor.assembly.hxon"));
    removalDependencies(lug);
    recipeOnly(Embed.text("../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxon"));
    mixed(lug, Embed.text("../../../templates/motor.assembly.hxon"));
    session(pair, lug);
  }
}
