package materia.cabinetry;

import materia.cabinetry.KitchenCabinetBlueprint.KitchenCabinetBlueprintParams;
import std.collections.ReadonlyArray;

/** Canonical specification for a kitchen cabinet carcass and its optional fronts, shelves, and cutouts. */
struct CabinetSpec {
  public final kind:String;
  public final widthMm:Float;
  public final depthMm:Float;
  public final heightMm:Float;
  public final plinthHeightMm:Float;
  public final plinthSetbackMm:Float;
  public final panelThicknessMm:Float;
  public final backThicknessMm:Float;
  public final doorStyle:String;
  public final facing:String;
  /** True when side panels run full height to the floor with an inset plinth rail (FreeCAD base carcass style). */
  public final sideToFloor:Bool;
  public final includeShelves:Bool;
  public final includeDoors:Bool;
  /** Underside elevation above finished floor for wall-hung cabinets (`kind == "wall_unit"`). */
  public final mountElevationMm:Float = CabinetModel.WALL_UNIT_ELEVATION_MM;
}

/** One panel blank in cabinet-local millimetres (X along width, Y from wall forward, Z upward from floor). */
struct CabinetPanel {
  public final key:String;
  public final label:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final sizeX:Float;
  public final sizeY:Float;
  public final sizeZ:Float;
  public final cutLength:Float;
  public final cutWidth:Float;
  public final thickness:Float;
  public final material:String;
  public final edgeBandingMm:Float;

  /** Gross cut-blank surface area in square metres. */
  public function areaM2():Float return cutLength * cutWidth / 1e6;
}

/** Top carcass cutout geometry for sink and hob base cabinets. */
struct CabinetCutout {
  public final id:String;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final ox:Float;
  public final oy:Float;
  public final oz:Float;
}

/** Single-source panel, hardware, cutout, and takeoff derivation for one cabinet module. */
struct CabinetPlan {
  public final spec:CabinetSpec;
  public final isWall:Bool;
  public final isCounterBase:Bool;
  public final baseZMm:Float;
  public final effectivePlinthHeightMm:Float;
  public final overallHeightMm:Float;
  public final insideWidthMm:Float;
  public final panels:ReadonlyArray<CabinetPanel>;
  public final cutout:Null<CabinetCutout>;
  public final doorCount:Int;
  public final hingeCount:Int;
  public final shelfCount:Int;
  public final shelfPinCount:Int;
  public final panelCount:Int;
  public final boardAreaM2:Float;
  public final carcassAreaM2:Float;
  public final backAreaM2:Float;
  public final frontAreaM2:Float;
  public final edgeBandingM:Float;
  public final sku:String;
}

/** Canonical cabinet geometry and CNC panel-blank engine shared by `BaseCabinets` and `KitchenCabinetBlueprint`. */
class CabinetModel {
  public static inline final STANDARD_WIDTH_MM = 600.0;
  public static inline final STANDARD_HEIGHT_MM = 720.0;
  public static inline final STANDARD_DEPTH_MM = 560.0;
  public static inline final STANDARD_TOE_MM = 100.0;
  public static inline final STANDARD_PLINTH_SETBACK_MM = 60.0;

  public static inline final PANEL_THICKNESS_MM = 18.0;
  public static inline final BACK_THICKNESS_MM = 6.0;
  public static inline final DOOR_THICKNESS_MM = 18.0;
  public static inline final DOOR_REVEAL_MM = 2.0;
  public static inline final SHELF_SETBACK_MM = 20.0;
  public static inline final STRETCHER_DEPTH_MM = 100.0;
  public static inline final WALL_UNIT_ELEVATION_MM = 1450.0;
  public static inline final MODULAR_PLINTH_RECESS_MM = 50.0;

  /** Standard 600 x 720 x 560 mm frameless base carcass matching the FreeCAD Cabinetry defaults. */
  public static function standardBaseSpec():CabinetSpec {
    return CabinetSpec("base", STANDARD_WIDTH_MM, STANDARD_DEPTH_MM, STANDARD_HEIGHT_MM, STANDARD_TOE_MM,
      STANDARD_PLINTH_SETBACK_MM, PANEL_THICKNESS_MM, BACK_THICKNESS_MM, "slab", "south", true, false, false);
  }

  /** Convert ADR-006 `KitchenCabinetBlueprintParams` into the canonical cabinet specification. */
  public static function fromBlueprintParams(params:KitchenCabinetBlueprintParams):CabinetSpec {
    return CabinetSpec(params.kind, params.width.toMm(), params.depth.toMm(), params.height.toMm(),
      params.plinthHeight.toMm(), MODULAR_PLINTH_RECESS_MM, PANEL_THICKNESS_MM, BACK_THICKNESS_MM, params.doorStyle,
      params.facing, false, true, true);
  }

  /** Number of door leaves for a cabinet width in millimetres. */
  public static function doorCountFor(widthMm:Float):Int return widthMm > 600.0 ? 2 : 1;

  /** Number of concealed hinges for a cabinet kind and width in millimetres. */
  public static function hingeCountFor(kind:String, widthMm:Float):Int
    return doorCountFor(widthMm) * (kind == "tall" ? 4 : 2);

  /** Default adjustable interior shelf count for a modular cabinet kind and carcass height. */
  public static function shelfCountFor(kind:String, heightMm:Float):Int {
    return switch kind {
      case "sink_base": 0;
      case "hob_base": 1;
      case "wall_unit": heightMm >= 700.0 ? 2 : 1;
      case "tall":
        final count = Math.floor(heightMm / 450.0);
        count < 3 ? 3 : count;
      default: 1;
    };
  }

  /** Derive all panel blanks, cutouts, board areas, edge banding, and hardware counts from one spec. */
  public static function plan(spec:CabinetSpec):CabinetPlan {
    final isWall = spec.kind == "wall_unit";
    final isCounterBase = spec.kind == "base" || spec.kind == "sink_base" || spec.kind == "hob_base";
    final effectivePlinth = isWall ? 0.0 : Math.max(0.0, spec.plinthHeightMm);
    final baseZ = if (isWall) spec.mountElevationMm else if (spec.sideToFloor) 0.0 else effectivePlinth;
    final overallHeight = spec.sideToFloor ? round3(spec.heightMm) : round3(spec.heightMm + effectivePlinth);
    final panelT = spec.panelThicknessMm;
    final backT = spec.backThicknessMm;
    final inside = spec.widthMm - 2.0 * panelT;
    final panels:Array<CabinetPanel> = [];

    // Left and right carcass gables.
    panels.push(CabinetPanel("left", "Left side", 0.0, 0.0, baseZ, panelT, spec.depthMm, spec.heightMm,
      spec.heightMm, spec.depthMm, panelT, "carcass", spec.heightMm));
    panels.push(CabinetPanel("right", "Right side", spec.widthMm - panelT, 0.0, baseZ, panelT, spec.depthMm,
      spec.heightMm, spec.heightMm, spec.depthMm, panelT, "carcass", spec.heightMm));

    // Bottom deck.
    final bottomZ = spec.sideToFloor ? effectivePlinth : baseZ;
    panels.push(CabinetPanel("bottom", "Bottom", panelT, 0.0, bottomZ, inside, spec.depthMm, panelT, inside,
      spec.depthMm, panelT, "carcass", inside));

    // Top deck or open-top front/back stretcher rails for sink and hob modules.
    final topZ = baseZ + spec.heightMm - panelT;
    if (!spec.sideToFloor && (spec.kind == "sink_base" || spec.kind == "hob_base")) {
      final railDepth = Math.min(STRETCHER_DEPTH_MM, spec.depthMm * 0.25);
      panels.push(CabinetPanel("top_front_rail", "Top front stretcher", panelT, spec.depthMm - railDepth, topZ,
        inside, railDepth, panelT, inside, railDepth, panelT, "carcass", inside));
      panels.push(CabinetPanel("top_back_rail", "Top back stretcher", panelT, 0.0, topZ, inside, railDepth, panelT,
        inside, railDepth, panelT, "carcass", inside));
    } else {
      panels.push(CabinetPanel("top", "Top", panelT, 0.0, topZ, inside, spec.depthMm, panelT, inside, spec.depthMm,
        panelT, "carcass", inside));
    }

    // Rear back panel.
    final backHeight = spec.sideToFloor ? spec.heightMm - effectivePlinth : spec.heightMm;
    panels.push(CabinetPanel("back", "Back", panelT, 0.0, bottomZ, inside, backT, backHeight, inside, backHeight,
      backT, "back", 0.0));

    // Plinth rail (side-to-floor) or front kickplate (modular on plinth).
    if (!isWall && effectivePlinth > 0.0) {
      if (spec.sideToFloor) {
        panels.push(CabinetPanel("plinth", "Plinth rail", panelT, spec.depthMm - spec.plinthSetbackMm, 0.0, inside,
          panelT, effectivePlinth, inside, effectivePlinth, panelT, "carcass", inside));
      } else {
        final plinthDepth = Math.max(100.0, spec.depthMm - spec.plinthSetbackMm);
        final kickY = Math.max(0.0, plinthDepth - panelT);
        panels.push(CabinetPanel("plinth", "Plinth kickplate", 0.0, kickY, 0.0, spec.widthMm, panelT,
          effectivePlinth, spec.widthMm, effectivePlinth, panelT, "carcass", spec.widthMm));
      }
    }

    // Adjustable interior shelves.
    final shelfCount = spec.includeShelves ? shelfCountFor(spec.kind, spec.heightMm) : 0;
    if (shelfCount > 0) {
      final shelfDepth = Math.max(100.0, spec.depthMm - backT - SHELF_SETBACK_MM);
      final cavityBottom = bottomZ + panelT;
      final cavityHeight = Math.max(0.0, spec.heightMm - 2.0 * panelT);
      for (i in 0...shelfCount) {
        final shelfZ = round3(cavityBottom + cavityHeight * (i + 1) / (shelfCount + 1) - panelT * 0.5);
        final index = i + 1;
        panels.push(CabinetPanel('shelf_$index', 'Shelf $index', panelT, backT, shelfZ, inside, shelfDepth, panelT,
          inside, shelfDepth, panelT, "carcass", inside));
      }
    }

    // Front door panels.
    final doorCount = doorCountFor(spec.widthMm);
    final hingeCount = hingeCountFor(spec.kind, spec.widthMm);
    if (spec.includeDoors) {
      final doorHeight = Math.max(100.0, spec.heightMm - 2.0 * DOOR_REVEAL_MM);
      final frontMaterial = 'front-${spec.doorStyle}';
      if (doorCount == 1) {
        final doorWidth = Math.max(100.0, spec.widthMm - 2.0 * DOOR_REVEAL_MM);
        panels.push(CabinetPanel("door_1", "Door", DOOR_REVEAL_MM, spec.depthMm, baseZ + DOOR_REVEAL_MM, doorWidth,
          DOOR_THICKNESS_MM, doorHeight, doorHeight, doorWidth, DOOR_THICKNESS_MM, frontMaterial,
          2.0 * (doorHeight + doorWidth)));
      } else {
        final leafWidth = round3(Math.max(100.0, (spec.widthMm - 3.0 * DOOR_REVEAL_MM) * 0.5));
        final edge = 2.0 * (doorHeight + leafWidth);
        panels.push(CabinetPanel("door_1", "Left door", DOOR_REVEAL_MM, spec.depthMm, baseZ + DOOR_REVEAL_MM,
          leafWidth, DOOR_THICKNESS_MM, doorHeight, doorHeight, leafWidth, DOOR_THICKNESS_MM, frontMaterial, edge));
        panels.push(CabinetPanel("door_2", "Right door", round3(DOOR_REVEAL_MM + leafWidth + DOOR_REVEAL_MM),
          spec.depthMm, baseZ + DOOR_REVEAL_MM, leafWidth, DOOR_THICKNESS_MM, doorHeight, doorHeight, leafWidth,
          DOOR_THICKNESS_MM, frontMaterial, edge));
      }
    }

    // Sink / hob top cutouts.
    final cutout:Null<CabinetCutout> = if (spec.kind == "sink_base") {
      CabinetCutout("sink_cutout", Math.max(350.0, spec.widthMm - 100.0), Math.max(350.0, spec.depthMm - 140.0),
        200.0, 50.0, 70.0, baseZ + spec.heightMm - 190.0);
    } else if (spec.kind == "hob_base") {
      CabinetCutout("hob_cutout", Math.max(480.0, spec.widthMm - 60.0), 490.0, 80.0, 30.0, 55.0,
        baseZ + spec.heightMm - 70.0);
    } else {
      null;
    };

    // Aggregate board areas and edge banding directly from the generated panel list.
    var totalArea = 0.0;
    var carcassArea = 0.0;
    var backArea = 0.0;
    var frontArea = 0.0;
    var totalEdgeMm = 0.0;
    for (panel in panels) {
      final area = panel.areaM2();
      totalArea += area;
      if (panel.material == "back") backArea += area;
      else if (panel.material.startsWith("front-")) frontArea += area;
      else carcassArea += area;
      totalEdgeMm += panel.edgeBandingMm;
    }

    final sku = 'CAB-${spec.kind.toUpperCase()}-${Math.round(spec.widthMm)}-${spec.doorStyle.toUpperCase()}';
    return CabinetPlan(spec, isWall, isCounterBase, baseZ, effectivePlinth, overallHeight, inside, panels, cutout,
      doorCount, hingeCount, shelfCount, shelfCount * 4, panels.length, round3(totalArea), round3(carcassArea),
      round3(backArea), round3(frontArea), round3(totalEdgeMm / 1000.0), sku);
  }

  public static function round3(value:Float):Float return value.roundTo(3);
}
