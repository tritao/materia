package tests;

import app.Main.ReferenceEditorApp;
import app.blueprint.RecipeProject;
import app.project.ProjectDocumentSession;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.PlacementFrames;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import machinekit.authoring.CoaxialMate.CylinderPick;
import machinekit.authoring.RecipeDocument;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import std.fs.Files;
import std.fs.TempDir;

/** Explicit conversion of a concentric mate with a fixed twist and free travel to a prismatic joint. */
class PrismaticJointTests {
  public static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  public static function rejects(result:Result<RecipeDocument, String>, expected:String):Void {
    switch result {
      case Ok(_): throw new Exception("Accepted: " + expected);
      case Err(reason): check(reason.contains(expected), 'Expected "$expected", got: $reason');
    }
  }

  public static function load(source:String, lug:String):RecipeDocument
    return RecipeDocument.loadRegistered(std.document.Document.parse(source).unwrap(), ["b1" => lug]).unwrap();

  public static function cylinder(project:RecipeProject, id:String):CylinderPick {
    for (index in 0...64) {
      try return project.current.cylinder("recipe:" + id, index) catch (_:Exception) {
        // Skip non-cylindrical faces while scanning for a cylinder on the occurrence.
      }
    }
    throw new Exception("No cylinder on #" + id);
  }

  /** `source` with a concentric mate holding linked part c1 on `parent`, its travel written as a formula. */
  static function mated(source:String, lug:String, parent:String):RecipeDocument {
    final project = new RecipeProject("picks", load(source, lug));
    defer project.close();
    final pick = cylinder(project, parent);
    final base = project.current.source;
    final constrained = base.constrainCylinders(pick, cylinder(project, "c1")).unwrap();
    final travelled = constrained.setPlacement("c1", pick.axis, 10).unwrap().document.source;
    return load(travelled.replace('${pick.axis} = 10mm', '${pick.axis} = 5mm * 2')
      .replace("version = 1\n", "version = 1\n  // authored note\n"), lug);
  }

  static function twisted(source:RecipeDocument):RecipeDocument
    return source.setTwist(source.coaxialMates()[0], 30).unwrap();

  static function refusedMate(source:RecipeDocument, expected:String):Void
    rejects(source.makePrismatic(source.coaxialMates()[0]), expected);

  static function origin(project:RecipeProject):Array<Float> return project.current.placementOrigin("c1");

  /**
   * Converting adds one declaration and keeps the pose. The published joint, driven by any consumer,
   * lands on the pose the source gives for the same position.
   */
  static function equivalence(source:RecipeDocument, parent:String):Void {
    final project = new RecipeProject("slider", source);
    defer project.close();
    final before = origin(project);
    final bom = [for (line in project.current.lines()) line.partNumber + " x" + line.quantity].join(",");
    final made = source.makePrismatic(source.coaxialMates()[0]).unwrap();
    final added = 'prismaticJoint #e2 { mate = "${source.coaxialMates()[0].id}" }';
    check(made.document.source.contains(added) && made.document.source.contains("5mm * 2")
      && made.document.source.contains("// authored note")
      && made.document.source.split("\n").length == source.document.source.split("\n").length + 1,
      "Conversion rewrote the source: " + made.document.source);
    check(project.apply(source, Ok(made)).unwrap(), "Conversion rejected");
    for (i in 0...3) check(Math.abs(origin(project)[i] - before[i]) < 1e-6, "Conversion moved the part");
    check([for (line in project.current.lines()) line.partNumber + " x" + line.quantity].join(",") == bom,
      "Conversion changed the BOM");
    AssemblyViewTests.verify(project.current);
    final view = project.current.assembly ?? throw new Exception("Missing view");
    final definition = view.definition();
    final annotated = view.relations.dependsOn("c1").filter(rule -> switch rule.kind {
      case Concentric(_, motion): motion != null && motion.id == "e2" && motion.type == AssemblyJointType.Prismatic;
      default: false;
    });
    check(annotated.length == 1 && !view.relations.all.exists(rule -> rule.id == "e2"),
      "Joint was not attached to its mate exactly once");
    final joint = definition.joints.find(candidate -> candidate.id == "e2") ?? throw new Exception("Missing joint");
    check(joint.type == AssemblyJointType.Prismatic && joint.parent == parent && joint.child == "c1"
      && !view.state().rootPoses.exists(root -> root.occurrence == "c1"), "Wrong published joint");
    final driven = new AssemblyState(definition, view.state());
    driven.setJoint("e2", -7);
    final expected = driven.worldPose("c1");

    final moved = made.setJointPosition(made.prismaticJoints()[0], -7).unwrap();
    check(project.apply(made, Ok(moved)).unwrap(), "Position rejected");
    AssemblyViewTests.verify(project.current);
    final actual = PlacementFrames.toAssemblyFrame(project.current.placementPose("c1"));
    check(Math.abs(actual.x - expected.x) < 1e-5 && Math.abs(actual.y - expected.y) < 1e-5
      && Math.abs(actual.z - expected.z) < 1e-5, "The joint and the source disagree");
    final step = [for (i in 0...3) origin(project)[i] - before[i]];
    check(Math.abs(Math.sqrt(step[0] * step[0] + step[1] * step[1] + step[2] * step[2]) - 7) < 1e-5,
      "Position is not a distance along the line");
    check(project.document.undo() && project.current.source == made && project.document.undo()
      && project.current.source == source, "Undo");
  }

  static function domainRules(pair:String, lug:String):Void {
    final free = mated(pair, lug, "c2");
    final freeMate = free.coaxialMates()[0];
    rejects(free.makePrismatic(freeMate), "can still turn");
    final source = twisted(free);
    final mate = source.coaxialMates()[0];
    rejects(source.makePrismatic(freeMate), "Stale concentric mate");
    refusedMate(load(source.document.source.replace('twist = 30deg', 'twist = 30deg offset = 2mm')
      .replace('${mate.axis} = 5mm * 2', ""), lug), "fixes the travel");
    final faced = source.document.source.replace('${mate.axis} = 5mm * 2', "")
      .replace("version = 1\n",
      'version = 1\n  faceMate #f1 { parent = "c2" child = "c1" axis = "${mate.axis}" side = "max" }\n');
    refusedMate(load(faced, lug), "Face mate #f1 fixes the travel");
    final followed = source.document.source.replace("version = 1\n",
      'version = 1\n  linkedPart "Third" #c3 { document = "b1" }\n'
      + '  faceMate #f2 { parent = "c1" child = "c3" axis = "z" side = "max" gap = 1mm }\n');
    refusedMate(load(followed, lug), "would not follow it");

    // A tilted parent: travel is measured along the inclined line.
    equivalence(source, "c2");
    final tilted = load(source.document.source.replace('member = "c2"', 'member = "c2" pitch = 25deg'), lug);
    equivalence(tilted, "c2");

    final made = source.makePrismatic(mate).unwrap();
    final kept = made.coaxialMates()[0];
    rejects(made.makePrismatic(kept), "already has a prismatic joint");
    for (axis in ["x", "y", "z", "yaw"]) {
      check(made.placementValue("c1", axis) == null,
        "Jointed part stayed placeable");
    }
    rejects(made.setTwist(kept, null), "can still turn");
    final posed = new RecipeProject("pose", made);
    defer posed.close();
    rejects(made.releaseCoaxial(kept, posed.current.placementPose("c1")), "needs concentric mate");
    rejects(made.setJointPosition(made.prismaticJoints()[0], Math.NaN), "finite");
    final formula = load(made.document.source.replace('mate = "${kept.id}"',
      'mate = "${kept.id}" position = 1mm + 1mm'),
      lug);
    check(!formula.editableJointPosition(formula.prismaticJoints()[0]), "Editable position formula");
  }

  /** A generated parent, with its purchase BOM and fixed joint left alone. */
  static function mixed(lug:String):Void {
    final motor = Embed.text("../../../templates/motor.assembly.hxon")
      .replace("version = 1\n", 'version = 1\n  linkedPart "Lug" #c9 { document = "b1" }\n');
    final project = new RecipeProject("mixed picks", load(motor, lug));
    defer project.close();
    final bore = cylinder(project, "c9");
    var source:Null<RecipeDocument> = null;
    for (index in 0...64) {
      if (source == null) {
        try {
          final shaft = project.current.cylinder("recipe:c1", index);
          if (project.current.source.constrainCylinders(shaft, bore) is Ok(next)) source = twisted(next);
        } catch (_:Exception) {
          // Skip non-cylindrical faces while scanning motor faces for the shaft cylinder.
        }
      }
    }
    final base = source ?? throw new Exception("No concentric mate on the motor");
    final slider = new RecipeProject("mixed", base);
    defer slider.close();
    final lines = slider.current.lines().length;
    final made = base.makePrismatic(base.coaxialMates()[0]).unwrap();
    check(slider.apply(base, Ok(made)).unwrap() && slider.current.lines().length == lines, "Mixed conversion");
    AssemblyViewTests.verify(slider.current);
    final joints = (slider.current.assembly ?? throw new Exception("Missing view")).definition().joints;
    check(joints.length == 2 && joints.exists(joint -> joint.parent == "c1" && joint.child == "c9"),
      "Lost the generated joint");
  }

  public static function run():Void {
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon");
    domainRules(pair, lug);
    mixed(lug);

    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/pair.project.hxon";
    final path = directory + "/pair.hxon";
    Files.writeText(manifest, Embed.text("../../../../linked-parts.project.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
    final authored = mated(pair, lug, "c2");
    Files.writeText(path, authored.document.source).unwrap();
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
    check(session.prismaticCandidate("recipe:c1") == null && !editor.commands.execute("assembly.convert-to-joint"),
      "Offered a joint for a part that can still turn");

    final free = project.current.source;
    check(project.apply(free, Ok(twisted(free))).unwrap(), "Twist");
    final base = project.current.source;
    final mate = base.coaxialMates()[0];
    check(session.prismaticCandidate("recipe:c2") == null, "Offered the parent");
    final ui = editor.submit(frame);
    UiQuery.click(editor.ui, UiQuery.require(ui, "Make Prismatic joint"));
    editor.submit(frame);
    final made = project.current.source;
    final bare = machinekit.authoring.PlacementFreedom.describe(free, "c1") ?? throw new Exception("Bare bore");
    final beforeJoint = machinekit.authoring.PlacementFreedom.describe(base,
      "c1") ?? throw new Exception("Constrained");
    final afterJoint = machinekit.authoring.PlacementFreedom.describe(made, "c1") ?? throw new Exception("Joint");
    check(bare.freedoms.length == 2 && beforeJoint.freedoms.length == 1
      && beforeJoint.freedoms[0].match(Slide(_, _)), "Unexpected freedom before conversion");
    final motion = afterJoint.joint ?? throw new Exception("Missing controlled motion");
    check(afterJoint.freedoms.length == 0 && motion.editable && motion.control.prismatic == true,
      "Double counted joint motion");
    check(made.prismaticJoints().length == 1 && session.placementError == null && session.isDirty()
      && session.scene.selectedId == "recipe:c1", "Inspector did not convert: " + session.placementError);
    check(!editor.commands.execute("assembly.convert-to-joint"), "Offered a second joint");
    check(session.makePrismatic(base, mate).match(Err(_)) && project.current.source == made, "Stale conversion");

    check(session.document.undo() && project.current.source == base && session.document.redo()
      && project.current.source == made, "Conversion must be one edit");
    session.save();
    check(Files.readText(path).unwrap() == made.document.source && !session.isDirty(), "Save");
    final reopened = new ProjectDocumentSession(false);
    defer reopened.dispose();
    check(reopened.tryOpenDesign(manifest), "Reopen");
    final again = reopened.mechanical ?? throw new Exception("Missing reopened assembly");
    check(again.current.source.prismaticJoints()[0].id == "e2" && again.current.source.coaxialMates()[0].id == mate.id
      && (again.current.assembly ?? throw new Exception("Missing view")).definition().joints.length == 1,
      "Reopen lost the joint");
  }
}
