import materia.arch.Plan;
import materia.framing.ResolvedFraming;
import materia.framing.authoring.FramingPipeline;
import materia.framing.authoring.SteelTemplates;
import std.test.Expect;

function systems():String return Embed.text("../../examples/wall-systems.hxon");
function panel(plan:Plan, id:String):materia.bim.core.Wall
  return plan.levels[0].walls.find(w -> w.id == id) ?? throw Exception("Missing wall");

@:test function linkedSteelDefaults():Void {
  final plan = FramingPipeline.load(systems()).unwrap();
  Expect.equal(SteelTemplates.list(plan).length, 2);
  Expect.equal(panel(plan, "a2").studSpacing, 600);
  Expect.equal(panel(plan, "a3").studSpacing, 400);
  Expect.equal(panel(plan, "a3").fastening?.rivet ?? "", "R48");
  Expect.equal(panel(plan, "a3").fastening?.pitch ?? 0, 500);
  final changed = SteelTemplates.spacing(plan, "c1", 450).unwrap();
  Expect.equal(panel(changed, "a2").studSpacing, 450);
  Expect.equal(panel(changed, "a3").studSpacing, 400);
  final reset = SteelTemplates.apply(changed, ["a3"], "c1").unwrap();
  Expect.equal(panel(reset, "a3").studSpacing, 450);
  Expect.equal(panel(reset, "a3").fastening?.rivet ?? "", "R40");
  final local = SteelTemplates.spacing(reset, "a2", 300).unwrap();
  Expect.equal(local.wallBlock("a2")?.field("steelPreset") == null, true);
  Expect.equal(panel(local, "a3").studSpacing, 450);
  final batch = SteelTemplates.apply(local, ["a2", "a3"], "c2").unwrap();
  final frame = ResolvedFraming(FramingPipeline.load(batch.binding.document.source).unwrap().building);
  Expect.equal(frame.walls.length, 2);
  for (run in frame.walls) {
    Expect.equal(run.wall.steelTrack, "U153S41");
    Expect.equal(run.wall.steelPreset, "C150S41");
    Expect.equal(run.wall.assembly.coreThickness, 153.0);
    Expect.equal(run.sheathing.length > 0, true);
  }
  Expect.equal(SteelTemplates.apply(local, ["a2", "bad"], "c2").isErr(), true);
  Expect.equal(SteelTemplates.apply(local, ["a2"], "missing").isErr(), true);
  Expect.equal(FramingPipeline.load(systems().replace('steelCore = 153mm', 'steelCore = 90mm')).isErr(), true);
  Expect.equal(FramingPipeline.load(systems().replace('450mm', '20mm')).isErr(), true);
  final formula = FramingPipeline.load(systems().replace('400mm', '200mm + 200mm')).unwrap();
  Expect.equal(SteelTemplates.apply(formula, ["a2", "a3"], "c2").isErr(), true);
}

@:test function saveSteelSystem():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/wall-bracing.hxon")).unwrap();
  final saved = SteelTemplates.capture(plan, panel(plan, "a3"), "Braced").unwrap();
  final key = SteelTemplates.list(saved)[0].id;
  final changed = SteelTemplates.apply(saved, ["a2"], key).unwrap();
  final w = panel(changed, "a2");
  Expect.equal(w.bracing?.pattern ?? "", "falling");
  Expect.equal(w.bracing?.bridge ?? 0, 1400);
  Expect.equal(w.bracing?.width ?? 0, 32);
  Expect.equal(w.fastening?.rivet ?? "", "R40");
  Expect.equal(w.steelBase, "foundation");
  Expect.equal(panel(changed, "a3").assembly.id, "e1");
  Expect.equal(SteelTemplates.capture(saved, w, "Braced").isErr(), true);
}

@:test function implicitSteelSystem():Void {
  final source = Embed.text("../../examples/wall-workbench.hxon").replace('assembly "Standard wall" #e0 {',
    'assembly "Standard wall" #e0 { steelPreset = "C150S41" studSpacing = 600mm wallContribution = "lgs-90"');
  final plan = FramingPipeline.load(source).unwrap();
  for (w in plan.levels[0].walls) Expect.equal(w.studSpacing, 600);
  final north = plan.levels[0].walls.find(w -> w.face == "north") ?? throw Exception("Missing north");
  final changed = SteelTemplates.spacing(plan, north.id, 400).unwrap();
  Expect.equal(panel(changed, north.id).studSpacing, 400);
  Expect.equal(panel(changed, "a2").studSpacing, 600);
}

@:test function starterSystemsOnPlainWalls():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/wall-workbench.hxon")).unwrap();
  final added = SteelTemplates.addStarters(plan).unwrap();
  final systems = SteelTemplates.list(added);
  Expect.equal(systems.length, 2);
  Expect.equal(SteelTemplates.addStarters(added).isErr(), true);
  Expect.equal(panel(added, "a2").assembly.id, "e0");
  final north = added.levels[0].walls.find(w -> w.face == "north") ?? throw Exception("Missing north");
  final changed = SteelTemplates.apply(added, [north.id, "a2", "b1"], systems[0].id).unwrap();
  Expect.equal(panel(changed, "a2").studSpacing, 600);
  Expect.equal(panel(changed, "b1").openings.length, 1);
  Expect.equal(panel(changed, north.id).assembly.id, systems[0].id);
  Expect.equal(ResolvedFraming(changed.building).walls.length, 3);
  final copy = SteelTemplates.capture(changed, panel(changed, "a2"), "Copy").unwrap();
  final cloned = SteelTemplates.apply(copy, ["a2"], SteelTemplates.list(copy)[2].id).unwrap();
  Expect.equal(panel(cloned, "a2").assembly.thickness, panel(changed, "a2").assembly.thickness);
}

@:test function steelDefaultsPreserveHostedCabinets():Void {
  final source = systems().replace('partition "Standard" #a2 {',
    'partition "Standard" #a2 { baseRun "Kitchen" #d1 { count = 3 along = 250mm }');
  final plan = FramingPipeline.load(source).unwrap();
  final changed = SteelTemplates.spacing(plan, "c1", 450).unwrap();
  final wall = panel(FramingPipeline.load(changed.binding.document.source).unwrap(), "a2");
  Expect.equal(wall.studSpacing, 450);
  Expect.equal(wall.cabinetRun?.id ?? "", "d1");
  Expect.equal(wall.cabinetRun?.count ?? 0, 3);
  Expect.equal(wall.cabinetRun?.along ?? 0, 250);
}
