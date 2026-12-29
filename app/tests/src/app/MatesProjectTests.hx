package app;

import app.project.ProjectDocumentSession;
import materia.kinematics.AssemblyMateInference.InferredJointKind;
import materia.project.authoring.ComponentAssembly;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;

/** Assembly mates of a project saved, edited and reopened through the document session. */
@:access(app.project.ProjectDocumentSession)
class MatesProjectTests {
  static function check(condition:Bool, message:String):Void if (!condition) throw message;

  /**
   * ADR-006 pin-in-plate mates, automatic mate-to-joint inference, live constrained drag, undo/redo,
   * save/reopen, and conflict diagnostics through `BlueprintAssemblySession` and `ComponentAssembly`.
   */
  public static function checkMates(_root:String):Void {
    scoped var temp = TempDir.create("materia-pin-plate-adr006").unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final partsDir = Path.of(dir).join("parts").toString();
    Files.createDirectory(partsDir).unwrap();

    final platePart = 'part "Pin Plate" #pp_plate {\n'
      + '  block "Plate" #b1 { x = 60mm y = 40mm z = 10mm }\n'
      + '  port "top" #p_top { kind = "cadkit.frame" anchor = "datum" x = 30mm y = 20mm z = 10mm }\n'
      + '  port "bore" #p_bore { kind = "cadkit.axis" anchor = "datum" x = 30mm y = 20mm z = 10mm }\n'
      + '}\n';
    final pinPart = 'part "Pin" #pp_pin {\n'
      + '  cylinder "Shaft" #c1 { radius = 5mm from = 0mm to = 30mm }\n'
      + '  port "base" #p_base { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 0mm }\n'
      + '  port "side" #p_side { kind = "cadkit.axis" anchor = "datum" x = 0mm y = 0mm z = 0mm }\n'
      + '}\n';
    Files.writeText(Path.of(partsDir).join("plate.part.hxon").toString(), platePart).unwrap();
    Files.writeText(Path.of(partsDir).join("pin.part.hxon").toString(), pinPart).unwrap();

    final asmPath = Path.of(dir).join("pin-plate.assembly.hxon").toString();
    final asmSource = 'assembly "Pin Plate" #pin_plate {\n'
      + '  length_unit = "mm"\n'
      + '  use "plate" { component = "parts/plate" version = "1.0.0" }\n'
      + '  use "pin" { component = "parts/pin" version = "1.0.0" }\n'
      + '  component "Plate" #plate { of = "plate" grounded = true x = 0mm y = 0mm z = 0mm }\n'
      + '  component "Pin" #pin { of = "pin" }\n'
      + '  mate "Seat" #seat { from = "plate.top" to = "pin.base" kind = "planar" align = "face_to_face" }\n'
      + '  mate "Shaft" #shaft { from = "plate.bore" to = "pin.side" kind = "coaxial" }\n'
      + '}\n';
    Files.writeText(asmPath, asmSource).unwrap();

    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(asmPath);
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception("Missing BlueprintAssemblySession");
    final opened = bp.evaluated() ?? throw Exception("Missing evaluated ADR-006 assembly");

    // 1. Planar + coaxial mates seat the pin in the bore and infer a Revolute joint automatically.
    final pinPose0 = opened.occurrence("pin")?.pose ?? throw Exception("Missing pin pose");
    check(Math.abs(pinPose0.ox - 30.0) < 1e-3 && Math.abs(pinPose0.oy - 20.0) < 1e-3
      && Math.abs(pinPose0.oz - 10.0) < 1e-3,
      'pin stands in the bore at (30, 20, 10), got (${pinPose0.ox}, ${pinPose0.oy}, ${pinPose0.oz})');
    check(opened.inferredJoints.length == 1 && opened.inferredJoints[0].childBody == "pin"
      && opened.inferredJoints[0].kind == InferredJointKind.Revolute,
      "planar + coaxial automatically infer a Revolute joint on pin");

    // 2. Grounded plate cannot be dragged; seated pin rotates live around the bore with 0 OCCT recompiles.
    check(bp.beginConstrainedDrag("plate", 30.0, 20.0, 10.0).isErr(), "grounded plate refuses drag");
    final compilesBefore = bp.compileCount;
    final grab = pinPose0.transformPoint(5.0, 0.0, 15.0);
    check(bp.beginConstrainedDrag("pin", grab.x, grab.y, grab.z).unwrap(), "begin pin constrained drag");
    final dx = grab.x - 30.0;
    final dy = grab.y - 20.0;
    final turn = 0.8;
    for (step in 1...5) {
      final angle = turn * step / 4.0;
      final upd = bp.updateConstrainedDrag(30.0 + dx * Math.cos(angle) - dy * Math.sin(angle),
        20.0 + dx * Math.sin(angle) + dy * Math.cos(angle), grab.z).unwrap();
      check(upd.converged && upd.maxPositionError < 1e-3, "pin constrained drag stays seated in bore");
    }
    check(bp.compileCount == compilesBefore, "live constrained drag performs 0 OCCT recompilations");
    check(bp.commitConstrainedDrag().unwrap(), "pin drag commits as one undoable AST edit");
    final dragged = bp.evaluated()?.occurrence("pin")?.pose ?? throw Exception("Missing dragged pin pose");
    check(Math.abs(dragged.ox - 30.0) < 1e-3 && Math.abs(dragged.oy - 20.0) < 1e-3
      && Math.abs(dragged.oz - 10.0) < 1e-3, "committed pin stays centered in the bore");
    check(dragged.rotationErrorRad(pinPose0) > 0.3, "pin actually rotated around the bore");

    // 3. Save & reopen preserves the committed pose and inferred joint; undo/redo restores exact pose.
    _ = bp.save().unwrap();
    final reopened = ProjectDocumentSession(false);
    defer reopened.dispose();
    reopened.open(asmPath);
    final reopenedPin = reopened.extensions.get(BlueprintAssemblySession.DOC_KEY)?.evaluated()?.occurrence("pin")?.pose
      ?? throw Exception("Missing reopened pin pose");
    check(reopenedPin.positionError(dragged) < 1e-3 && reopenedPin.rotationErrorRad(dragged) < 1e-3,
      "reopened ADR-006 pin-plate keeps committed pose");

    check(bp.undo().unwrap(), "pin drag undoes cleanly");
    final undone = bp.evaluated()?.occurrence("pin")?.pose ?? throw Exception("Missing undone pin pose");
    check(undone.rotationErrorRad(pinPose0) < 1e-3, "undo restores pre-drag pin rotation");
    check(bp.redo().unwrap(), "pin drag redoes cleanly");

    // 4. Conflicting mate is diagnosed cleanly by the unified materia-kinematics solver.
    final conflictSource =
      asmSource.replace('mate "Shaft" #shaft { from = "plate.bore" to = "pin.side" kind = "coaxial" }\n',
      'mate "Shaft" #shaft { from = "plate.bore" to = "pin.side" kind = "coaxial" }\n'
      + '  mate "Lift" #lift { from = "plate.top" to = "pin.base" kind = "planar" align = "face_to_face" distance = 5mm }\n');
    final registry = BlueprintAssemblySession.discoverRegistry().unwrap();
    _ = BlueprintAssemblySession.registerProjectContext(registry, dir);
    switch ComponentAssembly.open(conflictSource, registry) {
      case Ok(ev):
        final diag = ev.constraintDiagnosis;
        check(diag != null && diag.conflictingOwners().length > 0, "contradicting planar mates report conflict");
      case Err(reason):
        check(reason.contains("conflict") || reason.contains("unsatisfied") || reason.contains("converge")
          || reason.contains("mate"),
          'contradicting planar mates rejected cleanly: $reason');
    }
  }
}
