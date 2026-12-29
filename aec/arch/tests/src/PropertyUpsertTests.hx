import materia.arch.Authoring;
import materia.arch.Plan;
import std.expression.Value;
import std.test.Expect;

/** A partition whose cabinet run leaves out `side` and `along`. Its names are not ASCII, as offsets count bytes. */
function cabinetPlan(run:String = "count = 4"):Plan
  return Plan.load('Building "Kitchen – é" #1 {
  partition = "e1"
  assembly "Wall {core}" #e1 {
    layer "Core" #e11 { thickness = 100mm }
  }
  level "Ground" #10 {
    elevation = 0mm
    height = 2700mm
    partition "Host" #a1 {
      assembly = "e1"
      startX = 0mm startY = 0mm endX = 3200mm endY = 0mm
      baseRun "Run" #c1 {
        $run // four cabinets
      }
    }
  }
}')
    .unwrap();

function cabinetSide(plan:Plan):String return plan.binding.value.level[0].partition[0].baseRun[0].side;

@:test function omittedCabinetSideIsAdded():Void {
  final base = cabinetPlan();
  Expect.equal(cabinetSide(base), "positive");
  final changed = Authoring.setProperty(base, "c1", "side", Text("negative")).unwrap();
  Expect.equal(cabinetSide(changed), "negative");
  Expect.equal(changed.binding.document.source,
    base.binding.document.source.replace("count = 4", 'count = 4 side = "negative"'));
  Expect.that(base.binding.document.byId("c1")?.field("side") == null);
}

@:test function addedPropertyIsThenEditedInPlace():Void {
  final added = Authoring.setProperty(cabinetPlan(), "c1", "side", Text("negative")).unwrap();
  final again = Authoring.setProperty(added, "c1", "side", Text("positive")).unwrap();
  Expect.equal(again.binding.document.source, added.binding.document.source.replace('"negative"', '"positive"'));
}

@:test function omittedLengthKeepsItsUnit():Void {
  final changed = Authoring.setProperty(cabinetPlan(), "c1", "along", Number(250, "length")).unwrap();
  Expect.that(changed.binding.document.source.contains("count = 4 along = 250mm"));
  Expect.equal(changed.binding.value.level[0].partition[0].baseRun[0].along.amount, 250.0);
}

@:test function propertyIsAddedToBlockWithoutFields():Void {
  final base =
    Plan.load('Building "House" #1 {
  level "Ground" #10 {
    elevation = 0mm
    height = 2700mm
    slab = 200mm
    polygonRoom "Room {a}" #b1 {
      corner "South" #c1 { x = 0mm y = 0mm }
      corner "East" #c2 { x = 4000mm y = 0mm }
      corner "North" #c3 { x = 4000mm y = 3000mm }
      corner "West" #c4 { x = 0mm y = 3000mm }
    }
  }
}')
    .unwrap();
  final changed = Authoring.setProperty(base, "b1", "thickness", Number(250, "length")).unwrap();
  Expect.that(changed.binding.document.source.contains('"Room {a}" #b1 { thickness = 250mm\n'));
  Expect.equal(changed.levels[0].polygons[0].parts[1].depth, 250.0);
}

@:test function upsertRejectsWhatItCannotStore():Void {
  final base = cabinetPlan();
  Expect.that(Authoring.setProperty(base, "c1", "colour", Text("red")).isErr());
  Expect.that(Authoring.setProperty(base, "missing", "side", Text("negative")).isErr());
  Expect.that(Authoring.setProperty(base, "c1", "side", Text("sideways")).isErr());
  final formula = cabinetPlan("count = 2 + 2");
  Expect.that(Authoring.setProperty(formula, "c1", "count", Number(3, "")).isErr());
}
