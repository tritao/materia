package tests;

import app.project.ProjectDocumentSession;
import cadkit.ui.HxonDocumentSession;
import machinekit.authoring.RecipeDocument;
import machinekit.authoring.RecipeStructureCopy;
import machinekit.recipe.ui.RecipeProject;
import std.document.Document;
import std.fs.Files;

/**
 * Verifies that legacy structural `.assembly.hxon` files are retired, ADR-006 blueprint assemblies
 * open exclusively through `BlueprintAssemblySession`, and recipe copy-only structural mapping works.
 */
class AssemblyContractTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function fails(action:() -> Void, expected:String):Void {
    var message = "";
    try action() catch (error:Exception) message = error.message;
    check(message.contains(expected), 'Expected "$expected", got "$message"');
  }

  static function retiredStructuralRejected():Void {
    final legacyStructural = 'assembly "Legacy" #a1 {\n  contract = "projectkit.structure"\n  version = 13\n'
      + '  occurrence "Base" #o1 { component = "base" }\n}\n';
    switch HxonDocumentSession.openSource(legacyStructural, "legacy.assembly.hxon") {
      case Ok(_): throw Exception("HxonDocumentSession must reject .assembly.hxon");
      case Err(reason): check(reason.contains("BlueprintAssemblySession"), reason);
    }
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    scoped var temp = std.fs.TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final legacyPath = dir + "/legacy.assembly.hxon";
    Files.writeText(legacyPath, legacyStructural).unwrap();
    fails(() -> session.open(legacyPath), "retired");
  }

  static function hosts(pair:String, lug:String):Void {
    scoped var temp = std.fs.TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/pair.project.hxon";
    Files.writeText(manifest, Embed.text("../../../../linked-parts.project.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    final path = directory + "/pair.hxon";
    final authored = pair.replace("version = 1", 'contract = "machinekit.recipe" // pinned\n  version = 1');
    Files.writeText(path, authored).unwrap();
    Files.writeText(directory + "/lug.part.hxon", lug).unwrap();

    final session = ProjectDocumentSession(false);
    defer session.dispose();
    check(session.tryOpenDesign(manifest), "Recipe project did not open");
    final accepted = session.mechanical ?? throw Exception("Missing assembly");
    session.save();
    check(Files.readText(path).unwrap() == authored, "No-op save changed the source");

    // A rejected open or reopen keeps the accepted owner, its path and the file on disk.
    final other = directory + "/other.hxon";
    function refused(source:String, expected:String):Void {
      Files.writeText(other, source).unwrap();
      fails(() -> session.open(other), expected);
      Files.writeText(path, source).unwrap();
      fails(() -> {
        _ = session.tryOpenDesign(manifest);
      }, expected);
      check(session.mechanical == accepted && !accepted.current.isClosed() && session.path == path
        && !session.isDirty(), "Rejected document replaced the accepted one");
      check(Files.readText(path).unwrap() == source, "Rejected open rewrote the source");
    }
    refused('assembly "Legacy" #a1 { contract = "projectkit.structure" version = 13 }', "retired");
    refused('assembly "Empty" {}', "requires version");
    refused(pair.replace("version = 1", "version = 2"), "Unsupported recipe assembly version 2");

    Files.writeText(path, authored).unwrap();
    check(session.tryOpenDesign(manifest), "Reopen failed");
    final reopened = session.mechanical ?? throw Exception("Missing reopened assembly");
    check(reopened.current.source.document.source == authored, "Reopen changed the source or IDs");
  }

  static function copy(source:RecipeDocument):RecipeStructureCopy {
    final text = source.document.source;
    final result = RecipeStructureCopy.of(source).unwrap();
    check(result.equivalent(),
      [for (entry in result.report) if (!entry.ok) entry.name + ": " + entry.detail].join("; "));
    check(result.report.length == 6 && source.document.source == text, "Incomplete report or mutated source");
    return result;
  }

  static function load(source:String,
      ?lug:String):RecipeDocument return RecipeDocument.loadRegistered(Document.parse(source).unwrap(),
    lug == null ? null : ["b1" => lug]).unwrap();

  static function field(result:RecipeStructureCopy, block:String, name:String):Null<String> {
    final found = result.blocks.find(entry -> entry.id == block) ?? throw Exception("Missing block " + block);
    final assignment = found.fields.find(entry -> entry.name == name);
    return assignment?.expression;
  }

  static function mapping(pair:String, lug:String, motor:String, mount:String):Void {
    final machine = copy(load(mount));
    check(field(machine, "a3", "length") == "plate.id_c2.thickness + 4mm" && field(machine, "c2", "thickness") == null
      && field(machine, "c2", "type") == '"a2"', "Lost formula, inheritance or type reference");
    check(machine.recipeSource().contains('recipe "screw" "machinekit.standard.socket-head-cap-screw" #b3'),
      "Lost alias");
    check(machine.references.exists(entry -> entry.source == "d1" && entry.field == ""
      && entry.target.match(Joint("d1")))
      && machine.references.exists(entry -> entry.source == "d1" && entry.field == "child"
      && entry.target.match(Occurrence("c2"))), "Lost mate references");

    final overridden = load(mount).edit("c2", ["thickness" => std.expression.Value.Number(7, "length")]).unwrap();
    check(field(copy(overridden), "c2", "thickness") != null, "Lost explicit override");

    final mixed = copy(load(motor.replace("version = 1\n",
      'version = 1
  linkedPart "Stacked lug" #f2 { document = "b1" }
  linkedPart "Seated lug" #f1 { document = "b1" }
  faceMate #a8 { parent = "f1" child = "f2" axis = "z" side = "max" gap = 1mm }
  faceMate #a9 { parent = "c2" child = "f1" axis = "z" side = "max" gap = 1mm + 1mm }
'),
      lug));
    check(mixed.references.exists(entry -> entry.source == "f1" && entry.field == "document"
      && entry.target.match(ProjectDocument("b1"))) && field(mixed, "a9", "gap") == "1mm + 1mm",
      "Lost link ID or face mate");

    final base = load(pair, lug).setPlacement("c2", "pitch", 30).unwrap();
    final project = RecipeProject("concentric", base);
    defer project.close();
    var face = -1;
    var index = 0;
    while (face < 0 && index < 64) {
      try {
        _ = project.current.cylinder("recipe:c2", index);
        face = index;
      } catch (_:Exception) {
        // Skip non-cylindrical faces while finding a cylinder on c2.
      }
      index++;
    }
    final coaxial = base.constrainCylinders(project.current.cylinder("recipe:c2", face),
      project.current.cylinder("recipe:c1", face)).unwrap();
    check(copy(coaxial).blocks.exists(entry -> entry.kind == "coaxialMate"), "Lost concentric mate");

    check(RecipeStructureCopy.of(load('components "machinekit.assembly.motor-plate" { version = 1 }')).isErr(),
      "Copied a component document");
  }

  public static function run():Void {
    final motor = Embed.text("../../../templates/motor.assembly.hxon");
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon");
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    final mount = Embed.text("../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxon");
    retiredStructuralRejected();
    hosts(pair, lug);
    mapping(pair, lug, motor, mount);
  }
}
