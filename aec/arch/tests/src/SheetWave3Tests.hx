import materia.arch.Authoring;
import materia.arch.CabinetEdit;
import materia.arch.Plan;
import materia.arch.SheetEdit;
import materia.arch.SheetExport;
import materia.arch.Sheets;
import materia.drawing.Sheet.Viewport;
import materia.drawing.Sheet;
import materia.drawing.SheetSvg;
import std.test.Expect;

function house():Plan return Plan.load(Embed.text("../../examples/house.hxon")).unwrap();

function sheet(plan:Plan):materia.arch.BuildingSheetInput.SheetInput
  return plan.binding.value.sheet.find(s -> s.header.id == "f10") ?? throw "Missing sheet";

function reload(plan:Plan):Plan return Plan.load(plan.binding.document.source).unwrap();

function page(plan:Plan):Sheet return Sheets.compose(plan, "f10").unwrap();

function view(page:Sheet, id:String = "f11"):Viewport return page.viewportById(id) ?? throw "Missing viewport";

function near(a:Float, b:Float):Bool return Math.abs(a - b) < 0.02;

function balloon(plan:Plan, item:String = ""):Plan
  return SheetEdit.addBalloon(plan, "f10", {
    viewId: "f11",
    txModelMm: 1250.0,
    tyModelMm: 0.0,
    lxModelMm: 2000.0,
    lyModelMm: -900.0,
    item: item
  }).unwrap();

/** Paper centres of the balloons drawn with a viewport, by their text. */
function heads(page:Sheet, viewId:String = "f11"):Map<String, {x:Float, y:Float}> {
  final vp = view(page, viewId);
  final result:Map<String, {x:Float, y:Float}> = [];
  for (i in 0...vp.marks.length) {
    if (vp.markStyles.get(i)?.styleName != "balloon") continue;
    if (vp.marks[i] is Label(x, y, text, _, _)) result.set(text, {x: vp.x + x, y: vp.y + y});
  }
  return result;
}

function headOf(page:Sheet, item:String):{x:Float, y:Float} return heads(page).get(item)
  ?? throw 'No balloon $item';

@:test function sheetWave3BalloonFollowsItsView():Void {
  final base = house();
  final plan = reload(balloon(base, "D1"));
  final authored = sheet(plan).sheetBalloon;
  Expect.equal(authored.length, 1);
  Expect.equal(authored[0].item, "D1");
  Expect.equal(authored[0].view, "f11");

  final composed = page(plan);
  final expected = view(composed).modelToPaper(2000.0, -900.0) ?? throw "No scale";
  final head = headOf(composed, "D1");
  Expect.that(near(head.x, expected.x) && near(head.y, expected.y));
  // Page marks are painted under the filled rooms, so none of the balloon may stay there.
  Expect.equal(composed.marks.length, page(base).marks.length);

  final moved = headOf(page(Sheets.move(plan, "f11", 36, 45).unwrap()), "D1");
  Expect.that(near(moved.x, head.x + 10.0) && near(moved.y, head.y + 5.0));
  final rescaled = page(SheetEdit.rescale(plan, "f11", 100).unwrap());
  final halved = view(rescaled).modelToPaper(2000.0, -900.0) ?? throw "No scale";
  Expect.that(near(headOf(rescaled, "D1").x, halved.x) && near(headOf(rescaled, "D1").y, halved.y));
}

@:test function sheetWave3BalloonExports():Void {
  final base = house();
  final plan = balloon(base, "K77");
  final svg = SheetSvg.render(page(plan)).unwrap();
  Expect.that(svg.contains(">K77<") && !SheetSvg.render(page(base)).unwrap().contains(">K77<"));
  final dxf = SheetExport.dxfText(plan, "f10").unwrap();
  final plain = SheetExport.dxfText(base, "f10").unwrap();
  Expect.that(dxf.contains("\nK77\n") && !plain.contains("\nK77\n"));
  Expect.equal(dxf.split("0\nCIRCLE\n").length, plain.split("0\nCIRCLE\n").length + 1);
}

@:test function sheetWave3BalloonNumbersAndRefusals():Void {
  final base = house();
  final two = balloon(balloon(base));
  Expect.equal([for (b in sheet(two).sheetBalloon) b.item].join(","), "1,2");
  function add(viewId:String, tx:Float, item:String):Result<Plan, String>
    return SheetEdit.addBalloon(base, "f10",
      {viewId: viewId, txModelMm: tx, tyModelMm: 0.0, lxModelMm: 0.0, lyModelMm: 0.0, item: item});
  Expect.that(add("missing", 0.0, "X").isErr() && add("f11", Math.NaN, "X").isErr() && add("f11", 0.0, "a\nb").isErr());
  Expect.that(SheetEdit.addBalloon(base, "f11",
    {viewId: "f11", txModelMm: 0.0, tyModelMm: 0.0, lxModelMm: 0.0, lyModelMm: 0.0}).isErr());
}

@:test function sheetWave3AutoTagsOpenings():Void {
  final base = house();
  final plan = reload(SheetEdit.autoBalloonOpeningsAndCabinets(base, "f10", "f11").unwrap());
  final items = [for (b in sheet(plan).sheetBalloon) b.item];
  std.Comparison.sort(items);
  Expect.equal(items.join(","), "D1,W1,W2");

  // The front door is 800 mm along the south wall of a room at the origin, and 900 mm wide.
  final door = sheet(plan).sheetBalloon.find(b -> b.item == "D1") ?? throw "No door balloon";
  Expect.that(near(door.tx.amount, 1250.0) && near(door.ty.amount, 0.0));

  final composed = page(plan);
  final placed = heads(composed).valueArray();
  Expect.equal(placed.length, 3);
  for (i in 0...placed.length) {
    final p = placed[i];
    Expect.that(p.x > 9.0 && p.x < composed.width - 9.0 && p.y > 9.0 && p.y < composed.height - 30.0);
    for (other in composed.views) Expect.that(other.id == "f11" || !other.contains(p.x, p.y));
    for (j in i + 1...placed.length) {
      final dx = p.x - placed[j].x;
      final dy = p.y - placed[j].y;
      Expect.that(Math.sqrt(dx * dx + dy * dy) >= 7.2, "Balloons overlap");
    }
  }

  // Tagging again adds nothing, and a removed tag alone comes back.
  Expect.that(SheetEdit.autoBalloonOpeningsAndCabinets(plan, "f10", "f11").unwrap() == plan);
  final fewer = SheetEdit.removeAnnotation(plan, "f10", door.header.id ?? "").unwrap();
  final again = SheetEdit.autoBalloonOpeningsAndCabinets(fewer, "f10", "f11").unwrap();
  Expect.equal(sheet(again).sheetBalloon.length, 3);
  final back = headOf(page(again), "D1");
  for (item in ["W1", "W2"]) {
    final p = headOf(page(again), item);
    Expect.that(Math.abs(p.x - back.x) >= 7.2 || Math.abs(p.y - back.y) >= 7.2, 'D1 covers $item');
  }
  // A section has no storey to tag.
  Expect.that(SheetEdit.autoBalloonOpeningsAndCabinets(base, "f10", "f13").isErr());
}

@:test function sheetWave3AutoTagsCabinets():Void {
  final base = house();
  final walled = Authoring.wall(base, "10", {x: 7000, y: 1500, ex: 9500, ey: 1500}, "e1").unwrap();
  final wall = walled.levels[0].walls.find(w -> w.independent()) ?? throw "No standalone wall";
  final plan = SheetEdit.autoBalloonOpeningsAndCabinets(CabinetEdit.place(walled, wall.id, 2, "positive").unwrap(),
    "f10", "f11").unwrap();
  final run = sheet(plan).sheetBalloon.find(b -> b.item == "K1") ?? throw "No cabinet balloon";
  Expect.that(run.tx.amount > 7000.0 && run.tx.amount < 9500.0 && run.ty.amount > 1500.0 && run.ty.amount < 2200.0);
}

/** One annotation of each kind, on the ground floor plan. */
function annotated():Plan {
  var plan = Sheets.move(house(), "f11", 26, 12).unwrap();
  plan = SheetEdit.addAssocDim(plan, "f10",
    {viewId: "f11", x1ModelMm: 0.0, y1ModelMm: 0.0, x2ModelMm: 5000.0, y2ModelMm: 0.0, offsetMm: 8.0}).unwrap();
  plan = SheetEdit.addDetailCallout(plan, "f10", {parentViewId: "f11", cxModelMm: 2500.0, cyModelMm: 2000.0}).unwrap();
  plan = SheetEdit.addSectionCut(plan, "f10",
    {viewId: "f11", x1ModelMm: 0.0, y1ModelMm: 2500.0, x2ModelMm: 5000.0, y2ModelMm: 2500.0}).unwrap();
  return balloon(plan, "D1");
}

@:test function sheetWave3AnnotationsLieOverRoomFills():Void {
  final base = Sheets.move(house(), "f11", 26, 12).unwrap();
  final composed = page(annotated());
  final floor = view(composed);
  // The view draws its own marks first, with a line for each section of the building among them.
  final own = view(page(base)).marks.length;
  Expect.that([for (i in 0...own) floor.marks[i]].exists(m -> m.match(Polygon(_, _, _) | Box(_, _, _, _, _, _))));
  final added = [for (i in own...floor.marks.length) floor.markStyles.get(i)?.styleName ?? ""];
  for (style in [
    "dimension",
    "dimension-arrow",
    "dimension-text",
    "section-cut",
    "detail-ring",
    "detail-leader",
    "balloon"
  ]) {
    Expect.that(added.contains(style), '$style is not over the rooms');
  }
  for (i in own...floor.marks.length)
    Expect.that(!floor.marks[i].match(Polygon(_, _, _) | Box(_, _, _, _, _, _)), "A filled shape covers annotations");
  // Nothing stays on the page, which is painted before every view.
  Expect.equal(composed.marks.length, page(base).marks.length);

  // The dimension keeps its place on paper: 8 mm off the points that it measures.
  final a = floor.modelToPaper(0.0, 0.0) ?? throw "No scale";
  final b = floor.modelToPaper(5000.0, 0.0) ?? throw "No scale";
  var found = false;
  for (i in 0...floor.marks.length) {
    if (floor.markStyles.get(i)?.styleName != "dimension") continue;
    if (floor.marks[i] is Line(x, y, endX, endY, _, _)) {
      found = found || (near(floor.x + x, a.x) && near(floor.x + endX, b.x) && near(floor.y + y, a.y + 8.0)
        && near(floor.y + endY, b.y + 8.0));
    }
  }
  Expect.that(found, "The dimension line moved");
  final svg = SheetSvg.render(composed).unwrap();
  Expect.that(svg.contains(">5000 mm<"));
}

/** Whether two sources differ only on lines that hold the block `id`. */
function onlyChanges(before:Plan, after:Plan, id:String):Bool {
  final a = before.binding.document.source.lines();
  final b = after.binding.document.source.lines();
  if (a.length != b.length) return false;
  for (i in 0...a.length) {
    if (a[i] != b[i] && !a[i].contains("#" + id)) return false;
  }
  return true;
}

@:test function sheetWave3MovesAnnotations():Void {
  final plan = annotated();
  final def = sheet(plan);

  final dim = def.assocDim[0].header.id ?? "";
  final offset = SheetEdit.moveAssocDimOffset(plan, "f10", dim, -14.0).unwrap();
  Expect.equal(sheet(reload(offset)).assocDim[0].offset.amount, -14.0);
  Expect.that(onlyChanges(plan, offset, dim));
  Expect.that(SheetSvg.render(page(offset)).unwrap() != SheetSvg.render(page(plan)).unwrap());

  final detail = def.detail[0].header.id ?? "";
  final centred = SheetEdit.moveDetailCallout(plan, "f10", detail, 3100.0, 1700.0).unwrap();
  final callout = sheet(reload(centred)).detail[0];
  Expect.that(callout.cx.amount == 3100.0 && callout.cy.amount == 1700.0 && callout.r.amount == 1200.0);
  Expect.that(view(page(centred), detail).transform?.minX == 1900.0);

  final cut = def.sectionCut[0].header.id ?? "";
  final shifted = sheet(reload(SheetEdit.moveSectionCut(plan, "f10", cut, 100.0, -300.0).unwrap())).sectionCut[0];
  Expect.that(shifted.x1.amount == 100.0 && shifted.y1.amount == 2200.0 && shifted.x2.amount == 5100.0
    && shifted.y2.amount == 2200.0);

  final tag = def.sheetBalloon[0].header.id ?? "";
  final carried = SheetEdit.moveBalloon(plan, "f10", tag, 3000.0, -1000.0).unwrap();
  Expect.that(onlyChanges(plan, carried, tag));
  final expected = view(page(carried)).modelToPaper(3000.0, -1000.0) ?? throw "No scale";
  final head = headOf(page(carried), "D1");
  Expect.that(near(head.x, expected.x) && near(head.y, expected.y));
  Expect.equal(sheet(carried).sheetBalloon[0].tx.amount, 1250.0);

  Expect.that(SheetEdit.moveBalloon(plan, "f10", tag, 2000.0, -900.0).unwrap() == plan, "No move is no edit");
  Expect.that(SheetEdit.moveBalloon(plan, "f10", dim, 0.0, 0.0).isErr());
  Expect.that(SheetEdit.moveBalloon(plan, "f20", tag, 0.0, 0.0).isErr());
  Expect.that(SheetEdit.moveSectionCut(plan, "f10", cut, Math.NaN, 0.0).isErr());
  final formula = Plan.load(plan.binding.document.source.replace("lx = 2000", "lx = 1000mm + 1000")).unwrap();
  Expect.that(SheetEdit.moveBalloon(formula, "f10", tag, 0.0, 0.0).isErr(), "A formula is not overwritten");
}

@:test function sheetWave3RemovesAnnotations():Void {
  final plan = annotated();
  final def = sheet(plan);
  function count(p:Plan):Int {
    final s = sheet(p);
    return s.assocDim.length + s.detail.length + s.sectionCut.length + s.sheetBalloon.length;
  }
  final detail = def.detail[0].header.id ?? "";
  for (id in [def.assocDim[0].header.id, detail, def.sectionCut[0].header.id, def.sheetBalloon[0].header.id]) {
    final next = reload(SheetEdit.removeAnnotation(plan, "f10", id ?? "").unwrap());
    Expect.that(count(next) == 3 && next.binding.document.byId(id ?? "") == null);
  }
  // A viewport is not an annotation, and an ID belongs to its own sheet.
  Expect.that(SheetEdit.removeAnnotation(plan, "f10", "f11").isErr());
  Expect.that(SheetEdit.removeAnnotation(plan, "f20", detail).isErr());

  // Balloons go with the view that they follow.
  final onDetail = SheetEdit.addBalloon(plan, "f10", {
    viewId: detail,
    txModelMm: 2500.0,
    tyModelMm: 2000.0,
    lxModelMm: 2700.0,
    lyModelMm: 2200.0
  }).unwrap();
  Expect.equal(count(SheetEdit.removeAnnotation(onDetail, "f10", detail).unwrap()), 3);
  Expect.equal(count(SheetEdit.remove(onDetail, "f11").unwrap()), 0);
  Expect.equal(count(SheetEdit.clearAnnotations(onDetail, "f10").unwrap()), 0);

  final copied = SheetEdit.create(plan, "f10").unwrap();
  final copy = copied.binding.value.sheet[copied.binding.value.sheet.length - 1];
  Expect.equal(copy.sheetBalloon.length, 1);
  Expect.equal(copy.sheetBalloon[0].view, copy.viewport[0].header.id);
  Expect.that(copy.sheetBalloon[0].header.id != def.sheetBalloon[0].header.id);
}
