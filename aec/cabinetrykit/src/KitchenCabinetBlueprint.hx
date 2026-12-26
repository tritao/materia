package cabinetrykit;

import cabinetrykit.BaseCabinets;
import cabinetrykit.CabinetModel;
import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import std.expression.Value;
import std.units.Length;

/** Single-source parameter contract for the ADR-006 modular kitchen cabinet component. */
struct KitchenCabinetBlueprintParams {
  @:Choice("base,sink_base,hob_base,tall,wall_unit") @:Doc("Kitchen cabinet module kind")
  public final kind:String = "base";
  @:Range(min: 300mm, max: 1200mm) @:Doc("Cabinet module width")
  public final width:Length = 600mm;
  @:Range(min: 280mm, max: 700mm) @:Doc("Cabinet carcass depth")
  public final depth:Length = 600mm;
  @:Range(min: 360mm, max: 2400mm) @:Doc("Cabinet carcass height excluding plinth")
  public final height:Length = 720mm;
  @:Range(min: 0mm, max: 200mm) @:Doc("Floor plinth height")
  public final plinthHeight:Length = 150mm;
  @:Choice("slab,shaker,handleless,glazed") @:Doc("Door front panel style")
  public final doorStyle:String = "slab";
  @:Choice("north,south,east,west") @:Doc("Cardinal direction the cabinet front faces")
  public final facing:String = "south";
}

/** Pure-data ADR-006 blueprint for base, sink, hob, tall, and wall kitchen cabinetry modules. */
class KitchenCabinetBlueprint {
  public static final ID = "cabinetrykit.kitchen-cabinet";
  public static final LABEL = "Kitchen Cabinet";
  public static final VERSION = "1.0";

  public static function descriptor():ComponentDescriptor {
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<KitchenCabinetBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid KitchenCabinetBlueprintParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, VERSION, Code, inputs, [], build, describe);
  }

  /** Canonical default parameters for a cabinet kind (`base`, `sink_base`, `hob_base`, `tall`, `wall_unit`). */
  public static function defaultParams(kind:String = "base"):KitchenCabinetBlueprintParams {
    return switch kind {
      case "wall_unit": new KitchenCabinetBlueprintParams(kind: "wall_unit", depth: 350mm, plinthHeight: 0mm);
      case "tall": new KitchenCabinetBlueprintParams(kind: "tall", height: 2100mm);
      default: new KitchenCabinetBlueprintParams(kind: kind);
    };
  }

  /** Derive the canonical `CabinetPlan` (panels, cutouts, areas, hardware) for a blueprint parameter set. */
  public static function plan(params:KitchenCabinetBlueprintParams):CabinetPlan
    return CabinetModel.plan(CabinetModel.fromBlueprintParams(params));

  /** Derive deterministic CNC `CabinetPart` panel blanks directly from blueprint parameters. */
  public static function panelParts(params:KitchenCabinetBlueprintParams, id:String = "cabinet/1",
      label:String = "Kitchen Cabinet", cabinet:Int = 1):Array<CabinetPart>
    return BaseCabinets.fromBlueprint(params, id, label, cabinet);

  /** Render a single-cabinet CNC CSV cut list directly from blueprint parameters. */
  public static function cutList(params:KitchenCabinetBlueprintParams, id:String = "cabinet/1",
      label:String = "Kitchen Cabinet", storey:String = "", wall:String = ""):String
    return BaseCabinets.cutListForBlueprints([new BlueprintCabinetEntry(id, label, params, storey, wall)]);

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final kind = readText(inputs, "kind") ?? "base";
    final defaults = defaultParams(kind);
    final controls = new Map<String, FieldControl>();

    final minWidth = switch kind {
      case "hob_base": 600.0;
      case "sink_base": 450.0;
      default: 300.0;
    };
    final isWall = kind == "wall_unit";
    final isTall = kind == "tall";

    controls.set("width", new FieldControl(new ParameterHints([], minWidth, 1200.0), true, true,
      Number(defaults.width.toMm(), "length")));
    controls.set("depth",
      new FieldControl(new ParameterHints([], isWall ? 280.0 : 500.0, isWall ? 420.0 : 700.0), true, true,
      Number(defaults.depth.toMm(), "length")));
    controls.set("height",
      new FieldControl(new ParameterHints([], isTall ? 1800.0 : 360.0, isTall ? 2400.0 : 1200.0), true, true,
      Number(defaults.height.toMm(), "length")));
    controls.set("plinthHeight",
      new FieldControl(new ParameterHints([], isWall ? 0.0 : 50.0, isWall ? 0.0 : 200.0), !isWall, !isWall,
      Number(defaults.plinthHeight.toMm(), "length")));

    final findings:Array<ComponentDiagnostic> = [];
    if (decodeParams(inputs) is Ok(params)) {
      collectFindings(params, findings);
    }
    return new InterfaceState(controls, findings);
  }

  static function build(inputs:Map<String, Value>, _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try decodeParams(inputs);
    final findings:Array<ComponentDiagnostic> = [];
    collectFindings(params, findings);

    final cab = plan(params);
    final widthMm = cab.spec.widthMm;
    final depthMm = cab.spec.depthMm;
    final heightMm = cab.spec.heightMm;
    final baseZ = cab.baseZMm;
    final features:Array<BlueprintFeature> = [];

    if (!cab.isWall && cab.effectivePlinthHeightMm > 0.0) {
      features.push(boxFeature("plinth", widthMm, Math.max(100.0, depthMm - cab.spec.plinthSetbackMm),
        cab.effectivePlinthHeightMm, 0.0, 0.0, 0.0));
    }
    features.push(boxFeature("carcass", widthMm, depthMm, heightMm, 0.0, 0.0, baseZ));
    for (panel in cab.panels) {
      if (panel.key.startsWith("shelf_") || panel.key.startsWith("door_")) {
        features.push(boxFeature(panel.key, panel.sizeX, panel.sizeY, panel.sizeZ, panel.x, panel.y, panel.z));
      }
    }

    final cutout = cab.cutout;
    if (cutout != null) {
      features.push(new BlueprintFeature(cutout.id, "cut", [
        "target" => Text("carcass"),
        "x" => Number(cutout.x, "length"),
        "y" => Number(cutout.y, "length"),
        "z" => Number(cutout.z, "length"),
        "ox" => Number(cutout.ox, "length"),
        "oy" => Number(cutout.oy, "length"),
        "oz" => Number(cutout.oz, "length")
      ]));
    }

    final midX = CabinetModel.round3(widthMm * 0.5);
    final worktopZ = CabinetModel.round3(baseZ + heightMm);
    final ports:Array<BlueprintPort> = [
      BlueprintPort.topology("wall_mount", "archkit.mount", "carcass", Face, "back", [
        "facing" => Text(params.facing),
        "elevation" => Number(baseZ, "length")
      ])
    ];

    if (cab.isCounterBase) {
      ports.push(BlueprintPort.datum("counter_top", "archkit.worktop",
        BlueprintPose.translate(midX, CabinetModel.round3(depthMm * 0.5), worktopZ), [
          "width" => Number(widthMm, "length"),
          "depth" => Number(depthMm, "length"),
          "worktopHeight" => Number(worktopZ, "length"),
          "facing" => Text(params.facing)
        ]));
    }

    if (params.kind == "sink_base") {
      ports.push(BlueprintPort.datum("cold_water", "archkit.mep.cold_water",
        BlueprintPose.translate(CabinetModel.round3(midX + 75.0), 0.0, CabinetModel.round3(baseZ + 430.0)), [
          "diameterMm" => Number(15.0, "length"),
          "flowRateLpm" => Number(9.0, "")
        ]));
      ports.push(BlueprintPort.datum("hot_water", "archkit.mep.hot_water",
        BlueprintPose.translate(CabinetModel.round3(midX - 75.0), 0.0, CabinetModel.round3(baseZ + 430.0)), [
          "diameterMm" => Number(15.0, "length"),
          "flowRateLpm" => Number(9.0, "")
        ]));
      ports.push(BlueprintPort.datum("waste", "archkit.mep.waste",
        BlueprintPose.translate(midX, 0.0, CabinetModel.round3(baseZ + 350.0)), [
          "diameterMm" => Number(50.0, "length"),
          "gravityDrain" => Boolean(true)
        ]));
    } else if (params.kind == "hob_base") {
      ports.push(BlueprintPort.datum("power", "archkit.mep.electrical",
        BlueprintPose.translate(midX, 0.0, CabinetModel.round3(baseZ + 400.0)), [
          "voltage" => Number(230.0, "voltage"),
          "ratedPowerW" => Number(7200.0, "power"),
          "breakerA" => Number(32.0, "current"),
          "circuitKind" => Text("dedicated")
        ]));
    }

    final facets:Array<BlueprintFacet> = [
      new BlueprintFacet("cabinetrykit.cabinetry", [
        "kind" => Text(params.kind),
        "width" => Number(widthMm, "length"),
        "depth" => Number(depthMm, "length"),
        "height" => Number(heightMm, "length"),
        "plinthHeight" => Number(cab.effectivePlinthHeightMm, "length"),
        "overallHeight" => Number(cab.overallHeightMm, "length"),
        "doorStyle" => Text(params.doorStyle),
        "facing" => Text(params.facing),
        "doorCount" => Number(cab.doorCount, ""),
        "shelfCount" => Number(cab.shelfCount, ""),
        "panelCount" => Number(cab.panelCount, ""),
        "boardAreaM2" => Number(cab.boardAreaM2, "area"),
        "carcassAreaM2" => Number(cab.carcassAreaM2, "area"),
        "backAreaM2" => Number(cab.backAreaM2, "area"),
        "frontAreaM2" => Number(cab.frontAreaM2, "area"),
        "edgeBandingM" => Number(cab.edgeBandingM, "length")
      ]),
      new BlueprintFacet("archkit.ifc", [
        "entity" => Text("IfcFurniture"),
        "predefinedType" => Text("USERDEFINED"),
        "objectType" => Text('kitchen_cabinet.${params.kind}')
      ]),
      new BlueprintFacet("cabinetrykit.supply", [
        "category" => Text("cabinetry"),
        "sku" => Text(cab.sku),
        "unit" => Text("ea"),
        "quantity" => Number(1.0, ""),
        "doorStyle" => Text(params.doorStyle),
        "hingeCount" => Number(cab.hingeCount, ""),
        "shelfCount" => Number(cab.shelfCount, ""),
        "shelfPinCount" => Number(cab.shelfPinCount, ""),
        "panelCount" => Number(cab.panelCount, ""),
        "boardAreaM2" => Number(cab.boardAreaM2, "area"),
        "edgeBandingM" => Number(cab.edgeBandingM, "length")
      ])
    ];

    return Ok(new Blueprint(ID, VERSION, FeatureGraph(features), ports, facets, findings));
  }

  static function decodeParams(inputs:Map<String, Value>):Result<KitchenCabinetBlueprintParams, String> {
    return StructDescriptor.fromValueMap<KitchenCabinetBlueprintParams>(inputs);
  }

  static function collectFindings(params:KitchenCabinetBlueprintParams, out:Array<ComponentDiagnostic>):Void {
    final widthMm = params.width.toMm();
    final depthMm = params.depth.toMm();
    if (params.kind == "sink_base" && widthMm < 600.0) {
      out.push(new ComponentDiagnostic("kitchen-cabinet.sink-width", "width",
        'Sink base width (${widthMm} mm) only accommodates a compact single bowl', Warning));
    }
    if (params.kind == "hob_base" && depthMm < 580.0) {
      out.push(new ComponentDiagnostic("kitchen-cabinet.hob-depth", "depth",
        'Hob base depth (${depthMm} mm) may restrict rear ventilation clearance', Warning));
    }
  }

  static function boxFeature(id:String, x:Float, y:Float, z:Float, ox:Float, oy:Float, oz:Float):BlueprintFeature
    return new BlueprintFeature(id, "box", [
      "x" => Number(x, "length"),
      "y" => Number(y, "length"),
      "z" => Number(z, "length"),
      "ox" => Number(ox, "length"),
      "oy" => Number(oy, "length"),
      "oz" => Number(oz, "length")
    ]);

  static function readText(map:Map<String, Value>, key:String):Null<String> {
    final value = map.get(key);
    if (value == null) return null;
    return switch value {
      case Text(s): s;
      default: null;
    };
  }
}
