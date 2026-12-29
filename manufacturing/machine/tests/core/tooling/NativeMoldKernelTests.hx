import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingFeature;
import materia.casting.CastingPatterns as P;
import materia.casting.CastingRegion;

class NativeMoldKernelTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function near(actual:Float, expected:Float, message:String,
      tolerance:Float = 1e-6):Void check(Math.abs(actual - expected) < tolerance,
    message + ": " + actual + " vs " + expected);
  public static function main():Void {
    final kernel = materia.machine.tooling.NativeCastingMoldKernel();
    final block = CastingRegion.Placed({
      solid: Cut(materia.casting.CastingSolid.Box(20, 30, 40)),
      pose: F.translation(10, 20, 30)
    });
    var properties = kernel.moments(block);
    near(properties.volumeMm3, 24000, "native region volume");
    near(properties.firstMomentMm4.x, 240000, "first X moment uses placed geometry");
    near(properties.firstMomentMm4.y, 480000, "first Y moment uses placed geometry");
    near(properties.firstMomentMm4.z, 1200000, "first Z moment uses placed geometry");
    final p0 = properties.firstMomentMm4;
    properties = {volumeMm3: properties.volumeMm3, firstMomentMm4: {x: -1, y: p0.y, z: p0.z}};
    near(kernel.moments(block).firstMomentMm4.x, 240000, "cached facts are detached from callers");
    final empty = kernel.moments(CastingRegion.Difference(block, [block]));
    check(empty.volumeMm3 == 0 && empty.firstMomentMm4.x == 0 && empty.firstMomentMm4.y == 0
      && empty.firstMomentMm4.z == 0,
      "empty material has zero moments rather than an invented centroid");
    final section = kernel.prismaticSection(block, {x: 0, y: 0, z: 1}, 1e-7, "box-prism");
    check(section != null && section.contours.length == 1,
      "whole box is a proven prism, not only a matching middle slice");
    if (section == null) throw "Missing proven box prism";
    near(section.depth, 40, "prism depth comes from exact material extrema");
    final ring = CastingRegion.Difference(CastingRegion.Placed({
      solid: Cut(materia.casting.CastingSolid.Cylinder(40, 40)),
      pose: F.identity()
    }),
      [CastingRegion.Placed({solid: Cut(materia.casting.CastingSolid.Cylinder(20, 40)), pose: F.identity()})]);
    final annulus = kernel.prismaticSection(ring, {x: 0, y: 0, z: 1}, 1e-7, "annular-prism");
    check(annulus != null && annulus.contours.length == 2 && annulus.contours[1].depth == 1,
      "proven prism retains exact circular holes");
    final nested = CastingRegion.Union([
      ring,
      CastingRegion.Placed({solid: Cut(materia.casting.CastingSolid.Cylinder(10, 40)), pose: F.identity()})
    ]);
    final island = kernel.prismaticSection(nested, {x: 0, y: 0, z: 1}, 1e-7, "nested-material");
    check(island != null && island.contours.length == 3 && island.contours[2].depth == 2,
      "whole-solid reconstruction preserves a material island inside a circular hole");
    final removed = CastingRegion.Placed({
      solid: Cut(materia.casting.CastingSolid.Box(4, 5, 10)),
      pose: F.translation(18, 20, 35)
    });
    final added = CastingRegion.Placed({
      solid: Cut(materia.casting.CastingSolid.Box(4, 5, 10)),
      pose: F.translation(22, 20, 55)
    });
    final deceptive = CastingRegion.Union([CastingRegion.Difference(block, [removed]), added]);
    near(kernel.moments(deceptive).volumeMm3, 24000, "counterexample preserves volume and both end/middle sections");
    check(kernel.prismaticSection(deceptive, {x: 0, y: 0, z: 1}, 1e-7, "concealed-step") == null,
      "full symmetric difference catches material changes outside all three reference sections");
    final obliquePose = F.fromRotationMatrix(5, 7, 11, [0, 0, 1, 1, 0, 0, 0, 1, 0]);
    final obliquePrism = CastingRegion.Placed({
      solid: Prism(materia.casting.CastingProfiles.polygon([{x: 0, y: 0}, {x: 20, y: 0}, {x: 0, y: 20}]), 40),
      pose: obliquePose
    });
    final transverse = kernel.prismaticSection(obliquePrism, {x: 1, y: 0, z: 0}, 1e-7, "posed-triangle");
    check(transverse != null && transverse.contours.length == 1, "prism proof follows a placed extrusion axis");
    if (transverse == null) throw "Missing proven placed prism";
    near(transverse.depth, 40, "placed prism keeps its extrusion length");
    final baseDoc = SinglePocketSetup.document();
    final baseFeature = P.box("drafted-pocket", Lightening, [P.face("body.z-max")], 40, 30, 61, {z: 20});
    final feature:CastingFeature = {
      id: baseFeature.id,
      kind: baseFeature.kind,
      geometry: baseFeature.geometry,
      openings: baseFeature.openings,
      draft: {degrees: 2, axis: baseFeature.draft.axis},
      cornerRadius: baseFeature.cornerRadius,
      owner: baseFeature.owner,
      adjustable: baseFeature.adjustable
    };
    final baseInput = baseDoc.input;
    final input:materia.tooling.casting.CastingToolingInput = {
      id: baseInput.id,
      revision: baseInput.revision,
      lengthUnit: baseInput.lengthUnit,
      datumScheme: baseInput.datumScheme,
      interfaceContext: baseInput.interfaceContext,
      interfaces: baseInput.interfaces,
      envelope: [{
        id: "body",
        profile: [{x: -60.0, y: -50.0}, {x: 60.0, y: -50.0}, {x: 60.0, y: 50.0}, {x: -60.0, y: 50.0}],
        height: 80,
        pose: F.identity()
      }],
      features: [feature],
      postCureInserts: baseInput.postCureInserts,
      inserts: [],
      liftingPoints: baseInput.liftingPoints
    };
    final baseSetup = baseDoc.setup;
    var document:materia.tooling.ToolingDocument = {
      input: input,
      setup: {
        id: baseSetup.id,
        revision: baseSetup.revision,
        sourceFingerprint: materia.tooling.ToolingCodec.inputFingerprint(input),
        sourceToMold: F.fromRotationMatrix(5, -7, 100, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
        fillHeightMm: baseSetup.fillHeightMm,
        freeboardMm: baseSetup.freeboardMm
      },
      recipe: baseDoc.recipe
    };
    final offset = 60 * Math.tan(2 * Math.PI / 180);
    final removedVolume = 60 * (1200 - 70 * offset + 4 * offset * offset / 3);
    final removedZ = 80 * removedVolume - 3600 * (600 - 140 * offset / 3 + offset * offset);
    final resin = 960000 - removedVolume;
    final sourceCenter = (38400000 - removedZ) / resin;
    final mass = kernel.castingMass(document);
    near(mass.massKg, resin * document.recipe.mixDensityKgM3 * 1e-9, "drafted casting mass uses actual resin material");
    near(mass.centerOfMassMoldMm.x, 5, "casting center follows source-to-mold X placement");
    near(mass.centerOfMassMoldMm.y, -7, "casting center follows source-to-mold Y placement");
    near(mass.centerOfMassMoldMm.z,
      100 - sourceCenter,
      "casting center follows actual drafted cavity and inverted orientation");
    var returned = kernel.castingMass(document);
    final c0 = returned.centerOfMassMoldMm;
    returned = {massKg: returned.massKg, centerOfMassMoldMm: {x: c0.x, y: c0.y, z: -100}};
    near(kernel.castingMass(document).centerOfMassMoldMm.z,
      mass.centerOfMassMoldMm.z,
      "cached casting facts are detached from callers");
    final previous = materia.tooling.casting.CastingMoldPlanner.geometry;
    materia.tooling.casting.CastingMoldPlanner.setGeometry(kernel);
    try {
      final cavity = materia.tooling.casting.MoldRegions.feature(document, "drafted-pocket");
      near(materia.tooling.casting.MoldRegions.volume(cavity, "drafted-pocket"),
        removedVolume,
        "planner region uses the same derived source cavity in mold coordinates");
      near(kernel.resinIntersections(document, [cavity])[0],
        0,
        "source cavity contains no resin for datum collision checks");
      final candidate = materia.tooling.casting.MoldRegions.box({x: 45, y: 0, z: 40, width: 5, depth: 5, height: 20});
      near(kernel.resinIntersections(document, [candidate])[0], 500, "native datum checks intersect actual resin");
      final batch = kernel.resinIntersections(document, [candidate, cavity, candidate]);
      check(batch.length == 3, "one resin batch returns every fixture result");
      near(batch[0], 500, "batch keeps the first fixture result");
      near(batch[1], 0, "batch keeps the empty fixture result in order");
      near(batch[2], 500, "batch keeps repeated fixture queries");
      check(kernel.resinIntersections(document, []).length == 0, "empty fixture batch has no native work");
      final basePartial = materia.tooling.ToolingCodec.copy(document);
      final ps = basePartial.setup;
      final partial:materia.tooling.ToolingDocument = {
        input: basePartial.input,
        setup: {
          id: ps.id,
          revision: ps.revision,
          sourceFingerprint: ps.sourceFingerprint,
          sourceToMold: ps.sourceToMold,
          fillHeightMm: 50,
          freeboardMm: ps.freeboardMm
        },
        recipe: basePartial.recipe
      };
      near(kernel.resinIntersections(partial, [candidate])[0],
        250,
        "datum/resin intersection stops at the declared fill height");
      final triangle = CastingRegion.Placed({
        solid: Prism(materia.casting.CastingProfiles.polygon([{x: 0, y: 0}, {x: 20, y: 0}, {x: 0, y: 20}]), 40),
        pose: F.identity()
      });
      near(materia.tooling.casting.MoldRegions.volume(triangle, "triangle"),
        8000,
        "non-box planning volume uses exact geometry");
      final corner = materia.tooling.casting.MoldRegions.box({x: 17, y: 17, z: 10, width: 2, depth: 2, height: 5});
      check(!materia.tooling.casting.MoldRegions.overlaps(triangle, corner, 0, "triangle-corner"),
        "overlapping stock bounds cannot create a false material collision");
      final handling = materia.tooling.casting.CastHandling.moments(document);
      near(handling.massKg, mass.massKg, "handling uses the exact non-box kernel rather than stock bounds");
      near(handling.centerOfMassMoldMm.z, mass.centerOfMassMoldMm.z, "handling preserves the exact non-box center");
    } catch (error:Exception) {
      materia.tooling.casting.CastingMoldPlanner.setGeometry(previous);
      throw error;
    }
    materia.tooling.casting.CastingMoldPlanner.setGeometry(previous);
    final dr = document.recipe;
    document = {
      input: document.input,
      setup: document.setup,
      recipe: {
        former: dr.former,
        featureRules: dr.featureRules,
        designReview: dr.designReview,
        id: dr.id,
        revision: dr.revision,
        panel: dr.panel,
        core: dr.core,
        jointClearance: dr.jointClearance,
        jointLiningAllowance: dr.jointLiningAllowance,
        jointMachiningAllowance: dr.jointMachiningAllowance,
        hardware: dr.hardware,
        coreWireAxis: dr.coreWireAxis,
        adhesiveLineThickness: dr.adhesiveLineThickness,
        mixDensityKgM3: dr.mixDensityKgM3 / 2,
        steelDensityKgM3: dr.steelDensityKgM3,
        handlingLoadFactor: dr.handlingLoadFactor,
        linerThickness: dr.linerThickness,
        routerDiameter: dr.routerDiameter,
        minimumLigament: dr.minimumLigament,
        resinSpec: dr.resinSpec,
        releaseSystem: dr.releaseSystem,
        adhesiveSpec: dr.adhesiveSpec,
        processEvidence: dr.processEvidence
      }
    };
    near(kernel.castingMass(document).massKg, mass.massKg / 2, "density changes cannot reuse stale mass facts");
    println("NativeMoldKernelTests: " + assertions + " assertions passed");
  }
}
