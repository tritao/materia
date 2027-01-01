import materia.arch.RoofMoistureReview;
import materia.building.delivery.HousingTakeoff;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function moisture(source:String):Array<Array<String>> {
  final rows = RoofMoistureReview.csv(FramingPipeline.load(source,
    extensions: MepAuthoring.extensions()).unwrap()).unwrap().trim().split("\n");
  _ = rows.shift();
  return [for (row in rows) row.split(",")];
}

@:test function rimJoinsTheWallHeadToThePanel():Void {
  final roof = HouseFiles.load("housing-t2.hxon").building.roofs[0];
  final parts = roof.trim.filter(p -> p.id.contains(":derived:rim-"));
  Expect.equal(parts.length, 2);
  // Finished faces are 11149 x 8749 mm apart. Rings sit 6 mm behind them.
  final width = 11149.0 - 12;
  final depth = 8749.0 - 12;
  final ring = 2 * 80 * (width + depth) - 4 * 80 * 80;
  final insulation = parts.find(p -> p.layer.id == "de8") ?? throw Exception("Missing rim insulation");
  Expect.that(Math.abs(insulation.panels.area - ring) < 0.01);
  final cover = roof.trim.find(p -> p.covering) ?? throw Exception("Missing panel");
  for (part in parts) {
    for (face in part.panels.faces) {
      for (p in face) {
        // Each course starts at or above the 3000 mm wall head and ends under the panel.
        Expect.that(p.z >= 3000);
        final rise = Math.min(p.y - roof.south, roof.north - p.y) * roof.spec.pitch / 100;
        Expect.that(Math.abs(p.z - roof.low - rise) < 0.001);
      }
    }
  }
  Expect.that(Math.abs(cover.panels.faces[0][0].z - roof.surface.vertices[roof.surface.faces[0][0]].z
    - insulation.height) < 0.001);
}

@:test function warmRoofStaysAboveTheDewPoint():Void {
  final source = HouseFiles.source("housing-t2.hxon");
  final rows = moisture(source);
  Expect.equal(rows.length, 3);
  for (row in rows) Expect.equal(row[11], "OK");
  // The earlier build-up condenses on a freezing night even with a closed rim.
  final thick = moisture(source.replace('layer "Loft insulation" #da7 {\n      thickness = 45mm',
    'layer "Loft insulation" #da7 {\n      thickness = 160mm'));
  Expect.equal(thick[0][11], "REVIEW");
  Expect.equal(thick[2][11], "REVIEW");
  Expect.that(Float.parse(thick[2][7]).unwrap() > 100);
  final open = moisture(source.replace("rimAssembly = #de6", "rimAssembly = null"));
  for (row in open) Expect.equal(row[11], "REVIEW");
}

@:test function saturationMatchesReferencePoints():Void {
  Expect.that(Math.abs(RoofMoistureReview.saturation(0) - 610.5) < 0.1);
  Expect.that(Math.abs(RoofMoistureReview.saturation(20) - 2337) < 3);
  Expect.equal(RoofMoistureReview.room(20), 0.85 * RoofMoistureReview.saturation(20));
}

@:test function rimRejectsUnsupportedRoofs():Void {
  final source = HouseFiles.source("housing-t2.hxon");
  Expect.that(FramingPipeline.load(source.replace("rimAssembly = #de6", 'rimAssembly = "missing"'),
    extensions: MepAuthoring.extensions()).isErr());
  Expect.that(FramingPipeline.load(source.replace("rimInset = 6mm", "rimInset = 6000mm"),
    extensions: MepAuthoring.extensions()).isErr());
  final before =
    HousingTakeoff.read(FramingPipeline.load(Embed.text("../../examples/housing-t2-m2.hxon"),
    extensions: MepAuthoring.extensions()).unwrap()).unwrap();
  Expect.equal(before.get("roof_rim_m2"), 0.0);
}
