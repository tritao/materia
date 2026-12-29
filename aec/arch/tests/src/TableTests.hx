import materia.arch.Plan;
import materia.arch.Schedules;
import materia.arch.SheetEdit;
import materia.arch.Sheets;
import materia.drawing.Sheet.SheetDetails;
import materia.drawing.SheetSvg;
import materia.drawing.Table;
import std.test.Expect;

@:test function tableFragments():Void {
  final rows = [["A", "1"], ["B", "2"], ["C", "3"], ["Fourth row is long", "4"]];
  final pages = Table.layout("Table", ["Item", "Qty"], rows, ["Total", "10"], 30).unwrap();
  Expect.equal(pages.length, 3);
  Expect.equal(pages[0].width, pages[2].width);
  final labels = [for (page in pages) {
    final text:Array<String> = [];
    for (mark in page.marks) {
      if (mark is Label(_, _, value, _, _)) {
        text.push(value);
      }
    }
    text.join("|");
  }];
  Expect.that(labels[0].contains("Item|Qty|A|1|B|2") && labels[1].contains("Item|Qty|C|3"));
  Expect.that(labels[2].contains("Item|Qty|Fourth row is long|4|Total|10"));
  Expect.that(Table.layout("Broken", ["Item"], rows).isErr());
  Expect.that(Table.layout("Small", ["Item", "Qty"], rows, null, 12).isErr());
}

@:test function liveScheduleOnPaper():Void {
  final plan = Plan.load(Embed.text("../../examples/materials.hxon")).unwrap();
  final page = Sheets.compose(plan, "f6a").unwrap();
  Expect.equal(page.problem(), "");
  Expect.that(page.pick(225, 26) == page.views[1]);
  final svg = SheetSvg.render(page).unwrap();
  Expect.that(svg.contains("Roof materials") && svg.contains("Softwood") && svg.contains("1286.065"));
  Expect.that(svg.contains("Roof plan (m²)") && svg.contains("Roof face (m²)") && !svg.contains(">1:1</text>"));
  Expect.that(!svg.contains(">Elements</text>"));
  final updated = materia.arch.MaterialLibrary.save(plan, "f7", "Fir & ash", "#af7D40", 500).unwrap();
  final rendered = SheetSvg.render(Sheets.compose(updated, "f6a").unwrap()).unwrap();
  Expect.that(rendered.contains("Fir &amp; ash") && !rendered.contains("1286.065"));
  final renamed = Schedules.update(plan, "f2a", "Roof finishes",
    materia.bim.core.QuantityQuery(category: Roofs)).unwrap();
  Expect.that(SheetSvg.render(Sheets.compose(renamed, "f6a").unwrap()).unwrap().contains("Roof finishes"));
  Expect.that(Schedules.remove(plan, "f2a").isErr());
  Expect.that(SheetEdit.rescale(plan, "f6c", 50).isErr());
  final moved = Sheets.move(plan, "f6c", 20, 24).unwrap();
  Expect.that(SheetSvg.render(Sheets.compose(moved, "f6a").unwrap()).isErr());
  final bare = SheetEdit.remove(plan, "f6c").unwrap();
  Expect.that(Schedules.remove(bare, "f2a").isOk());
  final placed = SheetEdit.place(bare, "f6a", "f2a", 50).unwrap();
  final reopened = Plan.load(placed.binding.document.source).unwrap();
  final copy = SheetEdit.create(reopened, "f6a").unwrap();
  final pages = copy.binding.value.sheet;
  final duplicate = Sheets.compose(copy, pages[pages.length - 1].header.id ?? "").unwrap();
  Expect.equal(duplicate.problem(), "");
  Expect.that(duplicate.views[duplicate.views.length - 1].id != placed.binding.value.sheet[1].viewport[3].header.id);
  Expect.that(SheetSvg.render(duplicate).unwrap().contains("Softwood"));
}

@:test function drawingRegister():Void {
  final base = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  final added = SheetEdit.create(base).unwrap();
  final id = added.binding.value.sheet[2].header.id ?? "";
  final cover = SheetEdit.update(added, id, "A000", "Drawing index", "A3", false).unwrap();
  final placed = SheetEdit.place(cover, id, Sheets.registerView, 50).unwrap();
  final v = placed.binding.value.sheet[2].viewport[0];
  final key = v.header.id ?? "";
  Expect.equal(v.scale, 1);
  Expect.that(SheetEdit.rescale(placed, key, 20).isErr());
  final moved = Sheets.move(placed, key, 20, 36).unwrap();
  final initial = Sheets.compose(moved, id).unwrap();
  final labels:Array<String> = [];
  for (mark in initial.views[0].marks) {
    if (mark is Label(_, _, value, _, _)) labels.push(value);
  }
  Expect.that(labels.contains("A101") && labels.indexOf("A101") < labels.indexOf("A201"));
  Expect.that(labels.indexOf("A201") < labels.indexOf("A000") && !labels.contains("1:1"));
  final changed = SheetEdit.update(moved, "f10", "A105", "Plans & notes", "A3", false,
    SheetDetails("JS", "", "For review")).unwrap();
  final first = SheetEdit.revise(changed, "f10", "P01", "2026-12-10", "First").unwrap();
  final second = SheetEdit.revise(first, "f10", "P02", "2026-12-23", "Second").unwrap();
  final saved = Plan.load(second.binding.document.source).unwrap();
  final page = Sheets.compose(saved, id).unwrap();
  Expect.that(page.views[0].x == 20);
  Expect.that(page.views[0].y == 36);
  final svg = SheetSvg.render(page).unwrap();
  Expect.that(svg.contains("A105") && svg.contains("Plans &amp; notes") && svg.contains("For review"));
  Expect.that(svg.contains("P02") && svg.contains("2026-12-23") && !svg.contains("P01") && !svg.contains("A101"));
  final removed = SheetEdit.remove(saved, "f20").unwrap();
  Expect.that(!SheetSvg.render(Sheets.compose(removed, id).unwrap()).unwrap().contains("A201"));
}
