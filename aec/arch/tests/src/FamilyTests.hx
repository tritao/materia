import materia.arch.Authoring;
import materia.arch.OpeningTypes;
import materia.arch.Plan;
import std.test.Expect;

function familyOpening(plan:Plan, id:String):materia.bim.core.Opening {
  for (level in plan.levels) {
    for (wall in level.walls) {
      for (cut in wall.openings) {
        if (cut.id == id) return cut;
      }
    }
  }
  throw Exception("Missing opening " + id);
}

@:test function typedFrameProperties():Void {
  final base = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final finish = OpeningTypes.setProperty(base, "e5", "frameFinish", Text("white")).unwrap();
  final grid = OpeningTypes.setProperty(finish, "e5", "mullions", Number(2, "")).unwrap();
  final frame = OpeningTypes.setProperty(grid, "e5", "frameWidth", Number(65, "length")).unwrap();
  final local = OpeningTypes.overrideProperty(frame, "d6", "frameFinish", true).unwrap();
  final changed = OpeningTypes.setProperty(local, "e5", "frameFinish", Text("black")).unwrap();
  Expect.equal(familyOpening(changed, "d5").frameFinish, "black");
  Expect.equal(familyOpening(changed, "d6").frameFinish, "white");
  Expect.equal(familyOpening(changed, "d4").frameWidth, 65);
  Expect.equal(familyOpening(changed, "d2").mullions, 2);
  Expect.that(changed.binding.model.dependencies("window.id_d5.frameFinish").contains("windowType.id_e5.frameFinish"));
  final reset = OpeningTypes.overrideProperty(changed, "d6", "frameFinish", false).unwrap();
  Expect.equal(familyOpening(Plan.load(reset.binding.document.source).unwrap(), "d6").frameFinish, "black");
  Expect.that(OpeningTypes.setProperty(reset, "e5", "frameWidth", Number(500, "length")).isErr());
  Expect.that(OpeningTypes.setProperty(reset, "e5", "frameDepth", Number(400, "length")).isErr());
  Expect.that(OpeningTypes.setProperty(reset, "e5", "mullions", Text("two")).isErr());
  Expect.that(OpeningTypes.setProperty(reset, "e4", "mullions", Number(2, "")).isErr());
  Expect.that(OpeningTypes.setProperty(reset, "d2", "along", Number(0, "length")).isErr());
  Expect.equal(familyOpening(reset, "d6").frameWidth, 65);
}

@:test function frameLifeCycle():Void {
  final base = Plan.load(Embed.text("../../examples/opening-types.hxon")).unwrap();
  final depth = OpeningTypes.setProperty(base, "e5", "frameDepth", Number(80, "length")).unwrap();
  final custom = OpeningTypes.setProperty(depth, "e5", "framePosition", Text("custom")).unwrap();
  final placed = OpeningTypes.setProperty(custom, "e5", "setback", Number(30, "length")).unwrap();
  final grid = OpeningTypes.setProperty(placed, "d5", "transoms", Number(2, "")).unwrap();
  final copy = Authoring.storey(grid, "20", true).unwrap();
  final copies = [for (wall in copy.levels[2].walls) for (o in wall.openings) o];
  final resized = OpeningTypes.setProperty(copy, "e5", "frameDepth", Number(75, "length")).unwrap();
  Expect.equal(familyOpening(resized, copies[0].id).frameDepth, 75);
  Expect.equal(familyOpening(resized, copies[0].id).transoms, 2);
  Expect.equal(familyOpening(resized, copies[1].id).setback, 30);
  final detached = OpeningTypes.assign(resized, "d5", "").unwrap();
  final independent = OpeningTypes.setProperty(detached, "e5", "frameDepth", Number(90, "length")).unwrap();
  Expect.equal(familyOpening(independent, "d5").frameDepth, 75);
  Expect.equal(familyOpening(independent, "d5").framePosition, "custom");
  final typed = OpeningTypes.create(independent, "d5", "Custom").unwrap();
  final id = typed.binding.value.windowType[1].header.id ?? "";
  final overridden = OpeningTypes.setProperty(typed, "d6", "frameFinish", Text("timber")).unwrap();
  final switched = OpeningTypes.assign(overridden, "d6", id).unwrap();
  Expect.equal(familyOpening(switched, "d6").frameFinish, "timber");
  Expect.equal(familyOpening(switched, "d6").transoms, 2);
  Expect.equal(familyOpening(switched, "d6").frameDepth, 75);
}

@:test function frameFormulasAndUnusedTypes():Void {
  final source = Embed.text("../../examples/opening-types.hxon").replace('windowType "Studio" #e5 {',
    'windowType "Studio" #e5 { frameWidth = 30mm + 30mm');
  final plan = Plan.load(source).unwrap();
  Expect.that(OpeningTypes.setProperty(plan, "e5", "frameWidth", Number(70, "length")).isErr());
  final door = OpeningTypes.setProperty(plan, "e4", "frameFinish", Text("black")).unwrap();
  Expect.equal(familyOpening(door, "d1").frameFinish, "black");
  Expect.equal(familyOpening(door, "d3").frameFinish, "black");
  final unused = OpeningTypes.define(door, "door", "Unused", 900, 2100).unwrap();
  final id = unused.binding.value.doorType[1].header.id ?? "";
  Expect.that(OpeningTypes.setProperty(unused, id, "frameFinish", Text("invalid")).isErr());
  Expect.that(OpeningTypes.setProperty(unused, id, "frameDepth", Number(-1, "length")).isErr());
  Expect.equal(familyOpening(unused, "d2").frameWidth, 60);
}

@:test function frameStudyFixture():Void {
  final plan = Plan.load(Embed.text("../../examples/frame-types.hxon")).unwrap();
  final grid = OpeningTypes.setProperty(plan, "e3", "mullions", Number(3, "")).unwrap();
  final next = OpeningTypes.setProperty(grid, "e3", "frameFinish", Text("timber")).unwrap();
  Expect.equal(familyOpening(next, "d2").mullions, 3);
  Expect.equal(familyOpening(next, "d2").frameFinish, "timber");
  Expect.equal(familyOpening(next, "d3").frameFinish, "white");
  Expect.equal(familyOpening(next, "d4").mullions, 1);
}

@:test function sharedJoineryAndMaterials():Void {
  final base = Plan.load(Embed.text("../../examples/frame-types.hxon")).unwrap();
  final plan = materia.arch.MaterialLibrary.save(base, "", "Oak", "#977352", 650).unwrap();
  final id = plan.binding.value.material[0].header.id ?? "";
  final changes = Map<String, std.expression.Value>();
  changes.set("operation", Text("double"));
  changes.set("handle", Text("pull"));
  changes.set("interiorCasing", Text("stepped"));
  changes.set("threshold", Text("raised"));
  changes.set("panelMaterial", Text("project:" + id));
  changes.set("frameMaterial", Text("catalog:plywood-birch"));
  final next = OpeningTypes.configure(plan, "e2", "Double entry", changes).unwrap();
  final door = familyOpening(next, "d1");
  Expect.equal(door.operation, "double");
  Expect.equal(door.handleStyle(), "pull");
  Expect.that(door.trim?.interior == "stepped");
  Expect.that(door.thresholdRise() > 0);
  Expect.that(door.materials?.panel != null && door.materials?.frame != null);
  Expect.that(materia.arch.MaterialLibrary.users(next, id) > 0);
  Expect.that(OpeningTypes.setProperty(next, "e2", "panelMaterial", Text("project:missing")).isErr());
  Expect.that(!OpeningTypes.shared("door", "hinge") && !OpeningTypes.shared("door", "openPercent"));
  final detached = OpeningTypes.assign(next, "d1", "").unwrap();
  Expect.equal(familyOpening(detached, "d1").handleStyle(), "pull");
  Expect.that(familyOpening(detached, "d1").materials?.panel != null);
  Expect.that(OpeningTypes.setProperty(detached, "e2", "operation", Text("invalid")).isErr());
}

@:test function sharedWindowDetails():Void {
  final base = Plan.load(Embed.text("../../examples/frame-types.hxon")).unwrap();
  final local = OpeningTypes.setProperty(base, "d4", "operation", Text("fixed")).unwrap();
  final changes = Map<String, std.expression.Value>();
  changes.set("operation", Text("casement"));
  changes.set("sillThickness", Number(30, "length"));
  changes.set("sillProjection", Number(70, "length"));
  changes.set("lintelHeight", Number(100, "length"));
  final next = OpeningTypes.configure(local, "e3", "Casements", changes).unwrap();
  Expect.equal(familyOpening(next, "d2").operation, "casement");
  Expect.equal(familyOpening(next, "d4").operation, "fixed");
  Expect.equal(familyOpening(next, "d4").sillThickness, 30);
  Expect.equal(familyOpening(next, "d3").lintelHeight, 100);
  changes.set("height", Number(4000, "length"));
  Expect.that(OpeningTypes.configure(local, "e3", "Invalid", changes).isErr());
}
