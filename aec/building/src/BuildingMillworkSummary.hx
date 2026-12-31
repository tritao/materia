package materia.building;

import materia.arch.Plan;
import materia.building.BuildingReportView.IssueSeverity;
import materia.component.ComponentDescriptor;

/** One finding of the cabinetry-vs-services coordination audit. */
struct BuildingMillworkIssue {
  public final severity:IssueSeverity;
  public final code:String;
  public final unitId:String;
  public final serviceId:String;
  public final message:String;
}

/** The storey and wall or room that one millwork unit is in. */
struct BuildingMillworkOrigin {
  public final unitId:String;
  public final label:String;
  public final levelId:String;
  public final levelLabel:String;
  public final hostId:String;
  public final hostLabel:String;
}

/** What a building's cabinetry comes to: units, sheets, hardware and coordination findings. */
struct BuildingMillworkSummary {
  public final unitCount:Int;
  /** Panels to cut, over every unit. */
  public final panelCount:Int;
  public final sheetCount:Int;
  public final utilizationPercent:Float;
  /** Why the panels do not nest on sheet stock, or null when they do. */
  public final nestingError:Null<String>;
  public final hardwareCount:Int;
  public final edgeBandingM:Float;
  public final hingeCount:Int;
  public final drawerSlidePairs:Int;
  public final handleCount:Int;
  public final shelfPinCount:Int;
  public final plinthLegCount:Int;
  public final issues:Array<BuildingMillworkIssue>;
  public final origins:Array<BuildingMillworkOrigin>;
  /** The boards, edge banding and hardware as Markdown. */
  public final markdown:String;

  /** The summary of a building without cabinetry. */
  public static function empty():BuildingMillworkSummary
    return BuildingMillworkSummary(0, 0, 0, 0.0, null, 0, 0.0, 0, 0, 0, 0, 0, [], [], "");

  public function hasMillwork():Bool return unitCount > 0;

  public function mepErrorCount():Int return issues.count(i -> i.severity == IssueSeverity.Error);

  public function mepWarningCount():Int return issues.count(i -> i.severity == IssueSeverity.Warning);
}

/** Cabinetry: what a building's cabinet runs and kitchens come to. Without one a building has no millwork. */
interface BuildingMillworkContributor {
  function summarize(plan:Plan):BuildingMillworkSummary;

  /** The component that each modelled kitchen cabinet is pinned to in a kit lockfile. */
  function kitchenCabinetBlueprint():ComponentDescriptor;
}
