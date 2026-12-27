package tests;

import app.Main.ReferenceEditorApp;
import app.blueprint.RecipeProject;
import app.project.ProjectDocumentSession;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.PlacementFrames;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import machinekit.authoring.RecipeDocument;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.fs.Files;
import std.fs.TempDir;
import tests.PrismaticJointTests.check;
import tests.PrismaticJointTests.cylinder;
import tests.PrismaticJointTests.load;
import tests.PrismaticJointTests.rejects;

/** Explicit conversion of a concentric mate with a fixed offset and free twist to a revolute joint. */
class RevoluteJointTests {
  /** `source` with a concentric mate holding linked part c1 on `parent`, its initial yaw written as a formula. */
  static function mated(source:String, lug:String, parent:String):RecipeDocument {
    final project = new RecipeProject("picks", load(source, lug));
    defer project.close();
    return authored(project.current.source.constrainCylinders(cylinder(project, parent),
      cylinder(project, "c1")).unwrap(), lug);
  }

  static function authored(constrained:RecipeDocument, lug:String):RecipeDocument {
    final turned = constrained.setPlacement("c1", "yaw", 10).unwrap().document.source;
    return load(turned.replace("yaw = 10deg", "yaw = 5deg * 2")
      .replace("version = 1\n", "version = 1\n  // authored note\n"), lug);
  }

  /** A lug whose bore is away from its own origin, so turning it also moves that origin. */
  static function offCentre(pair:String, lug:String):Void {
    final eccentric = lug.replace('point #14 { x = 0mm y = 0mm }',
      'point #14 { x = 0mm y = 0mm }\n    point #15 { x = -30mm y = 0mm }')
      .replace('circle #25 { center = "14"', 'circle #25 { center = "15"');
    final picks = new RecipeProject("eccentric picks", load(pair, eccentric));
    defer picks.close();
    var found:Null<RecipeDocument> = null;
    // Try each pair of cylinders until the joint sits on the moved bore.
    for (first in 0...64) {
      for (second in 0...64) {
        if (found == null) {
          try {
            if (picks.current.source.constrainCylinders(picks.current.cylinder("recipe:c2", first),
              picks.current.cylinder("recipe:c1", second)) is Ok(next)) {
              final source = seated(authored(next, eccentric));
              if (source.makeRevolute(source.coaxialMates()[0]) is Ok(made)) {
                final posed = new RecipeProject("eccentric", made);
                defer posed.close();
                final definition = (posed.current.assembly ?? throw new Exception("Missing view")).definition();
                final away = definition.definitions.exists(component -> component.connectors.exists(item -> item.name
                  == "e2-child" && Math.abs(item.frame.x + 30) < 1e-6));
                if (away) found = source;
              }
            }
          } catch (_:Exception) {
            // Skip non-cylindrical face pairs while searching for the moved bore.
          }
        }
      }
    }
    equivalence(found ?? throw new Exception("No mate on the off-centre bore"), "c2");
  }

  static function seated(source:RecipeDocument):RecipeDocument {
    final project = new RecipeProject("seat", source);
    defer project.close();
    return source.setOffset(source.coaxialMates()[0], 3, project.current.placementPose("c1")).unwrap();
  }

  static function pose(project:RecipeProject):AssemblyFrame
    return PlacementFrames.toAssemblyFrame(project.current.placementPose("c1"));

  static function same(a:AssemblyFrame, b:AssemblyFrame, message:String):Void {
    for (point in [[0.0, 0.0, 0.0], [100.0, 0.0, 0.0], [0.0, 100.0, 0.0], [0.0, 0.0, 100.0]]) {
      final p = AssemblyFrames.transformPoint(a, point[0], point[1], point[2]);
      final q = AssemblyFrames.transformPoint(b, point[0], point[1], point[2]);
      check(Math.abs(p.x - q.x) < 1e-4 && Math.abs(p.y - q.y) < 1e-4 && Math.abs(p.z - q.z) < 1e-4, message);
    }
  }

  /**
   * Converting adds one declaration and keeps the pose. The published joint, driven by any consumer,
   * lands on the pose the source gives for the same angle, turning about the mate's own line.
   */
  static function equivalence(source:RecipeDocument, parent:String):Void {
    final project = new RecipeProject("hinge", source);
    defer project.close();
    final before = pose(project);
    final bom = [for (line in project.current.lines()) line.partNumber + " x" + line.quantity].join(",");
    final made = source.makeRevolute(source.coaxialMates()[0]).unwrap();
    final added = 'revoluteJoint #e2 { mate = "${source.coaxialMates()[0].id}" }';
    check(made.document.source.contains(added) && made.document.source.contains("5deg * 2")
      && made.document.source.contains("// authored note")
      && made.document.source.split("\n").length == source.document.source.split("\n").length + 1,
      "Conversion rewrote the source: " + made.document.source);
    check(project.apply(source, Ok(made)).unwrap(), "Conversion rejected");
    same(pose(project), before, "Conversion moved the part");
    check([for (line in project.current.lines()) line.partNumber + " x" + line.quantity].join(",") == bom,
      "Conversion changed the BOM");
    AssemblyViewTests.verify(project.current);
    final view = project.current.assembly ?? throw new Exception("Missing view");
    final definition = view.definition();
    final annotated = view.relations.dependsOn("c1").filter(rule -> switch rule.kind {
      case Concentric(_, motion): motion != null && motion.id == "e2" && motion.type == AssemblyJointType.Revolute;
      default: false;
    });
    check(annotated.length == 1 && !view.relations.all.exists(rule -> rule.id == "e2"),
      "Joint was not attached to its mate exactly once");
    final joint = definition.joints.find(candidate -> candidate.id == "e2") ?? throw new Exception("Missing joint");
    check(joint.type == AssemblyJointType.Revolute && joint.parent == parent && joint.child == "c1"
      && !view.state().rootPoses.exists(root -> root.occurrence == "c1"), "Wrong published joint");
    // The joint's own frame is a point and direction on the line both poses must share.
    final connector = [for (component in definition.definitions) for (item in component.connectors)
      if (item.name == "e2-parent") item.frame][0];
    final frame = AssemblyFrames.compose(new AssemblyState(definition, view.state()).worldPose(parent), connector);
    final line = [for (along in [0.0, 40.0]) AssemblyFrames.transformPoint(frame, 0, 0, along)];
    final held = [for (point in line) AssemblyFrames.transformPoint(AssemblyFrames.inverse(before),
      point.x, point.y, point.z)];

    var current = made;
    for (degrees in [90.0, -37.5]) {
      final driven = new AssemblyState(definition, view.state());
      driven.setJoint("e2", degrees * Math.PI / 180);
      final expected = driven.worldPose("c1");
      final moved = current.setJointAngle(current.revoluteJoints()[0], degrees).unwrap();
      check(project.apply(current, Ok(moved)).unwrap(), "Angle rejected");
      current = moved;
      AssemblyViewTests.verify(project.current);
      final actual = pose(project);
      same(actual, expected, "The joint and the source disagree at " + degrees);
      for (i => local in held) {
        final now = AssemblyFrames.transformPoint(actual, local.x, local.y, local.z);
        check(Math.abs(now.x - line[i].x) < 1e-4 && Math.abs(now.y - line[i].y) < 1e-4
          && Math.abs(now.z - line[i].z) < 1e-4, "The part left the joint axis");
      }
      // Trace of the relative rotation gives its size.
      var trace = 0.0;
      for (axis in [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]) {
        final a = AssemblyFrames.transformVector(before, axis[0], axis[1], axis[2]);
        final b = AssemblyFrames.transformVector(actual, axis[0], axis[1], axis[2]);
        trace += a.x * b.x + a.y * b.y + a.z * b.z;
      }
      check(Math.abs(trace - (1 + 2 * Math.cos(degrees * Math.PI / 180))) < 1e-5, "Wrong turn at " + degrees);
    }
    check(project.document.undo() && project.document.undo() && project.current.source == made
      && project.document.undo() && project.current.source == source, "Undo");
  }

  static function domainRules(pair:String, lug:String):Void {
    final free = mated(pair, lug, "c2");
    rejects(free.makeRevolute(free.coaxialMates()[0]), "can still slide");
    final source = seated(free);
    final mate = source.coaxialMates()[0];
    rejects(source.makeRevolute(free.coaxialMates()[0]), "Stale concentric mate");
    final locked = source.setTwist(mate, 20).unwrap();
    rejects(locked.makeRevolute(locked.coaxialMates()[0]), "fixes the turn");
    final followed = load(source.document.source.replace("version = 1\n",
      'version = 1\n  linkedPart "Third" #c3 { document = "b1" }\n'
      + '  faceMate #f2 { parent = "c1" child = "c3" axis = "z" side = "max" gap = 1mm }\n'), lug);
    rejects(followed.makeRevolute(followed.coaxialMates()[0]), "would not follow it");
    check(RecipeDocument.loadRegistered(std.document.Document.parse(source.document.source.replace("version = 1\n",
      'version = 1\n  revoluteJoint #e9 { mate = "zz" }\n')).unwrap(), ["b1" => lug]).match(Err(_)), "Unknown mate");

    equivalence(source, "c2");
    // A tilted parent: the axis is inclined and passes away from both origins.
    equivalence(load(source.document.source.replace('member = "c2"', 'member = "c2" pitch = 25deg y = 30mm'), lug),
      "c2");

    final made = source.makeRevolute(mate).unwrap();
    final kept = made.coaxialMates()[0];
    rejects(made.makeRevolute(kept), "already has a revolute joint");
    check(made.makePrismatic(kept).match(Err(_)), "Second motion");
    for (axis in ["x", "y", "z", "yaw", "pitch", "roll"]) {
      check(made.placementValue("c1", axis) == null,
        "Jointed part stayed placeable");
    }
    rejects(made.setTwist(kept, 15), "fixes the turn");
    final posed = new RecipeProject("pose", made);
    defer posed.close();
    final at = posed.current.placementPose("c1");
    rejects(made.setOffset(kept, null, at), "can still slide");
    rejects(made.releaseCoaxial(kept, at), "needs concentric mate");
    rejects(made.setJointAngle(made.revoluteJoints()[0], Math.NaN), "finite");
    check(posed.apply(made, made.setOffset(kept, null, at)).match(Err(_)) && posed.current.source == made,
      "Rejected edit was published");
    final formula = load(made.document.source.replace('mate = "${kept.id}"',
      'mate = "${kept.id}" angle = 1deg + 1deg'), lug);
    check(!formula.editableJointAngle(formula.revoluteJoints()[0]), "Editable angle formula");
  }

  /** A generated parent, with its purchase BOM and fixed joint left alone. */
  static function mixed(lug:String):Void {
    final motor = Embed.text("../../../templates/motor.assembly.hxon")
      .replace("version = 1\n", 'version = 1\n  linkedPart "Lug" #c9 { document = "b1" }\n');
    final project = new RecipeProject("mixed picks", load(motor, lug));
    defer project.close();
    final bore = cylinder(project, "c9");
    var found:Null<RecipeDocument> = null;
    for (index in 0...64) {
      if (found == null) {
        try {
          final shaft = project.current.cylinder("recipe:c1", index);
          if (project.current.source.constrainCylinders(shaft, bore) is Ok(next)) found = next;
        } catch (_:Exception) {
          // Skip non-cylindrical faces while scanning motor faces for the shaft cylinder.
        }
      }
    }
    final base = seated(found ?? throw new Exception("No concentric mate on the motor"));
    final hinge = new RecipeProject("mixed", base);
    defer hinge.close();
    final lines = [for (line in hinge.current.lines()) line.partNumber + " x" + line.quantity].join(",");
    final made = base.makeRevolute(base.coaxialMates()[0]).unwrap();
    final turned = made.setJointAngle(made.revoluteJoints()[0], 45).unwrap();
    check(hinge.apply(base, Ok(turned)).unwrap()
      && [for (line in hinge.current.lines()) line.partNumber + " x" + line.quantity].join(",") == lines,
      "Mixed conversion");
    AssemblyViewTests.verify(hinge.current);
    final joints = (hinge.current.assembly ?? throw new Exception("Missing view")).definition().joints;
    check(joints.length == 2 && joints.exists(joint -> joint.parent == "c1" && joint.child == "c9"),
      "Lost the generated joint");
  }

  public static function run():Void {
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon");
    domainRules(pair, lug);
    offCentre(pair, lug);
    mixed(lug);

    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/pair.project.hxon";
    final path = directory + "/pair.hxon";
    Files.writeText(manifest, Embed.text("../../../../linked-parts.project.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
    Files.writeText(path, mated(pair, lug, "c2").document.source).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = new ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final frame = new LayoutFrame(1320, 900);
    editor.documents.requestOpenPath(manifest);
    final session = editor.session;
    final project = session.mechanical ?? throw new Exception("Assembly did not open");
    session.scene.select("recipe:c1");
    editor.submit(frame);
    check(session.revoluteCandidate("recipe:c1") == null && !editor.commands.execute("assembly.convert-to-joint"),
      "Offered a joint for a part that can still slide");

    final free = project.current.source;
    check(project.apply(free, Ok(seated(free))).unwrap(), "Offset");
    final base = project.current.source;
    final mate = base.coaxialMates()[0];
    check(session.revoluteCandidate("recipe:c2") == null, "Offered the parent");
    final ui = editor.submit(frame);
    UiQuery.click(editor.ui, UiQuery.require(ui, "Make Revolute joint"));
    editor.submit(frame);
    final made = project.current.source;
    final bare = machinekit.authoring.PlacementFreedom.describe(free, "c1") ?? throw new Exception("Bare bore");
    final beforeJoint = machinekit.authoring.PlacementFreedom.describe(base,
      "c1") ?? throw new Exception("Constrained");
    final afterJoint = machinekit.authoring.PlacementFreedom.describe(made, "c1") ?? throw new Exception("Joint");
    check(bare.freedoms.length == 2 && beforeJoint.freedoms.length == 1
      && beforeJoint.freedoms[0].match(Turn(_, _)), "Unexpected freedom before conversion");
    final motion = afterJoint.joint ?? throw new Exception("Missing controlled motion");
    check(afterJoint.freedoms.length == 0 && motion.editable && motion.control.prismatic == false,
      "Double counted joint motion");
    check(made.revoluteJoints().length == 1 && session.placementError == null && session.isDirty()
      && session.scene.selectedId == "recipe:c1", "Inspector did not convert: " + session.placementError);
    check(!editor.commands.execute("assembly.convert-to-joint"), "Offered a second joint");
    check(session.makeRevolute(base, mate).match(Err(_)) && project.current.source == made, "Stale conversion");
    check(project.apply(base, made.setJointAngle(made.revoluteJoints()[0], 5)).match(Err(_))
      && project.current.source == made, "Stale angle edit");

    check(session.document.undo() && project.current.source == base && session.document.redo()
      && project.current.source == made, "Conversion must be one edit");
    final turned = made.setJointAngle(made.revoluteJoints()[0], 60).unwrap();
    check(project.apply(made, Ok(turned)).unwrap() && session.document.undo() && project.current.source == made
      && session.document.redo() && project.current.source == turned, "Angle must be one edit");
    editor.submit(frame);
    session.save();
    check(Files.readText(path).unwrap() == turned.document.source && !session.isDirty(), "Save");
    final reopened = new ProjectDocumentSession(false);
    defer reopened.dispose();
    check(reopened.tryOpenDesign(manifest), "Reopen");
    final again = reopened.mechanical ?? throw new Exception("Missing reopened assembly");
    check(again.current.source.revoluteJoints()[0].angle == 60 && again.current.source.coaxialMates()[0].id == mate.id
      && (again.current.assembly ?? throw new Exception("Missing view")).definition().joints.length == 1,
      "Reopen lost the joint");
  }
}
