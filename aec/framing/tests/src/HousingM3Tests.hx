import materia.arch.ServiceLayout;
import materia.arch.ServiceReview;
import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.delivery.HousingTakeoff;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function canonicalT2KeepsCoordinatedServicesAndExactSteelDeltaFromM2():Void {
  final before = FramingPipeline.load(Embed.text("../../examples/housing-t2-m2.hxon"),
    extensions: MepAuthoring.extensions()).unwrap();
  final after = HouseFiles.load("housing-t2.hxon");
  Expect.equal(ServiceReview.clashes(after).unwrap().length, 0);
  final routes = ServiceLayout.resolve(after).unwrap();
  Expect.that(routes.length >= 30);
  final m = HousingTakeoff.read(after).unwrap();
  final cost = HousingCost(m, HousingPrices.parse(HousingPrices.defaults()).unwrap());
  Expect.that(cost.get("self_house") > 120000.0);
  final delta = m.get("steel_kg") - HousingTakeoff.read(before).unwrap().get("steel_kg");
  Expect.that(Math.abs(delta + 0.530434) < 0.0005);
}

@:test function telecomIsItsOwnTree():Void {
  final source = HouseFiles.source("housing-t2.hxon");
  // Removing the telecom cabinet breaks the ITED telecom tree.
  Expect.that(FramingPipeline.load(source.replace('device = "cabinet"', ""),
    extensions: MepAuthoring.extensions()).isErr());
  // Putting a power circuit on a telecom outlet is rejected.
  Expect.that(FramingPipeline.load(source.replace('device = "outlet"', 'device = "outlet" circuit = "03"'),
    extensions: MepAuthoring.extensions()).isErr());
}

@:test function canonicalT2TurnsEachLayerAtAllFourCorners():Void {
  final level = HouseFiles.load("housing-t2.hxon").building.storeys[0];
  var turns = 0;
  for (wall in level.walls) {
    final parts = materia.framing.WallSheathing.faces(wall, level);
    for (p in parts) {
      if (p.face == "wrap-return") {
        final c = p.component;
        final start = c.id.contains("/start/");
        final face = parts.find(f -> f.component.id == c.id.replace("wrap-return", "wrap-face"))
          ?? throw Exception("Missing corner face");
        final a = face.component;
        final sign = wall.exteriorPositive ? 1 : -1;
        Expect.equal(start ? c.along : c.along + c.width, start ? a.along : a.along + a.width);
        Expect.equal(sign * c.offset + c.depth / 2, sign * a.offset - a.depth / 2);
        Expect.equal(c.depth / 2 - sign * c.offset, 89.0);
        Expect.equal(start ? a.along + a.width : wall.span() - a.along, 98.0);
        Expect.that(c.along >= 0 && c.along + c.width <= wall.span());
        turns++;
      }
    }
  }
  Expect.equal(turns, 12);
}

@:test function canonicalT2FitsNominalProductsInsideLargerLinedCuts():Void {
  final source = HouseFiles.source("housing-t2.hxon");
  final level = FramingPipeline.load(source, extensions: MepAuthoring.extensions()).unwrap().building.storeys[0];
  var count = 0;
  for (wall in level.walls) {
    for (o in wall.openings) {
      final cut = o.framingCut();
      final gap = wall.assembly.id == "c2" ? 10 : 0;
      Expect.equal(cut.along, o.along - gap);
      Expect.equal(cut.width, o.width + 2 * gap);
      Expect.equal(cut.cutBase(), o.cutBase() - gap);
      Expect.equal(cut.sill + cut.height, o.sill + o.height + gap);
      if (gap > 0) count++;
    }
  }
  Expect.equal(count, 8);
  for (value in ["-1mm", "140mm"]) {
    Expect.that(FramingPipeline.load(source.replace("installationGap = 10mm", "installationGap = " + value),
      extensions: MepAuthoring.extensions()).isErr());
  }
}
