import materia.arch.AssemblyEdit;
import materia.bim.core.QuantityQuery;
import materia.bim.core.QuantitySchedule;
import materia.framing.ResolvedFraming;
import materia.framing.RoofCassette;
import materia.framing.WallSheathing;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function closeCover(a:Float, b:Float):Void Expect.that(Math.abs(a - b) < 0.00001);

@:test function coveredCassetteGeometry():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-r1.hxon"),
    extensions: MepAuthoring.extensions()).unwrap();
  final roof = plan.building.roofs[0];
  final units = RoofCassette.resolve(roof, plan.building);
  final factor = Math.sqrt(1.04);
  final cover = roof.trim.filter(p -> p.covering);
  Expect.equal(cover.length, 3);
  Expect.equal(units.length, 2);
  for (u in units) {
    Expect.that(u.supported());
    Expect.equal(u.panels.length, 0);
    closeCover(u.origin.z, roof.low + 325 * factor);
  }
  closeCover(cover[0].panels.peak, roof.low + roof.rise + 365 * factor);
  closeCover(cover[2].panels.peak + cover[2].height, roof.peak());
  for (p in cover) closeCover(p.volume(), roof.netSurfaceM2 * 1e6 * p.layer.thickness);
  final gutter = roof.trim.find(p -> p.label == "Gutter") ?? throw Exception("Missing gutters");
  Expect.equal(gutter.runs.length, 2);
  for (run in gutter.runs) Expect.that(run.outlet != null);
  Expect.that(roof.trim.exists(p -> p.label == "Soffit" && p.volume() > 0));
  final quantities = QuantitySchedule(plan.building);
  final sheets = quantities.summarize(QuantityQuery(category: Roofs, assembly: "da1"));
  closeCover(sheets.total.roofSurfaceM2, roof.netSurfaceM2 * 3);
  final lining = quantities.summarize(QuantityQuery(category: Ceilings, assembly: "da5"));
  closeCover(lining.total.netLayerM2, 2 * plan.usableAreaM2());
  final csv = WallSheathing.takeoff(plan.building);
  Expect.that(!csv.contains("Tapered 15 mm/m"));
  Expect.that(csv.contains('"Roof deck",18 mm'));
  final rows = RoofCassette.report(units).trim().split("\n");
  Expect.equal(rows.length, 3);
  Expect.equal(rows[1].split(",").length, rows[0].split(",").length);
  Expect.equal(rows[1].split(",")[19], "");
}

@:test function changingCoverPreservesCassetteDepth():Void {
  final base = FramingPipeline.load(Embed.text("../../examples/cassettes.hxon"),
    extensions: MepAuthoring.extensions()).unwrap();
  final added = AssemblyEdit.create(base, "Cover", "Board", 18).unwrap();
  final key = added.binding.value.assembly[0].header.id ?? "";
  final assigned = AssemblyEdit.assign(added, "c1", key).unwrap();
  Expect.equal(AssemblyEdit.current(assigned, "c1"), key);
  Expect.equal(AssemblyEdit.users(assigned, key), 1);
  final layer = added.binding.value.assembly[0].layer[0].header.id ?? "";
  final thicker = AssemblyEdit.edit(assigned, layer, "Board", 25).unwrap();
  final a = ResolvedFraming(assigned.building).cassettes[0];
  final b = ResolvedFraming(thicker.building).cassettes[0];
  Expect.equal(b.roof.spec.thickness, 300);
  closeCover(a.origin.z, b.origin.z);
  closeCover(b.roof.peak() - a.roof.peak(), 7 / b.normal.z);
  Expect.equal(a.schedule.length, b.schedule.length);
  Expect.that(FramingPipeline.load(base.binding.document.source.replace("pitch = 20",
    "pitch = 20 ventGap = 40mm"), extensions: MepAuthoring.extensions()).isErr());
  Expect.that(FramingPipeline.load(base.binding.document.source.replace("pitch = 20",
    'pitch = 20 cassetteCover = "missing"'), extensions: MepAuthoring.extensions()).isErr());
}
