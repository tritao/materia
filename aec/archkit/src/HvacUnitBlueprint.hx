package archkit;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import std.expression.Value;
import std.units.Length;

/** Single-source parameter contract for the ADR-006 architectural HVAC split unit component. */
struct HvacUnitBlueprintParams {
  @:Choice("indoor,outdoor") @:Doc("Split unit installation side")
  public final kind:String = "indoor";
  @:Range(min: 6000, max: 36000) @:Doc("Nominal thermal capacity in BTU/h")
  public final capacityBtu:Int = 9000;
  @:Range(min: 500mm, max: 1400mm) @:Doc("Overall unit casing width")
  public final width:Length = 800mm;
  @:Range(min: 220mm, max: 1100mm) @:Doc("Overall unit casing height")
  public final height:Length = 295mm;
  @:Range(min: 160mm, max: 500mm) @:Doc("Overall unit casing depth")
  public final depth:Length = 215mm;
  @:Range(min: 0mm, max: 3200mm) @:Doc("Mounting elevation above finished floor or pad")
  public final mountingHeight:Length = 2200mm;
  @:Choice("white,silver,anthracite,galvanized") @:Doc("Exterior casing finish")
  public final finish:String = "white";
}

/** Pure-data ADR-006 blueprint for wall-mounted indoor split units and outdoor condensers. */
class HvacUnitBlueprint {
  public static final ID = "archkit.hvac_unit";
  public static final LABEL = "HVAC Split Unit";
  public static final VERSION = "1.0";

  static inline final BTU_TO_KW = 0.000293071;
  static inline final DEFAULT_WALL_DEPTH = 200.0;
  static inline final MIN_INDOOR_WALL_DEPTH = 100.0;
  static inline final MIN_INDOOR_MOUNTING_HEIGHT = 1800.0;

  public static function descriptor():ComponentDescriptor {
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<HvacUnitBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid HvacUnitBlueprintParams: $error');
    };
    final hostInputs = [
      new HostInputSpec("wallDepth", "quantity:length", false,
        "Thickness of the hosting wall for refrigerant sleeve and anchor sizing")
    ];
    return new ComponentDescriptor(ID, LABEL, VERSION, Code, inputs, hostInputs, build, describe);
  }

  public static function host(wallDepth:Float):Map<String, Value>
    return ["wallDepth" => Number(wallDepth, "length")];

  static function describe(inputs:Map<String, Value>, host:Map<String, Value>):InterfaceState {
    final kind = readText(inputs, "kind") ?? "indoor";
    final indoor = kind == "indoor";
    final controls = new Map<String, FieldControl>();

    controls.set("width", new FieldControl(new ParameterHints([], indoor ? 600.0 : 650.0, indoor ? 1300.0 : 1400.0),
      true, true, Number(indoor ? 800.0 : 820.0, "length")));
    controls.set("height", new FieldControl(new ParameterHints([], indoor ? 220.0 : 450.0, indoor ? 420.0 : 1100.0),
      true, true, Number(indoor ? 295.0 : 600.0, "length")));
    controls.set("depth", new FieldControl(new ParameterHints([], indoor ? 160.0 : 240.0, indoor ? 320.0 : 500.0),
      true, true, Number(indoor ? 215.0 : 330.0, "length")));
    controls.set("mountingHeight",
      new FieldControl(new ParameterHints([], indoor ? 1200.0 : 0.0, indoor ? 3200.0 : 2400.0), true, true,
      Number(indoor ? 2200.0 : 150.0, "length")));
    controls.set("finish",
      new FieldControl(new ParameterHints(indoor ? ["white", "silver", "anthracite"] : [
        "white",
        "silver",
        "anthracite",
        "galvanized"
      ]), true, true, Text(indoor ? "white" : "galvanized")));

    final findings:Array<ComponentDiagnostic> = [];
    if (decodeParams(inputs) is Ok(params)) {
      collectFindings(params, readLength(host, "wallDepth"), findings);
    }
    return new InterfaceState(controls, findings);
  }

  static function build(inputs:Map<String, Value>, host:Map<String, Value>):Result<Blueprint, String> {
    final hostWallDepth = readLength(host, "wallDepth");
    if (host.exists("wallDepth") && (hostWallDepth == null || !Math.isFinite(hostWallDepth) || hostWallDepth <= 0.0))
      return Err('Host input "wallDepth" must be a positive length');

    final params = try decodeParams(inputs);
    final findings:Array<ComponentDiagnostic> = [];
    collectFindings(params, hostWallDepth, findings);

    final widthMm = params.width.toMm();
    final heightMm = params.height.toMm();
    final depthMm = params.depth.toMm();
    final mountingHeightMm = params.mountingHeight.toMm();

    final indoor = params.kind == "indoor";
    final effectiveWallDepth = hostWallDepth ?? DEFAULT_WALL_DEPTH;
    final features:Array<BlueprintFeature> = [
      boxFeature("casing", widthMm, depthMm, heightMm, 0.0, 0.0, mountingHeightMm)
    ];

    if (indoor) {
      features.push(boxFeature("mounting_plate", Math.max(200.0, widthMm - 80.0), 12.0,
        Math.max(120.0, heightMm - 60.0), 40.0, 0.0, mountingHeightMm + 30.0));
      features.push(new BlueprintFeature("wall_sleeve", "cylinder", [
        "diameter" => Number(65.0, "length"),
        "length" => Number(effectiveWallDepth, "length"),
        "ox" => Number(widthMm - 70.0, "length"),
        "oy" => Number(-effectiveWallDepth, "length"),
        "oz" => Number(mountingHeightMm + 55.0, "length")
      ]));
    } else {
      final bracketDepth = depthMm + 40.0;
      features.push(boxFeature("mounting_brackets", widthMm, bracketDepth, 60.0, 0.0, -20.0,
        Math.max(0.0, mountingHeightMm - 60.0)));
    }

    final coolingKw = round3(params.capacityBtu * BTU_TO_KW);
    final heatingKw = round3(coolingKw * 1.1);
    final ratedPowerW = round3((coolingKw * 1000.0) / 3.2);
    final breakerA = ratedPowerW > 2400.0 ? 20.0 : 16.0;
    final liquidDia = params.capacityBtu > 18000 ? 9.52 : 6.35;
    final gasDia = params.capacityBtu > 18000 ? 15.88 : params.capacityBtu > 12000 ? 12.7 : 9.52;
    final serviceX = round3(widthMm - 70.0);
    final serviceY = indoor ? -effectiveWallDepth : 0.0;

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("power", "archkit.mep.electrical",
        BlueprintPose.translate(serviceX, serviceY, round3(mountingHeightMm + heightMm * 0.65)), [
          "voltage" => Number(230.0, "voltage"),
          "phases" => Number(1.0, ""),
          "ratedPowerW" => Number(ratedPowerW, "power"),
          "breakerA" => Number(breakerA, "current"),
          "circuitKind" => Text("dedicated")
        ]),
      BlueprintPort.datum("refrigerant_liquid", "archkit.mep.refrigerant",
        BlueprintPose.translate(serviceX, serviceY, round3(mountingHeightMm + 95.0)), [
          "line" => Text("liquid"),
          "diameterMm" => Number(liquidDia, "length"),
          "refrigerant" => Text("R32"),
          "wallDepth" => Number(effectiveWallDepth, "length")
        ]),
      BlueprintPort.datum("refrigerant_gas", "archkit.mep.refrigerant",
        BlueprintPose.translate(serviceX, serviceY, round3(mountingHeightMm + 65.0)), [
          "line" => Text("gas"),
          "diameterMm" => Number(gasDia, "length"),
          "refrigerant" => Text("R32"),
          "wallDepth" => Number(effectiveWallDepth, "length")
        ]),
      BlueprintPort.datum("condensate", "archkit.mep.condensate",
        BlueprintPose.translate(serviceX, serviceY, round3(mountingHeightMm + 25.0)), [
          "diameterMm" => Number(20.0, "length"),
          "gravityDrain" => Boolean(true)
        ]),
      BlueprintPort.topology("wall_mount", "archkit.mount", "casing", Face, "back", [
        "mountingHeight" => Number(mountingHeightMm, "length"),
        "wallDepth" => Number(effectiveWallDepth, "length")
      ])
    ];

    final airflowM3h = round3(params.capacityBtu * (indoor ? 0.055 : 0.19));
    final estimatedWeightKg = round3((indoor ? 8.5 : 24.0) + (params.capacityBtu / 1000.0) * (indoor ? 0.35 : 1.1));
    final sku = 'ARCH-HVAC-${indoor ? "IN" : "OUT"}-${params.capacityBtu}-${params.finish.toUpperCase()}';

    final facets:Array<BlueprintFacet> = [
      new BlueprintFacet("archkit.thermal", [
        "kind" => Text(params.kind),
        "capacityBtu" => Number(params.capacityBtu, ""),
        "coolingKw" => Number(coolingKw, "power"),
        "heatingKw" => Number(heatingKw, "power"),
        "seer" => Number(6.5, ""),
        "scop" => Number(4.2, ""),
        "refrigerant" => Text("R32"),
        "airflowM3h" => Number(airflowM3h, "")
      ]),
      new BlueprintFacet("archkit.electrical", [
        "voltage" => Number(230.0, "voltage"),
        "phases" => Number(1.0, ""),
        "ratedPowerW" => Number(ratedPowerW, "power"),
        "breakerA" => Number(breakerA, "current"),
        "dedicatedCircuit" => Boolean(true)
      ]),
      new BlueprintFacet("archkit.ifc", [
        "entity" => Text(indoor ? "IfcUnitaryEquipment" : "IfcCondenser"),
        "predefinedType" => Text(indoor ? "SPLITSYSTEM" : "AIRCOOLED"),
        "objectType" => Text('hvac_unit.${params.kind}')
      ]),
      new BlueprintFacet("archkit.supply", [
        "category" => Text("hvac"),
        "sku" => Text(sku),
        "unit" => Text("ea"),
        "quantity" => Number(1.0, ""),
        "finish" => Text(params.finish),
        "estimatedWeightKg" => Number(estimatedWeightKg, "mass")
      ])
    ];

    return Ok(new Blueprint(ID, VERSION, FeatureGraph(features), ports, facets, findings));
  }

  static function decodeParams(inputs:Map<String, Value>):Result<HvacUnitBlueprintParams, String> {
    return StructDescriptor.fromValueMap<HvacUnitBlueprintParams>(inputs);
  }

  static function collectFindings(params:HvacUnitBlueprintParams, wallDepth:Null<Float>,
      out:Array<ComponentDiagnostic>):Void {
    final widthMm = params.width.toMm();
    final mountingHeightMm = params.mountingHeight.toMm();
    if (params.kind == "indoor" && mountingHeightMm < MIN_INDOOR_MOUNTING_HEIGHT) {
      out.push(new ComponentDiagnostic("hvac.mounting-height", "mountingHeight",
        'Indoor split mounting height (${mountingHeightMm} mm) is below recommended clearance (${MIN_INDOOR_MOUNTING_HEIGHT} mm)',
        Warning));
    }
    if (params.kind == "indoor" && wallDepth != null && Math.isFinite(wallDepth) && wallDepth > 0.0
      && wallDepth < MIN_INDOOR_WALL_DEPTH) {
      out.push(new ComponentDiagnostic("hvac.wall-depth", "wallDepth",
        'Host wall depth (${wallDepth} mm) is thinner than recommended ${MIN_INDOOR_WALL_DEPTH} mm for indoor unit anchors and sleeve',
        Warning));
    }
    if (params.capacityBtu >= 18000 && widthMm < 850.0) {
      out.push(new ComponentDiagnostic("hvac.chassis-size", "width",
        'Unit width (${widthMm} mm) is compact for ${params.capacityBtu} BTU/h capacity', Warning));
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

  static function readLength(map:Map<String, Value>, key:String):Null<Float> {
    final value = map.get(key);
    if (value == null) return null;
    return switch value {
      case Number(n, _): n;
      default: null;
    };
  }

  static function readText(map:Map<String, Value>, key:String):Null<String> {
    final value = map.get(key);
    if (value == null) return null;
    return switch value {
      case Text(s): s;
      default: null;
    };
  }

  static function round3(value:Float):Float return Math.fround(value * 1000.0) / 1000.0;
}
