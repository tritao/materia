package archkit;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import std.expression.Value;
import std.json.Json;

/** Single-source parameter contract for the ADR-006 modular kitchen cabinet component. */
struct KitchenCabinetBlueprintParams {
  @:Choice("base,sink_base,hob_base,tall,wall_unit") @:Doc("Kitchen cabinet module kind")
  public final kind:String = "base";
  @:Quantity("length", "mm") @:Range(300.0, 1200.0) @:Doc("Cabinet module width")
  public final width:Float = 600.0;
  @:Quantity("length", "mm") @:Range(280.0, 700.0) @:Doc("Cabinet carcass depth")
  public final depth:Float = 600.0;
  @:Quantity("length", "mm") @:Range(360.0, 2400.0) @:Doc("Cabinet carcass height excluding plinth")
  public final height:Float = 720.0;
  @:Quantity("length", "mm") @:Range(0.0, 200.0) @:Doc("Floor plinth height")
  public final plinthHeight:Float = 150.0;
  @:Choice("slab,shaker,handleless,glazed") @:Doc("Door front panel style")
  public final doorStyle:String = "slab";
  @:Choice("north,south,east,west") @:Doc("Cardinal direction the cabinet front faces")
  public final facing:String = "south";
}

/** Pure-data ADR-006 blueprint for base, sink, hob, tall, and wall kitchen cabinetry modules. */
class KitchenCabinetBlueprint {
  public static final ID = "archkit.kitchen_cabinet";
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
    switch decodeParams(inputs) {
      case Ok(params):
        collectFindings(params, findings);
      case Err(_):
    }
    return new InterfaceState(controls, findings);
  }

  static function build(inputs:Map<String, Value>, _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try decodeParams(inputs);
    final findings:Array<ComponentDiagnostic> = [];
    collectFindings(params, findings);

    final isWall = params.kind == "wall_unit";
    final isCounterBase = params.kind == "base" || params.kind == "sink_base" || params.kind == "hob_base";
    final baseZ = isWall ? WALL_UNIT_ELEVATION_MM : params.plinthHeight;
    final features:Array<BlueprintFeature> = [];

    if (!isWall && params.plinthHeight > 0.0) {
      features.push(boxFeature("plinth", params.width, Math.max(100.0, params.depth - PLINTH_RECESS_MM),
        params.plinthHeight, 0.0, 0.0, 0.0));
    }
    features.push(boxFeature("carcass", params.width, params.depth, params.height, 0.0, 0.0, baseZ));
    features.push(boxFeature("door_front", Math.max(100.0, params.width - 4.0), DOOR_THICKNESS_MM,
      Math.max(100.0, params.height - 4.0), 2.0, params.depth, baseZ + 2.0));

    if (params.kind == "sink_base") {
      features.push(new BlueprintFeature("sink_cutout", "cut", [
        "target" => Text("carcass"),
        "x" => Number(Math.max(350.0, params.width - 100.0), "length"),
        "y" => Number(Math.max(350.0, params.depth - 140.0), "length"),
        "z" => Number(200.0, "length"),
        "ox" => Number(50.0, "length"),
        "oy" => Number(70.0, "length"),
        "oz" => Number(baseZ + params.height - 190.0, "length")
      ]));
    } else if (params.kind == "hob_base") {
      features.push(new BlueprintFeature("hob_cutout", "cut", [
        "target" => Text("carcass"),
        "x" => Number(Math.max(480.0, params.width - 60.0), "length"),
        "y" => Number(490.0, "length"),
        "z" => Number(80.0, "length"),
        "ox" => Number(30.0, "length"),
        "oy" => Number(55.0, "length"),
        "oz" => Number(baseZ + params.height - 70.0, "length")
      ]));
    }

    final midX = round3(params.width * 0.5);
    final worktopZ = round3(baseZ + params.height);
    final ports:Array<BlueprintPort> = [
      BlueprintPort.topology("wall_mount", "archkit.mount", "carcass", Face, "back", [
        "facing" => Text(params.facing),
        "elevation" => Number(baseZ, "length")
      ])
    ];

    if (isCounterBase) {
      ports.push(BlueprintPort.datum("counter_top", "archkit.worktop",
        BlueprintPose.translate(midX, round3(params.depth * 0.5), worktopZ), [
          "width" => Number(params.width, "length"),
          "depth" => Number(params.depth, "length"),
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

    final doorCount = params.width > 600.0 ? 2 : 1;
    final hingeCount = doorCount * (params.kind == "tall" ? 4 : 2);
    final boardAreaM2 = round3((2.0 * params.depth * params.height + 2.0 * params.width * params.depth
      + params.width * params.height) / 1000000.0);
    final overallHeight = round3(params.height + (isWall ? 0.0 : params.plinthHeight));
    final sku = 'ARCH-CAB-${params.kind.toUpperCase()}-${Math.round(params.width)}-${params.doorStyle.toUpperCase()}';

    final facets:Array<BlueprintFacet> = [
      new BlueprintFacet("archkit.cabinetry", [
        "kind" => Text(params.kind),
        "width" => Number(params.width, "length"),
        "depth" => Number(params.depth, "length"),
        "height" => Number(params.height, "length"),
        "plinthHeight" => Number(isWall ? 0.0 : params.plinthHeight, "length"),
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
      new BlueprintFacet("archkit.supply", [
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
    final json = try StructDescriptor.valuesToJson(inputs);
    return switch Json.decode<KitchenCabinetBlueprintParams>(json) {
      case Ok(params): Ok(params);
      case Err(error): Err('Failed to decode KitchenCabinetBlueprintParams: $error');
    };
  }

  static function collectFindings(params:KitchenCabinetBlueprintParams, out:Array<ComponentDiagnostic>):Void {
    if (params.kind == "sink_base" && params.width < 600.0) {
      out.push(new ComponentDiagnostic("kitchen-cabinet.sink-width", "width",
        'Sink base width (${params.width} mm) only accommodates a compact single bowl', Warning));
    }
    if (params.kind == "hob_base" && params.depth < 580.0) {
      out.push(new ComponentDiagnostic("kitchen-cabinet.hob-depth", "depth",
        'Hob base depth (${params.depth} mm) may restrict rear ventilation clearance', Warning));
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
