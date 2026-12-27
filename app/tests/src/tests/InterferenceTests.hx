package tests;

import app.blueprint.RecipeScene;
import app.editor.cad.InterferenceResults;
import app.project.ProjectDocumentSession;
import cadkit.Shape;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.assembly.InterferenceCheck;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.assembly.InterferenceCheck.InterferenceSolid;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PairAllowances;
import machinekit.assembly.PosedParts;
import machinekit.motion.NemaStepper;
import machinekit.standard.SocketHeadCapScrew;

/** The explicit interference check: pair volumes, incomplete answers and the session's revision rules. */
class InterferenceTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  static function solid(id:String, shape:Shape):InterferenceSolid return {id: id, borrow: () -> shape};

  static function geometry():Void {
    scoped var cube = Part.box(10, 10, 10);
    scoped var disjoint = cube.translated(new Vector(30, 0, 0));
    scoped var touching = cube.translated(new Vector(10, 0, 0));
    scoped var shifted = cube.translated(new Vector(5, 0, 0));
    final volume = cube.volume();

    scoped var chip = Part.box(0.02, 0.02, 0.02);
    final tiny = InterferenceCheck.run([solid("a", cube.shape), solid("chip", chip.shape)]);
    check(tiny.clear() && tiny.checkedPairs == 1 && cube.intersectionVolume(chip) > 0,
      "Mechanical tolerance must remain independent of raw positive volume");
    final apart = InterferenceCheck.run([solid("a", cube.shape), solid("b", disjoint.shape)]);
    check(apart.clear() && apart.checkedPairs == 1 && apart.allowed.length == 0, "Disjoint parts");
    final faces = InterferenceCheck.run([solid("a", cube.shape), solid("b", touching.shape)]);
    check(faces.clear() && faces.checkedPairs == 1, "Touching faces: " + InterferenceResults.summary(faces));

    // The boxes overlap at the corner, outside the cylinder.
    scoped var round = Part.cylinder(5, 10);
    scoped var small = Part.box(1, 1, 10);
    scoped var corner = small.translated(new Vector(4.6, 4.6, 0));
    final corners = InterferenceCheck.run([solid("a", round.shape), solid("b", corner.shape)]);
    check(corners.clear() && corners.checkedPairs == 1, "Overlapping boxes with disjoint solids");

    final aBox = PosedParts.boxOf(cube), bBox = PosedParts.boxOf(shifted), farBox = PosedParts.boxOf(disjoint);
    final moving = {id: "a", box: () -> aBox, borrow: solid("a", cube.shape).borrow};
    final preview = InterferenceCheck.against(moving, [
      {id: "near", box: () -> bBox, borrow: solid("b", shifted.shape).borrow},
      {id: "far", box: () -> farBox, borrow: () -> throw new Exception("Borrowed distant solid")}
    ], (_, _) -> Math.POSITIVE_INFINITY);
    check(preview.clear() && preview.checkedPairs == 2 && preview.allowed.length == 1,
      "Preview ignored an allowance or borrowed distant geometry");
    final missing = InterferenceCheck.against(moving, [
      {id: "lost", box: () -> throw new Exception("No bounds"), borrow: solid("b", shifted.shape).borrow}
    ]);
    check(!missing.clear() && missing.unchecked.length == 1 && missing.missing.length == 1,
      "Preview with missing geometry looked clear");

    final solids = [solid("a", cube.shape), solid("b", shifted.shape), solid("c", disjoint.shape)];
    final found = InterferenceCheck.run(solids);
    check(found.complete() && !found.clear() && found.checkedPairs == 3 && found.interfering.length == 1
      && found.interfering[0].a == "a" && found.interfering[0].b == "b"
      && Math.abs(found.interfering[0].volume - volume / 2) < 1e-6, "Known positive volume");
    check(!cube.shape.isClosed() && !shifted.shape.isClosed(), "Check closed a borrowed shape");

    final allowed = InterferenceCheck.run(solids, (a, b) -> a == "a" && b == "b" ? Math.POSITIVE_INFINITY : null);
    check(allowed.clear() && allowed.allowed.length == 1 && allowed.allowed[0].volume > 0, "Allowed engagement");
    final exceeded = InterferenceCheck.run(solids, (_, _) -> 1.0);
    check(exceeded.interfering.length == 1 && exceeded.interfering[0].allowance == 1, "Exceeded allowance");

    final invalid = InterferenceCheck.run(solids, (_, _) -> Math.NaN);
    check(!invalid.clear() && invalid.checkedPairs == 2 && invalid.unchecked.length == 1, "Invalid allowance");
    final unavailable = InterferenceCheck.run(solids, (_, _) -> throw new Exception("No allowance data"));
    check(unavailable.checkedPairs == 2 && unavailable.unchecked.length == 1, "Pair counted twice");
    final large = InterferenceResults.describe({a: "a", b: "b", volume: 3000000.125, allowance: 0.001}, id -> id);
    check(large.contains("3000000.125"), "Volume display overflow: " + large);

    final failed = InterferenceCheck.run([solid("a", cube.shape), solid("b", shifted.shape)], null,
      (_, _, _, _) -> throw new Exception("Injected boolean failure"));
    check(!failed.clear() && !failed.complete() && failed.checkedPairs == 0 && failed.unchecked.length == 1
      && failed.unchecked[0].reason.contains("Injected"), "Failed intersection counted as clear");

    final lost = InterferenceCheck.run([
      solid("a", cube.shape),
      {id: "gone", borrow: () -> throw new Exception("No shape")},
      solid("c", disjoint.shape)
    ]);
    check(!lost.clear() && lost.missing.length == 1 && lost.missing[0].id == "gone" && lost.unchecked.length == 2
      && lost.checkedPairs == 1, "Missing geometry counted as clear");
    final alone = InterferenceCheck.run([{id: "gone", borrow: () -> throw new Exception("No shape")}]);
    check(!alone.clear(), "A lone missing part was reported clear");
  }

  static function group():Void {
    scoped var cube = Part.box(10, 10, 10);
    scoped var shifted = cube.translated(new Vector(5, 0, 0));
    scoped var touching = cube.translated(new Vector(10, 0, 0));
    scoped var disjoint = cube.translated(new Vector(30, 0, 0));
    var boxed = 0;
    var borrowed = 0;
    function bounded(id:String, part:Part):machinekit.assembly.InterferenceCheck.BoundedSolid {
      function box() {
        boxed++;
        return PosedParts.boxOf(part);
      }
      function borrow() {
        borrowed++;
        return part.shape;
      }
      return {id: id, box: box, borrow: borrow};
    }

    final found = InterferenceCheck.movingGroup([bounded("a", cube), bounded("b", shifted)],
      [bounded("s", touching), bounded("t", touching), bounded("far", disjoint)]);
    check(found.complete() && found.checkedPairs == 7 && found.interfering.length == 3
      && found.interfering.count(pair -> pair.a == "b") == 2
      && found.interfering.exists(pair -> pair.a == "a" && pair.b == "b"), InterferenceResults.summary(found));
    check(boxed == 5 && borrowed == 4, "Group bounded or borrowed more than needed");
    check(!cube.shape.isClosed() && !touching.shape.isClosed(), "Group closed a borrowed shape");

    var attempts = 0;
    final lostBox = PosedParts.boxOf(cube);
    final lost = InterferenceCheck.movingGroup([{id: "lost", box: () -> lostBox, borrow: () -> {
      attempts++;
      throw new Exception("No shape");
    }
    },
      bounded("b", shifted)], [bounded("s", touching), bounded("t", touching)]);
    check(!lost.clear() && attempts == 1 && lost.missing.length == 1 && lost.unchecked.length == 3
      && lost.checkedPairs == 2, "Group missing geometry: " + InterferenceResults.summary(lost));
  }

  static function open(directory:String, name:String, assembly:String, lug:String):ProjectDocumentSession {
    final manifest = directory + "/" + name + ".project.hxon";
    std.fs.Files.writeText(manifest, Embed.text("../../../../linked-parts.project.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", name + ".hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    std.fs.Files.writeText(directory + "/" + name + ".hxon", assembly).unwrap();
    std.fs.Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
    final session = new ProjectDocumentSession(false);
    check(session.tryOpenDesign(manifest), "Assembly did not open: " + name);
    return session;
  }

  static function report(session:ProjectDocumentSession):InterferenceReport return session.interferenceReport()
    ?? throw new Exception("Missing interference report");

  static function revisions(directory:String, pair:String, lug:String):Void {
    final session = open(directory, "pair", pair, lug);
    defer session.dispose();
    final project = session.mechanical ?? throw new Exception("Missing assembly");
    check(session.canCheckInterference() && session.interferenceReport() == null, "Checked without a request");
    check(session.checkInterference().clear() && !session.document.canUndo, "Separated lugs");

    final source = project.current.source;
    check(project.apply(source, source.setPlacement("c2", "x", -50)).unwrap(), "Overlap edit failed");
    check(session.interferenceReport() == null, "Edit kept a stale report");
    final found = session.checkInterference();
    check(found.interfering.length == 1
      && Math.abs(found.interfering[0].volume - project.current.volume("c1")) < 0.01, "Coincident lugs");
    check(session.selectInterference(found.interfering[0])
      && session.scene.selectedId == RecipeScene.objectId("c1")
      && session.scene.highlightedObjects?.length == 2, "Result selection");

    function stale(change:() -> Void, label:String):Void {
      final held = report(session);
      change();
      check(session.interferenceReport() == null && session.scene.highlightedObjects == null,
        label + " kept a stale report");
      check(held.interfering.length == 0 || !session.selectInterference(held.interfering[0]),
        label + " selected a stale pair");
      session.checkInterference();
    }
    stale(() -> session.document.undo(), "Undo");
    check(report(session).clear(), "Undo result");
    stale(() -> session.document.redo(), "Redo");
    session.selectInterference(report(session).interfering[0]);
    stale(() -> session.invalidateInterference(), "Pose change");
    session.selectInterference(report(session).interfering[0]);
    final held = report(session);
    check(session.tryOpenDesign(directory + "/pair.project.hxon"), "Reopen failed");
    check(session.interferenceReport() == null && !session.selectInterference(held.interfering[0]),
      "Refresh kept a stale report");
  }

  static function hardware(directory:String, mount:String, lug:String):Void {
    final session = open(directory, "mount", mount, lug);
    defer session.dispose();
    final project = session.mechanical ?? throw new Exception("Missing assembly");
    final view = project.current.assembly ?? throw new Exception("Missing view");
    check(view.engagementAllowance("c3", "c2") == Math.POSITIVE_INFINITY
      && view.engagementAllowance("c1", "c2") == null, "Hardware allowances");
    final result = session.checkInterference();
    check(result.complete() && result.checkedPairs == 15, InterferenceResults.summary(result));
    // The screws thread into the motor but are only mated to the plate, so no rule covers that engagement.
    check(result.interfering.length == 4 && result.interfering.count(pair -> pair.a == "c1") == 4,
      InterferenceResults.summary(result));
  }

  /** A screw mated into the motor's tapped hole engages it: the machine's own rule allows the shared volume. */
  static function threaded():Void {
    final machine = new MachineAssembly();
    machine.addComponent("motor", NemaStepper.frame(17));
    machine.addComponent("screw", SocketHeadCapScrew.metric("M3", 10));
    machine.addMate("seat", "fixed", "motor", "bolt1", "screw", "head");
    final poses = machine.solvedPoses();
    scoped var cache = new PosedParts();
    final shapes = new Map<String, Part>();
    function close():Void for (part in shapes) part.close();
    defer close();
    for (entry in machine.components()) {
      shapes.set(entry.id,
        cache.posed(entry.component, poses.get(entry.id) ?? throw new Exception("Missing pose")));
    }
    function shapeOf(id:String):Shape return (shapes.get(id) ?? throw new Exception("Missing part")).shape;
    final rules = PairAllowances.ofAssembly(machine);
    final result = InterferenceCheck.run([solid("motor", shapeOf("motor")), solid("screw", shapeOf("screw"))],
      rules.volume);
    check(result.clear() && result.allowed.length == 1 && result.allowed[0].volume > 0,
      "Threaded engagement: " + InterferenceResults.summary(result));
  }

  static function mixed(directory:String, motor:String, lug:String):Void {
    final text = motor.replace("version = 1\n",
      'version = 1
  linkedPart "Buried lug" #f1 { document = "b1" }
');
    final session = open(directory, "mixed", text, lug);
    defer session.dispose();
    final result = session.checkInterference();
    check(result.complete() && result.checkedPairs == 3, InterferenceResults.summary(result));
    check(result.interfering.exists(pair -> (pair.a == "f1" || pair.b == "f1") && pair.volume > 0
      && pair.allowance == InterferenceCheck.VOLUME_TOLERANCE), "Linked and hardware overlap missed");
  }

  public static function run():Void {
    geometry();
    group();
    threaded();
    scoped var temp = std.fs.TempDir.create().unwrap();
    final directory = std.fs.Files.canonical(temp.path).unwrap().toString();
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    revisions(directory, Embed.text("../../../examples/lug-pair.assembly.hxon"), lug);
    hardware(directory, Embed.text("../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxon"), lug);
    mixed(directory, Embed.text("../../../templates/motor.assembly.hxon"), lug);
  }
}
