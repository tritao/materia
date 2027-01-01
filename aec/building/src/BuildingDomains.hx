package materia.building;

import materia.arch.BuildingExtension;
import materia.arch.FramingExtension;
import materia.arch.MepExtension;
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
  /** The MEP router that declared circuits and pipes are routed with. */
  public final mep:Null<MepExtension> = null;
  public final rules:Array<BuildingCodeRuleSet> = [];
  public final steel:Null<BuildingSteelContributor> = null;
  public final millwork:Null<BuildingMillworkContributor> = null;

  /** The building extensions that sources are loaded with. */
  public function extensions():Array<BuildingExtension> {
    final out:Array<BuildingExtension> = [];
    if (framing != null) out.push(framing);
    if (mep != null) out.push(mep);
    return out;
  }

  /** What the rule sets are called together, for summaries. */
  public function rulesTitle():String
    return rules.length == 0 ? "building code rules" : [for (set in rules) set.title()].join(", ");
}
