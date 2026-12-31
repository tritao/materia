package materia.building;

import materia.arch.Plan;
import materia.bim.core.Building;
import materia.supply.SupplyAccounting.QuantityAccount;

/** One finding of a structural steel connection audit. */
struct BuildingSteelFinding {
  /** `"error"`, `"warning"`, `"review"` or `"info"`. */
  public final severity:String;
  public final code:String;
  public final host:String;
  public final member:String;
  public final connection:String;
  public final detail:String;
}

/** The result of a structural steel connection audit. */
struct BuildingSteelReport {
  public final errors:Int;
  public final summary:String;
  public final findings:Array<BuildingSteelFinding>;
}

/** The measured structural steel of a building, and the housing measures that depend on its framing. */
struct BuildingSteelTakeoff {
  public final measures:HousingMeasures;
  /** Shop-cut steel in kilograms. */
  public final shopKg:Float;
  /** Bought-in roof steel in kilograms. */
  public final roofKg:Float;
}

/** The layout of the panels ordered for the roof. */
interface BuildingRoofPanels {
  function material():String;
  function pieceCount():Int;
  function orderedM2():Float;
  /** The cut list of the panels. */
  function csv():String;
}

/** Structural framing: its audit, takeoff and housing accounting. Without one a building has no steel. */
interface BuildingSteelContributor {
  /** Whether the building has framing that an audit can read without being asked for. */
  function connected(building:Building):Bool;

  function audit(building:Building):BuildingSteelReport;

  function takeoff(plan:Plan):Result<BuildingSteelTakeoff, String>;

  /** Reconciles every framing member and priced line of `cost` for one assembly option (`"self"` or `"hired"`). */
  function accounting(plan:Plan, cost:HousingCost, option:String, revision:String):Result<QuantityAccount, String>;
}
