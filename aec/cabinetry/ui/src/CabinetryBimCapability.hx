package materia.cabinetry.ui;

import materia.bim.ui.BimCapabilities.BuildingDomainContributor;
import materia.building.BuildingDomains;
import materia.building.delivery.CabinetryMillwork;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import materia.arch.CabinetEdit;
import materia.arch.Plan;
import materia.bim.core.Building;
import materia.bim.core.CabinetRun;
import materia.bim.core.CabinetRun.CabinetSlotKind;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallContribution;
import materia.bim.ui.ArchitectureInspector;
import materia.bim.ui.ArchitectureSession;
import materia.bim.ui.BimCapabilities.CabinetCutPanel;
import materia.bim.ui.BimCapabilities.CabinetPlacementSettings;
import materia.bim.ui.BimCapabilities.CabinetUiContributor;
import materia.bim.ui.BimCapabilities.PlanClearance;
import materia.bim.ui.BimCapabilities.WallContributionCapability;
import materia.cabinetry.BaseCabinets;
import materia.cabinetry.CabinetMepAudit.MepIssueSeverity;
import materia.cabinetry.CabinetUnits.MillworkKind;
import materia.cabinetry.PanelNesting.SheetCuttingMode;
import materia.cabinetry.ui.CabinetRunView.CabinetRunOptions;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.text.Numbers;

/** Base and wall cabinets as the building editor sees them: their panels, placement, Inspector rows and cut list. */
class CabinetryBimCapability implements WallContributionCapability implements CabinetUiContributor implements BuildingDomainContributor {
  public function new() {}

  public function contribute(domains:BuildingDomains):BuildingDomains
    return domains with {millwork: CabinetryMillwork()};

  public function namedWallContributions():ReadonlyMap<String, WallContribution> {
    final none = Map<String, WallContribution>();
    return none;
  }

  public function additiveWallContributions():ReadonlyArray<WallContribution> return [BaseCabinets()];

  public function placementSettings(state:ArchitectureSession):CabinetPlacementSettings
    return CabinetToolState.of(state);

  public function clearance(state:ArchitectureSession, storey:Storey, wall:Wall, along:Int):PlanClearance
    return CabinetToolState.clearance(CabinetToolState.of(state).auditWall(state.plan, storey, wall, along));

  public function cutPanels(storey:Storey, wall:Wall, run:CabinetRun):Array<CabinetCutPanel>
    return [for (part in BaseCabinets.partsForRun(wall, storey, run))
      CabinetCutPanel(part.component.label, part.length, part.width, part.thickness, part.material)];

  public function cutList(building:Building):String return BaseCabinets.cutList(building);

  public function inspectWall(ctx:ArchitectureInspector.InspectContext, selected:String, l:Storey, w:Wall,
      id:String):Void {
    final state = ctx.state;
    final plan = ctx.plan;
    final result = ctx.result;
    final runViews = [
      for (r in w.allCabinetRuns()) {
        run: r,
        view: CabinetRunView(l, w, r, state.generation(), ctx.revision,
          CabinetRunOptions(plan, CabinetToolState.of(state).cuttingMode))
      }
    ];
    if (selected != "hxon:" + id) {
      for (entry in runViews) {
        final panel = entry.view.selected(selected);
        if (panel == null) continue;
        final part = panel.part;
        final at = panel.world;
        ArchitectureInspector.reading(result, "cabinet.panel", "Panel",
          part.component.label.split(" / ").pop() ?? "", "Cabinet panel");
        ArchitectureInspector.reading(result, "cabinet.number", "Cabinet",
          part.cabinet + " of " + entry.run.slotCount(), "Cabinet panel");
        ArchitectureInspector.reading(result, "cabinet.blank", "Blank",
          part.length + " × " + part.width + " × " + part.thickness + " mm", "Cabinet panel");
        ArchitectureInspector.reading(result, "cabinet.material", "Material", part.material, "Cabinet panel");
        ArchitectureInspector.reading(result, "cabinet.identical", "Identical blanks",
          entry.view.identical(part) + " in this run", "Cabinet panel");
        ArchitectureInspector.reading(result, "cabinet.centre", "Centre",
          [for (v in [at.x, at.y, at.z]) v.roundTo(1)].join(", ") + " mm", "Cabinet panel");
        break;
      }
    }
    for (i in 0...runViews.length) {
      final entry = runViews[i];
      appendCabinetRunSummary(result, state, plan, entry.run, entry.view, i == 0);
    }
  }

  static function appendCabinetRunSummary(result:Array<PropertyDescriptor>, state:ArchitectureSession,
      plan:Plan, run:CabinetRun, view:CabinetRunView, primary:Bool):Void {
    final group = if (primary && !run.isWallRun()) "Millwork & MEP"
      else if (run.isWallRun()) 'Wall run · ${run.label != "" ? run.label : run.id}'
      else 'Millwork · ${run.label != "" ? run.label : run.id}';
    final prefix = primary ? "cabinet" : 'cabinet.${run.id}';
    final hw = view.hardware;
    final ctCount = view.units.count(u -> u.kind == MillworkKind.Countertop);
    final cabCount = view.units.length - ctCount;
    final unitSummary = if (run.isWallRun()) {
      '${view.units.length} ($cabCount wall @ ${run.elevationMm} mm)';
    } else if (run.slots.length > 0) {
      final ctText = if (ctCount == 0) "no worktop" else if (ctCount == 1) "worktop" else '$ctCount worktops';
      '${view.units.length} ($cabCount units + $ctText)';
    } else {
      '${view.units.length} (${run.count} base + worktop)';
    };
    ArchitectureInspector.reading(result, '$prefix.units', "Units", unitSummary, group);
    if (run.slots.length > 0) {
      final mix = [for (s in run.slots) '${s.kind.rawValue} ${s.widthMm}mm'].join(", ");
      ArchitectureInspector.reading(result, '$prefix.mix', "Unit mix", mix, group);
    }
    ArchitectureInspector.reading(result, '$prefix.panels', "Cut panels", '${view.panelCount}', group);
    if (primary) {
      final modeOpts = PropertyDescriptorOptions {
        category = group,
        recordHistory = false,
        options = [
          PropertyOption("cnc", "CNC router (8 mm)"),
          PropertyOption("saw", "Panel saw (4 mm)")
        ]
      };
      result.push(PropertyDescriptor("cabinet.cuttingMode", "Cutting mode", PropertyType.Enum,
        () -> PropertyValue.Enum(CabinetToolState.cuttingModeKey(CabinetToolState.of(state).cuttingMode)),
        (_, value) -> switch value {
          case PropertyValue.Enum(key): CabinetToolState.of(state).cuttingMode = CabinetToolState.parseCuttingMode(key);
          default:
        }, modeOpts));
    }
    final sheetLabel = view.cuttingMode == SheetCuttingMode.PanelSaw ? "Panel-saw sheets" : "CNC sheets";
    final nest = view.nesting;
    if (nest != null) {
      ArchitectureInspector.reading(result, '$prefix.sheets', sheetLabel,
        '${nest.sheetCount} (${Numbers.fixed(nest.utilizationPercent, 1)}% util.)', group);
    } else if (view.nestingError != null) {
      ArchitectureInspector.reading(result, '$prefix.sheets', sheetLabel, view.nestingError ?? "", group);
    }
    ArchitectureInspector.reading(result, '$prefix.hardware', "Hardware", '${view.hardwareCount} pcs', group);
    ArchitectureInspector.reading(result, '$prefix.fittings', "Hinges / handles",
      '${hw.hingeCount} / ${hw.handleCount}', group);
    if (hw.drawerSlidePairs > 0) {
      ArchitectureInspector.reading(result, '$prefix.slides', "Drawer slides", '${hw.drawerSlidePairs} pairs', group);
    }
    if (run.isWallRun() || hw.wallBracketSets > 0) {
      ArchitectureInspector.reading(result, '$prefix.supports', "Pins / wall brackets",
        '${hw.shelfPinCount} / ${hw.wallBracketSets} sets', group);
    } else {
      ArchitectureInspector.reading(result, '$prefix.supports', "Pins / legs",
        '${hw.shelfPinCount} / ${hw.plinthLegCount}', group);
    }
    ArchitectureInspector.reading(result, '$prefix.banding', "Edge banding",
      '${Numbers.fixed(hw.totalEdgeBandingM, 2)} m', group);
    final errs = view.mepIssues.count(i -> i.severity == MepIssueSeverity.Error);
    final warns = view.mepIssues.count(i -> i.severity != MepIssueSeverity.Error);
    final status = if (errs > 0) '$errs error(s), $warns warning(s)'
      else if (warns > 0) '$warns warning(s)'
      else "Clear";
    ArchitectureInspector.reading(result, '$prefix.mep', "MEP clearance", status, group);
    final shown = view.mepIssues.length > 4 ? 4 : view.mepIssues.length;
    for (i in 0...shown) {
      final issue = view.mepIssues[i];
      ArchitectureInspector.reading(result, '$prefix.mep.$i', issue.code, issue.message, group);
    }
    for (slot in run.slots) {
      final slotGroup = (slot.label != "" ? slot.label : slot.id) + "  #" + slot.id;
      if (!run.isWallRun()) {
        final kindOpts = PropertyDescriptorOptions {category = slotGroup,
          recordHistory = false,
          readOnly = state.draft != state.accepted,
          options = [
            PropertyOption(CabinetSlotKind.Base.rawValue, "Base"),
            PropertyOption(CabinetSlotKind.Drawer.rawValue, "Drawer"),
            PropertyOption(CabinetSlotKind.Sink.rawValue, "Sink"),
            PropertyOption(CabinetSlotKind.Hob.rawValue, "Hob"),
            PropertyOption(CabinetSlotKind.Tall.rawValue, "Tall")
          ],
          commit = (_, value, _) -> {
            if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the wall again");
            return switch value {
              case Enum(k):
                final parsed = CabinetSlotKind.fromRaw(k);
                if (parsed == null) Rejected('Unknown cabinet unit kind "$k"');
                else state.create(CabinetEdit.setUnitKind(plan, slot.id, parsed)) ? Applied : Rejected(state.message);
              default: Rejected("Choose a cabinet unit kind");
            };
          }
        };
        result.push(PropertyDescriptor('cabinet.unit.${slot.id}.kind', "Unit kind", PropertyType.Enum,
          () -> PropertyValue.Enum(slot.kind.rawValue), (_, _) -> {}, kindOpts));
      } else {
        ArchitectureInspector.reading(result, 'cabinet.unit.${slot.id}.kind', "Unit kind", slot.kind.rawValue,
          slotGroup);
      }
      final widthOpts = PropertyDescriptorOptions {category = slotGroup,
        unit = "mm",
        step = 50,
        recordHistory = false,
        readOnly = state.draft != state.accepted,
        commit = (_, value, _) -> {
          if (state.plan != plan || state.draft != state.accepted) return Rejected("Select the wall again");
          return switch value {
            case Float(n): state.create(CabinetEdit.setUnitWidth(plan, slot.id, Math.round(n)))
              ? Applied : Rejected(state.message);
            default: Rejected("Enter a width in millimetres");
          };
        }
      };
      result.push(PropertyDescriptor('cabinet.unit.${slot.id}.width', "Width", PropertyType.Float,
        () -> PropertyValue.Float(slot.widthMm), (_, _) -> {}, widthOpts));
    }
  }
}
