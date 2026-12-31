package materia.building;

import materia.arch.FramingExtension;
import materia.building.BuildingMillworkSummary.BuildingMillworkContributor;
import materia.building.BuildingRules.BuildingCodeRuleSet;
import materia.building.BuildingSteel.BuildingSteelContributor;

/**
 * The vertical and country knowledge that building checks, budgets and lockfiles are made with. The building core has
 * none of its own: every part left out is simply not checked, measured or priced.
 * `materia.building.delivery.AecBuildingDefaults.domains()` has them all.
 */
struct BuildingDomains {
  /** The structural framing that building sources are loaded and routed with. */
  public final framing:Null<FramingExtension> = null;
  public final rules:Array<BuildingCodeRuleSet> = [];
  public final steel:Null<BuildingSteelContributor> = null;
  public final millwork:Null<BuildingMillworkContributor> = null;

  /** What the rule sets are called together, for summaries. */
  public function rulesTitle():String
    return rules.length == 0 ? "building code rules" : [for (set in rules) set.title()].join(", ");
}
