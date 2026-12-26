import archkit.DeviceTag;
import archkit.ElectricalLayout;
import archkit.OpeningTag;
import archkit.SheetDimensions;
import archkit.Sheets;
import drawingkit.Sheet;
import drawingkit.SheetSvg;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

function labels(view:Viewport):Array<String> {
  final result:Array<String> = [];
  for (m in view.marks) if (m is Label(_, _, text, _, _)) {
    result.push(text);
  }
  return result;
}

@:test function everyM3SheetCanBeIssued():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap();
  Expect.equal(plan.binding.value.sheet.length, 13);
  for (s in plan.binding.value.sheet) {
    final page = Sheets.compose(plan, s.header.id ?? "").unwrap();
    Expect.equal(page.problem(), "");
    Expect.that(SheetSvg.render(page).isOk());
  }
}

@:test function openingTagsLeaveDimensionsReadable():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap();
  final view = Sheets.compose(plan, "a11").unwrap().views[0];
  final tags = OpeningTag.layout(plan, plan.levels[0], view.px(0), view.py(0), 1.0 / view.scale, 2.0, true);
  final names = [for (t in tags) t.text];
  Expect.that(names.contains("W06") && names.contains("D01"));
  var figures = 0;
  for (m in view.marks) {
    final box = switch m {
      case Label(x, y, text, size, _): {x: x, y: y, text: text, w: text.codePointCount() * size * 0.6, h: size};
      case VerticalLabel(x, y, text, size, _): {x: x, y: y, text: text, w: size, h: text.codePointCount() * size * 0.6};
      default: continue;
    };
    if (box.text == "") continue;
    final first = box.text.codePointAt(box.text.startIndex());
    if (first < "0".code || first > "9".code) continue;
    figures++;
    for (t in tags) Expect.that(Math.abs(t.x - box.x) >= (t.width + box.w) / 2
      || Math.abs(t.y - box.y) >= (t.height + box.h) / 2, '${t.text} covers ${box.text}');
  }
  Expect.that(figures > 20);
}

@:test function dimensionsMoveOnlyForTagsInTheWay():Void {
  Expect.equal(SheetDimensions.firstRow([]), SheetDimensions.near);
  Expect.equal(SheetDimensions.firstRow([-20, 3]), SheetDimensions.near);
  Expect.equal(SheetDimensions.firstRow([-20, 7, 6]), 11.0);
}

@:test function edgeDetailsNameBuiltThicknesses():Void {
  final source = Embed.text("../../examples/housing-t2-m3.hxon");
  final page = Sheets.compose(FramingPipeline.load(source).unwrap(), "dea0").unwrap();
  final raft = labels(page.views[0]), eave = labels(page.views[1]);
  // Upright strips are 480 mm tall. The note must give the 60 mm that is bought.
  Expect.that(raft.contains("XPS · 60 mm") && raft.contains("Raft waterproofing · 2 mm"));
  Expect.that(raft.contains("Concrete") && raft.contains("Screed · 55 mm"));
  Expect.that(eave.contains("Mineral wool · 45 mm") && eave.contains("EPS · 80 mm"));
  for (list in [raft, eave]) for (text in list) Expect.equal(list.count(t -> t == text), 1);
  // Section geometry stays inside its frame.
  for (view in page.views) for (m in view.marks) if (m is Polygon(points, _, _)) {
    for (p in points)
      Expect.that(p.x > 5.999 && p.x < 116.001 && p.y > 3.999 && p.y < 89.001);
  }
}

@:test function everyDeviceTagIsReadable():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap();
  final devices = ElectricalLayout.csv(plan).trim().split("\n").length - 1;
  var shown = 0;
  for (id in ["ef91", "ef95", "eb40"]) {
    final view = Sheets.compose(plan, id).unwrap().views[0];
    final boxes = [for (m in view.marks) switch m {
      case Box(x, y, w, h, _, _) if (w == DeviceTag.width && h == DeviceTag.height): {x: x, y: y};
      default: continue;
    }];
    for (i in 0...boxes.length) for (other in boxes.slice(i + 1)) {
      final clear = Math.abs(boxes[i].x - other.x) >= DeviceTag.width
        || Math.abs(boxes[i].y - other.y) >= DeviceTag.height;
      Expect.that(clear);
    }
    shown += boxes.length;
  }
  Expect.equal(shown, devices);
}

@:test function overallDimensionsMeasureTheHouseWithoutItsTerrace():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap();
  final marks = Sheets.compose(plan, "a11").unwrap().views[0].marks;
  final upright = [for (m in marks) switch m {
    case VerticalLabel(_, _, text, _, _): text;
    default: continue;
  }];
  Expect.that(upright.contains("8749") && !upright.contains("11225.5"));
}

@:test function invalidDetailsAreRejected():Void {
  final source = Embed.text("../../examples/housing-t2-m3.hxon");
  Expect.that(source.contains("cropLeft = 3650mm\n      cropBottom = 3570mm\n      cropWidth = 1100mm"));
  Expect.that(FramingPipeline.load(source.replace("cropBottom = 3570mm\n      cropWidth = 1100mm",
    "cropBottom = 3570mm"))
    .isErr());
  Expect.that(FramingPipeline.load(source.replace('#dea3 {\n      view = "f3"', '#dea3 {\n      view = "f5"')).isErr());
}
