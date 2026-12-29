import materia.arch.OpeningTypes;
import materia.arch.Plan;
import std.test.Expect;

function studioWindow(plan:Plan, id:String):materia.bim.core.Opening {
  for (wall in plan.levels[0].walls) {
    for (o in wall.openings) {
      if (o.id == id) return o;
    }
  }
  throw Exception("Missing Studio window " + id);
}

@:test function studioAuthoredValuesSurviveSharedEdits():Void {
  final source = Embed.text("../../examples/frame-types.hxon");
  final base = Plan.load(source).unwrap();
  final studio = OpeningTypes.library(base).find("e3");
  Expect.that(studio != null && studio.users.length == 3);
  Expect.that(base.binding.document.byId("d2")?.field("width") == null);
  Expect.equal(studioWindow(base, "d2").width, 1800);
  Expect.equal(base.binding.document.source, source);

  // A local value equal to the shared value must remain local.
  final pinned = OpeningTypes.overrideProperty(base, "d4", "width", true).unwrap();
  final changes = Map<String, std.expression.Value>();
  changes.set("width", Number(1600, "length"));
  changes.set("mullions", Number(3, ""));
  changes.set("frameFinish", Text("timber"));
  final next = OpeningTypes.configure(pinned, "e3", "Studio", changes).unwrap();
  final reopened = Plan.load(next.binding.document.source).unwrap();
  final west = studioWindow(reopened, "d2");
  final middle = studioWindow(reopened, "d3");
  final east = studioWindow(reopened, "d4");
  Expect.equal(west.width, 1600);
  Expect.equal(west.frameFinish, "timber");
  Expect.equal(west.paneCount(), 8);
  Expect.equal(middle.frameFinish, "white");
  Expect.equal(middle.layoutKey(240), west.layoutKey(240));
  Expect.equal(east.width, 1800);
  Expect.equal(east.paneCount(), 4);
  Expect.that(east.layoutKey(240) != west.layoutKey(240));
  Expect.that(reopened.binding.document.byId("d4")?.field("width") != null);
  final reset = OpeningTypes.overrideProperty(reopened, "d4", "width", false).unwrap();
  Expect.equal(studioWindow(reset, "d4").width, 1600);
  Expect.that(reset.binding.model.dependencies("window.id_d4.width").contains("windowType.id_e3.width"));
  Expect.that(OpeningTypes.setProperty(reset, "e3", "mullions", Number(7, "")).isErr());
  Expect.that(OpeningTypes.setProperty(reset, "e3", "frameDepth", Number(220, "length")).isErr());
  Expect.equal(base.binding.document.source, source);
}

@:test function studioFormulaIsNotAnEditableLiteral():Void {
  final source = Embed.text("../../examples/frame-types.hxon").replace("width = 1800mm", "width = 900mm + 900mm");
  final base = Plan.load(source).unwrap();
  Expect.equal(studioWindow(base, "d2").width, 1800);
  Expect.that(OpeningTypes.setProperty(base, "e3", "width", Number(1500, "length")).isErr());
  final changed = OpeningTypes.setProperty(base, "e3", "transoms", Number(0, "")).unwrap();
  Expect.that(changed.binding.document.source.contains("width = 900mm + 900mm"));
  Expect.equal(studioWindow(changed, "d2").paneCount(), 3);
}

@:test function studioComponentContract():Void {
  final plan = Plan.load(Embed.text("../../examples/frame-types.hxon")).unwrap();
  final contract = OpeningTypes.parameters("window");
  final doc = plan.binding.document;
  final model = plan.binding.model;
  final width = contract.inspect(doc, model, "d4", "width").unwrap();
  Expect.that(width.source.match(Inherited("e3")) && !width.canReset && !width.formula);
  Expect.that(width.value.match(Number(1800, "length")));
  final count = contract.inspect(doc, model, "d4", "mullions").unwrap();
  Expect.that(count.source.match(Authored) && count.canReset && count.spec.hints.maximum == 6);
  Expect.that(contract.inspect(doc, model, "e3", "operation").unwrap().source.match(SchemaDefault));
  Expect.that(contract.inspect(doc, model, "d3", "frameFinish").unwrap().spec.hints.choices.contains("timber"));
  Expect.that(contract.reset(doc, "e3", "width").isErr());
  Expect.that(contract.inspect(doc, model, "d3", "along").isErr());
  final changed = OpeningTypes.setProperty(plan, "e3", "operation", Text("casement")).unwrap();
  final reset = OpeningTypes.setProperty(changed, "e3", "operation", null).unwrap();
  Expect.equal(studioWindow(reset, "d2").operation, "fixed");
  Expect.equal(doc.source, Embed.text("../../examples/frame-types.hxon"));
}
