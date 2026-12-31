package materia.building;

import materia.arch.Plan;

/** How a building code rule came out. */
enum BuildingRuleStatus implements Equatable {
  Pass;
  Fail;
  /** The model cannot settle it. The designer decides. */
  Review;
}

/** One comparison of the model with a limit of a building code. */
struct BuildingRuleResult {
  public final rule:String;
  public final subject:String;
  public final found:String;
  public final required:String;
  public final lawTitle:String;
  public final article:String;
  public final status:BuildingRuleStatus;
}

/** The rules of one country's or client's building code, which a kit of its own brings. */
interface BuildingCodeRuleSet {
  function id():String;

  /** What the rules are called in reports, such as `Portuguese rules`. */
  function title():String;

  function evaluate(plan:Plan):Result<Array<BuildingRuleResult>, String>;
}
