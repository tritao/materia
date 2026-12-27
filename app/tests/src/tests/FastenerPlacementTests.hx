package tests;

import app.Main.ReferenceEditorApp;
import app.blueprint.RecipeProject.RecipeProjection;
import app.project.ProjectDocumentSession;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import machinekit.authoring.MotorMountEdit;
import machinekit.authoring.RecipeDocument;
import projectkit.authoring.ProjectFiles;
import std.fs.Files;
import std.fs.TempDir;

/** Screw placement on the motor-and-plate template and the motor mount fixture. */
class FastenerPlacementTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  static function rejects(result:Result<RecipeDocument, String>, expected:String):Void {
    switch result {
      case Ok(_): throw new Exception("Accepted: " + expected);
      case Err(reason): check(reason.contains(expected), 'Expected "$expected", got: $reason');
    }
  }

  static function screws(view:RecipeProjection):Int {
    var total = 0;
    for (line in view.lines()) {
      if (line.partNumber.startsWith("ISO4762")) total += line.quantity;
    }
    return total;
  }

  static function count(text:String, part:String):Int return text.split(part).length - 1;

  static function load(source:String):RecipeDocument
    return RecipeDocument.loadRegistered(std.document.Document.parse(source).unwrap()).unwrap();

  static function without(source:RecipeDocument, ids:Array<String>):RecipeDocument {
    final changes:Array<std.document.StructureEdit> = [for (id in ids)
      Delete(source.document.byId(id) ?? throw new Exception("Missing fixture block #" + id))];
    final next = source.document.restructure(changes, componentkit.ComponentContract.path).unwrap();
    return RecipeDocument.loadRegistered(next).unwrap();
  }

  static function domainRules():Void {
    final template = Embed.text("../../../templates/motor.assembly.hxon");
    final initial = load(template);
    final edit = new MotorMountEdit(initial);
    final seats = edit.screwSeats("c2").unwrap();
    check(seats.length == 4 && seats[0].connector == "bolt1" && seats[0].size == "M3"
      && seats[0].lengths.contains(10) && !seats.exists(seat -> seat.occupant != null), "Template seats");
    check(edit.screwSeats("c1").match(Err(_)), "A motor is not a screw seat");
    rejects(edit.placeScrew("c1", "bolt1", "M3", 10), "motor plates only");
    rejects(edit.placeScrew("c2", "motor", "M3", 10), "No screw seat");
    rejects(edit.placeScrew("c2", "bolt9", "M3", 10), "No screw seat");
    rejects(edit.placeScrew("c2", "bolt1", "M4", 10), "takes M3");
    rejects(edit.placeScrew("c2", "bolt1", "M3", 9), "Choose a M3 length");
    rejects(edit.placeScrew("c2", "bolt1", "M3", 20), "Choose a M3 length");
    rejects(edit.placeScrew("c2", "bolt1", "M3", Math.NaN), "Choose a M3 length");
    final unmounted = without(initial, ["d1"]);
    rejects(new MotorMountEdit(unmounted).placeScrew("c2", "bolt1", "M3", 10), "Mate the plate to its motor");

    // IDs already in use are skipped, and an alias taken by another generator is left alone.
    final busy = load(template.replace("version = 1\n", 'version = 1\n  // keep this comment\n'
      + '  recipe "screw" "machinekit.assembly.motor-plate" #b3 { version = 1 }\n'));
    final placed = new MotorMountEdit(busy).placeScrew("c2", "bolt2", "M3", 10).unwrap().document.source;
    check(placed.contains('recipe "screw2" "machinekit.standard.socket-head-cap-screw" #b4')
      && placed.contains("// keep this comment") && placed.contains("thickness = 6mm"), "Alias or comments");

    // The fixture's formula type is shared by screws on its own plate, and occupied seats stay occupied.
    final fixture = Embed.text("../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxon");
    final full = load(fixture);
    rejects(new MotorMountEdit(full).placeScrew("c2", "bolt1", "M3", 10), "already holds");
    final open = without(full, ["d5", "c6"]);
    final refilled = new MotorMountEdit(open).placeScrew("c2", "bolt4", "M3", 10).unwrap().document.source;
    check(count(refilled, "screwType ") == 1 && refilled.contains("length = plate.id_c2.thickness + 4mm")
      && count(refilled, "socket-head-cap-screw") == 1, "Compatible type and alias were not reused");

    // A screw positioned over a hole without a mate occupies it too.
    final loose = load(template.replace("version = 1\n", 'version = 1\n'
      + '  recipe "screw" "machinekit.standard.socket-head-cap-screw" #b3 { version = 1 }\n'
      + '  screwType "Loose" #a3 { size = "M3" length = 10mm }\n  screw "Loose" #c3 { type = "a3" }\n'
      + '  placement #e1 { member = "c3" x = 15.5mm y = 15.5mm z = 6mm }\n'));
    final looseEdit = new MotorMountEdit(loose);
    final taken = looseEdit.screwSeats("c2").unwrap().filter(seat -> seat.occupant != null);
    check(taken.length == 1 && taken[0].occupant == "c3", "A positioned screw did not occupy its hole");
    rejects(looseEdit.placeScrew("c2", taken[0].connector, "M3", 10), "already holds");
  }

  public static function run():Void {
    domainRules();
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/motor.project.hxon";
    final path = directory + "/motor.hxon";
    final template = Embed.text("../../../templates/motor.assembly.hxon")
      .replace("version = 1\n", 'version = 1\n  // authored note\n');
    _ = ProjectFiles.create(manifest, "Motor", "Motor", "motor.hxon", template).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = new ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final frame = new LayoutFrame(1320, 900);
    editor.documents.requestOpenPath(manifest);
    final session = editor.session;
    final project = session.mechanical ?? throw new Exception("Template did not open");
    check(session.canSaveRecipeAssembly() && !session.canSaveAssembly(), "Template is not saveable");
    final initial = project.current.source;
    check(screws(project.current) == 0, "Template already has screws");

    session.scene.select("recipe:c2");
    final ui = editor.submit(frame);
    UiQuery.click(editor.ui, UiQuery.require(ui, "Place screw"));
    editor.submit(frame);
    final first = project.current.source;
    check(first != initial && screws(project.current) == 1 && session.isDirty()
      && session.placementError == null && session.scene.records().length == 3, "Inspector did not place a screw");
    // A helper stays bound to the revision it was made for.
    final previous = new MotorMountEdit(first);
    function previousOccupancy():String return [for (seat in previous.screwSeats("c2").unwrap())
      if (seat.occupant != null) seat.connector].join(",");
    check(previousOccupancy() == "bolt1", "Previous helper occupancy");

    check(session.placeScrew(initial, "c2", "bolt2", "M3", 10).match(Err(_)), "Stale edit accepted");
    check(session.placeScrew(first, "c2", "bolt1", "M3", 10).match(Err(_)), "Duplicate seat accepted");
    check(project.current.source == first && screws(project.current) == 1, "A refusal changed the assembly");
    check(session.placeScrew(first, "c2", "bolt2", "M3", 10).unwrap(), "Second screw");
    final second = project.current.source;
    check(screws(project.current) == 2 && count(second.document.source, "screwType ") == 1
      && project.current.lines().length == 3, "BOM or type reuse");
    check(previousOccupancy() == "bolt1", "Candidate edit changed a previous helper");

    check(session.document.undo() && project.current.source == first && screws(project.current) == 1
      && session.document.undo() && project.current.source == initial && screws(project.current) == 0
      && !session.document.canUndo && !session.isDirty(), "Each placement must undo as one edit");
    check(previousOccupancy() == "bolt1", "Undo changed a previous helper");
    check(session.document.redo() && session.document.redo() && project.current.source == second
      && screws(project.current) == 2, "Redo");

    session.save();
    final saved = Files.readText(path).unwrap();
    check(saved == second.document.source && saved.contains("// authored note")
      && saved.contains("motor = motor.id_c1.model") && !session.isDirty(), "Save");
    final reopened = new ProjectDocumentSession(false);
    defer reopened.dispose();
    check(reopened.tryOpenDesign(manifest), "Reopen");
    final again = reopened.mechanical ?? throw new Exception("Missing reopened assembly");
    check(screws(again.current) == 2
      && new MotorMountEdit(again.current.source).screwSeats("c2").unwrap()[1].occupant != null,
      "Reopened BOM or seats");

    Files.writeText(path, saved + "\n// changed elsewhere\n").unwrap();
    check(session.placeScrew(second, "c2", "bolt3", "M3", 10).unwrap(), "Third screw");
    var refused = false;
    try session.save() catch (_:Exception) refused = true;
    check(refused && Files.readText(path).unwrap().contains("changed elsewhere"), "Overwrote an external edit");
  }
}
