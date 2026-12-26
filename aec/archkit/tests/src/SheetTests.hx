import archkit.Plan;
import archkit.Sheets;
import drawingkit.Sheet;
import drawingkit.Sheet.SheetDetails;
import drawingkit.SheetSvg;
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
    final portrait = new Sheet("1", "Project", "Plan", "01", size, true);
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
  ])
    Expect.that(Plan.load(bad).isErr());
  Expect.that(archkit.NamedSection.remove(plan, "f1").isErr());
  Expect.that(archkit.NamedElevation.remove(plan, "f2").isErr());
  final edited = plan.setLength("a1", "width", 6500).unwrap();
  final changed = Sheets.compose(edited, "f10").unwrap();
  Expect.equal(changed.views[0].width, Sheets.compose(plan, "f10").unwrap().views[0].width + 10);
  Expect.that(SheetSvg.render(changed).unwrap().contains("32.5 m²"));
}

@:test function sheetAuthoring():Void {
  final base = sheetHouse();
  final added = archkit.SheetEdit.create(base).unwrap();
  final id = added.binding.value.sheet[2].header.id ?? "";
  final named = archkit.SheetEdit.update(added, id, "P07", 'Entry "detail"', "A4", true).unwrap();
  Expect.that(archkit.SheetEdit.update(named, id, "A101", "Duplicate", "A3", false).isErr());
  Expect.that(archkit.SheetEdit.place(named, id, "10", 50).isErr());
  final placed = archkit.SheetEdit.place(named, id, "10", 100).unwrap();
  final more = archkit.SheetEdit.place(placed, id, "f2", 100).unwrap();
  final page = Sheets.compose(more, id).unwrap();
  Expect.equal(page.problem(), "");
  Expect.equal(page.width, 210);
  final viewport = page.views[1];
  Expect.equal(page.align(viewport, 14, viewport.y, 3).x, 12);
  final smaller = archkit.SheetEdit.rescale(more, viewport.id, 200).unwrap();
  final copy = archkit.SheetEdit.create(smaller, id).unwrap();
  final cloned = copy.binding.value.sheet[3];
  Expect.that(cloned.portrait && cloned.paper == "A4" && cloned.viewport[1].scale == 200);
  Expect.that(cloned.viewport[1].header.id != viewport.id && cloned.viewport[1].view == "f2");
  final removed = archkit.SheetEdit.remove(copy, viewport.id).unwrap();
  Expect.equal(Sheets.compose(removed, id).unwrap().views.length, 1);
  Expect.equal(archkit.SheetEdit.remove(removed, id).unwrap().binding.value.sheet.length, 3);
  Expect.that(archkit.SheetEdit.remove(base, "10").isErr());
  Expect.equal(base.binding.value.sheet.length, 2);
}

@:test function sheetFormulaAndSourceSafety():Void {
  final original = sheetHouse().binding.document.source
    .replace('number = "A101"', 'number = "A101" // keep this comment')
    .replace("x = 26mm", "x = 20mm + 6mm")
    .replace("scale = 50", "scale = 25 + 25");
  final base = Plan.load(original).unwrap();
  final revised = archkit.SheetEdit.update(base, "f10", "D-1", "Café", "A2", true).unwrap();
  Expect.that(revised.binding.document.source.contains('// keep this comment'));
  Expect.that(archkit.SheetEdit.rescale(revised, "f11", 100).isErr());
  Expect.that(archkit.SheetEdit.rescale(revised, "f12", 0).isErr());
  final next = archkit.SheetEdit.create(revised, "f10").unwrap();
  Expect.equal(next.binding.document.source.split("x = 20mm + 6mm").length,
    original.split("x = 20mm + 6mm").length + 1);
  Expect.that(next.binding.document.source.contains('scale = 25 + 25'));
  Expect.equal(base.binding.document.source, original);
  final page = Sheets.compose(base, "f10").unwrap();
  Expect.equal(page.align(page.views[0], 24, 22, 0).x, 24);
  Expect.that(archkit.SheetEdit.place(base, "f10", "f20", 50).isErr());
}

@:test function dimensionChains():Void {
  final base = sheetHouse();
  final enabled = archkit.SheetEdit.dimensions(base, "f11", true).unwrap();
  final page = Sheets.compose(enabled, "f10").unwrap();
  final svg = SheetSvg.render(page).unwrap();
  Expect.that(svg.contains("rotate(-90)") && svg.contains(">900</text>") && svg.contains(">10300</text>"));
  final resized = enabled.setLength("d1", "width", 850).unwrap();
  Expect.that(SheetSvg.render(Sheets.compose(resized, "f10").unwrap()).unwrap().contains(">850</text>"));
  final copied = archkit.SheetEdit.create(enabled, "f10").unwrap();
  Expect.that(copied.binding.value.sheet[2].viewport[0].dimensions);
  final off = archkit.SheetEdit.dimensions(enabled, "f11", false).unwrap();
  Expect.equal(SheetSvg.render(Sheets.compose(off, "f10").unwrap()).unwrap(),
    SheetSvg.render(Sheets.compose(base, "f10").unwrap()).unwrap());
  Expect.that(archkit.SheetEdit.dimensions(base, "f13", true).isErr());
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
      for (o in page.views) if (o != v) Expect.that(v.x + v.width <= o.x || o.x + o.width <= v.x
        || v.y + v.height <= o.y || o.y + o.height <= v.y);
    }
  }
}

function tower(storeys:Int, width:Int, depth:Int):Plan {
  var source = 'Building "Tower" #1 {\n  exterior = "e0"\n  partition = "e1"\n'
    + '  assembly "Envelope" #e0 { layer "Exterior" #e01 { thickness = 300mm } }\n'
    + '  assembly "Partition" #e1 { layer "Interior" #e11 { thickness = 120mm } }\n';
  for (i in 0...storeys) source += '  level "Floor $i" #f$i { elevation = ${i * 3}m height = 3m slab = 200mm\n'
    + '    space "Room" #b$i { use = "room" width = ${width}m depth = ${depth}m }\n  }\n';
  return Plan.load(source + "}").unwrap();
}

@:test function drawingSet():Void {
  final base = Plan.load(Embed.text("../../examples/stack.hxon")).unwrap();
  final plan = archkit.DrawingSet.create(base).unwrap();
  Expect.equal(base.binding.value.sheet.length, 0);
  final elevations = archkit.NamedElevation.list(plan);
  Expect.equal(elevations.length, 4);
  for (side in [bimkit.core.Boundary.Face.South, North, East, West])
    Expect.equal(elevations.filter(e -> e.side == side && e.name == archkit.NamedElevation.title(side)).length, 1);
  final sections = archkit.NamedSection.list(plan);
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
  Expect.equal(archkit.DrawingSet.create(base).unwrap().binding.document.source, source);
  expectPrintable(Plan.load(source).unwrap());
  Expect.that(archkit.DrawingSet.create(plan).isErr());
}

@:test function drawingSetAcrossSheets():Void {
  for (size in [[5, 10, 8], [3, 30, 12], [4, 12, 30], [2, 70, 40], [2, 130, 90], [1, 2, 2]]) {
    final plan = archkit.DrawingSet.create(tower(size[0], size[1], size[2])).unwrap();
    expectPrintable(plan);
    final placed = [for (s in plan.binding.value.sheet) for (v in s.viewport) v.view];
    Expect.equal(placed.length, size[0] + 5);
    for (i in 0...size[0]) Expect.equal(placed[i], "f" + i);
  }
  final tall = archkit.DrawingSet.create(tower(5, 10, 8)).unwrap().binding.value.sheet;
  Expect.equal([for (s in tall) s.number].join(" "), "A101 A102 A103 A201 A202");
  Expect.equal(tall[1].header.labels[0], "Floor plans (2)");
}

@:test function drawingSetKeepsExistingWork():Void {
  // Only the west elevation is missing from the sheets of the house.
  final house = sheetHouse();
  final rest = archkit.DrawingSet.create(house).unwrap();
  final sheets = rest.binding.value.sheet;
  Expect.equal(sheets.length, 3);
  Expect.that(sheets[2].number == "A202" && sheets[2].header.labels[0] == "Elevations");
  Expect.equal([for (v in sheets[2].viewport) v.header.labels[0]].join("|"), "West elevation");
  Expect.equal(archkit.NamedElevation.list(rest).length, 4);
  Expect.equal(archkit.NamedSection.list(rest).length, 1);
  expectPrintable(rest);

  // A name used for another side does not block the standard one.
  final base = tower(2, 10, 8);
  final named = archkit.NamedElevation.save(base, null, "North", South).unwrap();
  final views = archkit.NamedElevation.list(archkit.DrawingSet.create(named).unwrap());
  Expect.that(views.length == 4 && views.exists(e -> e.name == "North 2" && e.side == North));

  // An untouched blank sheet is replaced. A renamed one stays, with its number.
  final blank = archkit.SheetEdit.create(base).unwrap();
  final replaced = archkit.DrawingSet.create(blank).unwrap().binding.value.sheet;
  Expect.equal([for (s in replaced) s.number].join(" "), "A101 A201");
  Expect.that(!replaced.exists(s -> s.header.id == blank.binding.value.sheet[0].header.id));
  final cover = archkit.SheetEdit.update(blank, blank.binding.value.sheet[0].header.id ?? "", "A101", "Cover", "A3",
    false).unwrap();
  final kept = archkit.DrawingSet.create(cover).unwrap().binding.value.sheet;
  Expect.equal([for (s in kept) s.number + " " + s.header.labels[0]].join("|"),
    "A101 Cover|A102 Floor plans|A201 Elevations & section");
}

@:test function drawingSetNeedsRooms():Void {
  final empty = Plan.load(Embed.text("../../examples/empty.hxon")).unwrap();
  final reason = switch archkit.DrawingSet.create(empty) {
    case Ok(_): "";
    case Err(text): text;
  };
  Expect.equal(reason, "Draw at least one room before creating a drawing set");
}

@:test function drawingSetSectionAvoidsWalls():Void {
  // Two rooms, one behind the other: their shared wall runs along the middle of the building.
  final source = tower(1, 10, 4).binding.document.source
    .replace("depth = 4m }", 'depth = 4m }\n    space "Back" #bb { use = "room" y = 4m width = 10m depth = 4m }');
  final cut = archkit.NamedSection.list(archkit.DrawingSet.create(Plan.load(source).unwrap()).unwrap())[0];
  Expect.that(cut.alongX && cut.offset != 4000 && (cut.offset - 4000).abs() <= 200);
}

@:test function exportReview():Void {
  final plan = sheetHouse();
  final touched = Sheets.move(plan, "f12", 26, 40).unwrap();
  final outside = Sheets.move(touched, "f21", 1, 1).unwrap();
  final report = archkit.SheetExport.review(outside, null);
  Expect.equal(report.errors.length, 2);
  Expect.that(report.errors[0].contains("A101") && report.errors[0].contains("Ground floor")
    && report.errors[0].contains("Upper floor") && report.errors[0].contains("overlap"));
  Expect.that(report.errors[1].contains("A201") && report.errors[1].contains("South - Street")
    && report.errors[1].contains("drawing area"));
  Expect.that(report.write("invalid").isErr());
  final single = archkit.SheetExport.review(touched, "f20");
  Expect.equal(single.pages.length, 1);
  Expect.equal(single.errors.length, 0);
  Expect.equal(single.warnings.length, 1);
  Expect.that(single.warnings[0].contains("A201") && single.warnings[0].contains("revision"));
  Expect.that(archkit.SheetExport.review(plan, "missing").errors.length == 1);
}

@:test function issueDetails():Void {
  final plan = archkit.SheetEdit.create(sheetHouse()).unwrap();
  final id = plan.binding.value.sheet[2].header.id ?? "";
  final blank = archkit.SheetExport.review(plan, id);
  Expect.equal(blank.errors.length, 0);
  Expect.that(blank.warnings.join(" ").contains("No views") && blank.warnings.join(" ").contains("title"));
  final updated = archkit.SheetEdit.update(plan, id, "A000", "Index", "A3", false,
    new SheetDetails("JS", "AM", "Draft")).unwrap();
  final revised = archkit.SheetEdit.revise(updated, id, "P01", "2026-12-23", "Review").unwrap();
  final ready = archkit.SheetEdit.place(revised, id, Sheets.registerView, 1).unwrap();
  final review = archkit.SheetExport.review(ready, id);
  Expect.equal(review.errors.length, 0);
  Expect.equal(review.warnings.length, 0);
}

@:test function batchSelection():Void {
  final plan = sheetHouse();
  final first = archkit.SheetEdit.revise(plan, "f10", "P01", "2026-12-10", "First").unwrap();
  final latest = archkit.SheetEdit.revise(first, "f10", "P02", "2026-12-23", "Review").unwrap();
  final batch = archkit.SheetExport.review(latest, null, ["f20", "f10", "f20"]);
  Expect.that(batch.batch && !batch.all);
  Expect.equal(batch.errors.length, 0);
  Expect.equal(batch.pages.length, 2);
  Expect.equal(batch.pages[0].id, "f10");
  Expect.equal(batch.names[0], "A101 - Floor plans and section - P02");
  Expect.equal(batch.names[1], "A201 - Exterior elevations");
  Expect.that(batch.write("bad.pdf").isErr());
  final moved = Sheets.move(latest, "f12", 26, 40).unwrap();
  final valid = archkit.SheetExport.review(moved, null, ["f20"]);
  Expect.equal(valid.pages.length, 1);
  Expect.equal(valid.errors.length, 0);
  Expect.equal(valid.warnings.length, 1);
  Expect.that(archkit.SheetExport.review(moved, null, ["f10", "f20"]).errors.length > 0);
  Expect.that(archkit.SheetExport.review(plan, null, []).errors.length > 0);
  Expect.that(archkit.SheetExport.review(plan, null, ["f10", "missing"]).errors.length > 0);
}
