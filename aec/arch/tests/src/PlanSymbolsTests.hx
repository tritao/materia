import materia.arch.Plan;
import materia.arch.PlanNorth;
import materia.arch.PlanScale;
import materia.arch.Sheets;
import materia.arch.Survey;
import materia.drawing.SheetSvg;
import std.test.Expect;

@:test function northArrow():Void {
  final house = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  Expect.equal(PlanNorth.degrees(house), 0.0);
  final plan = PlanNorth.set(house, 90).unwrap();
  final saved = Plan.load(plan.binding.document.source).unwrap();
  final tip = PlanNorth.arrow(PlanNorth.degrees(saved), 0, 0, 10)[0];
  Expect.that(Math.abs(tip.x - 10) < 0.001 && Math.abs(tip.y) < 0.001);
  Expect.that(PlanNorth.set(house, 361).isErr());
  final page = Sheets.compose(saved, "f10").unwrap();
  Expect.that(SheetSvg.render(page).unwrap().contains(">N</text>"));
  for (view in page.views) {
    final floor = saved.binding.value.sheet[0].viewport.find(v -> v.header.id == view.id);
    Expect.that(floor != null && view.marks.exists(m -> switch m {
      case Label(_, _, "N", _, _): true;
      default: false;
    }) == saved.levels.exists(l -> l.id == floor.view));
  }
  final site = Survey.importText(saved, "A 0 0 0\nB 10 0 0\nC 0 10 0").unwrap();
  final moved = Survey.place(site, 1000, 2000, 36).unwrap();
  Expect.equal(PlanNorth.degrees(moved), 36.0);
  Expect.equal(PlanNorth.degrees(moved, true), 0.0);
  Expect.that(PlanNorth.set(moved, 90).isErr());
}

@:test function graphicScale():Void {
  for (zoom in [0.00005, 0.07, 0.5, 2.0, 80.0]) {
    final bar = PlanScale.fit(zoom, 120);
    Expect.that(bar.span <= 120 && bar.span >= 48);
    Expect.that(Math.abs(bar.span / zoom - bar.mm) < 0.0001);
  }
  Expect.equal(PlanScale.fit(0.02, 20).label(), "1 m");
  Expect.equal(PlanScale.fit(0.01, 20).label(), "2 m");
  Expect.equal(PlanScale.fit(2, 120).label(), "50 mm");
  final house = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  final page = Sheets.compose(house, "f10").unwrap();
  for (v in page.views) {
    var length = 0.0;
    for (m in v.marks) {
      switch m {
        case Box(_, y, w, _, _, _) if (y > v.height - 10): length += w;
        default:
      }
    }
    if (v.id == "f13") {
      Expect.equal(length, 0.0);
    }
    else {
      Expect.equal(length, 20.0);
      Expect.that(v.marks.exists(m -> switch m {
        case Label(_, y, text, _, _) if (y > v.height - 10): text == (v.scale == 50 ? "1 m" : "2 m");
        default: false;
      }));
    }
  }
}
