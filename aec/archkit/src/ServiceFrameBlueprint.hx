package archkit;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import std.expression.Value;
import std.json.Json;

/** Single-source parameter contract for the ADR-006 prefabricated wet-wall service frame SubAssembly. */
struct ServiceFrameBlueprintParams {
  @:Choice("bathroom,kitchen_laundry,utility") @:Doc("Prefabricated wet-wall service frame configuration")
  public final layout:String = "bathroom";
  @:Quantity("length", "mm") @:Range(1200.0, 4800.0) @:Doc("Overall prefabricated frame run length")
  public final width:Float = 2400.0;
  @:Quantity("length", "mm") @:Range(120.0, 350.0) @:Doc("Steel service cavity depth")
  public final depth:Float = 180.0;
  @:Quantity("length", "mm") @:Range(1200.0, 3000.0) @:Doc("Overall steel service frame height")
  public final height:Float = 2400.0;
  @:Choice("RHS40x40x2,RHS50x50x2,C100x45x1.5") @:Doc("Structural steel section profile")
  public final steelProfile:String = "RHS40x40x2";
  @:Choice("PEX20,PEX25,MULTILAYER20") @:Doc("Manifold and branch water supply pipe system")
  public final pipeSystem:String = "PEX20";
  @:Doc("Include integrated shower bay when layout is bathroom")
  public final includeShower:Bool = true;
}

/**
 * Pure-data ADR-006 recursive `SubAssembly` blueprint for warehouse-prefabricated wet-wall
 * service frames. Composes steel frame structure metadata with child `SanitaryFixtureBlueprint`
 * and `cabinetrykit.kitchen-cabinet` occurrences via `BlueprintBody.SubAssembly(children)`, exposing
 * site-connection manifold ports (`cold_main`, `hot_main`, `waste_stack`, `vent`) and aggregated
 * `archkit.prefab` / `archkit.supply` facets.
 */
class ServiceFrameBlueprint {
  public static final ID = "archkit.service_frame";
  public static final LABEL = "Prefabricated Service Frame";
  public static final VERSION = "1.0";

  static inline final KITCHEN_CABINET_ID = "cabinetrykit.kitchen-cabinet";
  static inline final KITCHEN_CABINET_VERSION = "1.0";
  static inline final FIXTURE_GAP_MM = 120.0;
  static inline final MIN_CISTERN_DEPTH_MM = 140.0;

  public static function descriptor():ComponentDescriptor {
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<ServiceFrameBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid ServiceFrameBlueprintParams: $error');
    };
    final hostInputs = [
      new HostInputSpec("wallDepth", "quantity:length", false,
        "Available structural chase or wall thickness hosting the prefabricated frame")
    ];
    return new ComponentDescriptor(ID, LABEL, VERSION, Assembly, inputs, hostInputs, build, describe);
  }

  public static function host(wallDepth:Float):Map<String, Value>
    return ["wallDepth" => Number(wallDepth, "length")];

  static function describe(inputs:Map<String, Value>, host:Map<String, Value>):InterfaceState {
    final layout = readText(inputs, "layout") ?? "bathroom";
    final isBathroom = layout == "bathroom";
    final controls = new Map<String, FieldControl>();

    final defaultWidth = switch layout {
      case "kitchen_laundry": 2600.0;
      case "utility": 2200.0;
      default: 2400.0;
    };
    controls.set("width",
      new FieldControl(new ParameterHints([], 1200.0, 4800.0), true, true, Number(defaultWidth, "length")));
    controls.set("includeShower",
      new FieldControl(new ParameterHints(), isBathroom, isBathroom, Boolean(isBathroom)));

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

    final children = composeChildren(params);
    final sanitaryDesc = SanitaryFixtureBlueprint.descriptor();

    var coldBranches = 0;
    var hotBranches = 0;
    var wasteBranches = 0;
    var powerLoadW = 0.0;
    final childSkus:Array<Value> = [];

    for (child in children) {
      if (child.componentId == SanitaryFixtureBlueprint.ID) {
        final childBp = try sanitaryDesc.build(child.inputs);
        if (childBp.port("cold_water") != null) coldBranches++;
        if (childBp.port("hot_water") != null) hotBranches++;
        if (childBp.port("waste") != null) wasteBranches++;
        final powerPort = childBp.port("power");
        if (powerPort != null) {
          if (powerPort.metadata.get("ratedPowerW") is Number(w, _)) {
            powerLoadW += w;
          }
        }
        final sku = facetText(childBp, "archkit.supply", "sku");
        if (sku != null) childSkus.push(Text(sku));
      } else if (child.componentId == KITCHEN_CABINET_ID) {
        // Sink base cabinet from peer `cabinetrykit` connects cold, hot, and waste branches.
        final cabKind = readText(child.inputs, "kind") ?? "base";
        final cabWidth = readLength(child.inputs, "width") ?? 600.0;
        final doorStyle = readText(child.inputs, "doorStyle") ?? "slab";
        if (cabKind == "sink_base") {
          coldBranches++;
          hotBranches++;
          wasteBranches++;
        } else if (cabKind == "hob_base") {
          powerLoadW += 7200.0;
        }
        childSkus.push(Text('CAB-${cabKind.toUpperCase()}-${Math.round(cabWidth)}-${doorStyle.toUpperCase()}'));
      } else {
        return Err('Unsupported child component "${child.componentId}" in $ID');
      }
    }

    final postCount = Math.max(2, Math.ceil(params.width / 800.0) + 1);
    final railCount = 3;
    final steelLengthM = round3((postCount * params.height + railCount * params.width + postCount * 2.0 * params.depth)
      / 1000.0);
    final steelMassKg = round3(steelLengthM * steelKgPerMetre(params.steelProfile));
    final coldPipeLengthM = round3((params.width * 0.85 + coldBranches * 650.0) / 1000.0);
    final hotPipeLengthM = round3((hotBranches > 0 ? params.width * 0.75 + hotBranches * 650.0 : 0.0) / 1000.0);
    final wastePipeLengthM = round3((params.width * 0.9 + wasteBranches * 450.0) / 1000.0);
    final mainSupplyDia = params.pipeSystem == "PEX25" ? 25.0 : 20.0;

    final midDepth = round3(params.depth * 0.5);
    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("cold_main", "archkit.mep.cold_water", BlueprintPose.translate(0.0, midDepth, 320.0), [
        "diameterMm" => Number(mainSupplyDia, "length"),
        "pipeSystem" => Text(params.pipeSystem),
        "branchCount" => Number(coldBranches, ""),
        "siteJoint" => Text("J1")
      ]),
      BlueprintPort.datum("hot_main", "archkit.mep.hot_water", BlueprintPose.translate(0.0, midDepth, 420.0), [
        "diameterMm" => Number(mainSupplyDia, "length"),
        "pipeSystem" => Text(params.pipeSystem),
        "branchCount" => Number(hotBranches, ""),
        "siteJoint" => Text("J2")
      ]),
      BlueprintPort.datum("waste_stack", "archkit.mep.waste",
        BlueprintPose.translate(round3(params.width - 120.0), midDepth, 0.0), [
          "diameterMm" => Number(110.0, "length"),
          "slopePercent" => Number(2.0, ""),
          "branchCount" => Number(wasteBranches, ""),
          "siteJoint" => Text("J3")
        ]),
      BlueprintPort.datum("vent", "archkit.mep.vent",
        BlueprintPose.translate(round3(params.width - 120.0), midDepth, params.height), [
          "diameterMm" => Number(50.0, "length"),
          "termination" => Text("roof_stack")
        ]),
      BlueprintPort.datum("base_mount", "archkit.mount", BlueprintPose.identity(), [
        "width" => Number(params.width, "length"),
        "depth" => Number(params.depth, "length"),
        "height" => Number(params.height, "length"),
        "steelProfile" => Text(params.steelProfile),
        "steelMassKg" => Number(steelMassKg, "mass")
      ])
    ];

    final fitsHostWall = hostWallDepth == null || params.depth <= hostWallDepth;
    final prefabFields:Map<String, Value> = [
      "layout" => Text(params.layout),
      "assemblyMode" => Text("warehouse_prefab"),
      "width" => Number(params.width, "length"),
      "depth" => Number(params.depth, "length"),
      "height" => Number(params.height, "length"),
      "steelProfile" => Text(params.steelProfile),
      "pipeSystem" => Text(params.pipeSystem),
      "postCount" => Number(postCount, ""),
      "railCount" => Number(railCount, ""),
      "steelLengthM" => Number(steelLengthM, "length"),
      "steelMassKg" => Number(steelMassKg, "mass"),
      "coldPipeLengthM" => Number(coldPipeLengthM, "length"),
      "hotPipeLengthM" => Number(hotPipeLengthM, "length"),
      "wastePipeLengthM" => Number(wastePipeLengthM, "length"),
      "childCount" => Number(children.length, ""),
      "coldBranchCount" => Number(coldBranches, ""),
      "hotBranchCount" => Number(hotBranches, ""),
      "wasteBranchCount" => Number(wasteBranches, ""),
      "powerLoadW" => Number(round3(powerLoadW), "power"),
      "fitsHostWall" => Boolean(fitsHostWall)
    ];
    if (hostWallDepth != null) prefabFields.set("wallDepth", Number(hostWallDepth, "length"));

    final sku = 'ARCH-SF-${params.layout.toUpperCase()}-${Math.round(params.width)}-${params.steelProfile}';
    final facets:Array<BlueprintFacet> = [
      new BlueprintFacet("archkit.prefab", prefabFields),
      new BlueprintFacet("archkit.ifc", [
        "entity" => Text("IfcElementAssembly"),
        "predefinedType" => Text("PREFABRICATED"),
        "objectType" => Text('service_frame.${params.layout}')
      ]),
      new BlueprintFacet("archkit.supply", [
        "category" => Text("prefab_service_frame"),
        "sku" => Text(sku),
        "unit" => Text("ea"),
        "quantity" => Number(1.0, ""),
        "steelProfile" => Text(params.steelProfile),
        "steelMassKg" => Number(steelMassKg, "mass"),
        "pipeSystem" => Text(params.pipeSystem),
        "childCount" => Number(children.length, ""),
        "childSkus" => List(childSkus)
      ])
    ];

    return Ok(new Blueprint(ID, VERSION, SubAssembly(children), ports, facets, findings));
  }

  static function composeChildren(params:ServiceFrameBlueprintParams):Array<BlueprintChild> {
    final frontY = params.depth;
    return switch params.layout {
      case "kitchen_laundry":
        final sinkX = FIXTURE_GAP_MM;
        final washerX = round3(sinkX + 800.0 + FIXTURE_GAP_MM);
        final heaterX = round3(washerX + 600.0 + FIXTURE_GAP_MM);
        [
          new BlueprintChild("sink_cabinet", KITCHEN_CABINET_ID, KITCHEN_CABINET_VERSION, [
            "kind" => Text("sink_base"),
            "width" => Number(800.0, "length"),
            "depth" => Number(600.0, "length"),
            "height" => Number(720.0, "length"),
            "plinthHeight" => Number(150.0, "length"),
            "doorStyle" => Text("slab"),
            "facing" => Text("south")
          ], BlueprintPose.translate(sinkX, frontY, 0.0)),
          new BlueprintChild("washer", SanitaryFixtureBlueprint.ID, SanitaryFixtureBlueprint.VERSION, [
            "kind" => Text("washer"),
            "width" => Number(600.0, "length"),
            "depth" => Number(600.0, "length"),
            "height" => Number(850.0, "length"),
            "mountingHeight" => Number(0.0, "length"),
            "finish" => Text("matte_white")
          ], BlueprintPose.translate(washerX, frontY, 0.0)),
          new BlueprintChild("water_heater", SanitaryFixtureBlueprint.ID, SanitaryFixtureBlueprint.VERSION, [
            "kind" => Text("water_heater"),
            "width" => Number(500.0, "length"),
            "depth" => Number(500.0, "length"),
            "height" => Number(1200.0, "length"),
            "mountingHeight" => Number(400.0, "length"),
            "finish" => Text("matte_white")
          ], BlueprintPose.translate(heaterX, frontY, 0.0))
        ];
      case "utility":
        final washerX = FIXTURE_GAP_MM;
        final basinX = round3(washerX + 600.0 + FIXTURE_GAP_MM);
        final heaterX = round3(basinX + 600.0 + FIXTURE_GAP_MM);
        [
          new BlueprintChild("washer", SanitaryFixtureBlueprint.ID, SanitaryFixtureBlueprint.VERSION, [
            "kind" => Text("washer"),
            "width" => Number(600.0, "length"),
            "depth" => Number(600.0, "length"),
            "height" => Number(850.0, "length"),
            "mountingHeight" => Number(0.0, "length"),
            "finish" => Text("matte_white")
          ], BlueprintPose.translate(washerX, frontY, 0.0)),
          new BlueprintChild("utility_basin", SanitaryFixtureBlueprint.ID, SanitaryFixtureBlueprint.VERSION, [
            "kind" => Text("basin"),
            "width" => Number(600.0, "length"),
            "depth" => Number(460.0, "length"),
            "height" => Number(850.0, "length"),
            "mountingHeight" => Number(0.0, "length"),
            "finish" => Text("white_ceramic")
          ], BlueprintPose.translate(basinX, frontY, 0.0)),
          new BlueprintChild("water_heater", SanitaryFixtureBlueprint.ID, SanitaryFixtureBlueprint.VERSION, [
            "kind" => Text("water_heater"),
            "width" => Number(500.0, "length"),
            "depth" => Number(500.0, "length"),
            "height" => Number(1200.0, "length"),
            "mountingHeight" => Number(400.0, "length"),
            "finish" => Text("matte_white")
          ], BlueprintPose.translate(heaterX, frontY, 0.0))
        ];
      default:
        final wcX = FIXTURE_GAP_MM;
        final basinX = round3(wcX + 360.0 + 240.0);
        final children:Array<BlueprintChild> = [
          new BlueprintChild("wc", SanitaryFixtureBlueprint.ID, SanitaryFixtureBlueprint.VERSION, [
            "kind" => Text("wc"),
            "width" => Number(360.0, "length"),
            "depth" => Number(540.0, "length"),
            "height" => Number(420.0, "length"),
            "mountingHeight" => Number(0.0, "length"),
            "finish" => Text("white_ceramic")
          ], BlueprintPose.translate(wcX, frontY, 0.0)),
          new BlueprintChild("basin", SanitaryFixtureBlueprint.ID, SanitaryFixtureBlueprint.VERSION, [
            "kind" => Text("basin"),
            "width" => Number(600.0, "length"),
            "depth" => Number(460.0, "length"),
            "height" => Number(850.0, "length"),
            "mountingHeight" => Number(0.0, "length"),
            "finish" => Text("white_ceramic")
          ], BlueprintPose.translate(basinX, frontY, 0.0))
        ];
        if (params.includeShower) {
          final showerX = round3(basinX + 600.0 + FIXTURE_GAP_MM);
          children.push(new BlueprintChild("shower", SanitaryFixtureBlueprint.ID, SanitaryFixtureBlueprint.VERSION, [
            "kind" => Text("shower"),
            "width" => Number(900.0, "length"),
            "depth" => Number(900.0, "length"),
            "height" => Number(2100.0, "length"),
            "mountingHeight" => Number(0.0, "length"),
            "finish" => Text("matte_white")
          ], BlueprintPose.translate(showerX, frontY, 0.0)));
        }
        children;
    };
  }

  static function requiredRunWidth(params:ServiceFrameBlueprintParams):Float return switch params.layout {
    case "kitchen_laundry": 2380.0;
    case "utility": 2180.0;
    default: params.includeShower ? 2340.0 : 1440.0;
  };

  static function steelKgPerMetre(profile:String):Float return switch profile {
    case "RHS50x50x2": 2.98;
    case "C100x45x1.5": 2.42;
    default: 2.36;
  };

  static function decodeParams(inputs:Map<String, Value>):Result<ServiceFrameBlueprintParams, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    return switch Json.decode<ServiceFrameBlueprintParams>(json) {
      case Ok(params): Ok(params);
      case Err(error): Err('Failed to decode ServiceFrameBlueprintParams: $error');
    };
  }

  static function collectFindings(params:ServiceFrameBlueprintParams, wallDepth:Null<Float>,
      out:Array<ComponentDiagnostic>):Void {
    final minWidth = requiredRunWidth(params);
    if (params.width < minWidth) {
      out.push(new ComponentDiagnostic("service-frame.width-clearance", "width",
        'Service frame width (${params.width} mm) is narrower than required fixture run (${minWidth} mm)', Error));
    }
    if (wallDepth != null && Math.isFinite(wallDepth) && wallDepth > 0.0 && params.depth > wallDepth) {
      out.push(new ComponentDiagnostic("service-frame.wall-depth", "depth",
        'Service frame depth (${params.depth} mm) exceeds host chase depth (${wallDepth} mm)', Error));
    }
    if (params.layout == "bathroom" && params.depth < MIN_CISTERN_DEPTH_MM) {
      out.push(new ComponentDiagnostic("service-frame.cistern-depth", "depth",
        'Bathroom service frame depth (${params.depth} mm) is tight for concealed WC cistern and waste stack (${MIN_CISTERN_DEPTH_MM} mm recommended)',
        Warning));
    }
  }

  static function facetText(bp:Blueprint, facetKind:String, fieldName:String):Null<String> {
    final facet = bp.facet(facetKind);
    if (facet == null) return null;
    return switch facet.fields.get(fieldName) {
      case Text(s): s;
      default: null;
    };
  }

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
