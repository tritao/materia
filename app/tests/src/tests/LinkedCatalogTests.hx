package tests;

import app.Main.ReferenceEditorApp;
import haxeon.ui.FontCollection;
import machinekit.component.ComponentRegistry;
import machinekit.component.MachineKitComponents;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionState;
import std.fs.Files;
import std.fs.TempDir;

/** ADR 004 step 8: a linked-only assembly is authored, saved and reopened without any catalog recipes. */
@:access(machinekit.component.MachineKitComponents) @:access(machinekit.cache.Once)
class LinkedCatalogTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function poses(project:machinekit.recipe.ui.RecipeProject, ids:Array<String>):Array<Float> {
    final values:Array<Float> = [];
    for (id in ids) {
      final plane = project.current.placementPose(id).location.plane;
      for (v in [plane.origin, plane.normal, plane.xDirection]) {
        values.push(v.x);
        values.push(v.y);
        values.push(v.z);
      }
    }
    return values;
  }

  static function samePoses(project:machinekit.recipe.ui.RecipeProject, ids:Array<String>, expected:Array<Float>,
      when:String):Void {
    final actual = poses(project, ids);
    for (i in 0...expected.length)
      check(Math.abs(actual[i] - expected[i]) < 1e-5, '$when: pose changed: $actual instead of $expected');
  }

  public static function run():Void {
    final registry = ComponentRegistry();
    // Running this group on its own also catches fallback to the process-wide catalog.
    final initial = MachineKitComponents.shared.slot;
    function empty(when:String):Void {
      check(registry.all().length == 0, '$when: linked parts registered a recipe');
      check(MachineKitComponents.shared.slot == initial, '$when: loaded the built-in mechanical catalog');
    }

    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/pair.project.hxon";
    final path = directory + "/pair.hxon";
    Files.writeText(manifest, Embed.text("../../../../linked-parts.project.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    Files.writeText(path, Embed.text("../../../examples/lug-pair.assembly.hxon")).unwrap();
    Files.writeText(directory + "/lug.part.hxon",
      Embed.text("../../../../core/cadkit/examples/lug.part.hxon")).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    function host():ReferenceEditorApp return ReferenceEditorApp(fonts, directory + "/workspace.json", null,
      {configureSession: session -> RecipeSessionState.setRegistry(session, registry)});

    final editor = host();
    defer editor.dispose();
    empty("Editor startup");
    editor.documents.requestOpenPath(manifest);
    final session = editor.session;
    final project = session.mechanical ?? throw Exception("Linked pair did not open: " + editor.documents.error);
    final original = project.current.source;
    empty("Opened");

    // Pick the right lug's bore through the viewport, as a user would.
    final camera = app.core.ui.PerspectiveCamera();
    camera.setAngle(-Math.PI / 2, 0.65);
    camera.setOrthographic(true);
    camera.setTarget(0, 0, 0, 0.3);
    session.scene.select("recipe:c1");
    final point = camera.project(0.05, 0.008, 0.008, 800, 600) ?? throw Exception("Missing bore projection");
    final bore = machinekit.recipe.ui.PlacementGizmo.PlacementSnap.pick(session.scene, camera, {
      width: 800,
      height: 600,
      moving: "recipe:c1",
      x: point.x,
      y: point.y,
      faceOnly: true
    }) ?? throw Exception("Missing cylinder");

    final insertion = machinekit.recipe.ui.PartInsertion.begin(session, project,
      machinekit.recipe.ui.SubassemblyEdit.parts(session)[0]).unwrap();
    session.insertion = insertion;
    final fixed = project.current.cylinder("recipe:c2", bore.face);
    final moving = insertion.cylinders.find(entry -> entry.pick.name == fixed.name)
      ?? throw Exception("Draft did not expose the named bore");
    final tool = machinekit.recipe.ui.MatePickTool.forInsertion(session, insertion, moving.pick);
    tool.pick("recipe:c2", bore.face);
    check(tool.finished, "Mate failed: " + tool.message);
    insertion.place(2, 20);
    final placed = insertion.commit(session).unwrap();
    final authored = project.current.source;
    final ids = ["c1", "c2", placed];
    final mates = authored.coaxialMates();
    check(mates.length == 1 && mates[0].child == placed && mates[0].parentFace == fixed.name,
      "Mate was not committed");
    final origin = project.current.placementOrigin(placed);
    check(Math.abs(origin[0] - 50) < 1e-5 && Math.abs(origin[1]) < 1e-5 && Math.abs(origin[2] - 20) < 1e-5,
      'Placed lug is not on the mated axis: $origin');
    final expected = poses(project, ids);
    empty("Placed");

    check(session.document.undo() && project.current.source == original && !session.document.canUndo
      && !session.isDirty(), "Mated placement must undo as one edit");
    check(session.document.redo() && project.current.source == authored, "Redo lost the mated lug");
    samePoses(project, ids, expected, "Redone");
    empty("Redone");

    session.save();
    final saved = authored.document.source;
    check(!session.isDirty() && Files.readText(path).unwrap() == saved, "Save");
    empty("Saved");

    final reopened = host();
    defer reopened.dispose();
    reopened.documents.requestOpenPath(manifest);
    final again = reopened.session.mechanical ?? throw Exception("Reopen failed: " + reopened.documents.error);
    final loaded = again.current.source;
    check(loaded.document.source == saved, "Reopen changed the authored source");
    final kept = loaded.coaxialMates();
    check(kept.length == 1 && kept[0].child == placed && kept[0].parentFace == mates[0].parentFace,
      "Mate did not persist");
    // Asking for each authored ID also proves the occurrences survived.
    samePoses(again, ids, expected, "Reopened");
    empty("Reopened");
  }
}
