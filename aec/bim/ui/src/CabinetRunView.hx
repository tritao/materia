package materia.bim.ui;

import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceLayout.ServiceRoutes;
import materia.bim.core.CabinetRun;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.cabinetry.BaseCabinets;
import materia.cabinetry.BaseCabinets.CabinetPart;
import materia.cabinetry.CabinetMepAudit;
import materia.cabinetry.CabinetMepAudit.CabinetMepIssue;
import materia.cabinetry.CabinetMepAudit.MepAuditConfig;
import materia.cabinetry.CabinetMepAudit.MepAuditInput;
import materia.cabinetry.CabinetMepAudit.MepServiceKind;
import materia.cabinetry.CabinetMepAudit.MepServicePoint;
import materia.cabinetry.CabinetMepAudit.PlacedMillworkUnit;
import materia.cabinetry.CabinetModel;
import materia.cabinetry.CabinetModel.CabinetSpec;
import materia.cabinetry.CabinetUnits;
import materia.cabinetry.CabinetUnits.CabinetHardware;
import materia.cabinetry.CabinetUnits.CountertopSpec;
import materia.cabinetry.CabinetUnits.HardwareSchedule;
import materia.cabinetry.CabinetUnits.MillworkUnit;
import materia.cabinetry.CabinetUnits.PanelPiece;
import materia.cabinetry.PanelNesting;
import materia.cabinetry.PanelNesting.NestingResult;
import materia.cabinetry.PanelNesting.SheetBoardSpec;
import materia.cabinetry.PanelNesting.SheetCuttingMode;
import materia.framing.authoring.FramingAuthoring;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.encoding.Url;
import std.text.Numbers;

/**
 * Names one generated panel in one accepted revision. The generator reuses its component IDs after an edit, so an ID from
 * an earlier revision matches nothing: read the selection again instead. Never save it.
 */
struct CabinetPanelId implements Equatable {
  /** `ArchitectureSession.generation` and `revision` when the panel was read. */
  public final generation:Int;
  public final revision:Int;
  public final storey:String;
  public final host:String;
  /** The generator's own ID, unique within the host wall. */
  public final component:String;

  /** The scene object that `ArchitectureGeometry` draws for this panel. */
  public function sceneId():String return "hxon:" + host + ":derived:" + component;
}

/** One placed panel and the cut row it comes from. */
struct CabinetPanel {
  public final id:CabinetPanelId;
  public final part:CabinetPart;
  /** The panel's centre in building millimetres, with X along the host wall and Z up. */
  public final world:AssemblyFrame;
}

/** Optional building plan and sheet cutting mode passed to `CabinetRunView`. */
struct CabinetRunOptions {
  public final plan:Null<Plan> = null;
  public final cuttingMode:SheetCuttingMode = CncRouter;
}

/**
 * The panels, typed `CabinetUnits`, hardware schedule, nesting metrics, and live `CabinetMepAudit` findings
 * of one wall-hosted run, derived again from the building for each revision. It owns no edits.
 */
class CabinetRunView {
  static inline final WORKTOP_THICKNESS_MM = 38.0;
  static inline final WORKTOP_ELEVATION_MM = 870.0;
  static inline final RUN_OVERHANG_MM = 40.0;

  /** The run on its host wall. Panels cut alike share one definition. */
  public final assembly:AssemblyDefinition;
  public final panels:Array<CabinetPanel>;
  /** Typed `MillworkUnit` breakdown (one unit per cabinet plus its countertop slab). */
  public final units:Array<MillworkUnit>;
  /** World-mm placed coordinates for every unit in `units`, ready for `CabinetMepAudit`. */
  public final placedUnits:Array<PlacedMillworkUnit>;
  /** Aggregated hardware and linear edge-banding schedule across `units`. */
  public final hardware:HardwareSchedule;
  /** Total CNC panel count across all `units`. */
  public final panelCount:Int;
  /** Total hardware piece count summed across `hardware.items`. */
  public final hardwareCount:Int;
  /** Sheet cutting mode used to compute `nesting` (`CncRouter` = 8 mm kerf, `PanelSaw` = 4 mm kerf). */
  public final cuttingMode:SheetCuttingMode;
  /** Optional 2D sheet-stock nesting summary for carcass/shelf/plinth/back/front panels. */
  public final nesting:Null<NestingResult>;
  public final nestingError:Null<String>;
  /** Live `CabinetMepAudit` coordination findings when constructed with a `Plan`. */
  public final mepIssues:Array<CabinetMepIssue>;

  public function new(storey:Storey, wall:Wall, run:CabinetRun, generation:Int, revision:Int,
      ?options:CabinetRunOptions) {
    final resolved = options ?? CabinetRunOptions();
    final plan = resolved.plan;
    cuttingMode = resolved.cuttingMode;
    final parts = BaseCabinets.parts(wall, storey);
    final blanks:Array<AssemblyComponentDefinition> = [];
    for (part in parts) {
      final blank = segment(part.blank());
      if (!blanks.exists(known -> known.id == blank)) blanks.push({id: blank, connectors: []});
    }
    assembly = {schemaVersion: AssemblyDefinitionCodec.VERSION, id: segment(run.id), lengthUnit: "mm", definitions: [],
      joints: [],
      occurrences: [{id: segment(wall.id), definition: "run", assembly: "run", initialPose: hostFrame(storey, wall)}],
      assemblies: [{id: "run", definitions: blanks, joints: [],
      occurrences: [for (part in parts) {
        final c = part.component;
        {
          id: segment(c.id), definition: segment(part.blank()),
          initialPose: AssemblyFrames.translation(c.along + c.width / 2, c.offset, c.base + c.height / 2)
        };
      }]}]};
    final placed = Map<String, AssemblyFrame>();
    for (occurrence in AssemblyDefinitionFlattener.flattenView(assembly).occurrences)
      placed.set(occurrence.id, occurrence.initialPose);
    panels = [for (part in parts) {
      final component = part.component.id;
      final path = segment(wall.id) + "/" + segment(component);
      CabinetPanel(CabinetPanelId(generation, revision, storey.id, wall.id, component), part,
        placed.get(path) ?? throw Exception('Cabinet panel $path has no place'));
    }];

    final derived = deriveUnits(storey, wall, run);
    units = derived.units;
    placedUnits = derived.placed;
    hardware = CabinetHardware.summarize(units);

    var pCount = 0;
    final nestable:Array<PanelPiece> = [];
    for (unit in units) {
      pCount += unit.panels.length;
      if (unit.kind == Countertop) continue;
      for (p in unit.panels) nestable.push(p);
    }
    panelCount = pCount;

    var hwTotal = 0;
    for (item in hardware.items) hwTotal += item.quantity;
    hardwareCount = hwTotal;

    var nestRes:Null<NestingResult> = null;
    var nestErr:Null<String> = null;
    if (nestable.length > 0) {
      switch PanelNesting.nest(nestable, SheetBoardSpec.forMode(cuttingMode)) {
        case Ok(res): nestRes = res;
        case Err(msg): nestErr = msg;
      }
    }
    nesting = nestRes;
    nestingError = nestErr;
    mepIssues = plan == null ? [] : auditMep(plan);
  }

  /** The panel that a scene selection names, or null when it names something else. */
  public function selected(sceneId:String):Null<CabinetPanel> return panels.find(panel -> panel.id.sceneId()
    == sceneId);

  /** How many panels of the run are cut from the same blank as `part`, itself included. */
  public function identical(part:CabinetPart):Int return panels.count(panel -> panel.part.blank() == part.blank());

  /** The typed `MillworkUnit` for 1-based `cabinetIndex`, or null when out of range. */
  public function cabinetUnit(cabinetIndex:Int):Null<MillworkUnit> {
    if (cabinetIndex < 1 || cabinetIndex > units.length) return null;
    final candidate = units[cabinetIndex - 1];
    return candidate.kind == Countertop ? null : candidate;
  }

  /** Live `CabinetMepAudit` findings referencing `unitId`. */
  public function mepIssuesFor(unitId:String):Array<CabinetMepIssue>
    return mepIssues.filter(i -> i.unitId == unitId);

  /** Audit this cabinet run's placed millwork units against the building's MEP boxes, frames, and points. */
  public function auditMep(plan:Plan, ?config:MepAuditConfig):Array<CabinetMepIssue> {
    if (placedUnits.length == 0) return [];
    final points = deriveMepServicePoints(plan);
    return CabinetMepAudit.audit(MepAuditInput(placedUnits, plan.building.serviceBoxes,
      plan.building.serviceFrames, points, config ?? MepAuditConfig()));
  }

  /** Concise single-line summary of units, panels, nested sheets, hardware, edge banding, and MEP status. */
  public function summary():String {
    final sheetText = nesting == null ? "0 sheets"
      : '${nesting.sheetCount} sheet(s) (${Numbers.fixed(nesting.utilizationPercent, 1)}%)';
    final mepText = mepIssues.length == 0 ? "MEP clear" : '${mepIssues.length} MEP issue(s)';
    return '${units.length} unit(s) · $panelCount panels · $sheetText · $hardwareCount hw · $mepText';
  }

  /** Derive typed `CabinetUnits` and world-mm `PlacedMillworkUnit`s matching `BuildingMillwork`. */
  internal static function deriveUnits(storey:Storey, wall:Wall, run:CabinetRun,
      ?kindOverride:CabinetUnits.MillworkKind):{
        units:Array<MillworkUnit>,
        placed:Array<PlacedMillworkUnit>
      } {
    final outUnits:Array<MillworkUnit> = [];
    final outPlaced:Array<PlacedMillworkUnit> = [];
    if (run.count < 1) return {units: outUnits, placed: outPlaced};

    final width = CabinetModel.STANDARD_WIDTH_MM;
    final depth = CabinetModel.STANDARD_DEPTH_MM;
    final height = CabinetModel.STANDARD_HEIGHT_MM;
    final alongY = wall.vertical;
    final near = wall.assembly.thickness * 0.5;
    final startAlong = (alongY ? wall.y : wall.x) * 1.0 + run.along;

    var baseX = 0.0;
    var baseY = 0.0;
    var facing = "north";
    var backAtMax = false;
    if (alongY) {
      if (run.positiveSide) {
        baseX = wall.x - near - depth;
        facing = "west";
        backAtMax = true;
      } else {
        baseX = wall.x + near;
        facing = "east";
        backAtMax = false;
      }
    } else {
      if (run.positiveSide) {
        baseY = wall.y + near;
        facing = "north";
        backAtMax = false;
      } else {
        baseY = wall.y - near - depth;
        facing = "south";
        backAtMax = true;
      }
    }

    final runLabel = run.label.trim() != "" ? run.label.trim() : 'Cabinet run #${run.id}';
    final modelKind = switch kindOverride {
      case SinkBase: "sink_base";
      case HobBase: "hob_base";
      default: "base";
    };
    final spec = CabinetSpec(modelKind, width, depth, height, 150.0, CabinetModel.MODULAR_PLINTH_RECESS_MM,
      CabinetModel.PANEL_THICKNESS_MM, CabinetModel.BACK_THICKNESS_MM, "slab", facing, false, true, true);
    final cabPlan = CabinetModel.plan(spec);

    for (i in 0...run.count) {
      final idx = i + 1;
      final unitId = '${run.id}/cab_$idx';
      final unitLabel = '$runLabel #$idx';
      final unit = if (kindOverride == DrawerBase) {
        switch CabinetUnits.baseCabinet(CabinetUnits.BaseCabinetSpec(unitId, label: unitLabel, kind: DrawerBase,
          widthMm: width, depthMm: depth, heightMm: height, plinthHeightMm: 150.0, drawerCount: 3)) {
          case Ok(built): built;
          case Err(_): CabinetUnits.fromCabinetPlan(unitId, unitLabel, cabPlan);
        }
      } else {
        CabinetUnits.fromCabinetPlan(unitId, unitLabel, cabPlan);
      };
      final ux = alongY ? baseX : startAlong + i * width;
      final uy = alongY ? startAlong + i * width : baseY;
      final uz = storey.elevation * 1.0;
      outUnits.push(unit);
      outPlaced.push(PlacedMillworkUnit(unit, ux, uy, uz, alongY, backAtMax));
    }

    final ctId = '${run.id}/worktop';
    final ctSpec = CountertopSpec(ctId, label: '$runLabel worktop', runLengthMm: run.count * width,
      baseDepthMm: depth, thicknessMm: WORKTOP_THICKNESS_MM, elevationMm: WORKTOP_ELEVATION_MM,
      frontOverhangMm: RUN_OVERHANG_MM, cutouts: []);
    if (CabinetUnits.countertop(ctSpec) is Ok(ct)) {
      final ctX = if (!alongY) startAlong else if (backAtMax) baseX - RUN_OVERHANG_MM else baseX;
      final ctY = if (alongY) startAlong else if (backAtMax) baseY - RUN_OVERHANG_MM else baseY;
      outUnits.push(ct);
      outPlaced.push(PlacedMillworkUnit(ct, ctX, ctY, storey.elevation + WORKTOP_ELEVATION_MM, alongY, backAtMax));
    }
    return {units: outUnits, placed: outPlaced};
  }

  /** Project authored BIM service points into `CabinetMepAudit` points. */
  internal static function deriveMepServicePoints(plan:Plan):Array<MepServicePoint> {
    final authored = switch ServiceLayout.authoredPoints(plan) {
      case Ok(pts): pts;
      case Err(_): return [];
    };
    final routes:Null<ServiceRoutes> = switch ServiceLayout.routes(plan, plan.framing ?? FramingAuthoring.extension()) {
      case Ok(r): r;
      case Err(_): null;
    };
    final result:Array<MepServicePoint> = [];
    for (entry in authored) {
      final pt = entry.point;
      final system = routes?.at(pt)?.system ?? "";
      final kind = mapServiceKind(pt, system);
      if (kind == null) continue;
      final label = pt.label.trim() != "" ? pt.label.trim() : pt.id;
      result.push(MepServicePoint(pt.id, label, kind, pt.x, pt.y, pt.z));
    }
    return result;
  }

  static function mapServiceKind(pt:ServicePoint, system:String):Null<MepServiceKind> {
    switch pt.device {
      case "light" | "street-entry" | "roof-entry" | "outdoor-unit":
        return null;
      case "board":
        return ElectricalBoard;
      case "cabinet":
        return TelecomBox;
      case "socket" | "outlet" | "main-outlet" | "switch":
        return ElectricalSocket;
      default:
    }
    return switch system {
      case "cold": ColdWater;
      case "hot": HotWater;
      case "waste": Drain;
      case "extract": ExtractionHood;
      default: null;
    };
  }

  /** Generator IDs contain slashes, which separate occurrences in ProjectKit paths. `Url.decodeComponent` reverses it. */
  static function segment(id:String):String return Url.encodeComponent(id);

  /** A wall's trimmed baseline: X runs along it and Y along its left normal, as `WallComponent` measures them. */
  static function hostFrame(storey:Storey, wall:Wall):AssemblyFrame return wall.vertical
    ? AssemblyFrames.fromRotationMatrix(wall.x, wall.bottom(), storey.elevation, [0, -1, 0, 1, 0, 0, 0, 0, 1])
    : AssemblyFrames.translation(wall.left(), wall.y, storey.elevation);
}
