package materia.bim.ui;

import materia.arch.Plan;
import materia.bim.core.CabinetRun;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.building.BuildingMillwork;
import materia.cabinetry.CabinetMepAudit;
import materia.cabinetry.CabinetMepAudit.CabinetMepIssue;
import materia.cabinetry.CabinetMepAudit.MepAuditConfig;
import materia.cabinetry.CabinetMepAudit.MepAuditInput;
import materia.cabinetry.CabinetModel;
import materia.cabinetry.CabinetUnits;
import materia.cabinetry.CabinetUnits.BaseCabinetSpec;
import materia.cabinetry.CabinetUnits.CabinetHardware;
import materia.cabinetry.CabinetUnits.HardwareSchedule;
import materia.cabinetry.CabinetUnits.MillworkKind;
import materia.cabinetry.CabinetUnits.MillworkUnit;
import materia.cabinetry.CabinetUnits.PanelPiece;
import materia.cabinetry.PanelNesting;
import materia.cabinetry.PanelNesting.SheetBoardSpec;
import materia.cabinetry.PanelNesting.SheetCuttingMode;
import std.Observable;

enum ClearanceLevel implements Equatable {
  Clear;
  Tight;
  Clash;
}

/** What the Cabinets tool places next, backed by `CabinetUnits` and `CabinetMepAudit`. Owned per session. */
class CabinetToolState implements Observable {
  public var countText:String = "3";
  public var side:String = "positive";
  public var kind:MillworkKind = Base;
  public var cuttingMode:SheetCuttingMode = CncRouter;

  public function new() {}

  /** Sheet-stock board specification derived from `cuttingMode` (`CncRouter` = 8 mm, `PanelSaw` = 4 mm). */
  public function boardSpec():SheetBoardSpec return SheetBoardSpec.forMode(cuttingMode);

  /** Stable Inspector/UI key for `mode`. */
  public static function cuttingModeKey(mode:SheetCuttingMode):String return switch mode {
    case CncRouter: "cnc";
    case PanelSaw: "saw";
  };

  /** Parse a UI cutting-mode key (`"cnc"` or `"saw"`), defaulting to `CncRouter`. */
  public static function parseCuttingMode(key:String):SheetCuttingMode return switch key {
    case "saw": PanelSaw;
    default: CncRouter;
  };

  /** The typed number of cabinets, or zero when it is not a positive whole number. */
  public function count():Int {
    final typed = Int.parse(countText.trim()).unwrapOr(0);
    return typed > 0 ? typed : 0;
  }

  /** Build typed `MillworkUnit` previews for the current cabinet count and kind. */
  public function previewUnits():Array<MillworkUnit> {
    final n = count();
    if (n <= 0) return [];
    final out:Array<MillworkUnit> = [];
    final unitKind:MillworkKind = switch kind {
      case Base | SinkBase | HobBase | DrawerBase: kind;
      default: Base;
    };
    for (i in 0...n) {
      final idx = i + 1;
      final spec = BaseCabinetSpec('preview/cab_$idx', label: 'Cabinet $idx', kind: unitKind,
        widthMm: CabinetModel.STANDARD_WIDTH_MM, depthMm: CabinetModel.STANDARD_DEPTH_MM,
        heightMm: CabinetModel.STANDARD_HEIGHT_MM, plinthHeightMm: 150.0,
        drawerCount: unitKind == DrawerBase ? 3 : 0);
      if (CabinetUnits.baseCabinet(spec) is Ok(unit)) out.push(unit);
    }
    return out;
  }

  /** Summarized hardware and edge-banding schedule for the pending cabinet run. */
  public function previewHardware():HardwareSchedule
    return CabinetHardware.summarize(previewUnits());

  /** Estimated nested sheet count for the pending cabinet run under `cuttingMode`. */
  public function previewSheetCount():Int {
    final panels:Array<PanelPiece> = [];
    for (unit in previewUnits()) {
      for (p in unit.panels) panels.push(p);
    }
    if (panels.length == 0) return 0;
    return switch PanelNesting.nest(panels, boardSpec()) {
      case Ok(res): res.sheetCount;
      case Err(_): 0;
    };
  }

  /** The worst of some findings with how many there are, for a badge beside the cabinets. */
  public static function clearance(issues:Array<CabinetMepIssue>):{label:String, level:ClearanceLevel} {
    final clashes = issues.count(i -> i.severity == Error);
    if (clashes > 0) return {label: clashes == 1 ? "MEP clash" : '$clashes MEP clashes', level: Clash};
    if (issues.length > 0)
      return {label: issues.length == 1 ? "Tight clearance" : '${issues.length} tight clearances', level: Tight};
    return {label: "MEP clear", level: Clear};
  }

  /** Live `CabinetMepAudit` clearance check for placing the current run along `wall`. */
  public function auditWall(plan:Plan, storey:Storey, wall:Wall, alongMm:Int = 0,
      ?config:MepAuditConfig):Array<CabinetMepIssue> {
    final n = count();
    if (n <= 0) return [];
    final probe = CabinetRun("preview-run", "Preview Run", alongMm, n, side == "positive");
    final derived = BuildingMillwork.deriveWallCabinetRun(storey, wall, probe, kind);
    if (derived.placed.length == 0) return [];
    final points = BuildingMillwork.mepServicePoints(plan);
    return CabinetMepAudit.audit(MepAuditInput(derived.placed, plan.building.serviceBoxes,
      plan.building.serviceFrames, points, config ?? MepAuditConfig()));
  }
}
