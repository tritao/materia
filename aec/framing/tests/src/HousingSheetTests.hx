import materia.arch.DeviceTag;
import materia.arch.ElectricalLayout;
import materia.arch.OpeningTag;
import materia.arch.SheetDimensions;
import materia.arch.Sheets;
import materia.drawing.Sheet;
import materia.drawing.SheetSvg;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function labels(view:Viewport):Array<String> {
  final result:Array<String> = [];
  for (m in view.marks) {
    if (m is Label(_, _, text, _, _)) {
      result.push(text);
    }
  }
  return result;
}

function sheetedT2Source():String {
  final base = HouseFiles.source("housing-t2.hxon");
  final split = base.splitOnceLast("}") ?? throw Exception("Expected closing brace");
  final sheets =
    '
  section "Cross section" #f3 { plane = "yz" offset = 5000mm }
  elevation "South" #f5 { from = "south" }
  sheet "Ground floor plan" #a11 {
    number = "A101"
    discipline = "architecture"
    viewport "Ground floor" #v1 { view = "10" scale = 60 x = 25mm y = 31mm dimensions = true }
  }
  sheet "Edge details" #dea0 {
    number = "D101"
    discipline = "architecture"
    viewport "Raft edge" #dea1 {
      view = "f3"
      scale = 10
      x = 12mm
      y = 10mm
      cropLeft = -400mm
      cropBottom = -550mm
      cropWidth = 900mm
      cropHeight = 850mm
    }
    viewport "Eave" #dea3 {
      view = "f3"
      scale = 10
      x = 200mm
      y = 10mm
      cropLeft = -400mm
      cropBottom = 2650mm
      cropWidth = 900mm
      cropHeight = 850mm
    }
  }
  sheet "Electrical plan" #ef91 {
    number = "E101"
    discipline = "electrical"
    viewport "Power" #v_el { view = "10" scale = 60 x = 25mm y = 31mm services = "electrical" }
  }
';
  return split.before + sheets + "}\n";
}

@:test function everyCanonicalSheetCanBeIssued():Void {
  final plan = FramingPipeline.load(sheetedT2Source(), extensions: MepAuthoring.extensions()).unwrap();
  Expect.equal(plan.binding.value.sheet.length, 3);
  for (s in plan.binding.value.sheet) {
    final page = Sheets.compose(plan, s.header.id ?? "").unwrap();
    Expect.equal(page.problem(), "");
    Expect.that(SheetSvg.render(page).isOk());
  }
}

@:test function openingTagsLeaveDimensionsReadable():Void {
  final plan = FramingPipeline.load(sheetedT2Source(), extensions: MepAuthoring.extensions()).unwrap();
  final view = Sheets.compose(plan, "a11").unwrap().views[0];
  final tags = OpeningTag.layout(plan, plan.levels[0], view.px(0), view.py(0), 1.0 / view.scale, 2.0, true);
  final names = [for (t in tags) t.text];
  Expect.equal(names.length, 12);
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
    for (t in tags) {
      Expect.that(Math.abs(t.x - box.x) >= (t.width + box.w) / 2
        || Math.abs(t.y - box.y) >= (t.height + box.h) / 2, '${t.text} covers ${box.text}');
    }
  }
  Expect.that(figures > 15);
}

@:test function dimensionsMoveOnlyForTagsInTheWay():Void {
  Expect.equal(SheetDimensions.firstRow([]), SheetDimensions.near);
  Expect.equal(SheetDimensions.firstRow([-20, 3]), SheetDimensions.near);
  Expect.equal(SheetDimensions.firstRow([-20, 7, 6]), 11.0);
}

@:test function edgeDetailsNameBuiltThicknesses():Void {
  final page = Sheets.compose(FramingPipeline.load(sheetedT2Source(), extensions: MepAuthoring.extensions()).unwrap(),
    "dea0").unwrap();
  final raft = labels(page.views[0]);
  final eave = labels(page.views[1]);
  // Upright strips are 480 mm tall. The note must give the 60 mm that is bought.
  Expect.that(raft.contains("XPS · 60 mm") && raft.contains("Raft waterproofing · 2 mm"));
  Expect.that(raft.contains("Concrete") && raft.contains("Screed · 55 mm"));
  Expect.that(eave.contains("Mineral wool · 45 mm") && eave.contains("EPS · 80 mm"));
  for (list in [raft, eave]) {
    for (text in list) Expect.equal(list.count(t -> t == text), 1);
  }
}

@:test function everyDeviceTagIsReadable():Void {
  final plan = FramingPipeline.load(sheetedT2Source(), extensions: MepAuthoring.extensions()).unwrap();
  final view = Sheets.compose(plan, "ef91").unwrap().views[0];
  final boxes = [for (m in view.marks) switch m {
    case Box(x, y, w, h, _, _) if (w == DeviceTag.width && h == DeviceTag.height): {x: x, y: y};
    default: continue;
  }];
  Expect.that(boxes.length > 0);
  for (i in 0...boxes.length) {
    for (other in boxes.slice(i + 1)) {
      final clear = Math.abs(boxes[i].x - other.x) >= DeviceTag.width
        || Math.abs(boxes[i].y - other.y) >= DeviceTag.height;
      Expect.that(clear);
    }
  }
  Expect.that(ElectricalLayout.csv(plan).trim().split("\n").length > 1);
}

@:test function overallDimensionsMeasureTheHouseWithoutItsTerrace():Void {
  final plan = FramingPipeline.load(sheetedT2Source(), extensions: MepAuthoring.extensions()).unwrap();
  final marks = Sheets.compose(plan, "a11").unwrap().views[0].marks;
  final upright = [for (m in marks) switch m {
    case VerticalLabel(_, _, text, _, _): text;
    default: continue;
  }];
  Expect.that(upright.contains("8749") && !upright.contains("11225.5"));
}

@:test function invalidDetailsAreRejected():Void {
  final source = sheetedT2Source();
  Expect.that(source.contains("cropLeft = -400mm\n      cropBottom = -550mm\n      cropWidth = 900mm"));
  Expect.that(FramingPipeline.load(source.replace("cropBottom = -550mm\n      cropWidth = 900mm",
    "cropBottom = -550mm"), extensions: MepAuthoring.extensions()).isErr());
  Expect.that(FramingPipeline.load(source.replace('#dea3 {\n      view = "f3"', '#dea3 {\n      view = "f5"'),
    extensions: MepAuthoring.extensions()).isErr());
}
