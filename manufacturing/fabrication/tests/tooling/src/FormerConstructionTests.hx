import materia.tooling.ToolingCodec;
import materia.tooling.ToolingRecipe;
import materia.tooling.casting.FormerConstruction;
import materia.tooling.casting.MoldPanels;

class FormerConstructionTests {
  public static function run(recipe:ToolingRecipe):Void {
    var assertions = 0;
    function check(ok:Bool, message:String):Void {
      assertions++;
      if (!ok) throw message;
    }
    final stocks = recipe.former.stocks;
    final thin = FormerConstruction.solidStock(stocks, 8, 100, 100);
    final faced = FormerConstruction.solidStock(stocks, 20, 100, 100);
    check(thin != null && thin.measuredThickness == 17.8, "shallow former selects the declared panel-family sheet");
    check(faced != null && faced.measuredThickness == 25, "20 mm former selects the next declared sheet to face");
    check(FormerConstruction.solidStock(stocks, 120, 111, 110) == null,
      "tall former selects panel construction instead of a glued stack");
    check(FormerConstruction.solidStock(stocks, 8, 5000, 100) == null,
      "a solid blank must fit the declared sheet footprint");
    final reversed = stocks.copy();
    reversed.reverse();
    check(ToolingCodec.canonical(FormerConstruction.solidStock(reversed, 20, 100, 100))
      == ToolingCodec.canonical(faced),
      "stock declaration order cannot select a different former blank");
    final copiedRecipe = ToolingCodec.copyRecipe(recipe);
    final shellRecipe:ToolingRecipe = {
      former: copiedRecipe.former,
      featureRules: copiedRecipe.featureRules,
      designReview: copiedRecipe.designReview,
      id: copiedRecipe.id,
      revision: copiedRecipe.revision,
      panel: copiedRecipe.panel,
      core: copiedRecipe.core,
      jointClearance: copiedRecipe.jointClearance,
      jointLiningAllowance: copiedRecipe.jointLiningAllowance,
      jointMachiningAllowance: copiedRecipe.jointMachiningAllowance,
      hardware: copiedRecipe.hardware,
      coreWireAxis: copiedRecipe.coreWireAxis,
      adhesiveLineThickness: copiedRecipe.adhesiveLineThickness,
      mixDensityKgM3: copiedRecipe.mixDensityKgM3,
      steelDensityKgM3: copiedRecipe.steelDensityKgM3,
      handlingLoadFactor: copiedRecipe.handlingLoadFactor,
      linerThickness: copiedRecipe.linerThickness,
      routerDiameter: copiedRecipe.routerDiameter,
      minimumLigament: 2,
      resinSpec: copiedRecipe.resinSpec,
      releaseSystem: copiedRecipe.releaseSystem,
      adhesiveSpec: copiedRecipe.adhesiveSpec,
      processEvidence: copiedRecipe.processEvidence
    };
    final shell = MoldPanels.formerBox("former-test", 111, 110, 120, shellRecipe);
    check(shell.members.length == 5 && shell.joints.length == 6,
      "hollow former has one cap and four repairable rabbeted walls");
    check(!shell.members.any(member -> member.panel.id.contains("bottom")),
      "withdrawal side has no closing panel");
    for (joint in shell.joints) {
      check(joint.closure
        == materia.tooling.panel.PanelJoints.PanelClosure.InternalPocketScrews,
        "former closure uses the shared removable bolt-joint record");
    }
    println('FormerConstructionTests: $assertions assertions passed');
  }
}
