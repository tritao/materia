package archkit;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import std.expression.Value;
import std.units.Length;

/** Single-source parameter contract for the ADR-006 sanitary and wet-zone fixture component. */
struct SanitaryFixtureBlueprintParams {
  @:Choice("wc,basin,shower,towel_heater,washer,water_heater") @:Doc("Sanitary or wet-zone fixture kind")
  public final kind:String = "basin";
  @:Range(min: 250mm, max: 1800mm) @:Doc("Nominal fixture width")
  public final width:Length = 600mm;
  @:Range(min: 80mm, max: 1200mm) @:Doc("Nominal fixture depth")
  public final depth:Length = 460mm;
  @:Range(min: 100mm, max: 2200mm) @:Doc("Nominal fixture height")
  public final height:Length = 850mm;
  @:Range(min: 0mm, max: 1800mm) @:Doc("Mounting elevation above finished floor")
  public final mountingHeight:Length = 0mm;
  @:Choice("white_ceramic,matte_white,brushed_steel,anthracite") @:Doc("Exterior fixture finish")
  public final finish:String = "white_ceramic";
}

private struct FixtureProfile {
  public final defaultWidth:Float;
  public final defaultDepth:Float;
  public final defaultHeight:Float;
  public final defaultMountingHeight:Float;
  public final hasCold:Bool;
  public final hasHot:Bool;
  public final hasWaste:Bool;
  public final hasPower:Bool;
  public final supplyDiaMm:Float;
  public final wasteDiaMm:Float;
  public final flowRateLpm:Float;
  public final powerW:Float;
  public final ifcEntity:String;
  public final ifcPredefined:String;
}

/** Pure-data ADR-006 blueprint for bathroom, utility, and domestic hot-water fixtures. */
class SanitaryFixtureBlueprint {
  public static final ID = "archkit.sanitary_fixture";
  public static final LABEL = "Sanitary Fixture";
  public static final VERSION = "1.0";

  public static function descriptor():ComponentDescriptor {
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<SanitaryFixtureBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid SanitaryFixtureBlueprintParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, VERSION, Code, inputs, [], build, describe);
  }

  static function profileOf(kind:String):FixtureProfile return switch kind {
    case "wc": new FixtureProfile(360.0, 540.0, 420.0, 0.0, true, false, true, false, 15.0, 110.0, 6.0, 0.0,
      "IfcSanitaryTerminal", "TOILETPAN");
    case "shower": new FixtureProfile(900.0, 900.0, 2100.0, 0.0, true, true, true, false, 15.0, 50.0, 9.0, 0.0,
      "IfcSanitaryTerminal", "SHOWER");
    case "towel_heater": new FixtureProfile(500.0, 100.0, 1200.0, 600.0, false, false, false, true, 0.0, 0.0, 0.0,
      500.0, "IfcSpaceHeater", "RADIATOR");
    case "washer": new FixtureProfile(600.0, 600.0, 850.0, 0.0, true, false, true, true, 15.0, 40.0, 10.0, 2200.0,
      "IfcElectricAppliance", "WASHINGMACHINE");
    case "water_heater": new FixtureProfile(500.0, 500.0, 1200.0, 400.0, true, true, true, true, 20.0, 32.0, 12.0,
      2000.0, "IfcBoiler", "WATER");
    default: new FixtureProfile(600.0, 460.0, 850.0, 0.0, true, true, true, false, 15.0, 40.0, 6.0, 0.0,
      "IfcSanitaryTerminal", "WASHHANDBASIN");
  };

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final kind = readText(inputs, "kind") ?? "basin";
    final p = profileOf(kind);
    final controls = new Map<String, FieldControl>();
    controls.set("width",
      new FieldControl(new ParameterHints([], 250.0, 1800.0), true, true, Number(p.defaultWidth, "length")));
    controls.set("depth",
      new FieldControl(new ParameterHints([], 80.0, 1200.0), true, true, Number(p.defaultDepth, "length")));
    controls.set("height",
      new FieldControl(new ParameterHints([], 100.0, 2200.0), true, true, Number(p.defaultHeight, "length")));
    controls.set("mountingHeight",
      new FieldControl(new ParameterHints([], 0.0, 1800.0), true, true, Number(p.defaultMountingHeight, "length")));

    final findings:Array<ComponentDiagnostic> = [];
    if (decodeParams(inputs) is Ok(params)) {
      collectFindings(params, findings);
    }
    return new InterfaceState(controls, findings);
  }

  static function build(inputs:Map<String, Value>, _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try decodeParams(inputs);
    final p = profileOf(params.kind);
    final findings:Array<ComponentDiagnostic> = [];
    collectFindings(params, findings);

    final widthMm = params.width.toMm();
    final depthMm = params.depth.toMm();
    final heightMm = params.height.toMm();
    final mountingHeightMm = params.mountingHeight.toMm();

    final features:Array<BlueprintFeature> = [
      boxFeature("body", widthMm, depthMm, heightMm, 0.0, 0.0, mountingHeightMm)
    ];
    switch params.kind {
      case "wc":
        features.push(boxFeature("cistern", widthMm, 130.0, 360.0, 0.0, 0.0, mountingHeightMm + 350.0));
      case "shower":
        features.push(boxFeature("tray", widthMm, depthMm, 45.0, 0.0, 0.0, mountingHeightMm));
      case "basin":
        features.push(boxFeature("bowl", Math.max(200.0, widthMm - 80.0), Math.max(200.0, depthMm - 120.0),
          140.0, 40.0, 60.0, mountingHeightMm + heightMm - 140.0));
      case "towel_heater":
        features.push(boxFeature("rails", widthMm, 40.0, Math.max(100.0, heightMm - 80.0), 0.0, 40.0,
          mountingHeightMm + 40.0));
      case "washer":
        features.push(new BlueprintFeature("drum_door", "cylinder", [
          "diameter" => Number(Math.min(widthMm, heightMm) * 0.55, "length"),
          "length" => Number(40.0, "length"),
          "ox" => Number(widthMm * 0.5, "length"),
          "oy" => Number(depthMm, "length"),
          "oz" => Number(mountingHeightMm + heightMm * 0.5, "length")
        ]));
      case "water_heater":
        features.push(new BlueprintFeature("tank", "cylinder", [
          "diameter" => Number(Math.min(widthMm, depthMm), "length"),
          "length" => Number(heightMm, "length"),
          "ox" => Number(widthMm * 0.5, "length"),
          "oy" => Number(depthMm * 0.5, "length"),
          "oz" => Number(mountingHeightMm, "length")
        ]));
      default:
    }

    final midX = round3(widthMm * 0.5);
    final supplyZ = round3(mountingHeightMm + switch params.kind {
      case "wc": 250.0;
      case "shower": 1100.0;
      case "washer": 650.0;
      case "water_heater": 0.0;
      default: 580.0;
    });
    final wasteZ = round3(mountingHeightMm + switch params.kind {
      case "wc": 220.0;
      case "shower": 0.0;
      case "washer": 600.0;
      case "water_heater": 0.0;
      default: 500.0;
    });

    final ports:Array<BlueprintPort> = [];
    if (p.hasCold) {
      ports.push(BlueprintPort.datum("cold_water", "archkit.mep.cold_water",
        BlueprintPose.translate(round3(midX + 75.0), 0.0, supplyZ), [
          "diameterMm" => Number(p.supplyDiaMm, "length"),
          "flowRateLpm" => Number(p.flowRateLpm, "")
        ]));
    }
    if (p.hasHot) {
      ports.push(BlueprintPort.datum("hot_water", "archkit.mep.hot_water",
        BlueprintPose.translate(round3(midX - 75.0), 0.0, supplyZ), [
          "diameterMm" => Number(p.supplyDiaMm, "length"),
          "flowRateLpm" => Number(p.flowRateLpm, "")
        ]));
    }
    if (p.hasWaste) {
      final wasteY = params.kind == "shower" ? round3(depthMm * 0.5) : 0.0;
      ports.push(BlueprintPort.datum("waste", "archkit.mep.waste", BlueprintPose.translate(midX, wasteY, wasteZ), [
        "diameterMm" => Number(p.wasteDiaMm, "length"),
        "gravityDrain" => Boolean(true)
      ]));
    }
    if (p.hasPower) {
      ports.push(BlueprintPort.datum("power", "archkit.mep.electrical",
        BlueprintPose.translate(round3(widthMm - 80.0), 0.0, round3(mountingHeightMm + 300.0)), [
          "voltage" => Number(230.0, "voltage"),
          "ratedPowerW" => Number(p.powerW, "power"),
          "ipZone" => Text("wet")
        ]));
    }
    ports.push(BlueprintPort.topology("wall_mount", "archkit.mount", "body", Face, "back", [
      "mountingHeight" => Number(mountingHeightMm, "length")
    ]));

    final sku = 'ARCH-SAN-${params.kind.toUpperCase()}-${Math.round(widthMm)}x${Math.round(depthMm)}';
    final facets:Array<BlueprintFacet> = [
      new BlueprintFacet("archkit.plumbing", [
        "kind" => Text(params.kind),
        "needsColdWater" => Boolean(p.hasCold),
        "needsHotWater" => Boolean(p.hasHot),
        "needsWaste" => Boolean(p.hasWaste),
        "needsPower" => Boolean(p.hasPower),
        "supplyDiameterMm" => Number(p.supplyDiaMm, "length"),
        "wasteDiameterMm" => Number(p.wasteDiaMm, "length"),
        "flowRateLpm" => Number(p.flowRateLpm, ""),
        "powerW" => Number(p.powerW, "power")
      ]),
      new BlueprintFacet("archkit.ifc", [
        "entity" => Text(p.ifcEntity),
        "predefinedType" => Text(p.ifcPredefined),
        "objectType" => Text('sanitary_fixture.${params.kind}')
      ]),
      new BlueprintFacet("archkit.supply", [
        "category" => Text("sanitary"),
        "sku" => Text(sku),
        "unit" => Text("ea"),
        "quantity" => Number(1.0, ""),
        "finish" => Text(params.finish)
      ])
    ];

    return Ok(new Blueprint(ID, VERSION, FeatureGraph(features), ports, facets, findings));
  }

  static function decodeParams(inputs:Map<String, Value>):Result<SanitaryFixtureBlueprintParams, String> {
    return StructDescriptor.fromValueMap<SanitaryFixtureBlueprintParams>(inputs);
  }

  static function collectFindings(params:SanitaryFixtureBlueprintParams, out:Array<ComponentDiagnostic>):Void {
    final widthMm = params.width.toMm();
    final depthMm = params.depth.toMm();
    if (params.kind == "shower" && (widthMm < 750.0 || depthMm < 750.0)) {
      out.push(new ComponentDiagnostic("sanitary.shower-footprint", "width",
        'Shower footprint (${widthMm} x ${depthMm} mm) is below recommended 750 x 750 mm minimum', Warning));
    }
    if (params.kind == "wc" && depthMm < 480.0) {
      out.push(new ComponentDiagnostic("sanitary.wc-depth", "depth",
        'WC projection (${depthMm} mm) is unusually short', Warning));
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

  static function round3(value:Float):Float return Math.fround(value * 1000.0) / 1000.0;
}
