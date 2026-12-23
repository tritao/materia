import archkit.Plan;
import archkit.Sheets;
import drawingkit.Sheet;
import drawingkit.SheetSvg;
import std.test.Expect;

function labels(view:Viewport):Array<String> {
  final result:Array<String> = [];
  for (m in view.marks) switch m {
    case Label(_, _, text, _, _): result.push(text);
    default:
  }
  return result;
}

@:test function everyM3SheetCanBeIssued():Void {
  final plan = Plan.load(Embed.text("../../examples/housing-t2-m3.hxd")).unwrap();
  Expect.equal(plan.binding.value.sheet.length, 10);
  for (s in plan.binding.value.sheet) {
    final page = Sheets.compose(plan, s.header.id ?? "").unwrap();
    Expect.equal(page.problem(), "");
    Expect.that(SheetSvg.render(page).isOk());
  }
}

@:test function edgeDetailsNameBuiltThicknesses():Void {
  final source = Embed.text("../../examples/housing-t2-m3.hxd");
  final page = Sheets.compose(Plan.load(source).unwrap(), "dea0").unwrap();
  final raft = labels(page.views[0]), eave = labels(page.views[1]);
  // Upright strips are 480 mm tall. The note must give the 60 mm that is bought.
  Expect.that(raft.contains("XPS · 60 mm") && raft.contains("Raft waterproofing · 2 mm"));
  Expect.that(raft.contains("Concrete") && raft.contains("Screed · 55 mm"));
  Expect.that(eave.contains("Mineral wool · 45 mm") && eave.contains("EPS · 80 mm"));
  for (list in [raft, eave]) for (text in list) Expect.equal(list.count(t -> t == text), 1);
  // Section geometry stays inside its frame.
  for (view in page.views) for (m in view.marks) switch m {
    case Polygon(points, _, _): for (p in points)
      Expect.that(p.x > 5.999 && p.x < 116.001 && p.y > 3.999 && p.y < 89.001);
    default:
  }
}

@:test function overallDimensionsMeasureTheHouseWithoutItsTerrace():Void {
  final plan = Plan.load(Embed.text("../../examples/housing-t2-m3.hxd")).unwrap();
  final marks = Sheets.compose(plan, "a11").unwrap().views[0].marks;
  final upright = [for (m in marks) switch m {
    case VerticalLabel(_, _, text, _, _): text;
    default: continue;
  }];
  Expect.that(upright.contains("8749") && !upright.contains("11225.5"));
}

@:test function invalidDetailsAreRejected():Void {
  final source = Embed.text("../../examples/housing-t2-m3.hxd");
  Expect.that(source.contains("cropLeft = 3650mm cropBottom = 3570mm cropWidth = 1100mm"));
  Expect.that(Plan.load(source.replace("cropBottom = 3570mm cropWidth = 1100mm", "cropBottom = 3570mm")).isErr());
  Expect.that(Plan.load(source.replace('#dea3 { view = "f3"', '#dea3 { view = "f5"')).isErr());
}
