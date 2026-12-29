import CastingShopRecipe;
import materia.tooling.ToolingCodec;
import materia.tooling.panel.PanelJoints;

/** Regression against the delivered mill shop records before their extraction. */
class ShopRecipeTests {
  static var assertions = 0;
  static function same(actual:Null<Any>, expected:Null<Any>, label:String):Void {
    assertions++;
    if (ToolingCodec.canonical(actual) != ToolingCodec.canonical(expected)) {
      final expectedObj = materia.casting.CastingRecordCodec.asObject(expected);
      if (expectedObj != null) {
        for (entry in expectedObj) {
          final key = entry.name;
          final actualValue = materia.casting.CastingRecordCodec.rawField(actual, key);
          if (ToolingCodec.canonical(actualValue) != ToolingCodec.canonical(entry.value)) {
            throw "Shop extraction changed " + label + "." + key + ": "
              + ToolingCodec.canonical(actualValue) + " expected " + ToolingCodec.canonical(entry.value);
          }
        }
      }
      throw "Shop extraction changed "
        + label + ": " + ToolingCodec.canonical(actual) + " expected " + ToolingCodec.canonical(expected);
    }
  }
  public static function run(?referencePath:String):Void {
    assertions = 0;
    final path = referencePath
      ?? materia.machine.catalog.RepositoryRoot.path("manufacturing/machine/tests/tooling/shop-recipe-reference.json");
    final reference = materia.cad.parametric.DocumentCodec.parseJsonObject(std.fs.Files.readText(path).unwrap());
    var base = CastingShopRecipe.tooling("mill-base-panel-eps-review");
    for (name in ["base", "column"]) {
      final expected = reference.object(name + "Recipe") ?? throw "Shop reference missing " + name + "Recipe";
      final expectedId = expected.string("id") ?? throw name + " recipe missing id";
      var recipe = CastingShopRecipe.tooling(expectedId);
      // These allocation/axis choices belong to the casting, rather than the shop.
      final rules = expected.array("featureRules");
      if (rules == null) throw name + " recipe missing featureRules";
      final updatedRules = [for (rule in recipe.featureRules) {
        var next = rule;
        for (source in rules) {
          if (rule.kind == materia.casting.CastingRecordCodec.string(source, "kind")
            && rule.opening == materia.casting.CastingRecordCodec.string(source, "opening")) {
            final preferredAxis = source.asObject()?.string("preferredAxis");
            if (preferredAxis == null) throw name + " feature rule missing preferredAxis";
            next = {
              kind: rule.kind,
              opening: rule.opening,
              strategy: rule.strategy,
              priority: source.asObject()?.int("priority")
                ?? throw name + " feature rule missing priority",
              preferredAxis: cast(preferredAxis, materia.tooling.casting.CastingStrategies.WithdrawalAxis),
              useEPSAboveBoardThickness: rule.useEPSAboveBoardThickness
            };
          }
        }
        next;
      }];
      final coreWireAxis = expected.string("coreWireAxis");
      if (coreWireAxis == null) throw name + " recipe missing coreWireAxis";
      recipe = {
        former: recipe.former,
        featureRules: updatedRules,
        designReview: recipe.designReview,
        id: recipe.id,
        revision: recipe.revision,
        panel: recipe.panel,
        core: recipe.core,
        jointClearance: recipe.jointClearance,
        jointLiningAllowance: recipe.jointLiningAllowance,
        jointMachiningAllowance: recipe.jointMachiningAllowance,
        hardware: recipe.hardware,
        coreWireAxis: cast(coreWireAxis, materia.tooling.ToolingRecipe.CoreWireAxis),
        adhesiveLineThickness: recipe.adhesiveLineThickness,
        mixDensityKgM3: recipe.mixDensityKgM3,
        steelDensityKgM3: recipe.steelDensityKgM3,
        handlingLoadFactor: recipe.handlingLoadFactor,
        linerThickness: recipe.linerThickness,
        routerDiameter: recipe.routerDiameter,
        minimumLigament: recipe.minimumLigament,
        resinSpec: recipe.resinSpec,
        releaseSystem: recipe.releaseSystem,
        adhesiveSpec: recipe.adhesiveSpec,
        processEvidence: recipe.processEvidence
      };
      same(ToolingCodec.recipeRecord(ToolingCodec.copyRecipe(recipe)), expected, name + " recipe");
      if (name == "base") base = recipe;
    }
    same(CastingShopRecipe.fabrication(), reference.field("fabrication"), "fabrication inputs");
    same(CastingShopRecipe.compaction(), reference.field("compaction"), "compaction");
    same(CastingShopRecipe.process(base, "mill-base-process-review"), reference.field("process"),
      "process and compound");
    final aggregate = CastingShopRecipe.process(base, "aggregate-design-target").castability;
    final dg:Float = aggregate.maximumAggregateSizeMm ?? throw Exception("Missing maximum aggregate size mm");
    same(dg, 5, "declared aggregate design target");
    same(dg * aggregate.minimumWallAggregateRatio, 25, "wall and rib minimum");
    final passageRatio = aggregate.minimumPassageAggregateRatio
      ?? throw Exception("Missing minimum passage aggregate ratio");
    same(dg * passageRatio, 15, "flow passage minimum");
    same(dg + aggregate.steelAggregateMarginMm, 10, "steel cover minimum");
    same(Math.max(dg + aggregate.steelAggregateMarginMm, dg * aggregate.steelSpacingAggregateRatio),
      10,
      "separate steel spacing minimum");
    final expectedCam = reference.object("cam");
    final diameters = reference.array("panelToolDiametersMm");
    if (diameters == null) throw "Shop reference missing panelToolDiametersMm";
    final panels = [for (index in 0...diameters.length) {
      final panel = PanelJoints.blank("shop-test-" + index, 100, 100, base.panel);
      final op0 = panel.operations[0];
      panel.operations[0] = {
        id: op0.id,
        kind: op0.kind,
        contour: op0.contour,
        side: op0.side,
        setupId: op0.setupId,
        depth: op0.depth,
        through: op0.through,
        toolDiameter: diameters[index].asNumber() ?? throw "Shop reference has a non-number tool diameter",
        reliefToolDiameter: op0.reliefToolDiameter,
        accessVia: op0.accessVia
      };
      panel;
    }];
    final settings = CastingShopRecipe.cam(panels);
    final settingsObj = materia.casting.CastingRecordCodec.asObject(settings);
    if (expectedCam != null) {
      for (entry in expectedCam) {
        final key = entry.name;
        if (key == "lengthUnit"
          || key == "speedUnit" || key == "studyOnly" || key == "tools" || key == "travel") {
          continue;
        }
        same(settingsObj?.field(key), entry.value, "CAM " + key);
      }
    }
    same([for (tool in settings.tools) {
      number: tool.number, diameter: tool.diameter,
      nominalDiameter: tool.nominalDiameter, fluteLength: tool.fluteLength, stickOut: tool.stickOut, length: tool.length
    }], expectedCam?.field("tools"), "CAM tools");
    same({
      lower: {x: settings.travel.lower.x, y: settings.travel.lower.y, z: settings.travel.lower.z},
      upper: {x: settings.travel.upper.x, y: settings.travel.upper.y, z: settings.travel.upper.z}
    }, expectedCam?.field("travel"), "CAM travel");
    final other = CastingShopRecipe.tooling("independent-casting");
    final bp = base.panel;
    base = {
      former: base.former,
      featureRules: base.featureRules,
      designReview: base.designReview,
      id: base.id,
      revision: base.revision,
      panel: {
        materialSpec: "changed only in this test",
        nominalThickness: bp.nominalThickness,
        measuredThickness: bp.measuredThickness,
        thicknessVariation: bp.thicknessVariation,
        width: bp.width,
        height: bp.height,
        coatedFace: bp.coatedFace,
        allowedRotations: bp.allowedRotations,
        directionConstraint: bp.directionConstraint
      },
      core: base.core,
      jointClearance: base.jointClearance,
      jointLiningAllowance: base.jointLiningAllowance,
      jointMachiningAllowance: base.jointMachiningAllowance,
      hardware: base.hardware,
      coreWireAxis: base.coreWireAxis,
      adhesiveLineThickness: base.adhesiveLineThickness,
      mixDensityKgM3: base.mixDensityKgM3,
      steelDensityKgM3: base.steelDensityKgM3,
      handlingLoadFactor: base.handlingLoadFactor,
      linerThickness: base.linerThickness,
      routerDiameter: base.routerDiameter,
      minimumLigament: base.minimumLigament,
      resinSpec: base.resinSpec,
      releaseSystem: base.releaseSystem,
      adhesiveSpec: base.adhesiveSpec,
      processEvidence: base.processEvidence
    };
    same(other.panel.materialSpec, "coated particleboard", "independent recipe stock");
    println("Shared shop recipe: " + assertions + " assertions passed");
  }
}
