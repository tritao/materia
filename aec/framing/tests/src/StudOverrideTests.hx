import materia.arch.Plan;
import materia.drawing.SheetSvg;
import materia.framing.FabricationSheets;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming;
import materia.framing.SteelFraming;
import materia.framing.authoring.FramingPipeline;
import materia.framing.authoring.SteelEdit;
import materia.framing.authoring.SteelTemplates;
import std.test.Expect;

function overrideSource():String return Embed.text("../../examples/stud-overrides.hxon");

function withoutOverrides(source:String):String return (source.splitOnce('      moveStud')?.before ?? source)
  + "    }\n  }\n}\n";

function findStud(schedule:Array<MemberSchedule>, id:String):MemberSchedule
  return schedule.find(entry -> entry.member.component.id == id) ?? throw Exception('Missing member $id');

@:test function generatedStudOverridesUpdateOnlyTheirOwnLayoutAndCuts():Void {
  final before = ResolvedFraming(FramingPipeline.load(withoutOverrides(overrideSource())).unwrap().building);
  final after = ResolvedFraming(FramingPipeline.load(overrideSource()).unwrap().building);
  final original = before.walls[0].schedule;
  final edited = after.walls[0].schedule;
  final movedId = "end-start/stud/1";
  final suppressedId = "end-start/stud/2";
  final old = findStud(original, movedId).member;
  final moved = findStud(edited, movedId).member;
  Expect.equal(old.component.along, 400.0);
  Expect.equal(moved.component.along, 500.0);
  Expect.equal(moved.mark(), old.mark());
  Expect.equal(moved.panel, old.panel);
  Expect.equal(edited.length, original.length - 1);
  Expect.equal(edited.exists(entry -> entry.member.component.id == suppressedId), false);
  for (entry in original) {
    if (entry.member.component.id != movedId && entry.member.component.id != suppressedId) {
      final current = findStud(edited, entry.member.component.id).member;
      Expect.equal(current.component.along, entry.member.component.along);
      Expect.equal(current.length, entry.member.length);
    }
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
  final layout =
    ResolvedFraming(FramingPipeline.load(withoutOverrides(changed)).unwrap().building).walls[0].schedule;
  Expect.equal(findStud(layout, "end-start/stud/1").member.bayEnd, "b2/jamb-start");
  final error = switch FramingPipeline.load(changed) {
    case Err(reason): reason;
    default: "";
  };
  Expect.equal(error.contains("Stale stud override #d1"), true);
  Expect.equal(FramingPipeline.load(source.replace("end-start/stud/1", "b1/jamb-start")).isErr(), true);
  Expect.equal(FramingPipeline.load(source.replace("end-start/stud/1", "end-start/stud/20")).isErr(), true);
  Expect.equal(FramingPipeline.load(source.replace("end-start/stud/2", "end-start/stud/1")).isErr(), true);
  final plan = FramingPipeline.load(source).unwrap();
  Expect.equal(plan.setLength("c1", "along", 500).isErr(), true);
  final resized = materia.arch.WallEdit.resize(plan, "a1", false, 100).unwrap();
  final run = ResolvedFraming(resized.building).walls[0];
  Expect.equal(run.wall.x + run.wall.startTrim + findStud(run.schedule, "end-start/stud/1").member.component.along,
    500.0);
  Expect.equal(FramingPipeline.load(source.replace("along = 500mm", "along = 4050mm")).isErr(), true);
  Expect.equal(FramingPipeline.load(source.replace("along = 500mm", "along = 1210mm")).isErr(), true);
}

function withoutWitness(source:String):String return source.replace("        spacing = 400mm\n", "");

function withoutSuppression(source:String):String return (source.splitOnce("      suppressStud")?.before ?? source)
  + "    }\n  }\n}\n";

function respaced(source:String):String return source.replace('assembly = "a0"', 'assembly = "a0" studSpacing = 600mm');

function problem(result:Result<Plan, String>):String return switch result {
  case Err(reason): reason;
  default: "";
};

@:test function spacingChangeMakesOverridesStale():Void {
  final source = overrideSource();
  final moveOnly = withoutSuppression(source);
  final fromSuppress = source.splitOnce("      suppressStud");
  final suppressOnly = (source.splitOnce("      moveStud")?.before ?? source)
    + (fromSuppress == null ? "" : "      suppressStud" + fromSuppress.after);
  // Each member still exists in the same bay at 600 mm, as a different stud.
  final wide =
    ResolvedFraming(FramingPipeline.load(respaced(withoutOverrides(source))).unwrap().building).walls[0].schedule;
  Expect.equal(findStud(wide, "end-start/stud/1").member.component.along, 600.0);
  Expect.equal(findStud(wide, "end-start/stud/1").member.bayEnd, "b1/jamb-start");
  for (text in [moveOnly, suppressOnly.replace("stud/2", "stud/1"), suppressOnly]) {
    Expect.equal(FramingPipeline.load(text).isOk(), true);
    final reason = problem(FramingPipeline.load(respaced(text)));
    Expect.equal(reason.contains("Stale stud override #d") && reason.contains("400 mm") && reason.contains("600 mm"),
      true);
  }
  // Spacing inherited from the wall's assembly is checked the same way.
  final inherited = moveOnly.replace("steelAssembly =", 'steelPreset = "C90S41" studSpacing = 600mm steelAssembly =');
  Expect.equal(problem(FramingPipeline.load(inherited)).contains("Stale stud override #d1"), true);
  Expect.equal(FramingPipeline.load(moveOnly.replace("spacing = 400mm", "spacing = 0mm")).isErr(), true);
}

@:test function olderOverridesKeepTheirLayoutAndWarn():Void {
  final current = FramingPipeline.load(overrideSource()).unwrap();
  final older = FramingPipeline.load(withoutWitness(overrideSource())).unwrap();
  Expect.equal(SteelFraming.cutList(older.building), SteelFraming.cutList(current.building));
  Expect.equal(current.warnings(current.levels[0]).get("d1") == null, true);
  for (id in ["d1", "d2"])
    Expect.equal((older.warnings(older.levels[0]).get(id) ?? "").contains("No spacing recorded"), true);
  // Moving the stud again records the spacing it was placed at, on that override only.
  final moved = SteelEdit.move(older, "a1", "end-start/stud/1", "b1/jamb-start", 520).unwrap();
  final changes = moved.levels[0].walls[0].studOverrides;
  Expect.equal(changes.find(o -> o.id == "d1")?.spacing ?? 0, 400);
  Expect.equal(changes.find(o -> o.id == "d1")?.along ?? 0, 520);
  Expect.equal(changes.find(o -> o.id == "d2")?.spacing == null, true);
}

@:test function editorRefusesSpacingUnderOverrides():Void {
  final older = withoutSuppression(withoutWitness(overrideSource()));
  // Without a recorded spacing the layout itself still accepts the slot, now another stud.
  Expect.equal(FramingPipeline.load(respaced(older)).isOk(), true);
  for (text in [overrideSource(), older]) {
    final plan = FramingPipeline.load(text).unwrap();
    for (edit in [
      SteelEdit.frame(plan, ["a1"], "C90S41", 600),
      SteelTemplates.spacing(plan, "a1", 600)
    ]) {
      Expect.equal(problem(edit).contains("#d1"), true);
    }
    Expect.equal(SteelEdit.frame(plan, ["a1"], "C90S41", 400).isOk(), true);
    Expect.equal(plan.binding.document.source, text);
  }
  final linked = older.replace("steelAssembly =", 'steelPreset = "C90S41" steelAssembly =');
  final plan = FramingPipeline.load(linked).unwrap();
  final reason = problem(SteelTemplates.spacing(plan, "a0", 600));
  Expect.equal(reason.contains("Wall #a1 has stud overrides set at 400 mm spacing (#d1)"), true);
  final wider = plan.binding.document.source.replace('  level "Ground"',
    '  assembly "Wide" #a9 { steelPreset = "C90S41" studSpacing = 600mm steelAssembly = "InteriorGypsumBothSides" }\n  level "Ground"');
  Expect.equal(problem(SteelTemplates.apply(FramingPipeline.load(wider).unwrap(), ["a1"],
    "a9")).contains("spacing (#d1)"), true);
}

@:test function movingAStudKeepsAuthoredExpressions():Void {
  final source = overrideSource().replace("spacing = 400mm\n        along = 500mm",
    "spacing = 800mm / 2 // as laid out\n        along = 500mm");
  final moved = SteelEdit.move(FramingPipeline.load(source).unwrap(), "a1", "end-start/stud/1", "b1/jamb-start",
    520).unwrap();
  Expect.equal(moved.binding.document.source, source.replace("along = 500mm", "along = 520mm"));
  final formula = FramingPipeline.load(withoutWitness(overrideSource()).replace("along = 500mm",
    "along = 250mm * 2")).unwrap();
  Expect.equal(SteelEdit.move(formula, "a1", "end-start/stud/1", "b1/jamb-start", 520).isErr(), true);
}
