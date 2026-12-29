import materia.arch.WallEdit;
import materia.drawing.Sheet;
import materia.drawing.SheetSvg;
import materia.framing.FabricationSheets;
import materia.framing.SteelFraming;
import materia.framing.authoring.FramingPipeline;
import std.test.Expect;

function marks(sheet:Sheet):Array<String> {
  final list:Array<String> = [];
  for (view in sheet.views) {
    for (mark in view.marks) {
      switch mark {
        case Label(_, _, text, _, _) | VerticalLabel(_, _, text, _, _): list.push(text);
        default:
      }
    }
  }
  return list;
}

@:test function windowElevationAndSchedulesUseStableMemberMarks():Void {
  final original = FramingPipeline.load(Embed.text("../../examples/authored-machining.hxon")).unwrap();
  final moved = original.setLength("b1", "along", 3800).unwrap();
  for (plan in [original, moved]) {
    final level = plan.levels[0];
    final wall = level.walls[0];
    final pages = FabricationSheets.pages(plan.building);
    Expect.equal(pages.length, 1);
    final sheet = pages[0];
    Expect.equal(sheet.problem(), "");
    final labels = marks(sheet);
    final seen:Map<String, Bool> = [];
    final csv = SteelFraming.cutList(plan.building);
    final machining = SteelFraming.machiningSchedule(plan.building);
    for (entry in SteelFraming.machining(wall, level)) {
      final member = entry.member;
      final mark = member.mark();
      Expect.equal(seen.exists(mark), false);
      seen.set(mark, true);
      Expect.equal(labels.contains(mark), true);
      Expect.equal(csv.split("\n").exists(row -> row.contains(',"${member.component.id}",')
        && row.split(",")[5] == '"$mark"'), true);
      final rows =
        machining.split("\n").filter(row -> row.startsWith('"${level.id}","${wall.id}","${member.component.id}",'));
      Expect.equal(rows.length, (Math.max(1, entry.operations.length)).toInt());
      Expect.equal(rows.exists(row -> row.split(",")[16] != '"$mark"'), false);
    }
    Expect.equal(labels.contains("B1-H"), true);
    Expect.equal(SheetSvg.render(sheet).unwrap().contains('width="420mm" height="297mm"'), true);
  }
  Expect.equal(SheetSvg.render(FabricationSheets.pages(original.building)[0]).unwrap()
    == SheetSvg.render(FabricationSheets.pages(moved.building)[0]).unwrap(), false);
}

@:test function teeStationFollowsConnectedWall():Void {
  final before = FramingPipeline.load(Embed.text("../../examples/wall-returns.hxon")).unwrap();
  final moved = WallEdit.move(before, "d2", 2400).unwrap();
  final first = FabricationSheets.pages(before.building);
  final second = FabricationSheets.pages(moved.building);
  Expect.equal(first.length, 8);
  Expect.equal(second.length, 8);
  final host = first.find(sheet -> sheet.id == "d1") ?? throw Exception("Missing tee host sheet");
  final revised = second.find(sheet -> sheet.id == "d1") ?? throw Exception("Missing updated tee host sheet");
  Expect.equal(marks(host).contains("Tee D2 at 1500"), true);
  Expect.equal(marks(revised).contains("Tee D2 at 2400"), true);
  Expect.equal(marks(revised).contains("TT"), true);
}
