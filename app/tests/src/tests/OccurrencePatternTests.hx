package tests;

import app.blueprint.RecipeProject;
import app.blueprint.RecipeProject.RecipeProjection;
import app.blueprint.RecipeScene;
import app.project.ProjectDocumentSession;
import machinekit.authoring.RecipeDocument;
import machinekit.authoring.RecipeStructureCopy;

/** Linear and circular patterns of linked parts: identity, transforms, ownership and reopening. */
class OccurrencePatternTests {
  static inline final SLOTS = "c1,c2,f1/1,f1/3,f1/4,f2/1,f2/2,f2/3";

  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  static function parse(source:String, lug:String):Result<RecipeDocument, String>
    return RecipeDocument.loadRegistered(std.document.Document.parse(source).unwrap(), ["b1" => lug]);

  static function load(source:String, lug:String):RecipeDocument return parse(source, lug).unwrap();

  static function rejects(source:String, lug:String, reason:String):Void {
    switch parse(source, lug) {
      case Ok(_): throw new Exception("Accepted: " + reason);
      case Err(message): check(message.contains(reason), reason + " / " + message);
    }
  }

  static function at(view:RecipeProjection, id:String, x:Float, y:Float, z:Float):Void {
    final origin = view.placementOrigin(id);
    check(Math.abs(origin[0] - x) < 1e-5 && Math.abs(origin[1] - y) < 1e-5 && Math.abs(origin[2] - z) < 1e-5,
      '#$id is at ${origin.join(", ")}');
  }

  static function ids(view:RecipeProjection):String return [for (entry in (view.assembly
    ?? throw new Exception("Missing view")).occurrences()) entry.occurrenceId].join(",");

  static function transforms(example:String, lug:String):Void {
    final project = new RecipeProject("patterns", load(example, lug));
    defer project.close();
    final view = project.current;
    AssemblyViewTests.verify(view);
    check(ids(view) == SLOTS, "Wrong slot identity: " + ids(view));
    at(view, "c1", -90, 0, 0);
    at(view, "f1/1", -45, 0, 0);
    at(view, "f1/3", 45, 0, 0);
    at(view, "f1/4", 90, 0, 0);
    at(view, "c2", 60, 140, 0);
    at(view, "f2/1", 0, 200, 0);
    at(view, "f2/2", -60, 140, 0);
    at(view, "f2/3", 0, 80, 0);
    final turned = view.placementPose("f2/1").location.plane.xDirection;
    check(Math.abs(turned.x) < 1e-6 && Math.abs(turned.y - 1) < 1e-6, "Circular copy did not turn");

    final published = view.assembly ?? throw new Exception("Missing view");
    final edges = published.relations;
    check(edges.usedBy("c1")[0].children.join(",") == "f1/1,f1/3,f1/4"
      && edges.dependsOn("f1/3")[0].parent == "c1", "Relations included a suppressed slot");
    final copy = published.occurrence("f1/3");
    check(copy.part == "b1" && copy.source.id == "f1" && copy.source.kind == "linearPattern"
      && published.definition().definitions.length == 1, "Wrong copy ownership");
    check(view.occurrenceInstance("f2/2").definitionId.value == view.occurrenceInstance("c1").definitionId.value,
      "Geometry not shared");
    check(view.lines().length == 0, "Linked copies entered the purchase BOM");

    // Each copy is its own scene object, but owns no editable placement.
    final records = RecipeScene.prepare(view, 1).records;
    check(records.length == 8 && records.exists(r -> r.id == "recipe:f1/3")
      && view.memberOf("recipe:f1/3") == "f1/3" && view.memberOf("recipe:f1/2") == null, "Wrong copy selection");
    final source = view.source;
    check(source.placementValue("f1/1", "x") == null && source.setPlacement("f1/1", "x", 0).isErr(),
      "Edited a generated path");

    // The seed stays editable and carries its copies.
    check(project.apply(source, source.setPlacement("c1", "z", 7)).unwrap(), "Seed edit failed");
    at(project.current, "f1/4", 90, 0, 7);
    check(ids(project.current) == SLOTS, "Seed edit changed identity");
    check(RecipeStructureCopy.of(project.current.source).unwrap().equivalent(), "Structural copy differs");
  }

  static function mated(lug:String):Void {
    final text =
      'assembly "Mated" {
      version = 1
      linkedPart "Base" #c1 { document = "b1" }
      linkedPart "Stacked" #c2 { document = "b1" }
      linearPattern "Row" #f9 { seed = "c2" count = 2 dx = 50mm }
      faceMate #e1 { parent = "c1" child = "c2" axis = "z" side = "max" gap = 2mm }
    }';
    final project = new RecipeProject("mated", load(text, lug));
    defer project.close();
    final seat = project.current.placementOrigin("c2");
    check(seat[2] > 1, "Seed was not mated");
    at(project.current, "f9/1", seat[0] + 50, seat[1], seat[2]);
    AssemblyViewTests.verify(project.current);
    rejects(text.replace('child = "c2"', 'child = "f9/1"'), lug, "Invalid face mate");
  }

  static function limits(example:String, lug:String):Void {
    rejects(example.replace("count = 5", "count = 0"), lug, "count must be from 1 to 100");
    rejects(example.replace("count = 5", "count = 101"), lug, "count must be from 1 to 100");
    rejects(example.replace("suppress = [2]", "suppress = [5]"), lug, "no slot 5");
    rejects(example.replace("suppress = [2]", "suppress = [0]"), lug, "no slot 0");
    rejects(example.replace("suppress = [2]", "suppress = [2, 2]"), lug, "suppressed twice");
    rejects(example.replace("dx = 45mm", ""), lug, "nonzero step");
    rejects(example.replace("angle = 90deg", "angle = 180deg"), lug, "land on the seed");
    rejects(example.replace("centerY = 140mm", 'axis = "w"'), lug, "axis must be");
    rejects(example.replace('seed = "c1"', 'seed = "f2"'), lug, "is not a linked part");
    rejects(example.replace('seed = "c1"', 'seed = "f2/1"'), lug, "is not a linked part");
    rejects(example.replace("placement #d2", "placement #d9 { member = \"f1/1\" }\n  placement #d2"), lug,
      "Unknown member");

    final single = new RecipeProject("single", load(example.replace("count = 5", "count = 1")
      .replace("suppress = [2]", "").replace("dx = 45mm", ""), lug));
    defer single.close();
    check(ids(single.current) == "c1,c2,f2/1,f2/2,f2/3", "A count of one made copies");
  }

  static function reopen(example:String, lug:String):Void {
    scoped var temp = std.fs.TempDir.create().unwrap();
    final directory = std.fs.Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/pattern.project.hxon";
    std.fs.Files.writeText(manifest, Embed.text("../../../../pattern-lugs.project.hxon")
      .replace("app/examples/pattern-lugs.assembly.hxon", "patterns.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    std.fs.Files.writeText(directory + "/patterns.hxon", example).unwrap();
    std.fs.Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
    final session = new ProjectDocumentSession(false);
    defer session.dispose();
    check(session.tryOpenDesign(manifest), "Patterned assembly did not open");
    final project = session.mechanical ?? throw new Exception("Missing assembly");
    check(session.scene.records().length == 8, "Copies are not in the scene");
    final source = project.current.source;
    check(project.apply(source, source.setPlacement("c1", "y", -20)).unwrap(), "Seed edit failed");
    session.save();
    final saved = std.fs.Files.readText(directory + "/patterns.hxon").unwrap();
    check(saved.contains("suppress = [2]") && !saved.contains("f1/1 ") && !saved.contains("#f1/"),
      "Save expanded the pattern");
    final reopened = new ProjectDocumentSession(false);
    defer reopened.dispose();
    check(reopened.tryOpenDesign(manifest), "Reopen failed");
    final again = reopened.mechanical ?? throw new Exception("Missing reopened assembly");
    check(ids(again.current) == SLOTS, "Identity changed on reopen");
    at(again.current, "f1/4", 90, -20, 0);
  }

  public static function run():Void {
    final example = Embed.text("../../../examples/pattern-lugs.assembly.hxon");
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    transforms(example, lug);
    mated(lug);
    limits(example, lug);
    reopen(example, lug);
  }
}
