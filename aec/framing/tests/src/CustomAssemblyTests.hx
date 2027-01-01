import materia.arch.AssemblyEdit;
import materia.framing.WallSheathing;
import materia.framing.authoring.FramingPipeline;
import materia.framing.authoring.SteelTemplates;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function expandSteelPresetAndEditLayers():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/wall-catalog.hxon"),
    extensions: MepAuthoring.extensions()).unwrap();
  final custom = AssemblyEdit.customize(plan, "e1").unwrap();
  final wall = custom.levels[0].walls[0];
  Expect.equal(wall.assembly.thickness, 186.7);
  Expect.equal(wall.assembly.openingLiner?.thickness ?? -1.0, 12.0);
  Expect.equal(WallSheathing.takeoff(plan.building), WallSheathing.takeoff(custom.building));
  final eps = wall.assembly.layers.find(l -> l.material == "EPS");
  if (eps == null) throw Exception("Missing EPS");
  final wider = AssemblyEdit.edit(custom, eps.id, "EPS", 80, "exterior").unwrap();
  final filled = AssemblyEdit.add(wider, "e1", "Wool, batt", 80, "cavity").unwrap();
  final assembly = filled.levels[0].walls[0].assembly;
  Expect.equal(assembly.thickness, 206.7);
  Expect.equal(assembly.cavity?.thickness ?? -1.0, 80.0);
  Expect.that(WallSheathing.takeoff(filled.building).contains('"Wool, batt",80 mm'));
  Expect.that(AssemblyEdit.add(filled, "e1", "Duplicate", 20, "cavity").isErr());
  Expect.that(AssemblyEdit.add(wider, "e1", "Too thick", 91, "cavity").isErr());
  Expect.that(AssemblyEdit.add(wider, "e1", "Duplicate", 10, "opening").isErr());
  Expect.that(AssemblyEdit.add(wider, "e1", "Invalid", 10, "outside").isErr());
  Expect.that(AssemblyEdit.add(wider, "e1", "Zero", 0, "interior").isErr());
  final membrane = wall.assembly.layers[1];
  final changed = AssemblyEdit.edit(custom, membrane.id, "Membrane", 0.5, "exterior").unwrap();
  Expect.equal(changed.levels[0].walls[0].assembly.interiorFinish, 12.5);
  Expect.equal(changed.levels[0].walls[0].assembly.exteriorFinish, 84.5);
}

@:test function sharedPilotLayersSurviveCaptureAndVariants():Void {
  final plan = HouseFiles.load("housing-t2.hxon");
  for (mm in [60, 80, 100]) {
    final variant = AssemblyEdit.edit(plan, "cb3", "Continuous insulation", mm).unwrap();
    final level = variant.levels[0];
    final walls = level.walls.filter(w -> w.assembly.id == "c2");
    Expect.equal(walls.length, 9);
    for (wall in walls) {
      Expect.equal(wall.assembly.thickness, 183.5 + mm);
      Expect.equal(wall.assembly.cavity?.thickness ?? -1.0, 140.0);
    }
    final pieces = WallSheathing.pieces(walls[0], level);
    Expect.that(pieces.exists(p -> p.source?.definition?.id == "cc4" && p.component.depth == mm));
    Expect.that(pieces.exists(p -> p.source?.id == "cb5" && p.face == "cavity"));
    Expect.that(pieces.exists(p -> p.source?.id == "cb6" && p.face == "opening"));
  }
  final copy = SteelTemplates.capture(plan, plan.levels[0].walls[0], "Copy").unwrap();
  final items = copy.binding.value.assembly;
  final last = items[items.length - 1];
  Expect.equal(last.layer.length, 6);
  Expect.equal(last.layer[2].material, "cc4");
  Expect.equal(last.layer[2].face, "exterior");
  Expect.that(last.layer[2].header.id != "cb3");
  Expect.that(FramingPipeline.load(copy.binding.document.source, extensions: MepAuthoring.extensions()).isOk());
}
