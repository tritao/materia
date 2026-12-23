import materia.tooling.ToolingCodec;
import materia.tooling.panel.PanelJoints;

/** Regression against the delivered mill shop records before their extraction. */
class ShopRecipeTests {
  static var assertions = 0;
  static function same(actual:Dynamic, expected:Dynamic, label:String):Void {
    assertions++;
    if (ToolingCodec.canonical(actual) != ToolingCodec.canonical(expected)) {
      var expectedObj = materia.casting.CastingRecordCodec.asObject(expected);
      if (expectedObj != null) {
        for (entry in expectedObj) {
          var key = entry.name;
          var actualValue = materia.casting.CastingRecordCodec.rawField(actual, key);
          if (ToolingCodec.canonical(actualValue) != ToolingCodec.canonical(entry.value))
            throw "Shop extraction changed " + label + "." + key + ": "
              + ToolingCodec.canonical(actualValue) + " expected " + ToolingCodec.canonical(entry.value);
        }
      }
      throw "Shop extraction changed "
        + label + ": " + ToolingCodec.canonical(actual) + " expected " + ToolingCodec.canonical(expected);
    }
  }
  public static function run(?referencePath:String):Void {
    assertions = 0;
    var path = referencePath != null ? referencePath
      : machinekit.catalog.RepositoryRoot.path("machinekit/tests/tooling/shop-recipe-reference.json");
    var reference:Dynamic = cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(path).unwrap());
    var base = CastingShopRecipe.tooling("mill-base-panel-eps-review");
    for (name in ["base", "column"]) {
      var expected:Dynamic = name == "base" ? reference.baseRecipe : reference.columnRecipe;
      var expectedId:Null<String> = expected.id;
      if (expectedId == null) throw name + " recipe missing id";
      var recipe = CastingShopRecipe.tooling(expectedId);
      // These allocation/axis choices belong to the casting, rather than the shop.
      var rules:Null<Array<Dynamic>> = expected.featureRules;
      if (rules == null) throw name + " recipe missing featureRules";
      for (rule in recipe.featureRules) for (source in rules) if (rule.kind == source.kind
        && rule.opening == source.opening) {
        rule.priority = source.priority;
        var preferredAxis:Null<materia.tooling.casting.CastingStrategies.WithdrawalAxis> = source.preferredAxis;
        if (preferredAxis == null) throw name + " feature rule missing preferredAxis";
        rule.preferredAxis = preferredAxis;
      }
      var coreWireAxis:Null<materia.tooling.ToolingRecipe.CoreWireAxis> = expected.coreWireAxis;
      if (coreWireAxis == null) throw name + " recipe missing coreWireAxis";
      recipe.coreWireAxis = coreWireAxis;
      same(ToolingCodec.recipeRecord(ToolingCodec.copyRecipe(recipe)), expected, name + " recipe");
      if (name == "base") base = recipe;
    }
    same(CastingShopRecipe.fabrication(), reference.fabrication, "fabrication inputs");
    same(CastingShopRecipe.compaction(), reference.compaction, "compaction");
    same(CastingShopRecipe.process(base, "mill-base-process-review"), reference.process, "process and compound");
    var aggregate = CastingShopRecipe.process(base, "aggregate-design-target").castability;
    var dg:Float = cast aggregate.maximumAggregateSizeMm;
    same(dg, 5, "declared aggregate design target");
    same(dg * aggregate.minimumWallAggregateRatio, 25, "wall and rib minimum");
    same(dg * (cast aggregate.minimumPassageAggregateRatio:Float), 15, "flow passage minimum");
    same(dg + aggregate.steelAggregateMarginMm, 10, "steel cover minimum");
    same(Math.max(dg + aggregate.steelAggregateMarginMm, dg * aggregate.steelSpacingAggregateRatio),
      10,
      "separate steel spacing minimum");
    var expectedCam:Dynamic = reference.cam;
    var diameters:Null<Array<Float>> = reference.panelToolDiametersMm;
    if (diameters == null) throw "Shop reference missing panelToolDiametersMm";
    var panels = [for (index in 0...diameters.length) {
      var panel = PanelJoints.blank("shop-test-" + index, 100, 100, base.panel);
      panel.operations[0].toolDiameter = diameters[index];
      panel;
    }];
    var settings = CastingShopRecipe.cam(panels);
    var expectedCamObj = materia.casting.CastingRecordCodec.asObject(expectedCam);
    var settingsObj = materia.casting.CastingRecordCodec.asObject(settings);
    if (expectedCamObj != null) for (entry in expectedCamObj) {
      var key = entry.name;
      if (key == "lengthUnit"
        || key == "speedUnit" || key == "studyOnly" || key == "tools" || key == "travel") continue;
      same(settingsObj == null ? null : settingsObj.field(key), entry.value, "CAM " + key);
    }
    same([for (tool in settings.tools) {
      number: tool.number, diameter: tool.diameter,
      nominalDiameter: tool.nominalDiameter, fluteLength: tool.fluteLength, stickOut: tool.stickOut, length: tool.length
    }], expectedCam.tools, "CAM tools");
    same({
      lower: {x: settings.travel.lower.x, y: settings.travel.lower.y, z: settings.travel.lower.z},
      upper: {x: settings.travel.upper.x, y: settings.travel.upper.y, z: settings.travel.upper.z}
    }, expectedCam.travel, "CAM travel");
    var other = CastingShopRecipe.tooling("independent-casting");
    base.panel.materialSpec = "changed only in this test";
    same(other.panel.materialSpec, "coated particleboard", "independent recipe stock");
    println("Shared shop recipe: " + assertions + " assertions passed");
  }
}
