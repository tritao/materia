package tests;

import BenchMill;
import BenchMillFrame;
import FlexsplineHobber;
import MillFramePreview;
import app.persistence.SceneCodec;
import app.scene.EditorScene;
import app.scene.EditorSceneTree;
import materia.machine.assembly.MachineAssembly;
import materia.project.scene.SceneObjectData;

/** Real generated membership through the editor, without tessellating machine geometry. */
class MachineGroupTreeTests {
  static var checks = 0;
  static final evidence:Array<String> = [];
  static function expect(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function records(machine:MachineAssembly):Array<SceneObjectData> return [for (member in machine.components())
    SceneObjectData {
      id = "project:" + member.id, label = member.id, type = "rectangle", x = 0.0, y = 0.0, z = 0.0,
      width = 1.0, height = 1.0, depth = 1.0, collisionEnabled = false, dynamicBody = false, mass = 1.0,
      red = 0.5, green = 0.5, blue = 0.5, visible = true
    }];
  static function isolatedRoundTrip(scene:EditorScene, definition:materia.assembly.AssemblyDefinition,
      members:Array<String>, label:String):Void {
    final saved = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    defer saved.dispose();
    EditorSceneTree(saved, definition);
    for (item in saved.items()) {
      expect(saved.isVisible(item.id) == (members.contains(item.id)),
        label + " persists " + item.id);
    }
  }
  static function verify(machine:MachineAssembly, name:String, group:String, fixed:String, moving:String):Void {
    expect(machine.checkGroups().items.length == 0, name + " every member has functional ownership");
    final model = materia.cad.modeling.AssemblyModel("mm");
    machine.addTo(model, "");
    final definition = model.definition(name.toLowerCase().split(" ").join("-"));
    materia.machine.assembly.AssemblyPreview.preserveOwnership(definition, machine.definition());
    final scene = EditorScene(records(machine));
    final tree = EditorSceneTree(scene, definition);
    defer scene.dispose();
    final key = tree.assemblyKey(group);
    final members = tree.visibilityMembers(key);
    expect(members.contains("project:" + fixed) && members.contains("project:" + moving),
      name + " group contains fixed and moving parts");
    tree.toggleVisibility(key);
    expect(!scene.isVisible("project:" + fixed) && !scene.info("project:" + moving).visible(),
      name + " group hide reaches viewport visibility");
    final restored = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
      BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
    {
      defer restored.dispose();
      final restoredTree = EditorSceneTree(restored, definition);
      expect(!restored.isVisible("project:" + moving) && !restoredTree.visibilityState(key).own,
        name + " hidden group persists");
      restoredTree.toggleVisibility(key);
      expect(restored.isVisible("project:" + fixed) && restored.isVisible("project:" + moving),
        name + " group is independently showable after load");
    }
    tree.showAll();
    tree.toggleVisibility(tree.assemblyKey());
    tree.selectKey(key);
    tree.isolateSelected();
    for (item in scene.items()) {
      expect(scene.isVisible(item.id) == (members.contains(item.id)),
        name + " isolate " + item.id);
    }
    isolatedRoundTrip(scene, definition, members, name + " group isolate through hidden root");
    evidence.push(name + " functional tree");
    function list(parent:String, depth:Int):Void {
      for (index in 0...tree.childCount(parent)) {
        final child = tree.childKeyAt(parent, index);
        if (!tree.isGroup(child)) continue;
        evidence.push("".padStart(depth * 2,
          " ") + tree.visibilityLabel(child) + " (" + tree.visibilityMembers(child).length + ")");
        list(child, depth + 1);
      }
    }
    list("scene", 0);
    for (selection in machine.sets()) {
      final set = tree.setKey(selection.id);
      expect(tree.visibilityMembers(set).length == selection.members.length,
        name + " editor preserves derived membership " + selection.id);
      evidence.push("  " + selection.label + ": " + selection.members.join(", "));
    }
    final selection = machine.sets().filter(s -> s.id == "kind:Purchased")[0];
    final set = tree.setKey(selection.id);
    tree.showAll();
    tree.toggleVisibility(tree.setKey("all"));
    tree.selectKey(set);
    tree.isolateSelected();
    isolatedRoundTrip(scene, definition, tree.visibilityMembers(set), name + " set isolate through hidden root");
  }
  public static function run(?reportPath:String):Void {
    checks = 0;
    evidence = [];
    verify(FlexsplineHobber(), "Hobber", "X axis", "railXLeft", "Xbridge");
    final reference = BenchMill(false, false);
    verify(reference, "Legacy mill", "X axis", "railXFront", "table");
    final layout = MillFramePreview.layout(reference);
    final z = MillFramePreview.zLayout(reference, layout);
    final xy = materia.machine.milling.MillXYStageLayout(layout, z.spindleY, BenchMill.RAIL);
    final frame = BenchMillFrame.create(layout, z, xy);
    verify(MillFramePreview.concept(reference, frame), "Framed mill", "XY stage/xyStage/X axis", "xyStage/railXFront",
      "xyStage/table");
    final report = evidence.join("\n") + "\n";
    if (reportPath != null) std.fs.Files.writeText(reportPath, report).unwrap();
    else println(report);
    println("Real-machine editor tree: " + checks + " checks passed");
  }
  public static function main():Void {
    final args = std.process.Environment.arguments();
    run(args.length > 0 ? args[0] : null);
  }
}
