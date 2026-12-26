package machinekit.component;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import std.expression.Value;
import std.json.Json;

/** Single-source parameter struct for the ADR-006 coded servo prototype. */
struct ServoBlueprintParams {
  @:Catalog(true) @:Choice("40mm,60mm,80mm") @:Doc("Servo frame size series")
  public final series:String = "60mm";
  @:Quantity("power", "W") @:Range(50.0, 2000.0) @:Doc("Rated shaft power")
  public final power:Float = 400.0;
  @:Quantity("length", "mm") @:Range(6.0, 22.0) @:Doc("Output shaft diameter")
  public final shaft:Float = 14.0;
  @:Choice("IP54,IP65,IP67") @:Doc("Ingress protection rating")
  public final sealing:String = "IP65";
  @:Doc("Include integrated holding brake")
  public final brake:Bool = false;
}

/** Catalog row for a servo frame size family (dimensions in mm, power in W, speed in rpm). */
struct ServoFrameCatalogRow {
  public final series:String;
  public final face:Float;
  public final flangeThickness:Float;
  public final pilotDiameter:Float;
  public final pilotHeight:Float;
  public final boltCircle:Float;
  public final holeDiameter:Float;
  public final powerMin:Float;
  public final powerMax:Float;
  public final defaultPower:Float;
  public final shaftMin:Float;
  public final nominalShaft:Float;
  public final shaftMax:Float;
  public final shaftLength:Float;
  public final baseBodyLength:Float;
  public final lengthPerWatt:Float;
  public final brakeLength:Float;
  public final ratedRpm:Float;
  public final maxRpm:Float;
  public final sealingChoices:Array<String>;
}

/**
 * ADR-006 Prototype #3 (Coded Servo).
 *
 * Pure-data component descriptor backed by a single-source Haxeon parameter struct
 * (`ServoBlueprintParams`), catalog-dependent dynamic `describe()` constraints, and a
 * kernel-free `build()` emitting a declarative `FeatureGraph` blueprint, `TopologyAnchor`
 * and `DatumFrame` ports, MachineKit facets, and structured diagnostics.
 */
class ServoBlueprint {
  public static inline final ID = "machinekit.motion.servo";
  public static inline final LABEL = "AC Servo Motor";
  public static inline final DEFAULT_VERSION = "1.0.0";

  static final FRAMES:Array<ServoFrameCatalogRow> = [
    new ServoFrameCatalogRow("40mm", 40.0, 5.0, 30.0, 3.0, 46.0, 4.5, 50.0, 200.0, 100.0, 6.0, 8.0, 11.0, 25.0, 56.0,
      0.16, 27.0, 3000.0, 5000.0, ["IP54", "IP65"]),
    new ServoFrameCatalogRow("60mm", 60.0, 6.6, 50.0, 3.0, 70.0, 5.5, 200.0, 750.0, 400.0, 10.0, 14.0, 16.0, 30.0, 72.0,
      0.08, 29.0, 3000.0, 5000.0, ["IP54", "IP65", "IP67"]),
    new ServoFrameCatalogRow("80mm", 80.0, 8.1, 70.0, 3.0, 90.0, 6.5, 750.0, 2000.0, 1000.0, 14.0, 19.0, 22.0, 35.0,
      91.0, 0.05, 31.0, 3000.0, 5000.0, ["IP54", "IP65", "IP67"])
  ];

  public static function frame(series:String):Null<ServoFrameCatalogRow> {
    for (row in FRAMES) if (row.series == series) return row;
    return null;
  }

  public static function seriesChoices():Array<String> return [for (row in FRAMES) row.series];

  /** Create a pure-data `ComponentDescriptor` for the coded servo.
      `lengthDeltaMm` simulates a generator geometry change for blueprint-hash drift tests. */
  public static function descriptor(?version:String, ?lengthDeltaMm:Float):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final delta = lengthDeltaMm ?? 0.0;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<ServoBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid ServoBlueprintParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, ver, Code, inputs, [], (resolved, host) -> build(ver, delta, resolved,
      host), (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final series = switch inputs.get("series") {
      case Text(s): s;
      default: "60mm";
    };
    final row = frame(series);
    if (row == null) {
      return new InterfaceState([
        "series" => new FieldControl(new ParameterHints(seriesChoices(), null, null, true), true, true, Text("60mm"))
      ], [
        new ComponentDiagnostic("servo.series.unknown", "series", 'Unknown servo frame series "$series"', Error)
      ]);
    }

    final controls:Map<String, FieldControl> = [
      "series" => new FieldControl(new ParameterHints(seriesChoices(), null, null, true), true, true, Text("60mm")),
      "power" => new FieldControl(new ParameterHints([], row.powerMin, row.powerMax, false), true, true,
        Number(row.defaultPower, "power")),
      "shaft" => new FieldControl(new ParameterHints([], row.shaftMin, row.shaftMax, false), true, true,
        Number(row.nominalShaft, "length")),
      "sealing" => new FieldControl(new ParameterHints(row.sealingChoices.copy(), null, null, false), true, true,
        Text("IP65")),
      "brake" => new FieldControl(new ParameterHints(), true, true, Boolean(false))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    switch inputs.get("shaft") {
      case Number(d, _):
        final finding = shaftFinding(row, d);
        if (finding != null) findings.push(finding);
      default:
    }
    return new InterfaceState(controls, findings);
  }

  static function build(version:String, lengthDeltaMm:Float, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    final params = try Json.decode<ServoBlueprintParams>(json).mapErr(e -> 'Invalid servo parameters: ${e}');

    final row = frame(params.series);
    if (row == null) return Err('Unknown servo frame series "${params.series}"');

    final bodyLength = round3(row.baseBodyLength + (params.power - row.powerMin) * row.lengthPerWatt + lengthDeltaMm);
    final flangeZMin = -row.flangeThickness;
    final bodyZMin = round3(flangeZMin - bodyLength);

    final features:Array<BlueprintFeature> = [
      new BlueprintFeature("flange", "box", [
        "x" => Number(row.face, "length"),
        "y" => Number(row.face, "length"),
        "z" => Number(row.flangeThickness, "length"),
        "zMin" => Number(flangeZMin, "length"),
        "pilotDiameter" => Number(row.pilotDiameter, "length"),
        "pilotHeight" => Number(row.pilotHeight, "length"),
        "pcd" => Number(row.boltCircle, "length"),
        "holeDiameter" => Number(row.holeDiameter, "length"),
        "holeCount" => Number(4.0, "")
      ]),
      new BlueprintFeature("body", "box", [
        "x" => Number(row.face, "length"),
        "y" => Number(row.face, "length"),
        "z" => Number(bodyLength, "length"),
        "zMin" => Number(bodyZMin, "length")
      ])
    ];

    if (params.brake) {
      features.push(new BlueprintFeature("brake", "box", [
        "x" => Number(row.face, "length"),
        "y" => Number(row.face, "length"),
        "z" => Number(row.brakeLength, "length"),
        "zMin" => Number(round3(bodyZMin - row.brakeLength), "length")
      ]));
    }

    features.push(new BlueprintFeature("shaft", "cylinder", [
      "diameter" => Number(params.shaft, "length"),
      "length" => Number(row.shaftLength, "length"),
      "zMin" => Number(0.0, "length")
    ]));

    final ports:Array<BlueprintPort> = [
      BlueprintPort.topology("flange", "machinekit.flange", "flange", Face, "front", [
        "pcd" => Number(row.boltCircle, "length"),
        "holeCount" => Number(4.0, ""),
        "holeDiameter" => Number(row.holeDiameter, "length"),
        "pilotDiameter" => Number(row.pilotDiameter, "length"),
        "pilotHeight" => Number(row.pilotHeight, "length"),
        "face" => Number(row.face, "length")
      ]),
      BlueprintPort.datum("shaft", "machinekit.shaft", BlueprintPose.translate(0.0, 0.0, row.shaftLength), [
        "diameter" => Number(params.shaft, "length"),
        "length" => Number(row.shaftLength, "length")
      ])
    ];

    final omega = row.ratedRpm * 2.0 * Math.PI / 60.0;
    final ratedTorque = round3(params.power / omega);
    final peakTorque = round3(ratedTorque * 3.0);
    final sku = partNumber(row, params);

    final facets:Array<BlueprintFacet> = [
      new BlueprintFacet("machinekit.motor-rating", [
        "series" => Text(row.series),
        "power" => Number(params.power, "power"),
        "ratedTorque" => Number(ratedTorque, "torque"),
        "peakTorque" => Number(peakTorque, "torque"),
        "ratedRpm" => Number(row.ratedRpm, "angular-velocity"),
        "maxRpm" => Number(row.maxRpm, "angular-velocity"),
        "brake" => Boolean(params.brake),
        "sealing" => Text(params.sealing)
      ]),
      new BlueprintFacet("machinekit.purchasing", [
        "policy" => Text("buy"),
        "manufacturer" => Text("MachineKit Standard"),
        "partNumber" => Text(sku),
        "sku" => Text(sku),
        "series" => Text(row.series),
        "sealing" => Text(params.sealing),
        "brake" => Boolean(params.brake)
      ]),
      new BlueprintFacet("materialkit.material", [
        "id" => Text("aluminum-6061"),
        "housing" => Text("aluminum-6061"),
        "shaft" => Text("steel-4140"),
        "finish" => Text("black-anodized")
      ])
    ];

    final findings:Array<ComponentDiagnostic> = [];
    final shaftWarn = shaftFinding(row, params.shaft);
    if (shaftWarn != null) findings.push(shaftWarn);

    return Ok(new Blueprint(ID, version, FeatureGraph(features), ports, facets, findings));
  }

  static function shaftFinding(row:ServoFrameCatalogRow, shaft:Float):Null<ComponentDiagnostic> {
    if (shaft <= row.nominalShaft) return null;
    return new ComponentDiagnostic("servo.shaft.exceeds-nominal", "shaft",
      'Shaft diameter ${shaft} mm exceeds ${row.series} frame nominal limit (${row.nominalShaft} mm)', Warning);
  }

  static function partNumber(row:ServoFrameCatalogRow, params:ServoBlueprintParams):String {
    final frameCode = row.series.endsWith("mm") ? row.series.substr(0, row.series.length - 2) : row.series;
    final roundedPower = Math.round(params.power);
    final powerCode = Math.abs(params.power - roundedPower) < 1e-6 ? '${roundedPower}W' : '${params.power}W';
    final brakeCode = params.brake ? "BRK" : "NB";
    return 'MK-SRV-${frameCode}-${powerCode}-${params.sealing}-${brakeCode}';
  }

  static function round3(value:Float):Float return Math.round(value * 1000.0) / 1000.0;
}
