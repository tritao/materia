import materia.arch.NamedElevation;
import materia.arch.Plan;
import materia.bim.core.Orthographic;
import std.test.Expect;

@:test function exteriorOpenings():Void {
  final model = Plan.load(Embed.text("../../examples/house.hxon")).unwrap().building;
  final front = Orthographic(model, Exterior(South));
  Expect.equal(front.pick(1200, 1000) ?? "", "d1");
  Expect.equal(front.pick(4000, 1000) ?? "", "d2");
  Expect.equal(front.pick(4000, 899) ?? "", "c1");
  Expect.equal(front.pick(4000, 2300) ?? "", "c1");
  final rear = Orthographic(model, Exterior(North));
  Expect.that(rear.pick(-1200, 1000) != "d1" && rear.pick(-4000, 1000) != "d2");
  Expect.equal(rear.left, -front.right);
  Expect.equal(rear.right, -front.left);
  final east = Orthographic(model, Exterior(East));
  Expect.equal(east.pick(1700, 1100) ?? "", "d3");
  final west = Orthographic(model, Exterior(West));
  Expect.that(west.pick(-1700, 1100) != "d3");
  Expect.equal(east.right, -west.left);
}

@:test function exteriorFraming():Void {
  final model = Plan.load(Embed.text("../../examples/framing.hxon")).unwrap().building;
  final front = Orthographic(model, Exterior(South));
  Expect.equal(front.pick(500, 1400) ?? "", "c1");
  Expect.equal(front.pick(2000, 3100) ?? "", "b1");
  Expect.equal(front.pick(2000, 3500) ?? "", "slab-a1");
  Expect.that(front.pick(2000, 1500) == null);
  Expect.equal(Orthographic(model, Exterior(North)).pick(-500, 1400) ?? "", "c4");
  Expect.equal(Orthographic(model, Exterior(East)).pick(500, 1400) ?? "", "c3");
  Expect.equal(Orthographic(model, Exterior(West)).pick(-5500, 1400) ?? "", "c4");
}

@:test function elevationLifecycle():Void {
  final plan = Plan.load(Embed.text("../../examples/framing.hxon")).unwrap();
  final saved = NamedElevation.save(plan, null, "Entry", South).unwrap();
  final id = NamedElevation.list(saved)[0].id;
  final revised = NamedElevation.save(saved, id, 'Rear "A"', North).unwrap();
  final reopened = Plan.load(revised.binding.document.source).unwrap();
  final view = NamedElevation.find(reopened, id);
  Expect.that(view != null && view.side == North && view.name == 'Rear "A"');
  Expect.that(NamedElevation.save(saved, null, "Entry", West).isErr());
  Expect.that(NamedElevation.save(saved, null, " ", East).isErr());
  Expect.that(Plan.load(saved.binding.document.source.replace('from = "south"', 'from = "up"')).isErr());
  Expect.that(NamedElevation.remove(saved, "d1").isErr());
  Expect.equal(NamedElevation.list(NamedElevation.remove(reopened, id).unwrap()).length, 0);
  final moved = materia.arch.RoomResize.move(saved, "a0", East, 11000).unwrap();
  Expect.equal(NamedElevation.list(moved)[0].id, id);
}

@:test function elevationMarkers():Void {
  final house = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  function layout(plan:Plan):Array<materia.arch.ElevationMarker> return materia.arch.ElevationMarker.layout(plan, 0, 0,
    10000,
    8000, 500);
  final marks = layout(house);
  Expect.that(marks[0].y == -500 && marks[0].dy == -1 && marks[0].code == "S");
  Expect.that(marks[1].y == 8500 && marks[1].dy == 1 && marks[1].code == "N");
  Expect.that(marks[2].x == 10500 && marks[2].dx == -1 && marks[2].code == "E");
  final extra = NamedElevation.save(house, null, "Second entry", South).unwrap();
  final pair = layout(extra);
  Expect.that(pair[0].x < pair[3].x && pair[0].code == "S1" && pair[3].code == "S2");
  final moved = NamedElevation.position(house, "f2", {x: 1200, y: -800}).unwrap();
  final renamed = NamedElevation.save(moved, "f2", "Porch", South).unwrap();
  final saved = Plan.load(renamed.binding.document.source).unwrap();
  final mark = layout(saved)[0];
  Expect.that(mark.view.id == "f2" && mark.view.name == "Porch" && mark.x == 1200 && mark.y == -800);
  final page = materia.arch.Sheets.compose(saved, "f10").unwrap();
  for (v in page.views) {
    final placed = v.marks.exists(m -> switch m {
      case Label(x, y, "S", _, _): x == v.px(1200) && y == v.py(-800);
      default: false;
    });
    Expect.that(placed == (v.id != "f13"));
  }
  final formula = Plan.load(saved.binding.document.source.replace("markerX = 1200mm", "markerX = 1m + 200mm")).unwrap();
  Expect.that(NamedElevation.position(formula, "f2", null).isErr());
  Expect.that(Plan.load(saved.binding.document.source.replace("markerY = -800mm", "")).isErr());
  Expect.that(NamedElevation.position(house, "10", null).isErr());
  final reset = NamedElevation.position(saved, "f2", null).unwrap();
  Expect.that(layout(reset)[0].y == -500 && layout(reset)[0].view.marker == null);
}

@:test function elevationMarkerSheetMargins():Void {
  final house = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  final all = NamedElevation.save(house, null, "West facade", West).unwrap();
  final page = materia.arch.Sheets.compose(all, "f10").unwrap();
  Expect.equal(page.problem(), "");
  for (v in page.views) {
    var count = 0;
    for (m in v.marks) {
      switch m {
        case Label(x, y, code, _, _) if (y < v.height - 10 && (switch code {
          case "N" | "E" | "S" | "W": true;
          default: false;
        })): Expect.that(x >= 2 && x <= v.width - 2 && y >= 2 && y <= v.height - 12);
        count++;
        default:
      }
    }
    Expect.equal(count, v.id == "f13" ? 0 : 4);
  }
  final services = Plan.load(all.binding.document.source.replace('view = "10"',
    'view = "10" services = "all"')).unwrap();
  final floor = materia.arch.Sheets.compose(services, "f10").unwrap().views[0];
  Expect.that(!floor.marks.exists(m -> switch m {
    case Label(_, _, "S", _, _): true;
    default: false;
  }));
}
