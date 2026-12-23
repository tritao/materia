import archkit.MaterialSchedules;
import archkit.Plan;
import archkit.SheetEdit;
import archkit.Sheets;
import drawingkit.SheetSvg;
import drawingkit.Table;
import std.test.Expect;

@:test function tableFragments():Void {
  final rows = [["A", "1"], ["B", "2"], ["C", "3"], ["Fourth row is long", "4"]];
  final pages = Table.layout("Table", ["Item", "Qty"], rows, ["Total", "10"], 30).unwrap();
  Expect.equal(pages.length, 3);
  Expect.equal(pages[0].width, pages[2].width);
  final labels = [for (page in pages) {
    final text:Array<String> = [];
    for (mark in page.marks) switch mark {
      case Label(_, _, value, _, _): text.push(value);
      default:
    }
    text.join("|");
  }];
  Expect.that(labels[0].contains("Item|Qty|A|1|B|2") && labels[1].contains("Item|Qty|C|3"));
  Expect.that(labels[2].contains("Item|Qty|Fourth row is long|4|Total|10"));
  Expect.that(Table.layout("Broken", ["Item"], rows).isErr());
  Expect.that(Table.layout("Small", ["Item", "Qty"], rows, null, 12).isErr());
}

@:test function liveScheduleOnPaper():Void {
  final plan = Plan.load(Embed.text("../../examples/materials.hxd")).unwrap();
  final page = Sheets.compose(plan, "f6a").unwrap();
  Expect.equal(page.problem(), "");
  Expect.that(page.pick(225, 26) == page.views[1]);
  final svg = SheetSvg.render(page).unwrap();
  Expect.that(svg.contains("Roof materials") && svg.contains("Softwood") && svg.contains("1286.065"));
  Expect.that(svg.contains("Roof plan (m²)") && svg.contains("Roof face (m²)") && !svg.contains(">1:1</text>"));
  Expect.that(!svg.contains(">Elements</text>"));
  final updated = archkit.MaterialLibrary.save(plan, "f7", "Fir & ash", "#af7D40", 500).unwrap();
  final rendered = SheetSvg.render(Sheets.compose(updated, "f6a").unwrap()).unwrap();
  Expect.that(rendered.contains("Fir &amp; ash") && !rendered.contains("1286.065"));
  final renamed = MaterialSchedules.update(plan, "f2a", "Roof finishes",
    new bimkit.core.QuantityQuery(category: Roofs)).unwrap();
  Expect.that(SheetSvg.render(Sheets.compose(renamed, "f6a").unwrap()).unwrap().contains("Roof finishes"));
  Expect.that(MaterialSchedules.remove(plan, "f2a").isErr());
  Expect.that(SheetEdit.rescale(plan, "f6c", 50).isErr());
  final moved = Sheets.move(plan, "f6c", 20, 24).unwrap();
  Expect.that(SheetSvg.render(Sheets.compose(moved, "f6a").unwrap()).isErr());
  final bare = SheetEdit.remove(plan, "f6c").unwrap();
  Expect.that(MaterialSchedules.remove(bare, "f2a").isOk());
  final placed = SheetEdit.place(bare, "f6a", "f2a", 50).unwrap();
  final reopened = Plan.load(placed.binding.document.source).unwrap();
  final copy = SheetEdit.create(reopened, "f6a").unwrap();
  final pages = copy.binding.value.sheet;
  final duplicate = Sheets.compose(copy, pages[pages.length - 1].header.id ?? "").unwrap();
  Expect.equal(duplicate.problem(), "");
  Expect.that(duplicate.views[duplicate.views.length - 1].id != placed.binding.value.sheet[1].viewport[3].header.id);
  Expect.that(SheetSvg.render(duplicate).unwrap().contains("Softwood"));
}
