import materia.arch.AssemblyEdit;
import materia.arch.Authoring;
import materia.arch.OpeningTypes;
import materia.arch.Plan;
import std.document.Block;
import std.schema.Schema;
import std.test.Expect;

/** Fields that name other blocks, written as `#id` or as the text of the ID. */
final HOUSE =
  'Building "House" #1 {
  exterior = #e0 partition = #e0
  assembly "Wall" #e0 { layer "Block" #e01 { thickness = 200mm } }
  assembly "Tiles" #e2 { layer "Tile" #e21 { thickness = 10mm } }
  doorType "Entry" #e4 { width = 1m height = 2m handle = "pull" }
  level "Ground" #10 {
    elevation = 0m height = 3m
    space "Hall" #a1 { use = "hall" width = 4m depth = 3m floorFinish = #e2 }
    space "Study" #a2 { use = "study" x = 4m width = 4m depth = 3m }
  }
  wall "South" #b1 { owner = #a1 face = "south" assembly = #e0 door "Entry" #d1 { along = 1m type = #e4 } }
}';

function problem(source:String):String return switch Plan.load(source) {
  case Ok(_): "";
  case Err(error): error;
};

function field(plan:Plan, id:String, name:String):String
  return plan.binding.document.byId(id)?.field(name)?.text() ?? "";

function door(plan:Plan):Block return plan.binding.document.byId("d1") ?? throw Exception("Missing door");

@:test function bothSpellingsNameABlock():Void {
  final quoted = Plan.load(HOUSE.replace("floorFinish = #e2", 'floorFinish = "e2"')).unwrap();
  final plan = Plan.load(HOUSE).unwrap();
  for (p in [plan, quoted]) {
    Expect.equal(p.building.floorFinishes.get("a1")?.length ?? 0, 1);
    Expect.equal(OpeningTypes.prototype(p, OpeningTypes.typeId(door(p))).unwrap().handle, "pull");
  }
}

@:test function referencesAreChecked():Void {
  Expect.that(problem(HOUSE.replace("floorFinish = #e2", "floorFinish = #e4"))
    .contains("Wrong reference in space.id_a1.floorFinish: #e4 is a doorType, expected assembly"));
  Expect.that(problem(HOUSE.replace("type = #e4", "type = #e9")).contains("#e9"));
  Expect.that(problem(HOUSE.replace("floorFinish = #e2", 'floorFinish = ""')).contains("no block has the ID #"));
  Expect.that(problem(HOUSE.replace('face = "south"', 'face = "sud"'))
    .contains('"sud" is not allowed, expected one of "east", "west", "north", "south"'));
}

@:test function clearingAReferenceWritesNull():Void {
  final plan = Plan.load(HOUSE).unwrap();
  final bare = AssemblyEdit.assignFinish(plan, "a1", "").unwrap();
  Expect.equal(field(bare, "a1", "floorFinish"), "null");
  Expect.that(!bare.building.floorFinishes.exists("a1"));
  // A room without the field has nothing to clear, unless the defaults of its scope supply one.
  Expect.equal(AssemblyEdit.assignFinish(plan, "a2", "").unwrap().binding.document.source, HOUSE);
  final scoped = Plan.load(HOUSE.replace("elevation = 0m", "defaults space { floorFinish = #e2 }\n    elevation = 0m"))
    .unwrap();
  Expect.that(scoped.building.floorFinishes.exists("a2"));
  final cleared = AssemblyEdit.assignFinish(scoped, "a2", "").unwrap();
  Expect.equal(field(cleared, "a2", "floorFinish"), "null");
  Expect.that(!cleared.building.floorFinishes.exists("a2"));
  Expect.equal(field(AssemblyEdit.assignFinish(bare, "a1", "e2").unwrap(), "a1", "floorFinish"), '"e2"');
  Expect.equal(field(Authoring.setProperty(plan, "b1", "assembly", Text("")).unwrap(), "b1", "assembly"), "null");
}

@:test function editsKeepTheSpelling():Void {
  final plan = Plan.load(HOUSE).unwrap();
  final retyped = plan.setLength("a1", "width", 4000).unwrap();
  Expect.equal(field(retyped, "a1", "floorFinish"), "#e2");
  final loose = OpeningTypes.assign(plan, "d1", "").unwrap();
  Expect.equal(field(loose, "d1", "type"), "");
  Expect.equal(field(loose, "d1", "handle"), '"pull"');
}

@:test function choicesComeFromTheSchema():Void {
  Expect.equal(OpeningTypes.choices("door", "swing").join(","), "in,out");
  Expect.equal(OpeningTypes.choices("space", "use").length, 0);
  final rule = Plan.schema().unwrap().fieldRule("servicePoint", "wall");
  Expect.equal(Schema.referenceKind(rule?.type ?? "") ?? "none", "");
}
