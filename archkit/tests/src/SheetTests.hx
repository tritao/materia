import archkit.Plan;
import archkit.Sheets;
import drawingkit.Sheet;
import drawingkit.SheetSvg;
import std.test.Expect;

function sheetHouse():Plan return Plan.load(Embed.text("../../examples/house.hxd")).unwrap();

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
