package materia.cabinetry;

import materia.cabinetry.CabinetModel.CabinetPlan;
import std.Comparison;
import std.collections.ReadonlyArray;

/** Category of a millwork cabinetry unit. */
enum MillworkKind implements Equatable {
  Base;
  SinkBase;
  HobBase;
  DrawerBase;
  Wall;
  TallPantry;
  TallAppliance;
  Countertop;
}

/** Grain orientation relative to a rectangular panel's `(lengthMm, widthMm)` blank. */
enum GrainDirection implements Equatable {
  AlongLength;
  AlongWidth;
  None;
}

/** Four-edge banding flags and tape thickness for one rectangular panel blank. */
struct EdgeBanding implements Equatable {
  public final front:Bool = false;
  public final back:Bool = false;
  public final top:Bool = false;
  public final bottom:Bool = false;
  /** Edge-banding tape thickness in millimetres (e.g. 0.4 mm carcass, 2.0 mm fronts). */
  public final tapeThicknessMm:Float = 0.4;

  /** Total linear banding length in millimetres (`front`/`back` run along `lengthMm`; `top`/`bottom` along `widthMm`). */
  public function linearMm(lengthMm:Float, widthMm:Float):Float {
    var total = 0.0;
    if (front) total += lengthMm;
    if (back) total += lengthMm;
    if (top) total += widthMm;
    if (bottom) total += widthMm;
    return total;
  }

  public static function none():EdgeBanding return EdgeBanding();

  public static function frontEdge(tapeThicknessMm:Float = 0.4):EdgeBanding
    return EdgeBanding(front: true, tapeThicknessMm:);

  public static function allEdges(tapeThicknessMm:Float = 2.0):EdgeBanding
    return EdgeBanding(front: true, back: true, top: true, bottom: true, tapeThicknessMm:);
}

/** Concealed 35 mm hinge cup bore location on a door panel (local coordinates in mm). */
struct HingeCupBore implements Equatable {
  public final panelId:String;
  public final offsetFromEdgeMm:Float;
  public final offsetFromBottomMm:Float;
  public final diameterMm:Float = 35.0;
  public final depthMm:Float = 12.5;
}

/** Internal rectangular through-cutout (e.g. sink or hob opening) in panel-local blank coordinates (mm). */
struct PanelCutout implements Equatable {
  public final id:String;
  public final kind:String;
  /** Distance along the panel's `lengthMm` axis from the blank origin (mm). */
  public final xMm:Float;
  /** Distance along the panel's `widthMm` axis from the blank origin (mm). */
  public final yMm:Float;
  /** Cutout extent along the panel's `lengthMm` axis (mm). */
  public final lengthMm:Float;
  /** Cutout extent along the panel's `widthMm` axis (mm). */
  public final widthMm:Float;
}

/** Vertical blind or through drill/bore feature (e.g. 5 mm System-32 shelf pin or 35 mm hinge cup) in panel-local mm. */
struct PanelDrill implements Equatable {
  public final id:String;
  /** Feature category: `"shelf_pin"`, `"hinge_cup"`, `"confirmat"`, `"dowel"`, etc. */
  public final kind:String;
  /** Bore centre along the panel's `lengthMm` axis from the blank origin (mm). */
  public final xMm:Float;
  /** Bore centre along the panel's `widthMm` axis from the blank origin (mm). */
  public final yMm:Float;
  /** Nominal bore diameter in mm (e.g. 5.0 mm shelf pin, 35.0 mm hinge cup). */
  public final diameterMm:Float;
  /** Bore depth below the machined top face in mm (e.g. 12.0 mm shelf pin, 12.5 mm hinge cup). */
  public final depthMm:Float;
}

/** Straight blind rectangular groove / dado (e.g. recessed back-panel or drawer-bottom dado) in panel-local mm. */
struct PanelDado implements Equatable {
  public final id:String;
  /** Feature category: `"back_dado"`, `"drawer_bottom_dado"`, etc. */
  public final kind:String;
  /** Distance along the panel's `lengthMm` axis from the blank origin to the dado corner (mm). */
  public final xMm:Float;
  /** Distance along the panel's `widthMm` axis from the blank origin to the dado corner (mm). */
  public final yMm:Float;
  /** Dado extent along the panel's `lengthMm` axis (mm). */
  public final lengthMm:Float;
  /** Dado extent along the panel's `widthMm` axis (mm). */
  public final widthMm:Float;
  /** Groove depth below the machined top face in mm (e.g. 8.0 mm back dado in an 18 mm gable). */
  public final depthMm:Float;
}

/** One CNC-ready millwork panel blank with orientation, grain direction, 4-edge banding, and machining features. */
struct PanelPiece implements Equatable {
  public final id:String;
  public final unitId:String;
  public final label:String;
  public final material:String;
  public final lengthMm:Float;
  public final widthMm:Float;
  public final thicknessMm:Float;
  public final grain:GrainDirection;
  public final banding:EdgeBanding;
  public final cutouts:ReadonlyArray<PanelCutout> = [];
  public final drills:ReadonlyArray<PanelDrill> = [];
  public final dados:ReadonlyArray<PanelDado> = [];

  /** Gross blank surface area in square metres. */
  public function areaM2():Float return lengthMm * widthMm / 1e6;

  /** Linear edge-banding length in millimetres for this panel. */
  public function bandingMm():Float return banding.linearMm(lengthMm, widthMm);
}

/** Built-in appliance niche (oven, microwave, fridge) inside a tall tower cabinet. */
struct ApplianceNicheSpec implements Equatable {
  public final label:String;
  /** Distance from the carcass bottom deck underside to the bottom of the niche opening (mm). */
  public final bottomOffsetMm:Float;
  /** Clear vertical height of the appliance opening (mm). */
  public final heightMm:Float;
  /** Rear ventilation gap behind fixed shelves and appliance body (mm). */
  public final ventilationGapMm:Float = 50.0;
}

/** Rectangular sink or hob cutout on a countertop worktop slab (coordinates relative to back-left slab corner). */
struct CountertopCutoutSpec implements Equatable {
  public final id:String;
  /** Cutout kind: `"sink"` or `"hob"`. */
  public final kind:String;
  /** Distance from the left edge of the countertop slab to the left edge of the cutout (mm). */
  public final offsetXMm:Float;
  /** Distance from the back (wall) edge of the countertop slab to the back edge of the cutout (mm). */
  public final offsetYMm:Float;
  /** Cutout width along the run (mm). */
  public final widthMm:Float;
  /** Cutout depth front-to-back (mm). */
  public final depthMm:Float;
}

/** Specification for a floor-standing base, sink-base, hob-base, or drawer-base cabinet unit. */
struct BaseCabinetSpec {
  public final id:String;
  public final label:String = "Base Cabinet";
  public final kind:MillworkKind = Base;
  public final widthMm:Float = 600.0;
  public final depthMm:Float = 560.0;
  public final heightMm:Float = 720.0;
  public final plinthHeightMm:Float = 150.0;
  public final panelThicknessMm:Float = 18.0;
  public final backThicknessMm:Float = 8.0;
  public final shelfCount:Int = 1;
  public final drawerCount:Int = 0;
  public final doorCount:Int = 0;
  public final carcassMaterial:String = "melamine-white";
  public final frontMaterial:String = "front-slab";
  public final backMaterial:String = "mdf-back";
  public final grain:GrainDirection = AlongLength;
}

/** Specification for a wall-hung upper cabinet module. */
struct WallCabinetSpec {
  public final id:String;
  public final label:String = "Wall Cabinet";
  public final widthMm:Float = 600.0;
  public final depthMm:Float = 350.0;
  public final heightMm:Float = 720.0;
  /** Underside elevation of the wall cabinet above finished floor (mm). */
  public final mountElevationMm:Float = 1450.0;
  public final panelThicknessMm:Float = 18.0;
  public final backThicknessMm:Float = 8.0;
  public final shelfCount:Int = 2;
  /** Door leaf count; 0 selects automatically (1 for <= 600 mm, 2 for > 600 mm). */
  public final doorCount:Int = 0;
  public final carcassMaterial:String = "melamine-white";
  public final frontMaterial:String = "front-slab";
  public final backMaterial:String = "mdf-back";
  public final grain:GrainDirection = AlongLength;
  public final includeMountingRail:Bool = true;
}

/** Specification for a full-height pantry or built-in appliance tower cabinet. */
struct TallCabinetSpec {
  public final id:String;
  public final label:String = "Tall Cabinet";
  public final widthMm:Float = 600.0;
  public final depthMm:Float = 580.0;
  /** Carcass height excluding plinth (e.g. 2100 mm carcass + 150 mm plinth = 2250 mm overall). */
  public final heightMm:Float = 2100.0;
  public final plinthHeightMm:Float = 150.0;
  public final panelThicknessMm:Float = 18.0;
  public final backThicknessMm:Float = 8.0;
  /** Adjustable shelves for pantry mode (or upper/lower cupboard zones when niches are present). */
  public final adjustableShelfCount:Int = 4;
  /** Built-in oven, microwave, or fridge niches; leave empty for a full pantry tower. */
  public final niches:Array<ApplianceNicheSpec>;
  /** Door leaves per cupboard zone; 0 selects automatically (1 for <= 600 mm, 2 for > 600 mm). */
  public final doorCountPerZone:Int = 0;
  public final carcassMaterial:String = "melamine-white";
  public final frontMaterial:String = "front-slab";
  public final backMaterial:String = "mdf-back";
  public final grain:GrainDirection = AlongLength;
}

/** Specification for a continuous countertop worktop slab with optional backsplash and cutouts. */
struct CountertopSpec {
  public final id:String;
  public final label:String = "Countertop";
  /** Length of the underlying base cabinet run (mm). */
  public final runLengthMm:Float;
  /** Depth of the underlying base cabinet carcasses (mm). */
  public final baseDepthMm:Float = 560.0;
  public final thicknessMm:Float = 38.0;
  /** Underside elevation of the countertop slab above finished floor (mm). */
  public final elevationMm:Float = 870.0;
  public final frontOverhangMm:Float = 40.0;
  public final leftOverhangMm:Float = 0.0;
  public final rightOverhangMm:Float = 0.0;
  /** Optional backsplash upstand height in mm (0 disables backsplash). */
  public final backsplashHeightMm:Float = 0.0;
  public final backsplashThicknessMm:Float = 20.0;
  public final material:String = "worktop-laminate";
  public final cutouts:Array<CountertopCutoutSpec>;
  public final minFrontMarginMm:Float = 50.0;
  public final minBackMarginMm:Float = 50.0;
  public final minEdgeMarginMm:Float = 50.0;
  public final minCutoutSpacingMm:Float = 80.0;
}

/** Resolved pure-data millwork unit with CNC panels, hinge cup bores, cutouts, and hardware quantities. */
struct MillworkUnit {
  public final id:String;
  public final label:String;
  public final kind:MillworkKind;
  public final widthMm:Float;
  public final depthMm:Float;
  public final heightMm:Float;
  public final elevationMm:Float;
  public final plinthHeightMm:Float;
  public final panelThicknessMm:Float;
  public final panels:Array<PanelPiece>;
  public final hingeBores:Array<HingeCupBore>;
  public final cutouts:Array<CountertopCutoutSpec>;
  public final doorHeightsMm:Array<Float>;
  public final drawerCount:Int;
  public final adjustableShelfCount:Int;
  public final plinthLegCount:Int;
  public final wallBracketSetCount:Int;
  public final handleCount:Int;

  /** Total gross panel blank area in square metres. */
  public function boardAreaM2():Float {
    var total = 0.0;
    for (panel in panels) total += panel.areaM2();
    return CabinetModel.round3(total);
  }
}

/** One line item in a millwork hardware bill of materials. */
struct HardwareItem implements Equatable {
  public final code:String;
  public final label:String;
  public final quantity:Int;
  public final unit:String;
}

/** Linear edge-banding takeoff grouped by tape thickness. */
struct EdgeBandingSummary implements Equatable {
  public final tapeThicknessMm:Float;
  public final lengthM:Float;
}

/** Aggregated hardware and edge-banding schedule across one or more millwork units. */
struct HardwareSchedule {
  public final items:Array<HardwareItem>;
  public final hingeCount:Int;
  public final drawerSlidePairs:Int;
  public final handleCount:Int;
  public final shelfPinCount:Int;
  public final plinthLegCount:Int;
  public final wallBracketSets:Int;
  public final edgeBandingByThickness:Array<EdgeBandingSummary>;
  public final totalEdgeBandingM:Float;
}

private struct DoorZoneInput {
  public final unitId:String;
  public final prefix:String;
  public final labelPrefix:String;
  public final cabinetWidthMm:Float;
  public final zoneHeightMm:Float;
  public final leafCount:Int;
  public final frontMaterial:String;
  public final grain:GrainDirection;
}

/** Pure-data millwork unit builders for base, wall, tall pantry/appliance towers, and countertops. */
class CabinetUnits {
  public static inline final CARCASS_TAPE_MM = 0.4;
  public static inline final FRONT_TAPE_MM = 2.0;
  public static inline final HINGE_EDGE_OFFSET_MM = 22.5;
  public static inline final HINGE_END_OFFSET_MM = 100.0;
  public static inline final MOUNTING_RAIL_HEIGHT_MM = 80.0;
  public static inline final DRAWER_SIDE_CLEARANCE_MM = 26.0;
  public static inline final DRAWER_BOX_DEPTH_CLEARANCE_MM = 60.0;
  public static inline final DRAWER_REVEAL_MM = 3.0;
  public static inline final MIN_DOOR_ZONE_HEIGHT_MM = 180.0;
  public static inline final SYSTEM32_PITCH_MM = 32.0;
  public static inline final SYSTEM32_EDGE_SETBACK_MM = 37.0;
  public static inline final SYSTEM32_END_MARGIN_MM = 128.0;
  public static inline final SHELF_PIN_DIAMETER_MM = 5.0;
  public static inline final SHELF_PIN_DEPTH_MM = 12.0;
  public static inline final BACK_DADO_SETBACK_MM = 12.0;
  public static inline final BACK_DADO_DEPTH_MM = 8.0;
  public static inline final DRAWER_DADO_SETBACK_MM = 12.0;
  public static inline final DRAWER_DADO_DEPTH_MM = 6.0;

  /** Build a floor-standing base, sink-base, hob-base, or drawer-base millwork unit. */
  public static function baseCabinet(spec:BaseCabinetSpec):Result<MillworkUnit, String> {
    if (spec.kind == Wall || spec.kind == TallPantry || spec.kind == TallAppliance || spec.kind == Countertop) {
      return Err('BaseCabinetSpec "${spec.id}" requires a base cabinet kind');
    }
    final dimErr = validateCarcassDims(spec.id, spec.widthMm, spec.depthMm, spec.heightMm, spec.panelThicknessMm);
    if (dimErr != null) return Err(dimErr);
    if (spec.backThicknessMm <= 0.0 || spec.plinthHeightMm < 0.0) {
      return Err('Base cabinet "${spec.id}" has invalid back or plinth thickness');
    }

    final t = spec.panelThicknessMm;
    final insideW = CabinetModel.round3(spec.widthMm - 2.0 * t);
    final panels:Array<PanelPiece> = [];
    final bores:Array<HingeCupBore> = [];
    final doorHeights:Array<Float> = [];
    final carcassEdge = EdgeBanding.frontEdge(CARCASS_TAPE_MM);
    final drawers = if (spec.kind == DrawerBase) {
      spec.drawerCount > 0 ? spec.drawerCount : 3;
    } else {
      spec.drawerCount;
    };
    final shelves = if (drawers > 0 || spec.kind == SinkBase) {
      0;
    } else {
      spec.shelfCount < 0 ? 0 : spec.shelfCount;
    };
    final hasBack = spec.kind != SinkBase;

    final leftId = '${spec.id}/left';
    final rightId = '${spec.id}/right';
    final leftDados = hasBack ? backDadoFor(leftId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm) : [];
    final rightDados = hasBack ? backDadoFor(rightId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm) : [];
    final leftDrills = shelves > 0
      ? shelfPinDrillsFor(leftId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm, leftDados.length > 0) : [];
    final rightDrills = shelves > 0
      ? shelfPinDrillsFor(rightId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm, rightDados.length > 0) : [];

    panels.push(PanelPiece(leftId, spec.id, "Left gable", spec.carcassMaterial, spec.heightMm,
      spec.depthMm, t, spec.grain, carcassEdge, [], leftDrills, leftDados));
    panels.push(PanelPiece(rightId, spec.id, "Right gable", spec.carcassMaterial, spec.heightMm,
      spec.depthMm, t, spec.grain, carcassEdge, [], rightDrills, rightDados));
    final bottomId = '${spec.id}/bottom';
    final bottomDados = hasBack ? backDadoFor(bottomId, insideW, spec.depthMm, t, spec.backThicknessMm) : [];
    panels.push(PanelPiece(bottomId, spec.id, "Bottom deck", spec.carcassMaterial, insideW, spec.depthMm,
      t, spec.grain, carcassEdge, [], [], bottomDados));

    if (spec.kind == SinkBase || spec.kind == HobBase) {
      final railDepth = CabinetModel.round3(Math.min(CabinetModel.STRETCHER_DEPTH_MM, spec.depthMm * 0.25));
      panels.push(PanelPiece('${spec.id}/top_front_rail', spec.id, "Top front stretcher", spec.carcassMaterial,
        insideW, railDepth, t, spec.grain, carcassEdge));
      panels.push(PanelPiece('${spec.id}/top_back_rail', spec.id, "Top back stretcher", spec.carcassMaterial,
        insideW, railDepth, t, spec.grain, carcassEdge));
    } else {
      final topId = '${spec.id}/top';
      final topDados = hasBack ? backDadoFor(topId, insideW, spec.depthMm, t, spec.backThicknessMm) : [];
      panels.push(PanelPiece(topId, spec.id, "Top deck", spec.carcassMaterial, insideW, spec.depthMm, t,
        spec.grain, carcassEdge, [], [], topDados));
    }

    if (hasBack) {
      panels.push(PanelPiece('${spec.id}/back', spec.id, "Back panel", spec.backMaterial, insideW, spec.heightMm,
        spec.backThicknessMm, None, EdgeBanding.none()));
    } else {
      // Sink bases keep a lower service rail / partial rear panel so plumbing enters cleanly.
      final serviceBackH = CabinetModel.round3(Math.min(200.0, spec.heightMm * 0.3));
      panels.push(PanelPiece('${spec.id}/back_rail', spec.id, "Lower rear rail", spec.carcassMaterial, insideW,
        serviceBackH, t, spec.grain, carcassEdge));
    }

    if (spec.plinthHeightMm > 0.0) {
      panels.push(PanelPiece('${spec.id}/plinth', spec.id, "Plinth kickplate", spec.carcassMaterial, spec.widthMm,
        spec.plinthHeightMm, t, spec.grain, carcassEdge));
    }

    final shelfDepth = CabinetModel.round3(Math.max(100.0,
      spec.depthMm - spec.backThicknessMm - CabinetModel.SHELF_SETBACK_MM));
    for (i in 0...shelves) {
      final idx = i + 1;
      panels.push(PanelPiece('${spec.id}/shelf_$idx', spec.id, 'Shelf $idx', spec.carcassMaterial, insideW,
        shelfDepth, t, spec.grain, carcassEdge));
    }

    if (drawers > 0) {
      appendDrawers(panels, spec, drawers, insideW);
    } else {
      final leafCount = spec.doorCount > 0 ? spec.doorCount : CabinetModel.doorCountFor(spec.widthMm);
      appendDoorZone(panels, bores, doorHeights, DoorZoneInput(spec.id, "door", "Door", spec.widthMm, spec.heightMm,
        leafCount, spec.frontMaterial, spec.grain));
    }

    final handleCount = doorHeights.length + drawers;
    final overallHeight = CabinetModel.round3(spec.heightMm + spec.plinthHeightMm);
    return Ok(MillworkUnit(spec.id, spec.label, spec.kind, spec.widthMm, spec.depthMm, overallHeight, 0.0,
      spec.plinthHeightMm, t, panels, bores, [], doorHeights, drawers, shelves, 4, 0, handleCount));
  }

  /** Convert an existing `CabinetModel` `CabinetPlan` into a `MillworkUnit` for nesting, hardware BOM, and MEP audit. */
  public static function fromCabinetPlan(id:String, label:String, plan:CabinetPlan):MillworkUnit {
    final kind = switch plan.spec.kind {
      case "sink_base": SinkBase;
      case "hob_base": HobBase;
      case "wall_unit": Wall;
      case "tall": TallPantry;
      default: Base;
    };
    final panels:Array<PanelPiece> = [];
    final bores:Array<HingeCupBore> = [];
    final doorHeights:Array<Float> = [];
    final hasBack = kind != SinkBase;
    final backT = plan.spec.backThicknessMm;
    for (p in plan.panels) {
      final isBack = p.material == "back";
      final isFront = p.material.startsWith("front-");
      final banding = if (isBack) EdgeBanding.none()
        else if (isFront) EdgeBanding.allEdges(FRONT_TAPE_MM)
        else EdgeBanding.frontEdge(CARCASS_TAPE_MM);
      final grain = isBack ? None : AlongLength;
      final panelId = '$id/${p.key}';
      var panelDrills:Array<PanelDrill> = [];
      var panelDados:Array<PanelDado> = [];
      if (isFront) {
        doorHeights.push(p.cutLength);
        panelDrills = appendHingeBores(bores, panelId, p.cutLength, p.cutWidth, p.thickness);
      } else if (p.key == "left" || p.key == "right") {
        if (hasBack) panelDados = backDadoFor(panelId, p.cutLength, p.cutWidth, p.thickness, backT);
        if (plan.shelfCount > 0) {
          panelDrills = shelfPinDrillsFor(panelId, p.cutLength, p.cutWidth, p.thickness, backT, panelDados.length > 0);
        }
      } else if (hasBack && (p.key == "bottom" || p.key == "top")) {
        panelDados = backDadoFor(panelId, p.cutLength, p.cutWidth, p.thickness, backT);
      }
      panels.push(PanelPiece(panelId, id, p.label, p.material, p.cutLength, p.cutWidth, p.thickness, grain, banding,
        [], panelDrills, panelDados));
    }
    final plinthLegs = plan.isWall ? 0 : 4;
    final wallBrackets = plan.isWall ? 2 : 0;
    return MillworkUnit(id, label, kind, plan.spec.widthMm, plan.spec.depthMm, plan.overallHeightMm, plan.baseZMm,
      plan.effectivePlinthHeightMm, plan.spec.panelThicknessMm, panels, bores, [], doorHeights, 0, plan.shelfCount,
      plinthLegs, wallBrackets, doorHeights.length);
  }

  /** Build a wall-hung upper cabinet with gables, top/bottom, back, shelves, doors with hinge bores, and mounting rail. */
  public static function wallCabinet(spec:WallCabinetSpec):Result<MillworkUnit, String> {
    final dimErr = validateCarcassDims(spec.id, spec.widthMm, spec.depthMm, spec.heightMm, spec.panelThicknessMm);
    if (dimErr != null) return Err(dimErr);
    if (spec.backThicknessMm <= 0.0 || spec.mountElevationMm < 0.0) {
      return Err('Wall cabinet "${spec.id}" has invalid back thickness or mount elevation');
    }

    final t = spec.panelThicknessMm;
    final insideW = CabinetModel.round3(spec.widthMm - 2.0 * t);
    final panels:Array<PanelPiece> = [];
    final bores:Array<HingeCupBore> = [];
    final doorHeights:Array<Float> = [];
    final carcassEdge = EdgeBanding.frontEdge(CARCASS_TAPE_MM);
    final bottomExposedEdge = EdgeBanding(front: true, bottom: true, tapeThicknessMm: CARCASS_TAPE_MM);

    final shelves = spec.shelfCount < 0 ? 0 : spec.shelfCount;
    final leftId = '${spec.id}/left';
    final rightId = '${spec.id}/right';
    final leftDados = backDadoFor(leftId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm);
    final rightDados = backDadoFor(rightId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm);
    final leftDrills = shelves > 0
      ? shelfPinDrillsFor(leftId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm, leftDados.length > 0) : [];
    final rightDrills = shelves > 0
      ? shelfPinDrillsFor(rightId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm, rightDados.length > 0) : [];

    // Gables: front edge + exposed underside edge banded on wall cabinets.
    panels.push(PanelPiece(leftId, spec.id, "Left gable", spec.carcassMaterial, spec.heightMm,
      spec.depthMm, t, spec.grain, bottomExposedEdge, [], leftDrills, leftDados));
    panels.push(PanelPiece(rightId, spec.id, "Right gable", spec.carcassMaterial, spec.heightMm,
      spec.depthMm, t, spec.grain, bottomExposedEdge, [], rightDrills, rightDados));
    final topId = '${spec.id}/top';
    final bottomId = '${spec.id}/bottom';
    panels.push(PanelPiece(topId, spec.id, "Top deck", spec.carcassMaterial, insideW, spec.depthMm, t,
      spec.grain, carcassEdge, [], [], backDadoFor(topId, insideW, spec.depthMm, t, spec.backThicknessMm)));
    panels.push(PanelPiece(bottomId, spec.id, "Bottom deck", spec.carcassMaterial, insideW, spec.depthMm,
      t, spec.grain, carcassEdge, [], [], backDadoFor(bottomId, insideW, spec.depthMm, t, spec.backThicknessMm)));
    panels.push(PanelPiece('${spec.id}/back', spec.id, "Back panel", spec.backMaterial, insideW, spec.heightMm,
      spec.backThicknessMm, None, EdgeBanding.none()));

    if (spec.includeMountingRail) {
      final railH = CabinetModel.round3(Math.min(MOUNTING_RAIL_HEIGHT_MM, spec.heightMm * 0.2));
      panels.push(PanelPiece('${spec.id}/mounting_rail', spec.id, "Wall mounting rail", spec.carcassMaterial,
        insideW, railH, t, spec.grain, EdgeBanding.none()));
    }

    final shelfDepth = CabinetModel.round3(Math.max(100.0,
      spec.depthMm - spec.backThicknessMm - CabinetModel.SHELF_SETBACK_MM));
    for (i in 0...shelves) {
      final idx = i + 1;
      panels.push(PanelPiece('${spec.id}/shelf_$idx', spec.id, 'Adjustable shelf $idx', spec.carcassMaterial, insideW,
        shelfDepth, t, spec.grain, carcassEdge));
    }

    final leafCount = spec.doorCount > 0 ? spec.doorCount : CabinetModel.doorCountFor(spec.widthMm);
    appendDoorZone(panels, bores, doorHeights, DoorZoneInput(spec.id, "door", "Wall door", spec.widthMm,
      spec.heightMm, leafCount, spec.frontMaterial, spec.grain));

    return Ok(MillworkUnit(spec.id, spec.label, Wall, spec.widthMm, spec.depthMm, spec.heightMm,
      spec.mountElevationMm, 0.0, t, panels, bores, [], doorHeights, 0, shelves, 0, 2, doorHeights.length));
  }

  /** Build a tall pantry tower or built-in appliance tower with ventilation gap, fixed niche shelves, and doors. */
  public static function tallCabinet(spec:TallCabinetSpec):Result<MillworkUnit, String> {
    final dimErr = validateCarcassDims(spec.id, spec.widthMm, spec.depthMm, spec.heightMm, spec.panelThicknessMm);
    if (dimErr != null) return Err(dimErr);
    if (spec.heightMm < 1500.0) {
      return Err('Tall cabinet "${spec.id}" carcass height (${spec.heightMm} mm) must be at least 1500 mm');
    }
    if (spec.backThicknessMm <= 0.0 || spec.plinthHeightMm < 0.0) {
      return Err('Tall cabinet "${spec.id}" has invalid back or plinth thickness');
    }

    final sortedNiches = spec.niches.copy();
    sortedNiches.sort((a, b) -> Comparison.compare(a.bottomOffsetMm, b.bottomOffsetMm));
    final t = spec.panelThicknessMm;
    final usableTop = spec.heightMm - t;
    var cursor = t;
    for (niche in sortedNiches) {
      if (niche.heightMm <= 0.0 || niche.ventilationGapMm < 0.0 || niche.ventilationGapMm >= spec.depthMm - 100.0) {
        return Err('Tall cabinet "${spec.id}" niche "${niche.label}" has invalid height or ventilation gap');
      }
      if (niche.bottomOffsetMm < cursor) {
        return Err('Tall cabinet "${spec.id}" niche "${niche.label}" overlaps lower carcass boundary or prior niche');
      }
      final nicheTop = niche.bottomOffsetMm + niche.heightMm;
      if (nicheTop > usableTop) {
        return Err('Tall cabinet "${spec.id}" niche "${niche.label}" exceeds carcass height');
      }
      cursor = nicheTop + t;
    }

    final insideW = CabinetModel.round3(spec.widthMm - 2.0 * t);
    final panels:Array<PanelPiece> = [];
    final bores:Array<HingeCupBore> = [];
    final doorHeights:Array<Float> = [];
    final carcassEdge = EdgeBanding.frontEdge(CARCASS_TAPE_MM);
    final isAppliance = sortedNiches.length > 0;
    final maxVentGap = isAppliance ? maxVentilationGap(sortedNiches) : 0.0;
    final adjShelves = spec.adjustableShelfCount < 0 ? 0 : spec.adjustableShelfCount;
    final leftId = '${spec.id}/left';
    final rightId = '${spec.id}/right';
    final leftDados = !isAppliance ? backDadoFor(leftId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm) : [];
    final rightDados = !isAppliance ? backDadoFor(rightId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm) : [];
    final leftDrills = adjShelves > 0
      ? shelfPinDrillsFor(leftId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm, leftDados.length > 0) : [];
    final rightDrills = adjShelves > 0
      ? shelfPinDrillsFor(rightId, spec.heightMm, spec.depthMm, t, spec.backThicknessMm, rightDados.length > 0) : [];

    panels.push(PanelPiece(leftId, spec.id, "Left gable", spec.carcassMaterial, spec.heightMm,
      spec.depthMm, t, spec.grain, carcassEdge, [], leftDrills, leftDados));
    panels.push(PanelPiece(rightId, spec.id, "Right gable", spec.carcassMaterial, spec.heightMm,
      spec.depthMm, t, spec.grain, carcassEdge, [], rightDrills, rightDados));

    final deckDepth = isAppliance ? CabinetModel.round3(spec.depthMm - maxVentGap) : spec.depthMm;
    final bottomId = '${spec.id}/bottom';
    final topId = '${spec.id}/top';
    panels.push(PanelPiece(bottomId, spec.id, "Bottom deck", spec.carcassMaterial, insideW, deckDepth, t,
      spec.grain, carcassEdge, [], [],
      !isAppliance ? backDadoFor(bottomId, insideW, deckDepth, t, spec.backThicknessMm) : []));
    panels.push(PanelPiece(topId, spec.id, "Top deck", spec.carcassMaterial, insideW, deckDepth, t,
      spec.grain, carcassEdge, [], [],
      !isAppliance ? backDadoFor(topId, insideW, deckDepth, t, spec.backThicknessMm) : []));

    if (spec.plinthHeightMm > 0.0) {
      panels.push(PanelPiece('${spec.id}/plinth', spec.id, "Plinth kickplate", spec.carcassMaterial, spec.widthMm,
        spec.plinthHeightMm, t, spec.grain, carcassEdge));
    }

    final leafCount = spec.doorCountPerZone > 0 ? spec.doorCountPerZone : CabinetModel.doorCountFor(spec.widthMm);

    if (!isAppliance) {
      // Pantry tower: full rear back, adjustable shelves, full-height door(s).
      panels.push(PanelPiece('${spec.id}/back', spec.id, "Back panel", spec.backMaterial, insideW, spec.heightMm,
        spec.backThicknessMm, None, EdgeBanding.none()));
      final shelfDepth = CabinetModel.round3(Math.max(100.0,
        spec.depthMm - spec.backThicknessMm - CabinetModel.SHELF_SETBACK_MM));
      for (i in 0...adjShelves) {
        final idx = i + 1;
        panels.push(PanelPiece('${spec.id}/shelf_$idx', spec.id, 'Pantry shelf $idx', spec.carcassMaterial, insideW,
          shelfDepth, t, spec.grain, carcassEdge));
      }
      appendDoorZone(panels, bores, doorHeights, DoorZoneInput(spec.id, "door", "Pantry door", spec.widthMm,
        spec.heightMm, leafCount, spec.frontMaterial, spec.grain));
    } else {
      // Appliance tower: fixed ventilated shelves around each niche + upper/lower cupboard doors & backs.
      for (i in 0...sortedNiches.length) {
        final niche = sortedNiches[i];
        final idx = i + 1;
        final fixedDepth = CabinetModel.round3(spec.depthMm - niche.ventilationGapMm);
        if (niche.bottomOffsetMm > t + 1.0) {
          panels.push(PanelPiece('${spec.id}/niche_${idx}_floor', spec.id, 'Fixed shelf below ${niche.label}',
            spec.carcassMaterial, insideW, fixedDepth, t, spec.grain, carcassEdge));
        }
        final topLimit = niche.bottomOffsetMm + niche.heightMm;
        if (topLimit < spec.heightMm - t - 1.0) {
          panels.push(PanelPiece('${spec.id}/niche_${idx}_ceiling', spec.id, 'Fixed shelf above ${niche.label}',
            spec.carcassMaterial, insideW, fixedDepth, t, spec.grain, carcassEdge));
        }
      }

      final lowestNiche = sortedNiches[0];
      final lowerZoneH = CabinetModel.round3(lowestNiche.bottomOffsetMm);
      if (lowerZoneH >= MIN_DOOR_ZONE_HEIGHT_MM) {
        panels.push(PanelPiece('${spec.id}/back_lower', spec.id, "Lower back panel", spec.backMaterial, insideW,
          lowerZoneH, spec.backThicknessMm, None, EdgeBanding.none()));
        appendDoorZone(panels, bores, doorHeights, DoorZoneInput(spec.id, "door_lower", "Lower door", spec.widthMm,
          lowerZoneH, leafCount, spec.frontMaterial, spec.grain));
      }

      final highestNiche = sortedNiches[sortedNiches.length - 1];
      final upperStart = highestNiche.bottomOffsetMm + highestNiche.heightMm;
      final upperZoneH = CabinetModel.round3(spec.heightMm - upperStart);
      if (upperZoneH >= MIN_DOOR_ZONE_HEIGHT_MM) {
        panels.push(PanelPiece('${spec.id}/back_upper', spec.id, "Upper back panel", spec.backMaterial, insideW,
          upperZoneH, spec.backThicknessMm, None, EdgeBanding.none()));
        appendDoorZone(panels, bores, doorHeights, DoorZoneInput(spec.id, "door_upper", "Upper door", spec.widthMm,
          upperZoneH, leafCount, spec.frontMaterial, spec.grain));
      }

      final shelfDepth = CabinetModel.round3(Math.max(100.0,
        spec.depthMm - maxVentGap - CabinetModel.SHELF_SETBACK_MM));
      for (i in 0...adjShelves) {
        final idx = i + 1;
        panels.push(PanelPiece('${spec.id}/shelf_$idx', spec.id, 'Adjustable shelf $idx', spec.carcassMaterial,
          insideW, shelfDepth, t, spec.grain, carcassEdge));
      }
    }

    final kind = isAppliance ? TallAppliance : TallPantry;
    final overallHeight = CabinetModel.round3(spec.heightMm + spec.plinthHeightMm);
    return Ok(MillworkUnit(spec.id, spec.label, kind, spec.widthMm, spec.depthMm, overallHeight, 0.0,
      spec.plinthHeightMm, t, panels, bores, [], doorHeights, 0, adjShelves, 4, 0, doorHeights.length));
  }

  /** Build a validated countertop worktop slab with overhangs, optional backsplash, and sink/hob cutouts. */
  public static function countertop(spec:CountertopSpec):Result<MillworkUnit, String> {
    if (spec.runLengthMm <= 0.0 || spec.baseDepthMm <= 0.0 || spec.thicknessMm <= 0.0) {
      return Err('Countertop "${spec.id}" requires positive run length, base depth, and thickness');
    }
    if (spec.frontOverhangMm < 0.0 || spec.leftOverhangMm < 0.0 || spec.rightOverhangMm < 0.0) {
      return Err('Countertop "${spec.id}" overhangs cannot be negative');
    }
    if (spec.backsplashHeightMm < 0.0 || (spec.backsplashHeightMm > 0.0 && spec.backsplashThicknessMm <= 0.0)) {
      return Err('Countertop "${spec.id}" has invalid backsplash dimensions');
    }

    final totalLength = CabinetModel.round3(spec.runLengthMm + spec.leftOverhangMm + spec.rightOverhangMm);
    final totalDepth = CabinetModel.round3(spec.baseDepthMm + spec.frontOverhangMm);

    // Validate every cutout against minimum front, back, side edge, and inter-cutout margins.
    for (i in 0...spec.cutouts.length) {
      final c = spec.cutouts[i];
      if (c.widthMm <= 0.0 || c.depthMm <= 0.0) {
        return Err('Countertop "${spec.id}" cutout "${c.id}" must have positive dimensions');
      }
      if (c.offsetXMm < spec.minEdgeMarginMm) {
        return Err('Countertop "${spec.id}" cutout "${c.id}" violates left edge margin (${c.offsetXMm} < ${spec.minEdgeMarginMm} mm)');
      }
      final rightMargin = totalLength - (c.offsetXMm + c.widthMm);
      if (rightMargin < spec.minEdgeMarginMm) {
        return Err('Countertop "${spec.id}" cutout "${c.id}" violates right edge margin (${CabinetModel.round3(rightMargin)} < ${spec.minEdgeMarginMm} mm)');
      }
      if (c.offsetYMm < spec.minBackMarginMm) {
        return Err('Countertop "${spec.id}" cutout "${c.id}" violates back margin (${c.offsetYMm} < ${spec.minBackMarginMm} mm)');
      }
      final frontMargin = totalDepth - (c.offsetYMm + c.depthMm);
      if (frontMargin < spec.minFrontMarginMm) {
        return Err('Countertop "${spec.id}" cutout "${c.id}" violates front margin (${CabinetModel.round3(frontMargin)} < ${spec.minFrontMarginMm} mm)');
      }
      for (j in (i + 1)...spec.cutouts.length) {
        final other = spec.cutouts[j];
        final xGap = Math.max(other.offsetXMm - (c.offsetXMm + c.widthMm),
          c.offsetXMm - (other.offsetXMm + other.widthMm));
        final yGap = Math.max(other.offsetYMm - (c.offsetYMm + c.depthMm),
          c.offsetYMm - (other.offsetYMm + other.depthMm));
        if (xGap < spec.minCutoutSpacingMm && yGap < spec.minCutoutSpacingMm) {
          return Err('Countertop "${spec.id}" cutouts "${c.id}" and "${other.id}" violate minimum spacing (${spec.minCutoutSpacingMm} mm)');
        }
      }
    }

    final slabBanding = EdgeBanding(front: true, back: false, top: spec.leftOverhangMm > 0.0,
      bottom: spec.rightOverhangMm > 0.0, tapeThicknessMm: FRONT_TAPE_MM);
    final slabCutouts:Array<PanelCutout> = [
      for (c in spec.cutouts) PanelCutout(c.id, c.kind, c.offsetXMm, c.offsetYMm, c.widthMm, c.depthMm)
    ];
    final panels:Array<PanelPiece> = [
      PanelPiece('${spec.id}/slab', spec.id, "Worktop slab", spec.material, totalLength, totalDepth,
        spec.thicknessMm, AlongLength, slabBanding, slabCutouts)
    ];

    if (spec.backsplashHeightMm > 0.0) {
      final upstandBanding = EdgeBanding(front: true, back: false, top: true, bottom: true,
        tapeThicknessMm: FRONT_TAPE_MM);
      panels.push(PanelPiece('${spec.id}/backsplash', spec.id, "Backsplash upstand", spec.material, totalLength,
        spec.backsplashHeightMm, spec.backsplashThicknessMm, AlongLength, upstandBanding));
    }

    return Ok(MillworkUnit(spec.id, spec.label, Countertop, totalLength, totalDepth, spec.thicknessMm,
      spec.elevationMm, 0.0, spec.thicknessMm, panels, [], spec.cutouts.copy(), [], 0, 0, 0, 0, 0));
  }

  static function validateCarcassDims(id:String, widthMm:Float, depthMm:Float, heightMm:Float,
      panelThicknessMm:Float):Null<String> {
    if (panelThicknessMm <= 0.0 || widthMm <= 2.0 * panelThicknessMm + 50.0) {
      return 'Cabinet "$id" width ($widthMm mm) is too small for panel thickness ($panelThicknessMm mm)';
    }
    if (depthMm < 150.0 || heightMm < 150.0) {
      return 'Cabinet "$id" requires depth >= 150 mm and height >= 150 mm';
    }
    return null;
  }

  static function maxVentilationGap(niches:Array<ApplianceNicheSpec>):Float {
    var gap = 0.0;
    for (n in niches) {
      if (n.ventilationGapMm > gap) gap = n.ventilationGapMm;
    }
    return gap;
  }

  static function appendDrawers(panels:Array<PanelPiece>, spec:BaseCabinetSpec, drawerCount:Int,
      insideW:Float):Void {
    final t = spec.panelThicknessMm;
    final frontBanding = EdgeBanding.allEdges(FRONT_TAPE_MM);
    final boxBanding = EdgeBanding.frontEdge(CARCASS_TAPE_MM);
    final totalReveals = (drawerCount + 1) * DRAWER_REVEAL_MM;
    final frontH = CabinetModel.round3(Math.max(100.0, (spec.heightMm - totalReveals) / drawerCount));
    final frontW = CabinetModel.round3(Math.max(100.0, spec.widthMm - 2.0 * CabinetModel.DOOR_REVEAL_MM));
    final boxW = CabinetModel.round3(Math.max(100.0, insideW - DRAWER_SIDE_CLEARANCE_MM));
    final boxD = CabinetModel.round3(Math.max(150.0, spec.depthMm - DRAWER_BOX_DEPTH_CLEARANCE_MM));
    final boxH = CabinetModel.round3(Math.max(70.0, frontH - 40.0));
    final boxT = Math.min(16.0, t);

    for (i in 0...drawerCount) {
      final idx = i + 1;
      final leftId = '${spec.id}/drawer_${idx}_left';
      final rightId = '${spec.id}/drawer_${idx}_right';
      final backId = '${spec.id}/drawer_${idx}_back';
      panels.push(PanelPiece('${spec.id}/drawer_front_$idx', spec.id, 'Drawer front $idx', spec.frontMaterial,
        frontW, frontH, CabinetModel.DOOR_THICKNESS_MM, spec.grain, frontBanding));
      panels.push(PanelPiece(leftId, spec.id, 'Drawer $idx left side', spec.carcassMaterial,
        boxD, boxH, boxT, None, boxBanding, [], [],
        drawerBottomDadoFor(leftId, boxD, boxH, boxT, spec.backThicknessMm)));
      panels.push(PanelPiece(rightId, spec.id, 'Drawer $idx right side',
        spec.carcassMaterial, boxD, boxH, boxT, None, boxBanding, [], [],
        drawerBottomDadoFor(rightId, boxD, boxH, boxT, spec.backThicknessMm)));
      panels.push(PanelPiece(backId, spec.id, 'Drawer $idx back', spec.carcassMaterial,
        boxW, boxH, boxT, None, boxBanding, [], [],
        drawerBottomDadoFor(backId, boxW, boxH, boxT, spec.backThicknessMm)));
      panels.push(PanelPiece('${spec.id}/drawer_${idx}_bottom', spec.id, 'Drawer $idx bottom', spec.backMaterial,
        boxW, boxD, spec.backThicknessMm, None, EdgeBanding.none()));
    }
  }

  static function appendDoorZone(panels:Array<PanelPiece>, bores:Array<HingeCupBore>, doorHeights:Array<Float>,
      zone:DoorZoneInput):Void {
    final doorH = CabinetModel.round3(Math.max(100.0, zone.zoneHeightMm - 2.0 * CabinetModel.DOOR_REVEAL_MM));
    final frontBanding = EdgeBanding.allEdges(FRONT_TAPE_MM);
    final leaves = zone.leafCount < 1 ? 1 : zone.leafCount;
    final totalReveal = (leaves + 1) * CabinetModel.DOOR_REVEAL_MM;
    final leafW = CabinetModel.round3(Math.max(100.0, (zone.cabinetWidthMm - totalReveal) / leaves));

    for (i in 0...leaves) {
      final idx = i + 1;
      final panelId = '${zone.unitId}/${zone.prefix}_$idx';
      final label = leaves == 1 ? zone.labelPrefix : '${zone.labelPrefix} $idx';
      final hingeDrills = appendHingeBores(bores, panelId, doorH, leafW, CabinetModel.DOOR_THICKNESS_MM);
      panels.push(PanelPiece(panelId, zone.unitId, label, zone.frontMaterial, doorH, leafW,
        CabinetModel.DOOR_THICKNESS_MM, zone.grain, frontBanding, [], hingeDrills));
      doorHeights.push(doorH);
    }
  }

  static function appendHingeBores(bores:Array<HingeCupBore>, panelId:String, doorHeightMm:Float,
      doorWidthMm:Float, doorThicknessMm:Float):Array<PanelDrill> {
    final count = CabinetHardware.hingesForDoorHeight(doorHeightMm);
    final endOffset = Math.min(HINGE_END_OFFSET_MM, doorHeightMm * 0.2);
    final usableSpan = Math.max(0.0, doorHeightMm - 2.0 * endOffset);
    final drills:Array<PanelDrill> = [];
    final depthMm = CabinetModel.round3(Math.min(12.5, Math.max(1.0, doorThicknessMm - 2.5)));
    final yMm = CabinetModel.round3(Math.min(HINGE_EDGE_OFFSET_MM, doorWidthMm * 0.5));
    for (i in 0...count) {
      final xPos = CabinetModel.round3(count == 1 ? doorHeightMm * 0.5 : endOffset + usableSpan * i / (count - 1));
      bores.push(HingeCupBore(panelId, HINGE_EDGE_OFFSET_MM, xPos));
      if (doorWidthMm >= 45.0 && doorHeightMm >= 60.0) {
        drills.push(PanelDrill('$panelId/hinge_${i + 1}', "hinge_cup", xPos, yMm, 35.0, depthMm));
      }
    }
    return drills;
  }

  static function backDadoFor(panelId:String, spanMm:Float, depthMm:Float, panelThicknessMm:Float,
      backThicknessMm:Float):Array<PanelDado> {
    if (panelThicknessMm < 12.0 || backThicknessMm <= 0.0 || spanMm <= 0.0) return [];
    final yMm = CabinetModel.round3(depthMm - BACK_DADO_SETBACK_MM - backThicknessMm);
    if (yMm < 20.0) return [];
    final dadoDepth = CabinetModel.round3(Math.min(BACK_DADO_DEPTH_MM, panelThicknessMm * 0.45));
    return [PanelDado('$panelId/back_dado', "back_dado", 0.0, yMm, CabinetModel.round3(spanMm),
      CabinetModel.round3(backThicknessMm), dadoDepth)];
  }

  static function drawerBottomDadoFor(panelId:String, lengthMm:Float, heightMm:Float, panelThicknessMm:Float,
      bottomThicknessMm:Float):Array<PanelDado> {
    if (panelThicknessMm < 10.0 || bottomThicknessMm <= 0.0 || lengthMm <= 0.0) return [];
    if (heightMm < DRAWER_DADO_SETBACK_MM + bottomThicknessMm + 16.0) return [];
    final dadoDepth = CabinetModel.round3(Math.min(DRAWER_DADO_DEPTH_MM, panelThicknessMm * 0.4));
    return [PanelDado('$panelId/bottom_dado', "drawer_bottom_dado", 0.0, DRAWER_DADO_SETBACK_MM,
      CabinetModel.round3(lengthMm), CabinetModel.round3(bottomThicknessMm), dadoDepth)];
  }

  /**
   * Build standard European System-32 5 mm shelf-pin vertical drill rows (`front` and `rear` columns,
   * 32 mm pitch, 37 mm edge setback) for a cabinet side gable panel.
   */
  public static function system32Drills(panelId:String, heightMm:Float, depthMm:Float,
      panelThicknessMm:Float = 18.0, backThicknessMm:Float = 0.0, hasBackDado:Bool = false):Array<PanelDrill>
    return shelfPinDrillsFor(panelId, heightMm, depthMm, panelThicknessMm, backThicknessMm, hasBackDado);

  static function shelfPinDrillsFor(panelId:String, heightMm:Float, depthMm:Float, panelThicknessMm:Float,
      backThicknessMm:Float, hasBackDado:Bool):Array<PanelDrill> {
    if (panelThicknessMm < 14.0 || heightMm < 256.0 || depthMm < 150.0) return [];
    final endMargin = heightMm >= 2.0 * SYSTEM32_END_MARGIN_MM + SYSTEM32_PITCH_MM
      ? SYSTEM32_END_MARGIN_MM : 64.0;
    final usableHeight = heightMm - 2.0 * endMargin;
    if (usableHeight < SYSTEM32_PITCH_MM) return [];
    final holeSteps = Math.floor(usableHeight / SYSTEM32_PITCH_MM);
    final frontCol = SYSTEM32_EDGE_SETBACK_MM;
    final rearBase = hasBackDado ? depthMm - BACK_DADO_SETBACK_MM - backThicknessMm : depthMm;
    final rearCol = CabinetModel.round3(rearBase - SYSTEM32_EDGE_SETBACK_MM);
    if (frontCol <= 10.0 || rearCol <= frontCol + 40.0 || rearCol >= depthMm - 10.0) return [];

    final boreDepth = CabinetModel.round3(Math.min(SHELF_PIN_DEPTH_MM, Math.max(1.0, panelThicknessMm - 3.0)));
    final drills:Array<PanelDrill> = [];
    final cols = [frontCol, rearCol];
    for (cIdx in 0...cols.length) {
      final col = cols[cIdx];
      final colTag = cIdx == 0 ? "front" : "rear";
      for (step in 0...(holeSteps + 1)) {
        final alongH = CabinetModel.round3(endMargin + step * SYSTEM32_PITCH_MM);
        drills.push(PanelDrill('$panelId/pin_${colTag}_${step + 1}', "shelf_pin", alongH, col,
          SHELF_PIN_DIAMETER_MM, boreDepth));
      }
    }
    return drills;
  }
}

/** Hardware bill of materials and linear edge-banding aggregator for millwork runs. */
class CabinetHardware {
  /** Concealed soft-close hinge count for one door leaf height: 2 (<=900 mm), 3 (901-1500 mm), 4 (>1500 mm). */
  public static function hingesForDoorHeight(doorHeightMm:Float):Int {
    if (doorHeightMm <= 900.0) return 2;
    if (doorHeightMm <= 1500.0) return 3;
    return 4;
  }

  /** Summarize all hardware items and linear edge-banding meters grouped by tape thickness across a millwork run. */
  public static function summarize(units:Array<MillworkUnit>):HardwareSchedule {
    var hinges = 0;
    var drawerSlides = 0;
    var handles = 0;
    var shelfPins = 0;
    var plinthLegs = 0;
    var wallBrackets = 0;
    final allPanels:Array<PanelPiece> = [];

    for (unit in units) {
      for (doorH in unit.doorHeightsMm) hinges += hingesForDoorHeight(doorH);
      drawerSlides += unit.drawerCount;
      handles += unit.handleCount;
      shelfPins += unit.adjustableShelfCount * 4;
      plinthLegs += unit.plinthLegCount;
      wallBrackets += unit.wallBracketSetCount;
      for (panel in unit.panels) allPanels.push(panel);
    }

    final banding = summarizeEdgeBanding(allPanels);
    var totalBandingM = 0.0;
    for (entry in banding) totalBandingM += entry.lengthM;

    final items:Array<HardwareItem> = [];
    if (hinges > 0) {
      items.push(HardwareItem("hinge_soft_close_110", "Concealed soft-close hinge (110 deg)", hinges, "ea"));
    }
    if (drawerSlides > 0) {
      items.push(HardwareItem("drawer_slide_pair", "Full-extension soft-close drawer slide pair", drawerSlides,
        "pair"));
    }
    if (handles > 0) {
      items.push(HardwareItem("handle_pull", "Cabinet door/drawer handle pull", handles, "ea"));
    }
    if (shelfPins > 0) {
      items.push(HardwareItem("shelf_support_pin", "5 mm metal shelf support pin", shelfPins, "ea"));
    }
    if (plinthLegs > 0) {
      items.push(HardwareItem("plinth_leg_adj", "Adjustable cabinet plinth leg", plinthLegs, "ea"));
    }
    if (wallBrackets > 0) {
      items.push(HardwareItem("wall_bracket_set", "Concealed wall-hanging bracket set", wallBrackets, "set"));
    }

    return HardwareSchedule(items, hinges, drawerSlides, handles, shelfPins, plinthLegs, wallBrackets, banding,
      CabinetModel.round3(totalBandingM));
  }

  /** Group linear edge-banding meters by tape thickness across a panel list, sorted ascending by thickness. */
  public static function summarizeEdgeBanding(panels:Array<PanelPiece>):Array<EdgeBandingSummary> {
    final buckets:Array<{thickness:Float, mm:Float}> = [];
    for (panel in panels) {
      final mm = panel.bandingMm();
      if (mm <= 0.0) continue;
      final t = CabinetModel.round3(panel.banding.tapeThicknessMm);
      var found = false;
      for (i in 0...buckets.length) {
        final bucket = buckets[i];
        if (Math.abs(bucket.thickness - t) < 1e-6) {
          buckets[i] = {thickness: bucket.thickness, mm: bucket.mm + mm};
          found = true;
          break;
        }
      }
      if (!found) buckets.push({thickness: t, mm: mm});
    }
    buckets.sort((a, b) -> Comparison.compare(a.thickness, b.thickness));
    return [for (b in buckets) EdgeBandingSummary(b.thickness, CabinetModel.round3(b.mm / 1000.0))];
  }
}
