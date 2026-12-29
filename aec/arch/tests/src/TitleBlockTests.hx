import materia.arch.Plan;
import materia.arch.SheetEdit;
import materia.arch.Sheets;
import materia.drawing.Sheet.SheetDetails;
import materia.drawing.SheetSvg;
import std.test.Expect;

@:test function titleBlock():Void {
  final house = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  final before = Sheets.compose(house, "f10").unwrap();
  final details = SheetDetails('M "J"', "AB", "Design & review");
  final changed = SheetEdit.update(house, "f10", "A102", "Plans", "A3", false, details).unwrap();
  final saved = Plan.load(changed.binding.document.source).unwrap();
  final page = Sheets.compose(saved, "f10").unwrap();
  Expect.equal(before.views[0].height, page.views[0].height);
  Expect.equal(page.problem(), "");
  final svg = SheetSvg.render(page).unwrap();
  Expect.that(svg.contains("Design &amp; review") && svg.contains(">AB</text>") && svg.contains(">A102</text>"));
  Expect.equal(saved.binding.value.sheet[0].drawnBy, details.drawnBy);
  final copy = SheetEdit.create(saved, "f10").unwrap();
  Expect.equal(copy.binding.value.sheet[2].status, details.status);
  final removed = SheetEdit.update(saved, "f10", "A102", "Plans", "A3", false, SheetDetails()).unwrap();
  Expect.that(!SheetSvg.render(Sheets.compose(removed, "f10").unwrap()).unwrap().contains("DRAWN BY"));
  Expect.equal(house.binding.value.sheet[0].status, "");
}

@:test function sheetRevisions():Void {
  final house = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  final first = SheetEdit.revise(house, "f10", "P01", "2024-02-29", "Initial issue").unwrap();
  Expect.that(SheetEdit.revise(first, "f10", " p01 ", "2024-03-01", "Another").isErr());
  Expect.that(SheetEdit.revise(first, "f10", "P02", "2024-02-28", "Earlier").isErr());
  Expect.that(SheetEdit.revise(first, "f10", "P02", "2025-02-29", "Invalid leap day").isErr());
  Expect.that(SheetEdit.revise(first, "f10", "P02", "2024-03-01", " ").isErr());
  Expect.that(SheetEdit.revise(first, "10", "A", "2024-03-01", "Wrong target").isErr());
  final second = SheetEdit.revise(first, "f10", "P02", "2024-03-01", 'Door "A" & sill').unwrap();
  final other = SheetEdit.revise(second, "f20", "P01", "2024-02-29", "Elevations").unwrap();
  final saved = Plan.load(other.binding.document.source).unwrap();
  final log = saved.binding.value.sheet[0].revision;
  Expect.equal(log.length, 2);
  Expect.equal(log[0].description, "Initial issue");
  Expect.equal(log[1].description, 'Door "A" & sill');
  final page = Sheets.compose(saved, "f10").unwrap();
  final svg = SheetSvg.render(page).unwrap();
  Expect.that(svg.contains("REV P02") && svg.contains("2024-03-01") && svg.contains("&amp; sill")
    && !svg.contains("REV P01"));
  Expect.that(!svg.contains("Elevations"));
  final cloned = SheetEdit.create(saved, "f10").unwrap();
  Expect.equal(cloned.binding.value.sheet[2].revision.length, 0);
  Expect.equal(cloned.binding.value.sheet[0].revision.length, 2);
  Expect.equal(first.binding.value.sheet[0].revision.length, 1);
}

@:test function narrowRevisionBlock():Void {
  final house = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  final sheet = SheetEdit.create(house).unwrap();
  final id = sheet.binding.value.sheet[2].header.id ?? "";
  final small = SheetEdit.update(sheet, id, "D4", "Details", "A4", true,
    SheetDetails("JS", "AM", "For review")).unwrap();
  final text = "Updated entrance and window details";
  final issue = SheetEdit.revise(small, id, "R1", "2026-03-07", text).unwrap();
  final page = Sheets.compose(issue, id).unwrap();
  final lines:Array<String> = [];
  for (m in page.marks) {
    if (m is Label(_, _, value, size, _)) {
      if (text.contains(value)) {
        Expect.that(size >= 2.5);
        lines.push(value);
      }
    }
  }
  Expect.equal(lines.length, 2);
  Expect.equal(lines.join(" "), text);
}
