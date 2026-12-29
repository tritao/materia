import materia.arch.Plan;
import materia.arch.RoomSchedule;
import materia.arch.RoomSchedule.RoomQuery;
import materia.arch.Schedules;
import std.test.Expect;

@:test function scheduledRooms():Void {
  final plan = Plan.load(Embed.text("../../examples/rooms.hxon")).unwrap();
  final result = RoomSchedule(plan, RoomQuery());
  Expect.equal(result.count, 6);
  Expect.equal(result.lines.length, 8);
  Expect.equal(result.total.gross, 120.0);
  Expect.that(Math.abs(result.total.usable - plan.usableAreaM2()) < 1e-8);
  final first = result.lines[0];
  Expect.equal(first.number, "G01");
  Expect.equal(first.gross, 24.0);
  Expect.that(first.usable < 24 && first.perimeter < 20);
  Expect.equal(first.volume, first.usable * first.height);
  Expect.equal(result.lines[3].gross, 60.0);
  final byUse = RoomSchedule(plan, RoomQuery(groupBy: "use"));
  Expect.equal(byUse.lines.length, 9);
  Expect.equal(byUse.lines[2].gross, 44.0);
  final filtered = RoomSchedule(plan, RoomQuery(level: "20", use: "public", groupBy: "none"));
  Expect.equal(filtered.lines.length, 1);
  Expect.equal(filtered.lines[0].number, "102");
  final csv = filtered.csv(["name", "number", "usable"]);
  Expect.that(csv.startsWith("Room ID,Room,Number,Usable (m²)") && csv.contains('"Meeting","102"'));
  final sheet = materia.arch.Sheets.compose(plan, "d1").unwrap();
  final svg = materia.drawing.SheetSvg.render(sheet).unwrap();
  Expect.that(svg.contains("G01") && svg.contains("Ground (3)") && svg.contains("studio (2)"));
  Expect.that(Schedules.remove(plan, "c1").isErr());
}

@:test function roomScheduleOperations():Void {
  final plan = Plan.load(Embed.text("../../examples/materials.hxon")).unwrap();
  final saved = Schedules.saveRooms(plan, "", "Studios", RoomQuery(use: "work")).unwrap();
  final item = saved.binding.value.schedule[1];
  final id = item.header.id ?? "";
  final next = Schedules.saveRooms(saved, id, "Work areas", RoomQuery(groupBy: "none")).unwrap();
  final resized = next.setLength("a1", "width", 9000).unwrap();
  final loaded = Plan.load(resized.binding.document.source).unwrap();
  final query = RoomSchedule.query(loaded.binding.value.schedule[1]);
  final result = RoomSchedule(loaded, query);
  Expect.equal(query.groupBy, "none");
  Expect.equal(result.lines[0].number, "#a1");
  Expect.equal(result.total.gross, 45.0);
  Expect.equal(Schedules.duplicate(loaded, id).unwrap().binding.value.schedule.length, 3);
  Expect.that(Schedules.saveRooms(plan, "", "Bad", RoomQuery(groupBy: "material")).isErr());
  Expect.that(Schedules.saveRooms(plan, "f2a", "Bad", query).isErr());
}

@:test function editRoomDetails():Void {
  final plan = Plan.load(Embed.text("../../examples/rooms.hxon")).unwrap();
  final edited = materia.arch.RoomDetails.edit(plan, "b2", "Review", " M02 ", "studio").unwrap();
  final loaded = Plan.load(edited.binding.document.source).unwrap();
  final result = RoomSchedule(loaded, RoomQuery(use: "studio", groupBy: "none"));
  Expect.equal(result.count, 3);
  Expect.equal(result.lines[2].id, "b2");
  Expect.equal(result.lines[2].number, "M02");
  Expect.equal(result.lines[2].name, "Review");
  final sheet = materia.arch.Sheets.compose(loaded, "d1").unwrap();
  Expect.that(materia.drawing.SheetSvg.render(sheet).unwrap().contains("M02 - Review"));
  Expect.equal(plan.roomNumber("b2"), "102");
  Expect.that(materia.arch.RoomDetails.edit(plan, "a1", "", "1", "studio").isErr());
  Expect.that(materia.arch.RoomDetails.edit(plan, "10", "Room", "1", "studio").isErr());
  final original = Plan.load(Embed.text("../../examples/materials.hxon")).unwrap();
  final added = materia.arch.RoomDetails.edit(original, "a1", "Office", "001", "work").unwrap();
  Expect.equal(added.roomTag("a1", "Office"), "001 - Office");
  final cleared = materia.arch.RoomDetails.edit(added, "a1", "Office", "", "work").unwrap();
  Expect.equal(cleared.roomTag("a1", "Office"), "Office");
}

@:test function editWallDefinedRoomAndProtectExpressions():Void {
  final shell = Plan.load(Embed.text("../../examples/enclosure.hxon")).unwrap();
  final named = materia.arch.Authoring.promote(shell, "10", 1000, 3000, "Café", "public").unwrap();
  final id = named.levels[0].spaces[0].id;
  final edited = materia.arch.RoomDetails.edit(named, id, "Dining", "D01", "service").unwrap();
  Expect.that(edited.followsWalls(id));
  final schedule = RoomSchedule(edited, RoomQuery());
  Expect.equal(schedule.count, 1);
  Expect.equal(schedule.lines[0].number, "D01");
  Expect.equal(schedule.lines[0].use, "service");

  final source = Embed.text("../../examples/rooms.hxon").replace('use = "studio"\n      x = 4m',
    'use = space.id_a1.use\n      x = 4m');
  final plan = Plan.load(source).unwrap();
  Expect.that(materia.arch.RoomDetails.edit(plan, "a2", "Changed", "X", "private").isErr());
  Expect.equal(plan.binding.document.source, source);
  final renamed = materia.arch.RoomDetails.edit(plan, "a2", "Shared", "X", "public").unwrap();
  Expect.that(renamed.binding.document.source.contains("use = space.id_a1.use"));
}

@:test function liveRoomFinishes():Void {
  final plan = Plan.load(Embed.text("../../examples/room-finishes.hxon")).unwrap();
  final q = RoomQuery();
  final schedule = RoomSchedule(plan, q);
  final keys = RoomSchedule.finishColumns();
  Expect.equal(schedule.lines[0].floorFinish, "Oak boards");
  Expect.equal(schedule.lines[1].floorFinish, "Porcelain tiles");
  Expect.equal(schedule.lines[0].skirting, "Oak skirting");
  Expect.equal(RoomSchedule.cell(schedule.lines[0], "ceiling"), "Unassigned");
  Expect.equal(RoomSchedule.cell(schedule.total, "ceiling"), "");
  Expect.that(!RoomSchedule.columns().contains("floorFinish"));
  final csv = schedule.csv(keys);
  Expect.that(csv.contains('"Oak boards","Unassigned",,"Oak skirting","Unassigned"'));
  final saved = Schedules.saveRooms(plan, "", "Room finishes", q, true).unwrap();
  final def = saved.binding.value.schedule.find(s -> s.header.labels[0] == "Room finishes");
  if (def == null) throw Exception("Missing room finishes");
  Expect.equal(Schedules.columns(def).join(","), keys.join(","));
  final sheet = materia.arch.SheetEdit.create(saved).unwrap();
  final id = sheet.binding.value.sheet[0].header.id ?? "";
  final placed = materia.arch.SheetEdit.place(sheet, id, def.header.id ?? "", 1).unwrap();
  final edited = materia.arch.AssemblyEdit.assignFinish(placed, "a1", "e2").unwrap();
  final reopened = Plan.load(edited.binding.document.source).unwrap();
  final page = materia.arch.Sheets.compose(reopened, id).unwrap();
  final svg = materia.drawing.SheetSvg.render(page).unwrap();
  Expect.that(!svg.contains("Oak boards") && svg.contains("Porcelain tiles") && svg.contains("Unassigned"));
  final filtered = RoomSchedule(reopened, RoomQuery(use: "work"));
  Expect.equal(filtered.count, 1);
  Expect.equal(filtered.lines[0].floorFinish, "Porcelain tiles");
}

@:test function ceilingAndPolygonFinishes():Void {
  final library = Plan.load(Embed.text("../../examples/suspended-ceiling.hxon")).unwrap();
  final row = RoomSchedule(library, RoomQuery()).lines[0];
  Expect.equal(row.ceiling, "Acoustic ceiling");
  Expect.equal(RoomSchedule.cell(row, "skirting"), "Unassigned");
  final studio = Plan.load(Embed.text("../../examples/polygon-floor.hxon")).unwrap();
  final finished = materia.arch.AssemblyEdit.assignFinish(studio, "a1", "e8").unwrap();
  Expect.equal(RoomSchedule(finished, RoomQuery()).lines[0].floorFinish, "Studio floor");
}
