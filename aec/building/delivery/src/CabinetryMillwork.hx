package materia.building.delivery;

import materia.arch.Plan;
import materia.building.BuildingMillworkSummary;
import materia.building.BuildingMillworkSummary.BuildingMillworkContributor;
import materia.building.BuildingMillworkSummary.BuildingMillworkIssue;
import materia.building.BuildingMillworkSummary.BuildingMillworkOrigin;
import materia.building.BuildingReportView.IssueSeverity;
import materia.cabinetry.BuildingMillwork;
import materia.cabinetry.BuildingMillwork.BuildingMillworkReport;
import materia.cabinetry.CabinetMepAudit.MepIssueSeverity;
import materia.cabinetry.KitchenCabinetBlueprint;
import materia.component.ComponentDescriptor;
import materia.framing.authoring.FramingAuthoring;

/** The cabinet runs and kitchens of `materia.cabinetry` as a building's millwork. */
class CabinetryMillwork implements BuildingMillworkContributor {
  public function new() {}

  /** A millwork report in the terms of the building checks. */
  public static function summaryOf(report:BuildingMillworkReport):BuildingMillworkSummary {
    var hardwareCount = 0;
    for (item in report.hardware.items) hardwareCount += item.quantity;
    final hardware = report.hardware;
    return BuildingMillworkSummary(report.units.length, report.panelCount(), report.sheetCount(),
      report.utilizationPercent(), report.nestingError, hardwareCount, hardware.totalEdgeBandingM, hardware.hingeCount,
      hardware.drawerSlidePairs, hardware.handleCount, hardware.shelfPinCount, hardware.plinthLegCount,
      [for (i in report.mepIssues) BuildingMillworkIssue(i.severity == MepIssueSeverity.Error
      ? IssueSeverity.Error : IssueSeverity.Warning, i.code, i.unitId,
      i.serviceId, i.message)],
      [for (o in report.origins) BuildingMillworkOrigin(o.unitId, o.label, o.levelId, o.levelLabel, o.hostId,
      o.hostLabel)],
      report.hasMillwork() ? BuildingMillwork.summaryMarkdown(report) : "");
  }

  public function summarize(plan:Plan):BuildingMillworkSummary
    return summaryOf(BuildingMillwork.analyze(plan, framing: FramingAuthoring.extension()));

  public function kitchenCabinetBlueprint():ComponentDescriptor return KitchenCabinetBlueprint.descriptor();
}
