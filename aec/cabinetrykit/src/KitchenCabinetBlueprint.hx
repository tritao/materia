package cabinetrykit;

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

  static inline final WALL_UNIT_ELEVATION_MM = 1450.0;
  static inline final PLINTH_RECESS_MM = 50.0;
  static inline final DOOR_THICKNESS_MM = 18.0;

  public static function descriptor():ComponentDescriptor {
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<KitchenCabinetBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid KitchenCabinetBlueprintParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, VERSION, Code, inputs, [], build, describe);
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final kind = readText(inputs, "kind") ?? "base";
    final controls = new Map<String, FieldControl>();

    final minWidth = switch kind {
      case "hob_base": 600.0;
      case "sink_base": 450.0;
      default: 300.0;
    };
    final isWall = kind == "wall_unit";
    final isTall = kind == "tall";

    controls.set("width", new FieldControl(new ParameterHints([], minWidth, 1200.0), true, true,
      Number(600.0, "length")));
    controls.set("depth",
      new FieldControl(new ParameterHints([], isWall ? 280.0 : 500.0, isWall ? 420.0 : 700.0), true, true,
      Number(isWall ? 350.0 : 600.0, "length")));
    controls.set("height",
      new FieldControl(new ParameterHints([], isTall ? 1800.0 : 360.0, isTall ? 2400.0 : 1200.0), true, true,
      Number(isTall ? 2100.0 : 720.0, "length")));
    controls.set("plinthHeight",
      new FieldControl(new ParameterHints([], isWall ? 0.0 : 50.0, isWall ? 0.0 : 200.0), !isWall, !isWall,
      Number(isWall ? 0.0 : 150.0, "length")));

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

    final widthMm = params.width.toMm();
    final depthMm = params.depth.toMm();
    final heightMm = params.height.toMm();
    final plinthHeightMm = params.plinthHeight.toMm();

    final isWall = params.kind == "wall_unit";
    final isCounterBase = params.kind == "base" || params.kind == "sink_base" || params.kind == "hob_base";
    final baseZ = isWall ? WALL_UNIT_ELEVATION_MM : plinthHeightMm;
    final features:Array<BlueprintFeature> = [];

    if (!isWall && plinthHeightMm > 0.0) {
      features.push(boxFeature("plinth", widthMm, Math.max(100.0, depthMm - PLINTH_RECESS_MM),
        plinthHeightMm, 0.0, 0.0, 0.0));
    }
    features.push(boxFeature("carcass", widthMm, depthMm, heightMm, 0.0, 0.0, baseZ));
    features.push(boxFeature("door_front", Math.max(100.0, widthMm - 4.0), DOOR_THICKNESS_MM,
      Math.max(100.0, heightMm - 4.0), 2.0, depthMm, baseZ + 2.0));

    if (params.kind == "sink_base") {
      features.push(new BlueprintFeature("sink_cutout", "cut", [
        "target" => Text("carcass"),
        "x" => Number(Math.max(350.0, widthMm - 100.0), "length"),
        "y" => Number(Math.max(350.0, depthMm - 140.0), "length"),
        "z" => Number(200.0, "length"),
        "ox" => Number(50.0, "length"),
        "oy" => Number(70.0, "length"),
        "oz" => Number(baseZ + heightMm - 190.0, "length")
      ]));
    } else if (params.kind == "hob_base") {
      features.push(new BlueprintFeature("hob_cutout", "cut", [
        "target" => Text("carcass"),
        "x" => Number(Math.max(480.0, widthMm - 60.0), "length"),
        "y" => Number(490.0, "length"),
        "z" => Number(80.0, "length"),
        "ox" => Number(30.0, "length"),
        "oy" => Number(55.0, "length"),
        "oz" => Number(baseZ + heightMm - 70.0, "length")
      ]));
    }

    final midX = round3(widthMm * 0.5);
    final worktopZ = round3(baseZ + heightMm);
    final ports:Array<BlueprintPort> = [
      BlueprintPort.topology("wall_mount", "archkit.mount", "carcass", Face, "back", [
        "facing" => Text(params.facing),
        "elevation" => Number(baseZ, "length")
      ])
    ];

    if (isCounterBase) {
      ports.push(BlueprintPort.datum("counter_top", "archkit.worktop",
        BlueprintPose.translate(midX, round3(depthMm * 0.5), worktopZ), [
          "width" => Number(widthMm, "length"),
          "depth" => Number(depthMm, "length"),
          "worktopHeight" => Number(worktopZ, "length"),
          "facing" => Text(params.facing)
        ]));
    }

    if (params.kind == "sink_base") {
      ports.push(BlueprintPort.datum("cold_water", "archkit.mep.cold_water",
        BlueprintPose.translate(round3(midX + 75.0), 0.0, round3(baseZ + 430.0)), [
          "diameterMm" => Number(15.0, "length"),
          "flowRateLpm" => Number(9.0, "")
        ]));
      ports.push(BlueprintPort.datum("hot_water", "archkit.mep.hot_water",
        BlueprintPose.translate(round3(midX - 75.0), 0.0, round3(baseZ + 430.0)), [
          "diameterMm" => Number(15.0, "length"),
          "flowRateLpm" => Number(9.0, "")
        ]));
      ports.push(BlueprintPort.datum("waste", "archkit.mep.waste",
        BlueprintPose.translate(midX, 0.0, round3(baseZ + 350.0)), [
          "diameterMm" => Number(50.0, "length"),
          "gravityDrain" => Boolean(true)
        ]));
    } else if (params.kind == "hob_base") {
      ports.push(BlueprintPort.datum("power", "archkit.mep.electrical",
        BlueprintPose.translate(midX, 0.0, round3(baseZ + 400.0)), [
          "voltage" => Number(230.0, "voltage"),
          "ratedPowerW" => Number(7200.0, "power"),
          "breakerA" => Number(32.0, "current"),
          "circuitKind" => Text("dedicated")
        ]));
    }

    final doorCount = widthMm > 600.0 ? 2 : 1;
    final hingeCount = doorCount * (params.kind == "tall" ? 4 : 2);
    final boardAreaM2 = round3((2.0 * depthMm * heightMm + 2.0 * widthMm * depthMm
      + widthMm * heightMm) / 1000000.0);
    final overallHeight = round3(heightMm + (isWall ? 0.0 : plinthHeightMm));
    final sku = 'CAB-${params.kind.toUpperCase()}-${Math.round(widthMm)}-${params.doorStyle.toUpperCase()}';

    final facets:Array<BlueprintFacet> = [
      new BlueprintFacet("cabinetrykit.cabinetry", [
        "kind" => Text(params.kind),
        "width" => Number(widthMm, "length"),
        "depth" => Number(depthMm, "length"),
        "height" => Number(heightMm, "length"),
        "plinthHeight" => Number(isWall ? 0.0 : plinthHeightMm, "length"),
        "overallHeight" => Number(overallHeight, "length"),
        "doorStyle" => Text(params.doorStyle),
        "facing" => Text(params.facing),
        "doorCount" => Number(doorCount, ""),
        "boardAreaM2" => Number(boardAreaM2, "area")
      ]),
      new BlueprintFacet("archkit.ifc", [
        "entity" => Text("IfcFurniture"),
        "predefinedType" => Text("USERDEFINED"),
        "objectType" => Text('kitchen_cabinet.${params.kind}')
      ]),
      new BlueprintFacet("cabinetrykit.supply", [
        "category" => Text("cabinetry"),
        "sku" => Text(sku),
        "unit" => Text("ea"),
        "quantity" => Number(1.0, ""),
        "doorStyle" => Text(params.doorStyle),
        "hingeCount" => Number(hingeCount, ""),
        "boardAreaM2" => Number(boardAreaM2, "area")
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

  static function round3(value:Float):Float return Math.round(value * 1000.0) / 1000.0;
}
