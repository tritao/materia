package archkit;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import std.expression.Value;
import std.json.Json;

/** Single-source parameter contract for the ADR-006 electrical distribution and ITED ATI cabinet component. */
struct ElectricalCabinetBlueprintParams {
  @:Choice("distribution,ited_ati") @:Doc("Cabinet discipline kind")
  public final kind:String = "distribution";
  @:Quantity("length", "mm") @:Range(200.0, 900.0) @:Doc("Exterior cabinet width")
  public final width:Float = 400.0;
  @:Quantity("length", "mm") @:Range(250.0, 1200.0) @:Doc("Exterior cabinet height")
  public final height:Float = 600.0;
  @:Quantity("length", "mm") @:Range(80.0, 300.0) @:Doc("Exterior cabinet depth")
  public final depth:Float = 140.0;
  @:Doc("Whether the cabinet is recessed into the host wall")
  public final recessed:Bool = true;
  @:Range(0.0, 72.0) @:Doc("Number of electrical circuits served by a distribution board")
  public final circuits:Int = 16;
  @:Range(0.0, 48.0) @:Doc("Number of telecom outlets served by an ITED ATI cabinet")
  public final outlets:Int = 8;
}

/** Pure-data ADR-006 blueprint for electrical distribution boards and ITED ATI telecom cabinets. */
class ElectricalCabinetBlueprint {
  public static final ID = "archkit.electrical_cabinet";
  public static final LABEL = "Electrical / Telecom Cabinet";
  public static final VERSION = "1.0";

  static inline final WALL_THICKNESS_SIDE_MM = 15.0;
  static inline final WALL_THICKNESS_BACK_MM = 20.0;
  static inline final ITED_MIN_VOLUME_DM3 = 5.0;
  static inline final ITED_MIN_CLEAR_WIDTH_MM = 150.0;
  static inline final ITED_MIN_CLEAR_HEIGHT_MM = 200.0;
  static inline final ITED_MIN_CLEAR_DEPTH_MM = 100.0;
  static inline final DEFAULT_MOUNTING_Z = 1200.0;

  public static function descriptor():ComponentDescriptor {
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<ElectricalCabinetBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid ElectricalCabinetBlueprintParams: $error');
    };
    final hostInputs = [
      new HostInputSpec("wallDepth", "quantity:length", false,
        "Thickness of the hosting wall checked against recessed cabinet depth")
    ];
    return new ComponentDescriptor(ID, LABEL, VERSION, Code, inputs, hostInputs, build, describe);
  }

  public static function host(wallDepth:Float):Map<String, Value>
    return ["wallDepth" => Number(wallDepth, "length")];

  static function describe(inputs:Map<String, Value>, host:Map<String, Value>):InterfaceState {
    final kind = readText(inputs, "kind") ?? "distribution";
    final isIted = kind == "ited_ati";
    final controls = new Map<String, FieldControl>();

    controls.set("width", new FieldControl(new ParameterHints([], 200.0, 900.0), true, true, Number(400.0, "length")));
    controls.set("height", new FieldControl(new ParameterHints([], 250.0, 1200.0), true, true,
      Number(isIted ? 500.0 : 600.0, "length")));
    controls.set("depth", new FieldControl(new ParameterHints([], 80.0, 300.0), true, true,
      Number(isIted ? 150.0 : 140.0, "length")));
    controls.set("circuits",
      new FieldControl(new ParameterHints([], 0.0, 72.0), !isIted, !isIted, Number(isIted ? 0.0 : 16.0, "")));
    controls.set("outlets",
      new FieldControl(new ParameterHints([], 0.0, 48.0), isIted, isIted, Number(isIted ? 8.0 : 0.0, "")));

    final findings:Array<ComponentDiagnostic> = [];
    switch decodeParams(inputs) {
      case Ok(params):
        collectFindings(params, readLength(host, "wallDepth"), findings);
      case Err(_):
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

    final isIted = params.kind == "ited_ati";
    final enclosureY = params.recessed ? -params.depth : 0.0;
    final doorY = params.recessed ? 0.0 : params.depth;
    final innerW = Math.max(0.0, params.width - 2.0 * WALL_THICKNESS_SIDE_MM);
    final innerH = Math.max(0.0, params.height - 2.0 * WALL_THICKNESS_SIDE_MM);
    final innerD = Math.max(0.0, params.depth - WALL_THICKNESS_BACK_MM);
    final internalVolumeDm3 = round3((innerW * innerH * innerD) / 1000000.0);

    final features:Array<BlueprintFeature> = [
      boxFeature("enclosure", params.width, params.depth, params.height, 0.0, enclosureY, DEFAULT_MOUNTING_Z),
      boxFeature("door", params.width, 18.0, params.height, 0.0, doorY, DEFAULT_MOUNTING_Z),
      boxFeature(isIted ? "patch_bay" : "din_rail", Math.max(100.0, innerW - 20.0), 35.0, isIted ? 120.0 : 45.0,
        WALL_THICKNESS_SIDE_MM + 10.0, enclosureY + WALL_THICKNESS_BACK_MM,
        DEFAULT_MOUNTING_Z + params.height * 0.5)
    ];

    final portY = round3(enclosureY + params.depth * 0.5);
    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("mains_in", "archkit.mep.electrical",
        BlueprintPose.translate(round3(params.width * 0.25), portY, DEFAULT_MOUNTING_Z), [
          "voltage" => Number(230.0, "voltage"),
          "role" => Text(isIted ? "ati_grounded_socket" : "mains_feeder"),
          "conduitDiameterMm" => Number(isIted ? 20.0 : 32.0, "length")
        ]),
      BlueprintPort.datum("circuits_out", isIted ? "archkit.mep.telecom" : "archkit.mep.electrical",
        BlueprintPose.translate(round3(params.width * 0.5), portY, round3(DEFAULT_MOUNTING_Z + params.height)), [
          "count" => Number(isIted ? params.outlets : params.circuits, ""),
          "conduitDiameterMm" => Number(isIted ? 25.0 : 20.0, "length")
        ])
    ];

    if (isIted) {
      ports.push(BlueprintPort.datum("street_conduit", "archkit.mep.telecom",
        BlueprintPose.translate(round3(params.width * 0.75), portY, DEFAULT_MOUNTING_Z), [
          "entry" => Text("street"),
          "diameterMm" => Number(40.0, "length")
        ]));
      ports.push(BlueprintPort.datum("roof_conduit", "archkit.mep.telecom",
        BlueprintPose.translate(round3(params.width * 0.75), portY, round3(DEFAULT_MOUNTING_Z + params.height)), [
          "entry" => Text("roof"),
          "diameterMm" => Number(40.0, "length")
        ]));
    }

    ports.push(BlueprintPort.topology("wall_mount", "archkit.mount", "enclosure", Face, "back", [
      "recessed" => Boolean(params.recessed),
      "depth" => Number(params.depth, "length")
    ]));

    final fitsWall = !params.recessed || hostWallDepth == null || params.depth <= hostWallDepth;
    final dinModules = isIted ? 0 : Math.ceil(params.circuits * 1.5);
    final electricalFields:Map<String, Value> = [
      "kind" => Text(params.kind),
      "recessed" => Boolean(params.recessed),
      "voltage" => Number(230.0, "voltage"),
      "circuits" => Number(params.circuits, ""),
      "outlets" => Number(params.outlets, ""),
      "internalVolumeDm3" => Number(internalVolumeDm3, ""),
      "fitsWall" => Boolean(fitsWall),
      "ipRating" => Text("IP40")
    ];
    if (hostWallDepth != null) electricalFields.set("wallDepth", Number(hostWallDepth, "length"));

    final sku = isIted
      ? 'ARCH-ATI-${Math.round(params.width)}x${Math.round(params.height)}x${Math.round(params.depth)}-${params.recessed ? "REC" : "SRF"}'
      : 'ARCH-DB-${dinModules}M-${params.recessed ? "REC" : "SRF"}';

    final facets:Array<BlueprintFacet> = [
      new BlueprintFacet("archkit.electrical", electricalFields),
      new BlueprintFacet("archkit.ifc", [
        "entity" => Text(isIted ? "IfcCommunicationsAppliance" : "IfcElectricDistributionBoard"),
        "predefinedType" => Text(isIted ? "NETWORKHUB" : "DISTRIBUTIONBOARD"),
        "objectType" => Text('electrical_cabinet.${params.kind}')
      ]),
      new BlueprintFacet("archkit.supply", [
        "category" => Text(isIted ? "telecom" : "electrical"),
        "sku" => Text(sku),
        "unit" => Text("ea"),
        "quantity" => Number(1.0, ""),
        "recessed" => Boolean(params.recessed),
        "dinModules" => Number(dinModules, ""),
        "outlets" => Number(params.outlets, "")
      ])
    ];

    return Ok(new Blueprint(ID, VERSION, FeatureGraph(features), ports, facets, findings));
  }

  static function decodeParams(inputs:Map<String, Value>):Result<ElectricalCabinetBlueprintParams, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    return switch Json.decode<ElectricalCabinetBlueprintParams>(json) {
      case Ok(params): Ok(params);
      case Err(error): Err('Failed to decode ElectricalCabinetBlueprintParams: $error');
    };
  }

  static function collectFindings(params:ElectricalCabinetBlueprintParams, wallDepth:Null<Float>,
      out:Array<ComponentDiagnostic>):Void {
    if (params.recessed && wallDepth != null && Math.isFinite(wallDepth) && wallDepth > 0.0
      && params.depth > wallDepth) {
      out.push(new ComponentDiagnostic("electrical-cabinet.recess-depth", "depth",
        'Recessed cabinet depth (${params.depth} mm) exceeds host wall depth (${wallDepth} mm)', Error));
    }
    if (params.kind == "ited_ati") {
      final innerW = Math.max(0.0, params.width - 2.0 * WALL_THICKNESS_SIDE_MM);
      final innerH = Math.max(0.0, params.height - 2.0 * WALL_THICKNESS_SIDE_MM);
      final innerD = Math.max(0.0, params.depth - WALL_THICKNESS_BACK_MM);
      final volumeDm3 = round3((innerW * innerH * innerD) / 1000000.0);
      if (volumeDm3 < ITED_MIN_VOLUME_DM3) {
        out.push(new ComponentDiagnostic("electrical-cabinet.ited-volume", "depth",
          'ITED ATI internal volume (${volumeDm3} dm3) is below the required ${ITED_MIN_VOLUME_DM3} dm3 minimum',
          Error));
      }
      if (innerW < ITED_MIN_CLEAR_WIDTH_MM || innerH < ITED_MIN_CLEAR_HEIGHT_MM || innerD < ITED_MIN_CLEAR_DEPTH_MM) {
        out.push(new ComponentDiagnostic("electrical-cabinet.ited-active-space", "depth",
          'ITED ATI clear interior (${innerW} x ${innerH} x ${innerD} mm) must fit at least 150 x 200 x 100 mm active equipment',
          Error));
      }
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

  static function round3(value:Float):Float return Math.round(value * 1000.0) / 1000.0;
}
