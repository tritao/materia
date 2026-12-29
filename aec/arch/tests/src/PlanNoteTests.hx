import materia.arch.Authoring;
import materia.arch.Plan;
import materia.arch.PlanNote;
import materia.arch.PlanNote.NoteAnchor;
import materia.arch.Sheets;
import materia.drawing.SheetSvg;
import std.test.Expect;

@:test function noteLifecycle():Void {
  final base = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final tip = NoteAnchor.pick(base.levels[0], 4000, 0, 10);
  Expect.equal(tip.target, "a8");
  final next = PlanNote.add(base, "10", 'Glass "A" & frame', 4200, 1500, tip).unwrap();
  final saved = Plan.load(next.binding.document.source).unwrap();
  final item = PlanNote.list(saved, saved.levels[0])[0];
  Expect.equal(item.text, 'Glass "A" & frame');
  Expect.that(item.tip != null && item.tip.x == 4200);
  final resized = saved.setLength("a8", "width", 1000).unwrap();
  final moved = PlanNote.move(resized, item.id, -100, 2300).unwrap();
  final renamed = PlanNote.rename(moved, item.id, "Glazing").unwrap();
  final note = PlanNote.list(renamed, renamed.levels[0])[0];
  Expect.that(note.tip != null && note.tip.x == 4100 && note.x == -100 && note.y == 2300 && note.text == "Glazing");
  Expect.that(PlanNote.rename(moved, item.id, " ").isErr());
  final orphan = Authoring.remove(renamed, "a8").unwrap();
  Expect.that(PlanNote.list(orphan, orphan.levels[0])[0].tip == null);
  final replaced = Authoring.opening(orphan, "a1", "window", 3600, 1200, 1200, 900).unwrap();
  Expect.that(PlanNote.list(replaced, replaced.levels[0])[0].tip == null);
  Expect.that(PlanNote.remove(renamed, item.id).unwrap().binding.value.level[0].note.length == 0);
  final wall = NoteAnchor.pick(base.levels[0], 6000, 500, 10);
  Expect.that(wall.target == "a2" && wall.along == 500);
  final attached = PlanNote.add(base, "10", "Wall", 4000, 1000, wall).unwrap();
  final longer = materia.arch.WallEdit.resize(attached, "a1", true, 6200).unwrap();
  final updated = PlanNote.list(longer, longer.levels[0])[0];
  Expect.that(updated.tip != null && updated.tip.x == 6200 && updated.tip.y == 500);
}

@:test function notesOnSheet():Void {
  final base = Plan.load(Embed.text("../../examples/house.hxon")).unwrap();
  final free = NoteAnchor.pick(base.levels[0], -700, 500, 1);
  Expect.equal(free.target, "");
  final first = PlanNote.add(base, "10", "North & west", -900, 2000, free).unwrap();
  final plan = PlanNote.add(first, "10", "Finish", 1000, 500).unwrap();
  Expect.equal(PlanNote.list(plan, plan.levels[1]).length, 0);
  final page = Sheets.compose(plan, "f10").unwrap();
  Expect.that(page.views[0].width > Sheets.compose(base, "f10").unwrap().views[0].width);
  final svg = SheetSvg.render(page).unwrap();
  Expect.that(svg.contains("North &amp; west") && svg.contains(">Finish</text>") && svg.contains(">10300</text>"));
  final outside = PlanNote.add(base, "10", "Far", 50000, 3000).unwrap();
  Expect.that(SheetSvg.render(Sheets.compose(outside, "f10").unwrap()).isErr());
}

@:test function editLeader():Void {
  final base = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final start = PlanNote.add(base, "10", "Glass", 3000, 1300).unwrap();
  final id = PlanNote.list(start, start.levels[0])[0].id;
  final attached = PlanNote.leader(start, id, NoteAnchor.pick(start.levels[0], 4000, 0, 10), true).unwrap();
  final n = PlanNote.list(attached, attached.levels[0])[0];
  Expect.that(n.elbow && n.tip != null && n.tip.target == "a8");
  Expect.that(n.bendX(0, 20, 13) > n.width(13) / 2 && n.bendX(0, -20, 13) < -n.width(13) / 2);
  final straight = PlanNote.leader(attached, id, n.tip, false, true).unwrap();
  final fixed = PlanNote.leader(straight, id, NoteAnchor(-150, 500, "", 0), false).unwrap();
  final free = PlanNote.list(fixed, fixed.levels[0])[0];
  Expect.that(!free.elbow && free.tip != null && free.tip.x == -150 && free.tip.target == "");
  final moved = PlanNote.leader(fixed, id, NoteAnchor.pick(base.levels[0], 6000, 500, 10), true).unwrap();
  final wall = PlanNote.list(moved, moved.levels[0])[0];
  Expect.that(wall.tip != null && wall.tip.target == "a2" && wall.tip.along == 500);
  final detached = PlanNote.leader(moved, id, null, false).unwrap();
  final plain = PlanNote.list(detached, detached.levels[0])[0];
  Expect.that(!plain.elbow && plain.tip == null && plain.x == 3000 && plain.text == "Glass");
}

@:test function noteClearance():Void {
  final boxes = [materia.arch.NoteBox(30, 50, 12, 10), materia.arch.NoteBox(30, 26, 12, 10)];
  Expect.equal(materia.arch.NoteBox.clearY(boxes, materia.arch.NoteBox(30, 50, 15, 10), 0, 100, 4), 74.0);
  Expect.equal(materia.arch.NoteBox.clearY(boxes, materia.arch.NoteBox(70, 50, 15, 10), 0, 100, 4), 50.0);
  Expect.equal(materia.arch.NoteBox.clearY(boxes, materia.arch.NoteBox(30, 50, 15, 10), 20, 80, 4), 50.0);
  final plan = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final pinned = materia.arch.WallDimensions.set(plan, "10", "a1", true).unwrap();
  final before = materia.arch.SheetWallDimensions(pinned, pinned.levels[0], 50, true);
  final annotated = PlanNote.add(pinned, "10", "Outside", 3000, Math.round(before.south)).unwrap();
  final shifted = materia.arch.SheetWallDimensions(annotated, annotated.levels[0], 50, true);
  Expect.that(shifted.south < before.south);
  final manual = materia.arch.WallDimensions.move(annotated, "10", "a1", Math.round(before.south)).unwrap();
  final fixed = materia.arch.SheetWallDimensions(manual, manual.levels[0], 50, true);
  Expect.equal(fixed.north, before.south);
}
