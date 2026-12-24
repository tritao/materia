import archkit.Plan;
import drawingkit.SheetSvg;
import framingkit.FabricationSheets;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.ResolvedFraming;
import framingkit.SteelFraming;
import std.test.Expect;

function overrideSource():String return Embed.text("../../examples/stud-overrides.hxon");

function withoutOverrides(source:String):String return source.substring(0,
  source.indexOf('      moveStud')) + "    }\n  }\n}\n";

function findStud(schedule:Array<MemberSchedule>, id:String):MemberSchedule
  return schedule.find(entry -> entry.member.component.id == id) ?? throw new Exception('Missing member $id');

@:test function generatedStudOverridesUpdateOnlyTheirOwnLayoutAndCuts():Void {
  final before = new ResolvedFraming(Plan.load(withoutOverrides(overrideSource())).unwrap().building);
  final after = new ResolvedFraming(Plan.load(overrideSource()).unwrap().building);
  final original = before.walls[0].schedule, edited = after.walls[0].schedule;
  final movedId = "end-start/stud/1", suppressedId = "end-start/stud/2";
  final old = findStud(original, movedId).member, moved = findStud(edited, movedId).member;
  Expect.equal(old.component.along, 400.0);
  Expect.equal(moved.component.along, 500.0);
  Expect.equal(moved.mark(), old.mark());
  Expect.equal(moved.panel, old.panel);
  Expect.equal(edited.length, original.length - 1);
  Expect.equal(edited.exists(entry -> entry.member.component.id == suppressedId), false);
  for (entry in original) if (entry.member.component.id != movedId && entry.member.component.id != suppressedId) {
    final current = findStud(edited, entry.member.component.id).member;
    Expect.equal(current.component.along, entry.member.component.along);
    Expect.equal(current.length, entry.member.length);
  }
  for (trackId in ["top-track", "bottom-track-end"]) {
    final track = findStud(edited, trackId);
    Expect.equal(track.operations.exists(op -> op.kind == LipNotch && op.station == 500), true);
    Expect.equal(track.operations.exists(op -> op.kind == LipNotch && (op.station == 400 || op.station == 800)), false);
  }
  final svg = SheetSvg.render(FabricationSheets.pages(after.building, after)[0]).unwrap();
  Expect.equal(svg.contains("S0-S1"), true);
  Expect.equal(svg.contains("S0-S2"), false);
  Expect.equal(SteelFraming.cutList(after.building, after).contains('"end-start/stud/2"'), false);
  Expect.equal(SteelFraming.machiningSchedule(after.building, after).contains('"end-start/stud/2"'), false);
}

@:test function overridesRejectStaleBaysAndProtectedStuds():Void {
  final source = overrideSource();
  // The slot still exists after this insertion, but it belongs to a different bay.
  final changed = source.replace('      panelBreak',
    '
      window "Earlier window" #b2 { along = 750mm width = 200mm height = 1000mm sill = 900mm }
      panelBreak');
  final layout = new ResolvedFraming(Plan.load(withoutOverrides(changed)).unwrap().building).walls[0].schedule;
  Expect.equal(findStud(layout, "end-start/stud/1").member.bayEnd, "b2/jamb-start");
  final error = switch Plan.load(changed) {
    case Err(reason): reason;
    default: "";
  };
  Expect.equal(error.contains("Stale stud override #d1"), true);
  Expect.equal(Plan.load(source.replace("end-start/stud/1", "b1/jamb-start")).isErr(), true);
  Expect.equal(Plan.load(source.replace("end-start/stud/1", "end-start/stud/20")).isErr(), true);
  Expect.equal(Plan.load(source.replace("end-start/stud/2", "end-start/stud/1")).isErr(), true);
  final plan = Plan.load(source).unwrap();
  Expect.equal(plan.setLength("c1", "along", 500).isErr(), true);
  final resized = archkit.WallEdit.resize(plan, "a1", false, 100).unwrap();
  final run = new ResolvedFraming(resized.building).walls[0];
  Expect.equal(run.wall.x + run.wall.startTrim + findStud(run.schedule, "end-start/stud/1").member.component.along,
    500.0);
  Expect.equal(Plan.load(source.replace("along = 500mm", "along = 4050mm")).isErr(), true);
  Expect.equal(Plan.load(source.replace("along = 500mm", "along = 1210mm")).isErr(), true);
}
