package tests;

import app.project.ProjectDocumentSession;
import materia.cad.ui.HxonDocumentSession;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import std.fs.Files;

/** The legacy structural and recipe `.assembly.hxon` formats are retired: opening one fails with a named diagnosis. */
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
    Files.writeText(dir + "/motor.assembly.hxon", Embed.text("../../../templates/motor.assembly.hxon")).unwrap();
    session.open(dir + "/motor.assembly.hxon");
    final accepted = session.extensions.get(BlueprintAssemblySession.DOC_KEY) ?? throw Exception("Missing assembly");
    final legacyRecipe = 'assembly "Legacy" #a1 { version = 1 linkedPart "Lug" #c1 { document = "b1" } }';
    final legacyComponents = 'components "machinekit.assembly.motor-plate" { version = 1 }';
    for (source in [legacyStructural, legacyRecipe, legacyComponents]) {
      Files.writeText(legacyPath, source).unwrap();
      fails(() -> session.open(legacyPath), "retired");
      check(session.extensions.get(BlueprintAssemblySession.DOC_KEY) == accepted && !accepted.closed
        && session.path == dir + "/motor.assembly.hxon"
        && !session.isDirty(), "A rejected document replaced the open one");
      check(Files.readText(legacyPath).unwrap() == source, "A rejected open rewrote the source");
    }
  }

  public static function run():Void {
    retiredStructuralRejected();
  }
}
