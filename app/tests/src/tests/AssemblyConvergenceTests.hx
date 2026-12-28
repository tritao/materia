package tests;

import cadkit.modeling.CompiledAssembly;
import cadkit.parametric.PlacementFrames;
import componentkit.ComponentDiagnostic;
import kinematicskit.AssemblyConstraintSolver;
import kinematicskit.AssemblyConstraintSolver.AssemblyConstraintSolveResult;
import kinematicskit.AssemblyConstraintSolver.ConstraintBody;
import kinematicskit.AssemblyConstraintSolver.ConstraintMate;
import kinematicskit.AssemblyConstraintSolver.ConstraintMateKind;
import machinekit.authoring.RecipeDocument;
import machinekit.recipe.ui.RecipeProject;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.Transform3;

/**
 * What the directed recipe rules share with CadKit and where they part. A relation routes through CadKit only while
 * these comparisons agree on pose, grounding, free motion, edits and diagnostics (see ASSEMBLY_CONSOLIDATION.md).
 */
class AssemblyConvergenceTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function parse(source:String, lug:String):RecipeDocument {
    final parsed = std.document.Document.parse(source).unwrap();
    return RecipeDocument.loadRegistered(parsed, ["b1" => lug]).unwrap();
  }

  static function pose(source:RecipeDocument, id:String):AssemblyFrame {
    final project = RecipeProject("pose", source);
    defer project.close();
    return PlacementFrames.toAssemblyFrame(project.current.placementPose(id));
  }

  static function same(a:AssemblyFrame, b:AssemblyFrame):Bool {
    if (Math.abs(a.x - b.x) > 1e-4 || Math.abs(a.y - b.y) > 1e-4 || Math.abs(a.z - b.z) > 1e-4) return false;
    final first = AssemblyFrames.toRotationMatrix(a);
    final second = AssemblyFrames.toRotationMatrix(b);
    for (i in 0...9) {
      if (Math.abs(first[i] - second[i]) > 1e-5) return false;
    }
    return true;
  }

  /** World Z of the frame's local Z axis. */
  static function upward(frame:AssemblyFrame):Float return AssemblyFrames.toRotationMatrix(frame)[8];

  static function frameToTransform(frame:AssemblyFrame):Transform3 {
    return Transform3(frame.x, frame.y, frame.z, frame.qx, frame.qy, frame.qz, frame.qw);
  }

  static function transformToFrame(t:Transform3):AssemblyFrame {
    return AssemblyFrame(t.x, t.y, t.z, t.qx, t.qy, t.qz, t.qw);
  }

  /**
   * The same two lugs as a `kinematicskit.AssemblyConstraintSolver` problem: authored placements as the seed,
   * one mate from `c2` to `c1` between local port frames, and `c2` grounded unless `ground` is false.
   */
  static function mated(source:RecipeDocument, kind:ConstraintMateKind, parent:AssemblyFrame, child:AssemblyFrame,
      ?value:Float, ground:Bool = true):{
        result:AssemblyConstraintSolveResult,
        parent:AssemblyFrame,
        child:AssemblyFrame
      } {
    final project = RecipeProject("mated", source);
    defer project.close();
    final definition = (project.current.assembly ?? throw Exception("Missing view")).definition();
    final bodies:Array<ConstraintBody> = [];
    for (occ in definition.occurrences) {
      final ports = Map<String, Transform3>();
      ports.set("first", frameToTransform(parent));
      ports.set("second", frameToTransform(child));
      bodies.push({
        id: occ.id,
        initialPose: frameToTransform(occ.initialPose),
        grounded: occ.id == "c2" && ground,
        ports: ports
      });
    }
    final mates:Array<ConstraintMate> = [{
      id: "m1",
      fromBody: "c2",
      fromPort: "first",
      toBody: "c1",
      toPort: "second",
      kind: kind,
      distance: value
    }];
    final result = AssemblyConstraintSolver.solve(bodies, mates, {lengthUnit: definition.lengthUnit ?? "mm"});
    function solved(id:String):AssemblyFrame {
      final t = result.poses.get(id);
      if (t != null) return transformToFrame(t);
      for (occurrence in definition.occurrences) {
        if (occurrence.id == id) return occurrence.initialPose;
      }
      throw Exception("Missing occurrence " + id);
    }
    return {result: result, parent: solved("c2"), child: solved("c1")};
  }

  /** The lug's bore in its own frame, and its face index. */
  static function bore(source:RecipeDocument):{face:Int, frame:AssemblyFrame} {
    final project = RecipeProject("bore", source);
    defer project.close();
    final origin = project.current.placementOrigin("c2");
    final shape = project.current.occurrenceInstance("c2").shape();
    for (index in 0...shape.faces().count()) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Cylinder) continue;
      try {
        _ = project.current.cylinder("recipe:c2", index);
      } catch (_:Exception) continue;
      final axis = face.faceAxis();
      final direction = cadkit.modeling.Vector.fromNative(axis.get_direction()).normalized();
      if (Math.abs(direction.z) < 0.999999) continue;
      final at = cadkit.modeling.Vector.fromNative(axis.get_origin());
      return {face: index, frame: AssemblyFrames.translation(at.x - origin[0], at.y - origin[1], 0)};
    }
    throw Exception("The lug has no upright bore");
  }

  static function cylinders(pair:String, lug:String):Void {
    final base = parse(pair, lug).setPlacement("c2", "yaw", 30).unwrap().setPlacement("c1", "yaw", -20).unwrap();
    final picked = bore(base);
    final project = RecipeProject("cylinders", base);
    defer project.close();
    final directed = base.constrainCylinders(project.current.cylinder("recipe:c2", picked.face),
      project.current.cylinder("recipe:c1", picked.face)).unwrap();
    function compare(source:RecipeDocument, unmated:RecipeDocument, ground:Bool = true)
      return mated(unmated, ConstraintMateKind.Coaxial, picked.frame, picked.frame, null, ground);

    // Aligned cylinders with a grounded parent and omitted twist and offset agree.
    final aligned = compare(directed, base);
    check(aligned.result.converged && same(aligned.child, pose(directed, "c1"))
      && same(aligned.parent, pose(directed, "c2")), "Aligned cylinders differ");
    // KinematicsKit reports the slide and turn left free. The directed rule has no numerical report.
    check(aligned.result.freeDofs == 2, "Unexpected free motion");

    // Grounding differs: without explicit grounding, KinematicsKit moves both bodies instead of holding the parent.
    final ungrounded = compare(directed, base, false);
    check(ungrounded.result.converged && !same(ungrounded.parent, pose(base, "c2")),
      "Ungrounded numerical solve unexpectedly held parent fixed");

    // Omitted and explicit zero differ. A coaxial mate has no way to lock either.
    final twisted = directed.setTwist(directed.coaxialMates()[0], 0).unwrap();
    check(!same(aligned.child, pose(twisted, "c1")), "Zero twist matched free twist");
    final raised = base.setPlacement("c1", "z", 10).unwrap();
    final raisedMate = directed.setPlacement("c1", "z", 10).unwrap();
    final locked = raisedMate.setOffset(raisedMate.coaxialMates()[0], 0,
      PlacementFrames.fromAssemblyFrame(pose(raisedMate, "c1"))).unwrap();
    check(same(compare(raisedMate, raised).child, pose(raisedMate, "c1")), "Free travel differs");
    check(!same(compare(locked, raised).child, pose(locked, "c1")), "Zero offset matched free travel");

    // The insertion side is a choice of direction. The coaxial mate accepts either.
    final reversed = directed.setInsertion(directed.coaxialMates()[0], "entrySide", "negative").unwrap();
    check(upward(pose(reversed, "c1")) < -0.999999 && upward(compare(reversed, base).child) > 0.999999,
      "Reversed axis matched");

    // An edit: tilting the parent keeps the child's authored Z. CadKit moves it to the nearest point of the line.
    final tilted = raised.setPlacement("c2", "pitch", 30).unwrap();
    final followed = raisedMate.setPlacement("c2", "pitch", 30).unwrap();
    final moved = compare(followed, tilted);
    check(moved.result.converged && Math.abs(pose(followed, "c1").z - 10) < 1e-6
      && Math.abs(moved.child.z - 10) > 1, "Tilted parent gave the same pose");
  }

  static function faces(pair:String, lug:String):Void {
    final base = parse(pair, lug).setPlacement("c1", "yaw", 35).unwrap();
    final directed = base.constrainFace("c1", "c2", "z", 1, 1).unwrap();
    final top = AssemblyFrames.translation(0, 0, 12);
    final bottom = AssemblyFrames.identity();
    function planar(source:RecipeDocument) return mated(source, ConstraintMateKind.Planar, top, bottom, 1);

    // A level child happens to agree: only Z moves.
    final level = planar(base);
    check(level.result.converged && same(level.child, pose(directed, "c1")), "Level face mate differs");

    // A tilted child does not. The face mate has no flat support, while a planar mate rotates the part level.
    final tipped = base.setPlacement("c1", "pitch", 5).unwrap();
    final issues:Array<ComponentDiagnostic> = [];
    expect(directed.setPlacement("c1", "pitch", 5).unwrap(), "directed.support", issues);
    final rotated = planar(tipped);
    check(rotated.result.converged && upward(rotated.child) > 0.999999, "Planar mate did not level the child");
  }

  /** Projection must fail with `code`: an unresolved dependency, found without a numerical solve. */
  static function expect(source:RecipeDocument, code:String, issues:Array<ComponentDiagnostic>):Void {
    switch source.project(issues) {
      case Ok(cad): cad.close();
        throw Exception("Expected " + code);
      case Err(_):
        check(issues.exists(issue -> issue.code == code),
          "Expected " + code + ", got " + [for (issue in issues) issue.describe()].join("; "));
    }
  }

  static function diagnostics(pair:String, lug:String):Void {
    final base = parse(pair, lug);
    function rejected(text:String, code:String):Void {
      final issues:Array<ComponentDiagnostic> = [];
      check(RecipeDocument.load(base.binding, text, issues).isErr() && issues.exists(issue -> issue.code == code),
        "Expected " + code + ", got " + [for (issue in issues) issue.describe()].join("; "));
    }
    final cycle = pair.replace("version = 1",
      'version = 1
      faceMate #f1 { parent = "c2" child = "c1" axis = "z" side = "max" gap = 1mm }
      faceMate #f2 { parent = "c1" child = "c2" axis = "z" side = "max" gap = 1mm }');
    rejected(cycle, "directed.cycle");
    // The same relations as mates are a numerical conflict, not a dependency order.
    final top = AssemblyFrames.translation(0, 0, 12);
    final bottom = AssemblyFrames.identity();
    final project = RecipeProject("cycle", base);
    defer project.close();
    final definition = (project.current.assembly ?? throw Exception("Missing view")).definition();
    final bodies:Array<ConstraintBody> = [for (occ in definition.occurrences) {
      id: occ.id,
      initialPose: frameToTransform(occ.initialPose),
      grounded: occ.id == "c2",
      ports: ["top" => frameToTransform(top), "bottom" => frameToTransform(bottom)]
    }];
    final conflictMates:Array<ConstraintMate> = [
      {id: "m1", fromBody: "c2", fromPort: "top", toBody: "c1", toPort: "bottom", kind: Planar, distance: 1},
      {id: "m2", fromBody: "c1", fromPort: "top", toBody: "c2", toPort: "bottom", kind: Planar, distance: 1}
    ];
    final numerical = AssemblyConstraintSolver.solve(bodies, conflictMates, {
      lengthUnit: definition.lengthUnit ?? "mm"
    });
    check(!numerical.converged && numerical.unsatisfiedMates.length > 0, "Contradicting mates: " + numerical.status);

    rejected(pair.replace('placement #d1 { member = "c1"', 'placement #d1 { member = "c1" z = 3mm')
      .replace("version = 1",
      'version = 1
      faceMate #f1 { parent = "c2" child = "c1" axis = "z" side = "max" gap = 1mm }'),
      "directed.driver");

    final picked = bore(base);
    final aligned = base.constrainCylinders(project.current.cylinder("recipe:c2", picked.face),
      project.current.cylinder("recipe:c1", picked.face)).unwrap();
    expect(RecipeDocument.load(base.binding,
      aligned.document.source.replace(aligned.coaxialMates()[0].parentFace, "missing")).unwrap(),
      "directed.reference", []);
    expect(aligned.setPlacement("c2", "pitch", 90).unwrap(), "directed.travel", []);
  }

  /** Fixed joints already have one solver: CadKit's kinematics of the published definition matches the CAD. */
  static function fixedJoints(mount:String):Void {
    var source = RecipeDocument.loadRegistered(std.document.Document.parse(mount).unwrap()).unwrap();
    for (thickness in [6.0, 8.0]) {
      source = source.edit("a2", ["thickness" => std.expression.Value.Number(thickness, "length")]).unwrap();
      final project = RecipeProject("fixed", source);
      defer project.close();
      final definition = (project.current.assembly ?? throw Exception("Missing view")).definition();
      final poses = CompiledAssembly.solveDefaultPoses(definition);
      for (occurrence in definition.occurrences) {
        check(same(poses.get(occurrence.id) ?? throw Exception("No pose"),
          PlacementFrames.toAssemblyFrame(project.current.placementPose(occurrence.id))),
          "Fixed joint pose of #" + occurrence.id);
      }
    }
  }

  public static function run():Void {
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon");
    cylinders(pair, lug);
    faces(pair, lug);
    diagnostics(pair, lug);
    fixedJoints(Embed.text("../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxon"));
  }
}
