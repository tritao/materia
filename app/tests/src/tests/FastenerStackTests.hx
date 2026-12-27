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

/** Through bolt, washer and nut stacks on the drilled servo mount fixture. */
class FastenerStackTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  static function rejects(result:Result<RecipeDocument, String>, expected:String):Void {
    switch result {
      case Ok(_): throw new Exception("Accepted: " + expected);
      case Err(reason): check(reason.contains(expected), 'Expected "$expected", got: $reason');
    }
  }

  static function quantity(view:RecipeProjection, prefix:String):Int {
    var total = 0;
    for (line in view.lines()) {
      if (line.partNumber.startsWith(prefix)) total += line.quantity;
    }
    return total;
  }

  static function stacks(view:RecipeProjection, count:Int):Bool return quantity(view, "ISO4762") == count
    && quantity(view, "ISO7089") == 2 * count && quantity(view, "ISO4032") == count;

  static function count(text:String, part:String):Int return text.split(part).length - 1;

  static function load(source:String):RecipeDocument
    return RecipeDocument.loadRegistered(std.document.Document.parse(source).unwrap()).unwrap();

  static function hostSelection(fixture:String):Void {
    final parsed = std.document.Document.parse(fixture).unwrap();
    final selected = new machinekit.component.ComponentRegistry();
    final defaults = machinekit.component.MachineKitComponents.defaultRegistry();
    selected.register(defaults.byId("machinekit.motion.servo-motor"));
    rejects(RecipeDocument.loadRegistered(parsed, null, selected), "machinekit.assembly.motor-plate");
    selected.register(defaults.byId("machinekit.assembly.motor-plate"));
    final limited = RecipeDocument.loadRegistered(parsed, null, selected).unwrap();
    final edit = new MotorMountEdit(limited);
    rejects(edit.placeBoltStack("c2", "bolt1"), "Unavailable assembly recipe");
    check(selected.all().length == 2, "Hardware insertion changed the host registry");
    selected.register(machinekit.standard.FlatWasher.recipeType());
    selected.register(machinekit.standard.SocketHeadCapScrew.recipeType());
    selected.register(machinekit.standard.HexNut.recipeType());
    // A fresh helper on the same revision must not pick up the later registrations either.
    rejects(new MotorMountEdit(limited).placeBoltStack("c2", "bolt1"), "Unavailable assembly recipe");
    final reopened = RecipeDocument.loadRegistered(parsed, null, selected).unwrap();
    new MotorMountEdit(reopened).placeBoltStack("c2", "bolt1").unwrap();
  }

  static function domainRules(fixture:String):Void {
    final initial = load(fixture);
    final edit = new MotorMountEdit(initial);
    check(edit.throughBolted("c2") && edit.screwSeats("c2").match(Err(_)), "Drilled flange offered screws");
    final seats = edit.boltSeats("c2").unwrap();
    final hardware = seats[0].hardware;
    // 8 mm plate + 6.6 mm flange + two 1 mm washers + 4.7 mm nut + two pitches of 0.8 mm.
    check(seats.length == 4 && hardware.size == "M5" && hardware.length == 25
      && !seats.exists(seat -> seat.occupant != null), "Derived " + hardware.size + " x " + hardware.length);
    rejects(edit.placeBoltStack("c1", "bolt1"), "motor plates only");
    rejects(edit.placeBoltStack("c2", "bolt9"), "No bolt seat");
    final mate = initial.document.byId("d1") ?? throw new Exception("Missing fixture mate");
    final detached = initial.document.restructure([Delete(mate)], componentkit.ComponentContract.path).unwrap();
    final unmounted = RecipeDocument.loadRegistered(detached).unwrap();
    rejects(new MotorMountEdit(unmounted).placeBoltStack("c2", "bolt1"), "Mate the plate to its motor");
    final tight = load(fixture.replace("thickness = 8mm", "thickness = 8mm margin = 0mm"));
    rejects(new MotorMountEdit(tight).placeBoltStack("c2", "bolt1"), "plate edge is too close");
    // This stepper's 5.1 mm holes are below the M5 clearance the fastener rules require.
    final stepper = load(fixture.replace("machinekit.motion.servo-motor", "machinekit.motion.nema-stepper")
      .replace('designation = "ELM2H-0400LA60F"', 'model = "23HS22-2804S"')
      .replace("motor.id_c1.designation", "motor.id_c1.model"));
    rejects(new MotorMountEdit(stepper).placeBoltStack("c2", "bolt1"), "do not pass");
    final unstated = load(fixture.replace("machinekit.motion.servo-motor", "machinekit.motion.nema-stepper")
      .replace('designation = "ELM2H-0400LA60F"', 'model = "34HS31-5504S"')
      .replace("motor.id_c1.designation", "motor.id_c1.model"));
    rejects(new MotorMountEdit(unstated).placeBoltStack("c2", "bolt1"), "does not state its bolt hole diameter");

    // Formulas, comments and an alias taken by another generator stay as written.
    final busy = load(fixture.replace("version = 1\n  //", 'version = 1\n'
      + '  recipe "washer" "machinekit.assembly.motor-plate" #b3 { version = 1 }\n  //'));
    final placed = new MotorMountEdit(busy).placeBoltStack("c2", "bolt2").unwrap();
    final text = placed.document.source;
    check(text.contains('recipe "washer2" "machinekit.standard.flat-washer"')
      && text.contains("// A drilled 60 mm servo flange") && text.contains("motor = motor.id_c1.designation")
      && count(text, "washer2Type ") == 1 && count(text, "childConnector = ") == 5, "Alias, comments or mates");
    final placedEdit = new MotorMountEdit(placed);
    rejects(placedEdit.placeBoltStack("c2", "bolt2"), "already holds");
    check(placedEdit.boltSeats("c2").unwrap().count(seat -> seat.occupant != null) == 1, "Occupancy");
    // A later edit that leaves the screw too short for its nut is refused.
    final thick = RecipeDocument.loadRegistered(std.document.Document.parse(text.replace("thickness = 8mm",
      "thickness = 14mm")).unwrap());
    check(thick.match(Err(_)), "Short through bolt accepted");

    // Hardware positioned on a bolt axis without a mate still occupies it.
    final loose = load(fixture.replace("version = 1\n  //", 'version = 1\n'
      + '  recipe "nut" "machinekit.standard.hex-nut" #b3 { version = 1 }\n'
      + '  nutType "Loose" #a3 { size = "M5" }\n  nut "Loose" #c3 { type = "a3" }\n'
      + '  placement #e1 { member = "c3" x = 24.748737mm y = 24.748737mm z = -12mm }\n  //'));
    final looseEdit = new MotorMountEdit(loose);
    final taken = looseEdit.boltSeats("c2").unwrap().filter(seat -> seat.occupant == "c3");
    check(taken.length == 1, "A positioned nut did not occupy its hole");
    rejects(looseEdit.placeBoltStack("c2", taken[0].connector), "already holds");
  }

  public static function run():Void {
    final fixture = Embed.text("../../../../manufacturing/machinekit/tests/authoring/servo-mount.hxon");
    hostSelection(fixture);
    domainRules(fixture);
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/servo.project.hxon";
    final path = directory + "/servo.hxon";
    _ = ProjectFiles.create(manifest, "Servo", "Servo", "servo.hxon", fixture).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = new ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final frame = new LayoutFrame(1320, 900);
    editor.documents.requestOpenPath(manifest);
    final session = editor.session;
    final project = session.mechanical ?? throw new Exception("Fixture did not open");
    final initial = project.current.source;
    check(stacks(project.current, 0), "Fixture already has hardware");

    session.scene.select("recipe:c2");
    final ui = editor.submit(frame);
    UiQuery.click(editor.ui, UiQuery.require(ui, "Place bolt stack"));
    editor.submit(frame);
    final first = project.current.source;
    check(first != initial && stacks(project.current, 1) && session.isDirty() && session.placementError == null
      && session.scene.records().length == 6, "Inspector did not place a stack: " + session.placementError);

    // Bearing faces: washer on the plate, screw on the washer, washer and nut behind the flange.
    final view = project.current;
    AssemblyViewTests.verify(view);
    final seat = new MotorMountEdit(first).boltSeats("c2").unwrap()[0];
    check(seat.occupant != null, "Seat left free");
    final heights = [for (id in ["c3", "c4", "c5", "c6"]) view.placementOrigin(id)[2]
      - view.placementOrigin("c2")[2]];
    final expected = [8.0, 9.0, -7.6, -12.3];
    for (i in 0...4) check(Math.abs(heights[i] - expected[i]) < 0.001, 'Stack height $i is ${heights[i]}');

    check(session.placeBoltStack(initial, "c2", "bolt2").match(Err(_)), "Stale edit accepted");
    check(session.placeBoltStack(first, "c2", "bolt1").match(Err(_)), "Duplicate seat accepted");
    check(project.current.source == first, "A refusal changed the assembly");
    check(session.placeBoltStack(first, "c2", "bolt2").unwrap(), "Second stack");
    final second = project.current.source;
    final text = second.document.source;
    check(stacks(project.current, 2) && count(text, "screwType ") == 1 && count(text, "washerType ") == 1
      && count(text, "nutType ") == 1 && project.current.lines().length == 5, "BOM or type reuse");

    check(session.document.undo() && project.current.source == first && stacks(project.current, 1)
      && session.document.undo() && project.current.source == initial && !session.document.canUndo
      && !session.isDirty(), "Each stack must undo as one edit");
    check(session.document.redo() && session.document.redo() && project.current.source == second, "Redo");

    final report = session.checkInterference();
    check(report.clear(), app.editor.cad.InterferenceResults.summary(report));

    session.save();
    check(Files.readText(path).unwrap() == text, "Save");
    final reopened = new ProjectDocumentSession(false);
    defer reopened.dispose();
    check(reopened.tryOpenDesign(manifest), "Reopen");
    final again = reopened.mechanical ?? throw new Exception("Missing reopened assembly");
    AssemblyViewTests.verify(again.current);
    check(stacks(again.current, 2)
      && new MotorMountEdit(again.current.source).boltSeats("c2").unwrap().count(s -> s.occupant != null) == 2,
      "Reopened BOM or seats");
  }
}
