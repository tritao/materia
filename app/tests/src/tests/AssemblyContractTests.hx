package tests;

import app.HxonDocumentSession;
import app.ProjectDocumentSession;
import app.RecipeProject;
import machinekit.authoring.RecipeDocument;
import machinekit.authoring.RecipeStructureCopy;
import materia.hxon.AssemblyContract;
import materia.hxon.AssemblyContract.AssemblyContractKind;
import materia.hxon.AssemblyHxon;
import std.document.Document;
import std.fs.Files;

/** Which compiler an assembly document reaches, and the copy-only structural mapping of recipe assemblies. */
class AssemblyContractTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  static function resolve(source:String):Result<AssemblyContractKind, String>
    return AssemblyContract.resolve(Document.parse(source).unwrap());

  static function routes(source:String, expected:AssemblyContractKind, label:String):Void {
    switch resolve(source) {
      case Ok(kind): check(kind == expected, "Wrong contract for " + label);
      case Err(reason): throw new Exception(label + ": " + reason);
    }
  }

  static function rejects(source:String, reason:String, label:String):Void {
    switch resolve(source) {
      case Ok(_): throw new Exception("Accepted " + label);
      case Err(message): check(message.contains(reason) && message.contains("Line "), label + ": " + message);
    }
  }

  static function routing(bracket:String, motor:String, pair:String, mount:String):Void {
    routes(bracket, Structural, "bracket");
    routes(motor, Recipe, "motor");
    final aliased = motor.replace('recipe "motor"', 'recipe "component"').replace("motorType ", "componentType ")
      .replace('motor "Drive"', 'component "Drive"').replace("motor.id_c1.", "component.id_c1.");
    routes(aliased, Recipe, "structural keyword as recipe alias");
    _ = load(aliased);
    rejects(aliased.replace('type = "a1"', 'type = "a2"'), "conflicting blocks", "unmatched alias type");
    routes(pair, Recipe, "lug pair");
    routes(mount, Recipe, "motor mount");
    routes(bracket.replace("version = 13", ""), Structural, "bracket with default version");
    routes('assembly "Empty" { version = 13 }', Structural, "empty structural");
    routes('assembly "New" { contract = "projectkit.structure" }', Structural, "declared structural");
    routes('assembly "New" { contract = "machinekit.recipe" version = 1 }', Recipe, "declared recipe");
    routes('components "machinekit.assembly.motor-plate" { version = 1 }', Recipe, "components");

    rejects('assembly "Empty" {}', "ambiguous", "empty assembly");
    rejects('assembly "Empty" { version = 1 }', "ambiguous", "version 1 without blocks");
    rejects('assembly "Unknown" { motor "Drive" #c1 { type = "a1" } }', "ambiguous", "undeclared blocks");
    // The unknown generator is never looked up: the contract is rejected first.
    final both =
      'assembly "Both" { version = 1 recipe "motor" "unknown.generator" #b1 { version = 1 }
      occurrence "Base" #c1 { component = "base" } }';
    rejects(both, "conflicting blocks", "mixed blocks");
    rejects(motor.replace("version = 1\n", 'version = 1\n  contract = "projectkit.structure"\n'),
      "contradicts contract", "recipe declared structural");
    rejects(bracket.replace("version = 13", 'version = 13 contract = "machinekit.recipe"'), "contradicts contract",
      "structure declared recipe");
    rejects(motor.replace("version = 1\n", 'version = 1\n  contract = "other"\n'), "unknown contract",
      "unknown contract");
    rejects(bracket.replace("version = 13", "version = 12"), "unsupported structural assembly version 12",
      "old structural");
    rejects(bracket.replace("version = 13", "version = 14"), "unsupported structural assembly version 14",
      "future structural");
    rejects(bracket.replace("version = 13", "version = 1"), "unsupported structural assembly version 1",
      "structure with the recipe version");
    rejects('assembly "New" { version = 2 recipe "motor" "unknown.generator" #b1 { version = 1 } }',
      "unsupported recipe assembly version 2", "future recipe");
    rejects('assembly "New" { linkedPart "A" #c1 { document = "b1" } }', "requires version", "unversioned recipe");
    rejects('assembly "New" { version = 12 + 1 }', "literal integer", "computed version");
    rejects('components "machinekit.assembly.motor-plate" {}', "requires a version", "unversioned components");
  }

  static function structuralEditor(bracket:String, motor:String):Void {
    final explicit = bracket.replace("version = 13", 'contract = "projectkit.structure" // chosen\n  version = 13');
    for (source in [bracket, explicit]) {
      final session = HxonDocumentSession.openSource(source, "frame.assembly.hxon").unwrap();
      defer session.dispose();
      check(session.source == source && !session.dirty, "Structural open changed comments, formulas or IDs");
      check(AssemblyHxon.parse(source).unwrap().source == source, "Structural roundtrip");
    }
    switch HxonDocumentSession.openSource(motor, "motor.assembly.hxon") {
      case Ok(_): throw new Exception("The structural editor compiled a recipe");
      case Err(reason): check(reason.contains("recipe assembly"), reason);
    }
    switch HxonDocumentSession.openSource('assembly "Empty" {}', "empty.assembly.hxon") {
      case Ok(_): throw new Exception("The file suffix chose a compiler");
      case Err(reason): check(reason.contains("ambiguous"), reason);
    }
  }

  static function fails(action:Void->Void, expected:String):Void {
    var message = "";
    try action() catch (error:Exception) message = error.message;
    check(message.contains(expected), 'Expected "$expected", got "$message"');
  }

  static function hosts(bracket:String, motor:String, pair:String, lug:String):Void {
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

    final session = new ProjectDocumentSession(null, false);
    defer session.dispose();
    check(session.tryOpenDesign(manifest), "Recipe project did not open");
    final accepted = session.mechanical ?? throw new Exception("Missing assembly");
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
    refused(bracket, "has no geometry");
    refused('assembly "Empty" {}', "ambiguous");
    refused(pair.replace("version = 1", "version = 2"), "unsupported recipe assembly version 2");
    // An invalid structural document reports its own compiler's error.
    refused(bracket.replace('component = "base_plate"', 'component = "missing"'), "unknown component");

    Files.writeText(path, authored).unwrap();
    check(session.tryOpenDesign(manifest), "Reopen failed");
    final reopened = session.mechanical ?? throw new Exception("Missing reopened assembly");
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
    final found = result.blocks.find(entry -> entry.id == block) ?? throw new Exception("Missing block " + block);
    final assignment = found.fields.find(entry -> entry.name == name);
    return assignment == null ? null : assignment.expression;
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
    final project = new RecipeProject("concentric", base);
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
    final bracket = Embed.text("../../../../core/projectkit/examples/bracket-assembly.assembly.hxon");
    final motor = Embed.text("../../../templates/motor.assembly.hxon");
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon");
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    final mount = Embed.text("../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxon");
    routing(bracket, motor, pair, mount);
    structuralEditor(bracket, motor);
    hosts(bracket, motor, pair, lug);
    mapping(pair, lug, motor, mount);
  }
}
