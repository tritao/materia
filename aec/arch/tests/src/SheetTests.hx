import materia.arch.Plan;
import materia.arch.SheetEdit;
import materia.arch.SheetExport;
import materia.arch.Sheets;
import materia.drawing.Sheet;
import materia.drawing.Sheet.SheetDetails;
import materia.drawing.SheetSnap;
import materia.drawing.SheetSvg;
import std.fs.Files;
import std.fs.TempDir;
import std.test.Expect;

function sheetHouse():Plan return Plan.load(Embed.text("../../examples/house.hxon")).unwrap();

@:test function paperScale():Void {
  final model = sheetHouse();
  final page = Sheets.compose(model, "f10").unwrap();
  Expect.equal(page.width, 420);
  Expect.equal(page.height, 297);
  Expect.equal(page.views.length, 3);
  final view = page.views[0];
  Expect.equal(view.px(5000) - view.px(0), 100.0);
  Expect.equal(view.py(0) - view.py(5000), 100.0);
  Expect.equal(page.views[1].px(5000) - page.views[1].px(0), 50.0);
  Expect.that(page.pick(30, 45) == view && page.pick(2, 2) == null);
  final svg = SheetSvg.render(page).unwrap();
  Expect.that(svg.contains('width="420mm"') && svg.contains('1:50') && svg.contains('1:100'));
  Expect.that(SheetSvg.render(Sheets.compose(model, "f20").unwrap()).unwrap().contains('South - Street'));
  for (size in ["A0", "A1", "A2", "A3", "A4"]) {
    final paper = Sheet.size(size).unwrap();
    final portrait = Sheet("1", "Project", "Plan", "01", size, true);
    Expect.that(portrait.width == paper.h && portrait.height == paper.w);
  }
}

@:test function sheetMove():Void {
  final plan = sheetHouse();
  final next = Sheets.move(plan, "f11", 33, 48).unwrap();
  final page = Sheets.compose(Plan.load(next.binding.document.source).unwrap(), "f10").unwrap();
  Expect.equal(page.views[0].x, 33.0);
  Expect.equal(page.views[0].y, 48.0);
  Expect.equal(Sheets.compose(plan, "f10").unwrap().views[0].x, 26.0);
  Expect.that(Sheets.move(plan, "10", 42, 42).isErr());
  for (x in [130, 450]) {
    final shifted = Sheets.move(plan, "f11", x, 40).unwrap();
    Expect.that(SheetSvg.render(Sheets.compose(shifted, "f10").unwrap()).isErr());
  }
  final formula = Plan.load(plan.binding.document.source.replace("x = 26mm", "x = 20mm + 6mm")).unwrap();
  Expect.that(Sheets.move(formula, "f11", 30, 40).isErr());
}

@:test function sheetReferences():Void {
  final plan = sheetHouse();
  final source = plan.binding.document.source;
  for (bad in [
    source.replace('view = "f1"', 'view = "ff"'),
    source.replace('scale = 50', 'scale = 0'),
    source.replace('number = "A201"', 'number = "A101"'),
    source.replace('number = "A101"', 'number = "A101" paper = "A9"')
  ]) {
    Expect.that(Plan.load(bad).isErr());
  }
  Expect.that(materia.arch.NamedSection.remove(plan, "f1").isErr());
  Expect.that(materia.arch.NamedElevation.remove(plan, "f2").isErr());
  final edited = plan.setLength("a1", "width", 6500).unwrap();
  final changed = Sheets.compose(edited, "f10").unwrap();
  Expect.equal(changed.views[0].width, Sheets.compose(plan, "f10").unwrap().views[0].width + 10);
  Expect.that(SheetSvg.render(changed).unwrap().contains("32.5 m²"));
}

@:test function sheetAuthoring():Void {
  final base = sheetHouse();
  final added = SheetEdit.create(base).unwrap();
  final id = added.binding.value.sheet[2].header.id ?? "";
  final named = SheetEdit.update(added, id, "P07", 'Entry "detail"', "A4", true).unwrap();
  Expect.that(SheetEdit.update(named, id, "A101", "Duplicate", "A3", false).isErr());
  Expect.that(SheetEdit.place(named, id, "10", 50).isErr());
  final placed = SheetEdit.place(named, id, "10", 100).unwrap();
  final more = SheetEdit.place(placed, id, "f2", 100).unwrap();
  final page = Sheets.compose(more, id).unwrap();
  Expect.equal(page.problem(), "");
  Expect.equal(page.width, 210);
  final viewport = page.views[1];
  Expect.equal(page.align(viewport, 14, viewport.y, 3).x, 12);
  final smaller = SheetEdit.rescale(more, viewport.id, 200).unwrap();
  final copy = SheetEdit.create(smaller, id).unwrap();
  final cloned = copy.binding.value.sheet[3];
  Expect.that(cloned.portrait && cloned.paper == "A4" && cloned.viewport[1].scale == 200);
  Expect.that(cloned.viewport[1].header.id != viewport.id && cloned.viewport[1].view == "f2");
  final removed = SheetEdit.remove(copy, viewport.id).unwrap();
  Expect.equal(Sheets.compose(removed, id).unwrap().views.length, 1);
  Expect.equal(SheetEdit.remove(removed, id).unwrap().binding.value.sheet.length, 3);
  Expect.that(SheetEdit.remove(base, "10").isErr());
  Expect.equal(base.binding.value.sheet.length, 2);
}

@:test function sheetFormulaAndSourceSafety():Void {
  final original = sheetHouse().binding.document.source
    .replace('number = "A101"', 'number = "A101" // keep this comment')
    .replace("x = 26mm", "x = 20mm + 6mm")
    .replace("scale = 50", "scale = 25 + 25");
  final base = Plan.load(original).unwrap();
  final revised = SheetEdit.update(base, "f10", "D-1", "Café", "A2", true).unwrap();
  Expect.that(revised.binding.document.source.contains('// keep this comment'));
  Expect.that(SheetEdit.rescale(revised, "f11", 100).isErr());
  Expect.that(SheetEdit.rescale(revised, "f12", 0).isErr());
  final next = SheetEdit.create(revised, "f10").unwrap();
  Expect.equal(next.binding.document.source.split("x = 20mm + 6mm").length,
    original.split("x = 20mm + 6mm").length + 1);
  Expect.that(next.binding.document.source.contains('scale = 25 + 25'));
  Expect.equal(base.binding.document.source, original);
  final page = Sheets.compose(base, "f10").unwrap();
  Expect.equal(page.align(page.views[0], 24, 22, 0).x, 24);
  Expect.that(SheetEdit.place(base, "f10", "f20", 50).isErr());
}

@:test function dimensionChains():Void {
  final base = sheetHouse();
  final enabled = SheetEdit.dimensions(base, "f11", true).unwrap();
  final page = Sheets.compose(enabled, "f10").unwrap();
  final svg = SheetSvg.render(page).unwrap();
  Expect.that(svg.contains("rotate(-90)") && svg.contains(">900</text>") && svg.contains(">10300</text>"));
  final resized = enabled.setLength("d1", "width", 850).unwrap();
  Expect.that(SheetSvg.render(Sheets.compose(resized, "f10").unwrap()).unwrap().contains(">850</text>"));
  final copied = SheetEdit.create(enabled, "f10").unwrap();
  Expect.that(copied.binding.value.sheet[2].viewport[0].dimensions);
  final off = SheetEdit.dimensions(enabled, "f11", false).unwrap();
  Expect.equal(SheetSvg.render(Sheets.compose(off, "f10").unwrap()).unwrap(),
    SheetSvg.render(Sheets.compose(base, "f10").unwrap()).unwrap());
  Expect.that(SheetEdit.dimensions(base, "f13", true).isErr());
}

/** Every sheet must print, and must keep its views apart and clear of the title block. */
function expectPrintable(plan:Plan):Void {
  for (sheet in plan.binding.value.sheet) {
    final page = Sheets.compose(plan, sheet.header.id ?? "").unwrap();
    Expect.equal(page.problem(), "");
    Expect.that(SheetSvg.render(page).isOk());
    for (v in page.views) {
      Expect.that(v.width > 0 && v.height > 0);
      Expect.that(v.x >= 9 && v.y >= 9 && v.x + v.width <= page.width - 9 && v.y + v.height <= page.height - 30);
      for (o in page.views) {
        if (o != v) {
          Expect.that(v.x + v.width <= o.x || o.x + o.width <= v.x
            || v.y + v.height <= o.y || o.y + o.height <= v.y);
        }
      }
    }
  }
}

function tower(storeys:Int, width:Int, depth:Int):Plan {
  var source = 'Building "Tower" #1 {\n  exterior = "e0"\n  partition = "e1"\n'
    + '  assembly "Envelope" #e0 { layer "Exterior" #e01 { thickness = 300mm } }\n'
    + '  assembly "Partition" #e1 { layer "Interior" #e11 { thickness = 120mm } }\n';
  for (i in 0...storeys) {
    source += '  level "Floor $i" #f$i { elevation = ${i * 3}m height = 3m slab = 200mm\n'
      + '    space "Room" #b$i { use = "room" width = ${width}m depth = ${depth}m }\n  }\n';
  }
  return Plan.load(source + "}").unwrap();
}

@:test function drawingSet():Void {
  final base = Plan.load(Embed.text("../../examples/stack.hxon")).unwrap();
  final plan = materia.arch.DrawingSet.create(base).unwrap();
  Expect.equal(base.binding.value.sheet.length, 0);
  final elevations = materia.arch.NamedElevation.list(plan);
  Expect.equal(elevations.length, 4);
  for (side in [materia.bim.core.Boundary.Face.South, North, East, West])
    Expect.equal(elevations.count(e -> e.side == side && e.name == materia.arch.NamedElevation.title(side)), 1);
  final sections = materia.arch.NamedSection.list(plan);
  Expect.equal(sections.length, 1);
  Expect.that(sections[0].name == "A" && sections[0].alongX && sections[0].offset == 1500);
  final sheets = plan.binding.value.sheet;
  Expect.equal([for (s in sheets) s.number + " " + s.header.labels[0]].join("|"),
    "A101 Floor plans|A201 Elevations & section");
  Expect.that(!sheets.exists(s -> s.paper != "A3" || s.portrait));
  Expect.equal([for (v in sheets[0].viewport) v.view].join(" "), "c0 c1");
  Expect.that(!sheets[0].viewport.exists(v -> !v.dimensions));
  Expect.equal(sheets[1].viewport.length, 5);
  Expect.equal(sheets[1].viewport[4].header.labels[0], "Section A");
  expectPrintable(plan);
  // Same input, same text. The saved text opens as the same set.
  final source = plan.binding.document.source;
  Expect.equal(materia.arch.DrawingSet.create(base).unwrap().binding.document.source, source);
  expectPrintable(Plan.load(source).unwrap());
  Expect.that(materia.arch.DrawingSet.create(plan).isErr());
}

@:test function drawingSetAcrossSheets():Void {
  for (size in [[5, 10, 8], [3, 30, 12], [4, 12, 30], [2, 70, 40], [2, 130, 90], [1, 2, 2]]) {
    final plan = materia.arch.DrawingSet.create(tower(size[0], size[1], size[2])).unwrap();
    expectPrintable(plan);
    final placed = [for (s in plan.binding.value.sheet) for (v in s.viewport) v.view];
    Expect.equal(placed.length, size[0] + 5);
    for (i in 0...size[0]) Expect.equal(placed[i], "f" + i);
  }
  final tall = materia.arch.DrawingSet.create(tower(5, 10, 8)).unwrap().binding.value.sheet;
  Expect.equal([for (s in tall) s.number].join(" "), "A101 A102 A103 A201 A202");
  Expect.equal(tall[1].header.labels[0], "Floor plans (2)");
}

@:test function drawingSetKeepsExistingWork():Void {
  // Only the west elevation is missing from the sheets of the house.
  final house = sheetHouse();
  final rest = materia.arch.DrawingSet.create(house).unwrap();
  final sheets = rest.binding.value.sheet;
  Expect.equal(sheets.length, 3);
  Expect.that(sheets[2].number == "A202" && sheets[2].header.labels[0] == "Elevations");
  Expect.equal([for (v in sheets[2].viewport) v.header.labels[0]].join("|"), "West elevation");
  Expect.equal(materia.arch.NamedElevation.list(rest).length, 4);
  Expect.equal(materia.arch.NamedSection.list(rest).length, 1);
  expectPrintable(rest);

  // A name used for another side does not block the standard one.
  final base = tower(2, 10, 8);
  final named = materia.arch.NamedElevation.save(base, null, "North", South).unwrap();
  final views = materia.arch.NamedElevation.list(materia.arch.DrawingSet.create(named).unwrap());
  Expect.that(views.length == 4 && views.exists(e -> e.name == "North 2" && e.side == North));

  // An untouched blank sheet is replaced. A renamed one stays, with its number.
  final blank = SheetEdit.create(base).unwrap();
  final replaced = materia.arch.DrawingSet.create(blank).unwrap().binding.value.sheet;
  Expect.equal([for (s in replaced) s.number].join(" "), "A101 A201");
  Expect.that(!replaced.exists(s -> s.header.id == blank.binding.value.sheet[0].header.id));
  final cover = SheetEdit.update(blank, blank.binding.value.sheet[0].header.id ?? "", "A101", "Cover", "A3",
    false).unwrap();
  final kept = materia.arch.DrawingSet.create(cover).unwrap().binding.value.sheet;
  Expect.equal([for (s in kept) s.number + " " + s.header.labels[0]].join("|"),
    "A101 Cover|A102 Floor plans|A201 Elevations & section");
}

@:test function drawingSetNeedsRooms():Void {
  final empty = Plan.load(Embed.text("../../examples/empty.hxon")).unwrap();
  final reason = switch materia.arch.DrawingSet.create(empty) {
    case Ok(_): "";
    case Err(text): text;
  };
  Expect.equal(reason, "Draw at least one room before creating a drawing set");
}

@:test function drawingSetSectionAvoidsWalls():Void {
  // Two rooms, one behind the other: their shared wall runs along the middle of the building.
  final source = tower(1, 10, 4).binding.document.source
    .replace("depth = 4m }", 'depth = 4m }\n    space "Back" #bb { use = "room" y = 4m width = 10m depth = 4m }');
  final cut = materia.arch.NamedSection.list(materia.arch.DrawingSet.create(Plan.load(source).unwrap()).unwrap())[0];
  Expect.that(cut.alongX && cut.offset != 4000 && (cut.offset - 4000).abs() <= 200);
}

@:test function exportReview():Void {
  final plan = sheetHouse();
  final touched = Sheets.move(plan, "f12", 26, 40).unwrap();
  final outside = Sheets.move(touched, "f21", 1, 1).unwrap();
  final report = SheetExport.review(outside, null);
  Expect.equal(report.errors.length, 2);
  Expect.that(report.errors[0].contains("A101") && report.errors[0].contains("Ground floor")
    && report.errors[0].contains("Upper floor") && report.errors[0].contains("overlap"));
  Expect.that(report.errors[1].contains("A201") && report.errors[1].contains("South - Street")
    && report.errors[1].contains("drawing area"));
  Expect.that(report.write("invalid").isErr());
  final single = SheetExport.review(touched, "f20");
  Expect.equal(single.pages.length, 1);
  Expect.equal(single.errors.length, 0);
  Expect.equal(single.warnings.length, 1);
  Expect.that(single.warnings[0].contains("A201") && single.warnings[0].contains("revision"));
  Expect.that(SheetExport.review(plan, "missing").errors.length == 1);
}

@:test function issueDetails():Void {
  final plan = SheetEdit.create(sheetHouse()).unwrap();
  final id = plan.binding.value.sheet[2].header.id ?? "";
  final blank = SheetExport.review(plan, id);
  Expect.equal(blank.errors.length, 0);
  Expect.that(blank.warnings.join(" ").contains("No views") && blank.warnings.join(" ").contains("title"));
  final updated = SheetEdit.update(plan, id, "A000", "Index", "A3", false,
    SheetDetails("JS", "AM", "Draft")).unwrap();
  final revised = SheetEdit.revise(updated, id, "P01", "2026-12-23", "Review").unwrap();
  final ready = SheetEdit.place(revised, id, Sheets.registerView, 1).unwrap();
  final review = SheetExport.review(ready, id);
  Expect.equal(review.errors.length, 0);
  Expect.equal(review.warnings.length, 0);
}

@:test function batchSelection():Void {
  final plan = sheetHouse();
  final first = SheetEdit.revise(plan, "f10", "P01", "2026-12-10", "First").unwrap();
  final latest = SheetEdit.revise(first, "f10", "P02", "2026-12-23", "Review").unwrap();
  final batch = SheetExport.review(latest, null, ["f20", "f10", "f20"]);
  Expect.that(batch.batch && !batch.all);
  Expect.equal(batch.errors.length, 0);
  Expect.equal(batch.pages.length, 2);
  Expect.equal(batch.pages[0].id, "f10");
  Expect.equal(batch.names[0], "A101 - Floor plans and section - P02");
  Expect.equal(batch.names[1], "A201 - Exterior elevations");
  Expect.that(batch.write("bad.pdf").isErr());
  final moved = Sheets.move(latest, "f12", 26, 40).unwrap();
  final valid = SheetExport.review(moved, null, ["f20"]);
  Expect.equal(valid.pages.length, 1);
  Expect.equal(valid.errors.length, 0);
  Expect.equal(valid.warnings.length, 1);
  Expect.that(SheetExport.review(moved, null, ["f10", "f20"]).errors.length > 0);
  Expect.that(SheetExport.review(plan, null, []).errors.length > 0);
  Expect.that(SheetExport.review(plan, null, ["f10", "missing"]).errors.length > 0);
}

@:test function pinnedDimensionsOnSheets():Void {
  final source = Embed.text("../../examples/enclosure.hxon");
  final base = Plan.load((source.splitOnceLast("}")?.before ?? source)
    + '
    sheet "Pinned" #b01 {
      number = "A101"
      viewport "Ground" #b02 { view = "10" scale = 50 x = 26mm y = 40mm }
      viewport "Ground" #b03 { view = "10" scale = 100 x = 248mm y = 40mm }
    }
  }')
    .unwrap();
  final horizontal = materia.arch.WallDimensions.set(base, "10", "a1", true).unwrap();
  final both = materia.arch.WallDimensions.set(horizontal, "10", "a2", true).unwrap();
  final moved = materia.arch.WallDimensions.move(both, "10", "a1", -1250).unwrap();
  final plan = Plan.load(moved.binding.document.source).unwrap();
  final page = Sheets.compose(plan, "b01").unwrap();
  final svg = SheetSvg.render(page).unwrap();
  Expect.that(svg.contains(">6000</text>") && svg.contains(">3000</text>") && svg.contains(">1600</text>"));
  for (view in page.views) {
    var baseline = false;
    var window = false;
    var depth = false;
    for (mark in view.marks) {
      switch mark {
        case Line(x, y, u, v, _, _) if (x == view.px(0) && u == view.px(6000) && v == y && y == view.py(-1250)):
          baseline = true;
        case Label(x, _, "1200", _, _) if (Math.abs(x - view.px(4200)) < 0.001): window = true;
        case VerticalLabel(_, y, "3000", _, _) if (Math.abs(y - view.py(1500)) < 0.001): depth = true;
        default:
      }
    }
    Expect.that(baseline && window && depth);
  }
  final resized = plan.setLength("a8", "width", 1150).unwrap();
  Expect.that(SheetSvg.render(Sheets.compose(resized, "b01").unwrap()).unwrap().contains(">1150</text>"));
  final hidden = SheetEdit.pinnedDimensions(plan, "b02", false).unwrap();
  final single = SheetSvg.render(Sheets.compose(hidden, "b01").unwrap()).unwrap();
  Expect.equal(single.split(">6000</text>").length, 2);
  final copied = SheetEdit.create(hidden, "b01").unwrap();
  Expect.that(!copied.binding.value.sheet[1].viewport[0].pinnedDimensions);
  final off = SheetEdit.pinnedDimensions(hidden, "b03", false).unwrap();
  Expect.equal(SheetSvg.render(Sheets.compose(off, "b01").unwrap()).unwrap(),
    SheetSvg.render(Sheets.compose(base, "b01").unwrap()).unwrap());
  final all = SheetEdit.dimensions(plan, "b02", true).unwrap();
  final combined = SheetSvg.render(Sheets.compose(all, "b01").unwrap()).unwrap();
  Expect.that(combined.contains(">6300</text>") && combined.contains(">6000</text>"));
  final outside = materia.arch.WallDimensions.move(plan, "10", "a1", -18000).unwrap();
  Expect.that(SheetSvg.render(Sheets.compose(outside, "b01").unwrap()).isErr());
  Expect.that(SheetEdit.pinnedDimensions(sheetHouse(), "f13", true).isErr());
}

@:test function recessedWallDimensions():Void {
  final source = Embed.text("../../examples/enclosure.hxon");
  var plan = Plan.load((source.splitOnceLast("}")?.before ?? source)
    + '
    sheet "Corner" #b01 {
      number = "A101"
      viewport "Ground" #b02 { view = "10" scale = 50 x = 26mm y = 40mm }
      viewport "Ground" #b03 { view = "10" scale = 100 x = 248mm y = 40mm }
    }
  }')
    .unwrap();
  for (wall in plan.levels[0].walls)
    plan = materia.arch.WallDimensions.set(plan, "10", wall.id, true).unwrap();
  function checkCorner(model:Plan, manual:Bool):Void {
    for (view in Sheets.compose(model, "b01").unwrap().views) {
      var height = false;
      var width = false;
      final crossing = view.py(3150 + 8 * view.scale);
      for (mark in view.marks) {
        switch mark {
          case VerticalLabel(x, y, "2000", _, _):
            height = manual ? x < view.px(1850) : x > view.px(2150) && Math.abs(y - crossing) > 4;
          case Line(x, y, u, v, _, _) if (x == view.px(2000) && u == view.px(6000) && y == v):
            width = Math.abs(y - crossing) < 0.01;
          default:
        }
      }
      Expect.that(height && width);
    }
  }
  checkCorner(plan, false);
  checkCorner(materia.arch.Authoring.promote(plan, "10", 1000, 1000, "Workshop").unwrap(), false);
  checkCorner(materia.arch.WallDimensions.move(plan, "10", "a4", -800).unwrap(), true);
}

@:test function projectDimensionUnits():Void {
  final base = sheetHouse();
  Expect.equal(base.dimensions.label(1005), "1005");
  Expect.equal(base.dimensions.label(25.5), "25.5");
  final metres = materia.arch.DimensionFormat.setUnit(base, "m").unwrap();
  Expect.equal(metres.dimensions.label(1005), "1.005 m");
  Expect.equal(metres.dimensions.millimetres("1.005"), 1005.0);
  Expect.equal(metres.dimensions.millimetres("1.0005"), 1000.5);
  final two = materia.arch.DimensionFormat.setPrecision(metres, 2).unwrap();
  final saved = Plan.load(two.binding.document.source).unwrap();
  Expect.equal(saved.dimensions.label(1005), "1.01 m");
  Expect.equal(saved.dimensions.editable(1005), "1.005");
  Expect.equal(saved.dimensions.label(2000), "2.00 m");
  Expect.equal(saved.dimensions.label(25), "0.03 m");
  final enabled = SheetEdit.dimensions(saved, "f11", true).unwrap();
  final sheet = Sheets.compose(enabled, "f10").unwrap();
  final svg = SheetSvg.render(sheet).unwrap();
  Expect.that(svg.contains(">0.90 m</text>") && svg.contains(">10.30 m</text>"));
  Expect.equal(sheet.views[0].px(5000) - sheet.views[0].px(0), 100.0);
  final cm = materia.arch.DimensionFormat.setUnit(saved, "cm").unwrap();
  Expect.equal(cm.dimensions.label(1005), "100.50 cm");
  Expect.equal(cm.dimensions.millimetres("100.5"), 1005.0);
  final auto = materia.arch.DimensionFormat.setPrecision(cm, -1).unwrap();
  Expect.equal(auto.dimensions.label(1005), "100.5 cm");
  Expect.that(materia.arch.DimensionFormat.setUnit(base, "ft").isErr());
  Expect.that(materia.arch.DimensionFormat.setPrecision(base, 4).isErr());
  final simple = Plan.load('Building "Plain" #1 { level "Ground" #2 { elevation=0m height=3m } }').unwrap();
  Expect.equal(materia.arch.DimensionFormat.setUnit(simple, "m").unwrap().dimensions.label(2000), "2.000 m");
}

@:test function dimensionStyles():Void {
  final base = SheetEdit.dimensions(sheetHouse(), "f11", true).unwrap();
  Expect.equal(base.dimensions.marker, "tick");
  Expect.equal(base.dimensions.textHeight, 2.5);
  final ticks = Sheets.compose(base, "f10").unwrap().views[0];
  final arrows = materia.arch.DimensionFormat.setMarker(base, "arrow").unwrap();
  final large = materia.arch.DimensionFormat.setTextHeight(arrows, 3.5).unwrap();
  final saved = Plan.load(large.binding.document.source).unwrap();
  Expect.equal(saved.dimensions.marker, "arrow");
  Expect.equal(saved.dimensions.textHeight, 3.5);
  final arrowView = Sheets.compose(saved, "f10").unwrap().views[0];
  final dots = materia.arch.DimensionFormat.setMarker(saved, "dot").unwrap();
  final medium = materia.arch.DimensionFormat.setTextHeight(dots, 3.0).unwrap();
  final dotView = Sheets.compose(medium, "f10").unwrap().views[0];
  for (v in [ticks, arrowView, dotView]) {
    Expect.equal(v.px(5000) - v.px(0), 100.0);
    var strokes = 0;
    var heads = 0;
    var circles = 0;
    var size = 0.0;
    for (idx in 0...v.marks.length) {
      final mark = v.marks[idx];
      switch mark {
        case Line(_, _, _, _, _, pen) if (pen == materia.arch.DimensionFormat.tickPen): strokes++;
        case Polygon(points, ink, _) if (points.length == 3 && ink == Sheet.dark): heads++;
        case Circle(_, _, _, _, _) if (v.markStyles.get(idx)?.styleName == "dim-dot"): circles++;
        case Label(_, _, "10300", height, _): size = height;
        default:
      }
    }
    Expect.equal(size, if (v == ticks) 2.5 else if (v == arrowView) 3.5 else 3.0);
    Expect.that((strokes > 0) == (v == ticks));
    Expect.that((heads > 0) == (v == arrowView));
    Expect.that((circles > 0) == (v == dotView));
  }
  Expect.that(materia.arch.DimensionFormat.setMarker(base, "invalid").isErr());
  Expect.that(materia.arch.DimensionFormat.setTextHeight(base, 4.0).isErr());
}

@:test function roofPlanAndMultiStoreyDeliverySet():Void {
  // 3-storey building with openings, furniture, stair, and hip roof exercises generic N-storey delivery sheets.
  final source = 'Building "Three Storey" #1 {\n'
    + '  exterior = "e0"\n  partition = "e1"\n'
    + '  assembly "Envelope" #e0 { layer "Exterior" #e01 { thickness = 250mm } }\n'
    + '  assembly "Partition" #e1 { layer "Interior" #e11 { thickness = 120mm } }\n'
    + '  assembly "RoofCover" #r0 { layer "Panel" #r01 { thickness = 160mm } }\n'
    + '  level "Ground" #l0 { elevation = 0mm height = 3000mm slab = 200mm\n'
    + '    space "Living" #s0 { use = "living" width = 6000mm depth = 5000mm\n'
    + '      door "Entry" #d0 { face = "south" along = 1000mm width = 900mm height = 2100mm }\n'
    + '      window "South W1" #w0 { face = "south" along = 3200mm width = 1600mm height = 1400mm sill = 900mm }\n'
    + '      furniture "Sofa" #f0 { face = "north" along = 300mm width = 2000mm depth = 800mm }\n'
    + '    }\n'
    + '    space "Hall" #s1 { use = "hall" x = 6000mm width = 3000mm depth = 5000mm }\n'
    + '  }\n'
    + '  level "First" #l1 { elevation = 3000mm height = 3000mm slab = 200mm\n'
    + '    space "Bedroom 1" #s2 { use = "bedroom" width = 6000mm depth = 5000mm\n'
    + '      door "Bed 1" #d1 { face = "east" along = 1000mm width = 800mm height = 2100mm }\n'
    + '      window "South W2" #w1 { face = "south" along = 2000mm width = 1400mm height = 1400mm sill = 900mm }\n'
    + '      furniture "Wardrobe" #f1 { face = "west" along = 300mm width = 1800mm depth = 600mm }\n'
    + '    }\n'
    + '    space "Landing 1" #s3 { use = "hall" x = 6000mm width = 3000mm depth = 5000mm }\n'
    + '  }\n'
    + '  level "Second" #l2 { elevation = 6000mm height = 3000mm slab = 200mm\n'
    + '    space "Studio" #s4 { use = "work" width = 9000mm depth = 5000mm\n'
    + '      window "East W3" #w2 { face = "east" along = 1500mm width = 1600mm height = 1400mm sill = 900mm }\n'
    + '    }\n'
    + '  }\n'
    + '  stair "Main stair" #st0 { base = "l0" top = "l1" x = 7500mm y = 1200mm direction = "north" run = 2400mm width = 1000mm }\n'
    + '  roof "Main hip" #rf0 { level = "l2" form = "hip" ridge = "x" pitch = 35 overhang = 400mm assembly = "r0" }\n'
    + '}\n';
  final base = Plan.load(source).unwrap();
  final set = materia.arch.DrawingSet.createDeliverySet(base).unwrap();
  expectPrintable(set);

  final sheets = set.binding.value.sheet;
  // 3 dedicated per-storey floor plans + 1 roof plan + elevations + sections + room/door/window schedules.
  Expect.that(sheets.exists(s -> s.number == "A101" && s.viewport.length == 1 && s.viewport[0].view == "l0"));
  Expect.that(sheets.exists(s -> s.number == "A102" && s.viewport.length == 1 && s.viewport[0].view == "l1"));
  Expect.that(sheets.exists(s -> s.number == "A103" && s.viewport.length == 1 && s.viewport[0].view == "l2"));
  Expect.that(sheets.exists(s -> s.viewport.exists(v -> v.view == Sheets.roofPlanView)));
  Expect.equal(materia.arch.NamedElevation.list(set).length, 4);
  Expect.equal(materia.arch.NamedSection.list(set).length, 2);

  // Furnished rooms (Living and Bedroom 1) still display their room labels on their storey plans.
  final groundSvg = SheetSvg.render(Sheets.compose(set, sheets.find(s -> s.number == "A101")?.header?.id ?? "")
    .unwrap()).unwrap();
  Expect.that(groundSvg.contains("Living") && groundSvg.contains("Hall"));
  final firstSvg = SheetSvg.render(Sheets.compose(set, sheets.find(s -> s.number == "A102")?.header?.id ?? "")
    .unwrap()).unwrap();
  Expect.that(firstSvg.contains("Bedroom 1") && firstSvg.contains("Landing 1"));

  // Roof plan renders roof slope summary and roof geometry cleanly.
  final roofSheet = sheets.find(s -> s.viewport.exists(v -> v.view == Sheets.roofPlanView));
  Expect.that(roofSheet != null);
  final roofSvg = SheetSvg.render(Sheets.compose(set, roofSheet?.header?.id ?? "").unwrap()).unwrap();
  Expect.that(roofSvg.contains("hip 35%"));

  // Multi-storey schedules cover all 3 storeys.
  final roomSched = set.binding.value.schedule.find(s -> s.type == "rooms");
  final doorSched = set.binding.value.schedule.find(s -> s.type == "doors");
  final winSched = set.binding.value.schedule.find(s -> s.type == "windows");
  Expect.that(roomSched != null && doorSched != null && winSched != null);
  final roomSchedId = roomSched?.header?.id ?? "";
  final roomSheetId = sheets.find(s -> s.viewport.exists(v -> v.view == roomSchedId))?.header?.id ?? "";
  final roomSvg = SheetSvg.render(Sheets.compose(set, roomSheetId).unwrap()).unwrap();
  Expect.that(roomSvg.contains("Ground") && roomSvg.contains("First") && roomSvg.contains("Second"));

  // Placing a roof plan on a building without roofs is rejected.
  final noRoof = SheetEdit.create(Plan.load(Embed.text("../../examples/stack.hxon")).unwrap()).unwrap();
  final sid = noRoof.binding.value.sheet[0].header.id ?? "";
  Expect.that(SheetEdit.place(noRoof, sid, Sheets.roofPlanView, 100).isErr());
}

@:test function sheetExportDxfR12():Void {
  final plan = SheetEdit.dimensions(sheetHouse(), "f11", true).unwrap();
  final dxf = SheetExport.dxfText(plan, "f10").unwrap();
  Expect.that(dxf.contains("0\nSECTION\n2\nHEADER\n"));
  Expect.that(dxf.contains("9\n$ACADVER\n1\nAC1009\n"));
  Expect.that(dxf.contains("0\nSECTION\n2\nTABLES\n"));
  Expect.that(dxf.contains("0\nSECTION\n2\nENTITIES\n"));
  Expect.that(dxf.contains("0\nENDSEC\n0\nEOF\n"));
  // Multi-storey walls, openings, dimension chains, and sheet labels are emitted as real DXF LINE & TEXT entities.
  Expect.that(dxf.split("\n0\nLINE\n").length > 30);
  Expect.that(dxf.split("\n0\nTEXT\n").length > 10);
  Expect.that(dxf.contains("900") && dxf.contains("10300"));
  Expect.that(dxf.contains("Ground floor") && dxf.contains("Upper floor") && dxf.contains("A101"));

  // Elevation sheet also exports cleanly.
  final elevDxf = SheetExport.dxfText(plan, "f20").unwrap();
  Expect.that(elevDxf.contains("South - Street") && elevDxf.contains("0\nEOF\n"));

  // File write round-trip and validation rejections.
  final dir = TempDir.create("archkit-dxf-").unwrap();
  defer dir.dispose();
  final outPath = dir.path.join("A101.dxf").toString();
  SheetExport.dxf(plan, "f10", outPath).unwrap();
  Expect.equal(Files.readText(outPath).unwrap(), dxf);

  final badExt = dir.path.join("A101.txt").toString();
  final extErr = switch SheetExport.dxf(plan, "f10", badExt) {
    case Ok(): "";
    case Err(reason): reason;
  };
  Expect.that(extErr.contains(".dxf"), 'Expected .dxf rejection, got "$extErr"');
  Expect.that(Files.metadata(badExt).isErr());

  Expect.that(SheetExport.dxfText(plan, "missing").isErr());
  Expect.that(SheetExport.dxf(plan, "missing", dir.path.join("missing.dxf").toString()).isErr());

  // Invalid overlapping layout is rejected before writing.
  final overlapping = Sheets.move(plan, "f12", 26, 40).unwrap();
  Expect.that(SheetExport.dxfText(overlapping, "f10").isErr());
  final badLayoutPath = dir.path.join("overlap.dxf").toString();
  Expect.that(SheetExport.dxf(overlapping, "f10", badLayoutPath).isErr());
  Expect.that(Files.metadata(badLayoutPath).isErr());

  // Multi-storey delivery set: every floor plan, roof plan, elevation, section, and schedule renders to DXF R12.
  final multi = materia.arch.DrawingSet.createDeliverySet(Plan.load(Embed.text("../../examples/stack.hxon")).unwrap())
    .unwrap();
  Expect.that(multi.binding.value.sheet.length >= 4);
  for (s in multi.binding.value.sheet) {
    final text = SheetExport.dxfText(multi, s.header.id ?? "").unwrap();
    Expect.that(text.contains("AC1009") && text.contains("ENTITIES") && text.contains("EOF"));
  }
}

@:test function sheetSnapExtractionAndAnnotations():Void {
  final base = sheetHouse();
  final basePage = Sheets.compose(base, "f10").unwrap();
  final groundVp = basePage.viewportById("f11");
  Expect.that(groundVp != null && groundVp.transform != null);

  // 1. SheetSnap extracts wall/opening vertices & midpoints with exact model<->paper round-trip.
  final targets = SheetSnap.extract(basePage);
  final groundVerts = targets.filter(t -> t.viewId == "f11" && t.kind == "vertex");
  final groundMids = targets.filter(t -> t.viewId == "f11" && t.kind == "midpoint");
  Expect.that(groundVerts.length >= 8, 'Expected floor plan vertices, got ${groundVerts.length}');
  Expect.that(groundMids.length >= 4, 'Expected floor plan midpoints, got ${groundMids.length}');
  if (groundVp != null) {
    final sample = groundVerts[0];
    final paperRt = groundVp.modelToPaper(sample.modelX, sample.modelY);
    final modelRt = groundVp.paperToModel(sample.paperX, sample.paperY);
    Expect.that(paperRt != null && Math.abs(paperRt.x - sample.paperX) < 1e-4
      && Math.abs(paperRt.y - sample.paperY) < 1e-4);
    Expect.that(modelRt != null && Math.abs(modelRt.x - sample.modelX) < 1e-4
      && Math.abs(modelRt.y - sample.modelY) < 1e-4);
  }

  // 2. Author assoc_dim, detail, and section_cut on sheet #f10 via SheetEdit and round-trip through HXON.
  // First verify that a completely packed A3 sheet cleanly rejects detail placement when no room remains.
  Expect.that(SheetEdit.addDetailCallout(base, "f10", {
    parentViewId: "f11",
    cxModelMm: 2500.0,
    cyModelMm: 2000.0,
    radiusModelMm: 1200.0,
    magnification: 2.5
  }).isErr());
  final spaced = Sheets.move(base, "f11", 26, 12).unwrap();
  final withDim = SheetEdit.addAssocDim(spaced, "f10", {
    viewId: "f11",
    x1ModelMm: 0.0,
    y1ModelMm: 0.0,
    x2ModelMm: 5000.0,
    y2ModelMm: 0.0,
    offsetMm: 8.0
  }).unwrap();
  final withDetail = SheetEdit.addDetailCallout(withDim, "f10", {
    parentViewId: "f11",
    cxModelMm: 2500.0,
    cyModelMm: 2000.0,
    radiusModelMm: 1200.0,
    magnification: 2.5
  }).unwrap();
  final withCut = SheetEdit.addSectionCut(withDetail, "f10", {
    viewId: "f11",
    x1ModelMm: 0.0,
    y1ModelMm: 2500.0,
    x2ModelMm: 5000.0,
    y2ModelMm: 2500.0,
    lookX: 0.0,
    lookY: 1.0
  }).unwrap();

  final reloaded = Plan.load(withCut.binding.document.source).unwrap();
  final sheetDef = reloaded.binding.value.sheet.find(s -> s.header.id == "f10");
  Expect.that(sheetDef != null);
  if (sheetDef == null) return;
  Expect.that(sheetDef.assocDim.length == 1 && sheetDef.detail.length == 1 && sheetDef.sectionCut.length == 1);
  Expect.equal(sheetDef.detail[0].header.labels[0], "A");
  Expect.equal(sheetDef.sectionCut[0].header.labels[0], "A");

  final composed = Sheets.compose(reloaded, "f10").unwrap();
  Expect.equal(composed.problem(), "");
  Expect.equal(composed.views.length, basePage.views.length + 1);
  final detailId = sheetDef.detail[0].header.id ?? "";
  final detailVp = composed.viewportById(detailId);
  Expect.that(detailVp != null && detailVp.transform != null);

  // Dragging/moving the detail viewport updates its dx/dy offset cleanly.
  if (detailVp != null) {
    final moved = Sheets.move(reloaded, detailId, Math.round(detailVp.x) + 12, Math.round(detailVp.y)).unwrap();
    final movedVp = Sheets.compose(moved, "f10").unwrap().viewportById(detailId);
    Expect.that(movedVp != null && Math.abs(movedVp.x - (detailVp.x + 12.0)) < 1.5
      && Math.abs(movedVp.y - detailVp.y) < 1.5);
  }

  // 3. SVG & R12 DXF render native circles, dimension lines/text, and section cuts.
  final svg = SheetSvg.render(composed).unwrap();
  Expect.that(svg.contains("<circle ") && svg.contains("5000 mm") && svg.contains("Detail A"));
  final dxf = SheetExport.dxfText(reloaded, "f10").unwrap();
  Expect.that(dxf.contains("0\nSECTION\n") && dxf.contains("0\nCIRCLE\n") && dxf.contains("8\nDIMENSION\n")
    && dxf.contains("8\nCENTER\n") && dxf.contains("5000 mm") && dxf.contains("Detail A") && dxf.contains("0\nEOF\n"));

  // 4. Duplicating the sheet preserves all annotations with fresh unique #ids and remapped viewport references.
  final duplicated = SheetEdit.create(reloaded, "f10").unwrap();
  final copyDef = duplicated.binding.value.sheet[duplicated.binding.value.sheet.length - 1];
  Expect.equal(copyDef.assocDim.length, 1);
  Expect.equal(copyDef.detail.length, 1);
  Expect.equal(copyDef.sectionCut.length, 1);
  Expect.that(copyDef.assocDim[0].header.id != sheetDef.assocDim[0].header.id);
  Expect.that(copyDef.detail[0].header.id != detailId);
  Expect.that(copyDef.sectionCut[0].header.id != sheetDef.sectionCut[0].header.id);
  Expect.equal(copyDef.detail[0].parent, copyDef.viewport[0].header.id);
  Expect.equal(copyDef.sectionCut[0].view, copyDef.viewport[0].header.id);
  Expect.equal(copyDef.assocDim[0].header.labels[0], copyDef.viewport[0].header.id);
  final copyPage = Sheets.compose(duplicated, copyDef.header.id ?? "").unwrap();
  Expect.equal(copyPage.problem(), "");
  Expect.equal(copyPage.views.length, basePage.views.length + 1);

  // 5. Validation rejects invalid references, radii, magnification, and degenerate cuts.
  Expect.that(SheetEdit.addAssocDim(base, "f10", {
    viewId: "missing",
    x1ModelMm: 0.0,
    y1ModelMm: 0.0,
    x2ModelMm: 1000.0,
    y2ModelMm: 0.0
  }).isErr());
  Expect.that(SheetEdit.addDetailCallout(base, "f10", {
    parentViewId: "missing",
    cxModelMm: 0.0,
    cyModelMm: 0.0,
    radiusModelMm: 1000.0,
    magnification: 2.5
  }).isErr());
  Expect.that(SheetEdit.addDetailCallout(base, "f10", {
    parentViewId: "f11",
    cxModelMm: 0.0,
    cyModelMm: 0.0,
    radiusModelMm: 0.0,
    magnification: 2.5
  }).isErr());
  Expect.that(SheetEdit.addDetailCallout(base, "f10", {
    parentViewId: "f11",
    cxModelMm: 0.0,
    cyModelMm: 0.0,
    radiusModelMm: 1000.0,
    magnification: 1.0
  }).isErr());
  Expect.that(SheetEdit.addSectionCut(base, "f10", {
    viewId: "missing",
    x1ModelMm: 0.0,
    y1ModelMm: 0.0,
    x2ModelMm: 1000.0,
    y2ModelMm: 0.0
  }).isErr());
  Expect.that(SheetEdit.addSectionCut(base, "f10", {
    viewId: "f11",
    x1ModelMm: 100.0,
    y1ModelMm: 100.0,
    x2ModelMm: 100.0,
    y2ModelMm: 100.0
  }).isErr());

  // 6. clearAnnotations removes all assoc_dim, detail, and section_cut entries cleanly.
  final cleared = SheetEdit.clearAnnotations(reloaded, "f10").unwrap();
  final clearedDef = cleared.binding.value.sheet.find(s -> s.header.id == "f10");
  Expect.that(clearedDef != null && clearedDef.assocDim.length == 0 && clearedDef.detail.length == 0
    && clearedDef.sectionCut.length == 0);
  Expect.equal(Sheets.compose(cleared, "f10").unwrap().views.length, basePage.views.length);
}

@:test function nativeArcsAndCirclesOnFloorAndRoofPlans():Void {
  // Floor plan with doors and elevation markers emits native Mark.Arc & Mark.Circle.
  final house = sheetHouse();
  final floorSheet = Sheets.compose(house, "f10").unwrap();
  final groundVp = floorSheet.viewportById("f11");
  Expect.that(groundVp != null);
  var doorArcs = 0;
  var elevCircles = 0;
  if (groundVp != null) {
    for (idx in 0...groundVp.marks.length) {
      final style = groundVp.markStyles.get(idx);
      switch groundVp.marks[idx] {
        case Arc(_, _, r, _, sweepDeg, _, stroke) if (style?.styleName == "door-swing"):
          Expect.that(r > 0.0 && Math.abs(Math.abs(sweepDeg) - 90.0) < 1e-4 && Math.abs(stroke - 0.12) < 1e-6);
          doorArcs++;
        case Circle(_, _, r, _, stroke) if (style?.styleName == "elevation-marker"):
          Expect.that(r > 0.0 && style?.fill == "#ffffff" && Math.abs(stroke - 0.22) < 1e-6);
          elevCircles++;
        default:
      }
    }
  }
  Expect.that(doorArcs >= 1, 'Expected native door-swing Arc marks, got $doorArcs');
  Expect.that(elevCircles >= 1, 'Expected native elevation-marker Circle marks, got $elevCircles');

  final floorSvg = SheetSvg.render(floorSheet).unwrap();
  Expect.that(floorSvg.contains('<path d="M ') && floorSvg.contains('data-style="door-swing"'));
  Expect.that(floorSvg.contains('<circle ') && floorSvg.contains('fill="#ffffff"')
    && floorSvg.contains('data-style="elevation-marker"'));

  final floorDxf = SheetExport.dxfText(house, "f10").unwrap();
  Expect.that(floorDxf.contains("0\nARC\n") && floorDxf.contains("0\nCIRCLE\n"));

  // Decorative door swings and elevation markers do not pollute structural SheetSnap circle targets.
  final floorSnaps = SheetSnap.extract(floorSheet);
  Expect.equal(floorSnaps.count(t -> t.viewId == "f11" && t.kind == "circle"), 0);

  // Building with round roof penetration and leader note emits native Mark.Circle with fill and snaps on penetration.
  final source = 'Building "Curves" #1 {\n'
    + '  exterior = "e0"\n  partition = "e1"\n'
    + '  assembly "Envelope" #e0 { layer "Exterior" #e01 { thickness = 250mm } }\n'
    + '  assembly "Partition" #e1 { layer "Interior" #e11 { thickness = 120mm } }\n'
    + '  assembly "RoofCover" #r0 { layer "Panel" #r01 { thickness = 160mm } }\n'
    + '  level "Ground" #l0 { elevation = 0mm height = 3000mm slab = 200mm\n'
    + '    space "Hall" #s0 { use = "hall" width = 6000mm depth = 5000mm\n'
    + '      door "Entry" #d0 { face = "south" along = 1200mm width = 900mm height = 2100mm }\n'
    + '    }\n'
    + '  }\n'
    + '  roof "Main" #rf0 { level = "l0" form = "gable" ridge = "x" pitch = 30 overhang = 300mm assembly = "r0"\n'
    + '    penetration "Flue" #p0 { kind = "vent" profile = "circular" x = 3000mm y = 1400mm width = 400mm height = 600mm thickness = 5mm }\n'
    + '  }\n'
    + '  sheet "Plans" #sh0 { number = "A101" paper = "A3"\n'
    + '    viewport "Ground" #vp0 { view = "l0" scale = 50 x = 15mm y = 15mm }\n'
    + '    viewport "Roof" #vp1 { view = "roofPlan" scale = 50 x = 180mm y = 15mm }\n'
    + '  }\n'
    + '}\n';
  final loadedCurve = Plan.load(source).unwrap();
  final noteTip = materia.arch.PlanNote.NoteAnchor.pick(loadedCurve.levels[0], 1800, 1800, 1);
  final curvePlan = materia.arch.PlanNote.add(loadedCurve, "l0", "Drain", 2500, 2500, noteTip).unwrap();
  final curveSheet = Sheets.compose(curvePlan, "sh0").unwrap();
  Expect.equal(curveSheet.problem(), "");
  final vp0 = curveSheet.viewportById("vp0");
  final vp1 = curveSheet.viewportById("vp1");
  Expect.that(vp0 != null && vp1 != null);
  var noteDots = 0;
  var roofCircles = 0;
  if (vp0 != null) {
    for (idx in 0...vp0.marks.length) {
      if (vp0.marks[idx].match(Circle(_, _, _, _, _)) && vp0.markStyles.get(idx)?.styleName == "note-dot") noteDots++;
    }
  }
  if (vp1 != null) {
    for (idx in 0...vp1.marks.length) {
      final st = vp1.markStyles.get(idx);
      if (vp1.marks[idx].match(Circle(_, _, _, _, _)) && st?.styleName == "roof-penetration"
        && st?.fill == "#c89262") {
        roofCircles++;
      }
    }
  }
  Expect.equal(noteDots, 1);
  Expect.equal(roofCircles, 1);

  final curveSnaps = SheetSnap.extract(curveSheet);
  final penSnaps = curveSnaps.filter(t -> t.viewId == "vp1" && t.kind == "circle");
  Expect.equal(penSnaps.length, 1);
  Expect.that(Math.abs(penSnaps[0].radiusModel - 200.0) < 1e-3);
  Expect.equal(curveSnaps.count(t -> t.viewId == "vp0" && t.kind == "circle"), 0);
}

@:test function namedSectionCutEmitsSingleStyledLine():Void {
  final house = sheetHouse();
  Expect.equal(materia.arch.NamedSection.list(house).length, 1);
  final page = Sheets.compose(house, "f10").unwrap();
  // Sheet f10 has two floor plan viewports (ground #f11, upper #f12) plus one section viewport (#f13).
  for (vpId in ["f11", "f12"]) {
    final vp = page.viewportById(vpId);
    Expect.that(vp != null);
    if (vp == null) continue;
    var sectionCutLines = 0;
    for (idx in 0...vp.marks.length) {
      final style = vp.markStyles.get(idx);
      if (style?.styleName == "section-cut") {
        Expect.equal(style?.dashArray ?? "", "3 2");
        switch vp.marks[idx] {
          case Line(x1, y1, x2, y2, ink, stroke):
            Expect.equal(ink, Sheet.accent);
            Expect.that(Math.abs(stroke - 0.18) < 1e-6);
            final len = Math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1));
            Expect.that(len > 20.0, 'Expected full-span section-cut line, got length $len mm');
            sectionCutLines++;
          default:
            Expect.that(false, "Expected Mark.Line for section-cut");
        }
      }
    }
    Expect.equal(sectionCutLines, 1);
  }

  // SVG emits exactly one styled dashed line per floor plan viewport (not dozens of tiny segments).
  final svg = SheetSvg.render(page).unwrap();
  final svgCutMatches = svg.split('stroke-dasharray="3 2" data-style="section-cut"').length - 1;
  Expect.equal(svgCutMatches, 2);

  // R12 DXF emits one LINE on layer CENTER (with CENTER linetype) per floor plan viewport and parses cleanly.
  final dxf = SheetExport.dxfText(house, "f10").unwrap();
  Expect.that(dxf.contains("0\nLAYER\n2\nCENTER\n70\n0\n62\n4\n6\nCENTER\n"));
  final doc = materia.drawing.dxf.DxfReader.tryRead(dxf).unwrap();
  Expect.equal(doc.warnings.length, 0);
  final centerLines = doc.curves.filter(c -> c.layer == "CENTER" && c.entity.startsWith("LINE:"));
  Expect.equal(centerLines.length, 2);
  for (curve in centerLines) {
    Expect.that(curve.segment.length() > 20.0,
      'Expected full-span DXF CENTER line, got ${curve.segment.length()} mm');
  }
}
