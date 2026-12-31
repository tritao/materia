package materia.building.delivery;

import materia.arch.Plan;
import materia.bim.core.Building;
import materia.building.BuildingSteel.BuildingSteelContributor;
import materia.building.BuildingSteel.BuildingSteelFinding;
import materia.building.BuildingSteel.BuildingSteelReport;
import materia.building.BuildingSteel.BuildingSteelTakeoff;
import materia.building.HousingCost;
import materia.framing.ConnectionAudit;
import materia.framing.ManufacturingAudit;
import materia.framing.ResolvedFraming;
import materia.supply.SupplyAccounting.QuantityAccount;

/** Light-gauge steel framing from `materia.framing` as a building's structural steel. */
class FramingSteel implements BuildingSteelContributor {
  public function new() {}

  /** A connection audit in the terms of the building checks. */
  public static function report(audit:ConnectionAudit):BuildingSteelReport
    return BuildingSteelReport(audit.errors, audit.summary(), [for (f in audit.findings)
      BuildingSteelFinding(f.severity, f.code, f.host, f.member, f.connection, f.detail)]);

  public function connected(building:Building):Bool return ResolvedFraming.connected(building);

  public function audit(building:Building):BuildingSteelReport
    return report(ConnectionAudit(ResolvedFraming(building)));

  public function takeoff(plan:Plan):Result<BuildingSteelTakeoff, String> {
    final frame = ResolvedFraming(plan.building);
    final measures = try HousingTakeoff.read(plan, frame);
    final manufactured = ManufacturingAudit.resolve(frame);
    return Ok(BuildingSteelTakeoff(measures, manufactured.kg, manufactured.roofKg));
  }

  public function accounting(plan:Plan, cost:HousingCost, option:String,
      revision:String):Result<QuantityAccount, String>
    return HousingAccounting.read(plan, cost, option:, revision:);
}
