package archkit;

import bimkit.core.Opening;
import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import std.expression.Value;
import std.json.Json;

/** Single-source parameter contract for the ADR-006 architectural window component. */
struct WindowBlueprintParams {
  @:Quantity("length", "mm") @:Range(400.0, 3600.0) @:Doc("Nominal rough opening width")
  public final width:Float = 1200.0;
  @:Quantity("length", "mm") @:Range(400.0, 2600.0) @:Doc("Nominal rough opening height")
  public final height:Float = 1200.0;
  @:Quantity("length", "mm") @:Range(0.0, 2400.0) @:Doc("Sill height above finished floor")
  public final sill:Float = 900.0;
  @:Quantity("length", "mm") @:Range(0.0, 200.0) @:Doc("Perimeter frame face width (0 for automatic)")
  public final frameWidth:Float = 55.0;
  @:Quantity("length", "mm") @:Range(0.0, 400.0) @:Doc("Frame depth in wall (0 adapts to wall depth up to 90 mm)")
  public final frameDepth:Float = 0.0;
  @:Choice("centre,exterior,interior,custom") @:Doc("Frame placement across the wall thickness")
  public final framePosition:String = "centre";
  @:Quantity("length", "mm") @:Range(0.0, 350.0) @:Doc("Exterior reveal setback when framePosition is custom")
  public final setback:Float = 0.0;
  @:Quantity("length", "mm") @:Range(0.0, 120.0) @:Doc("Window sill board thickness")
  public final sillThickness:Float = 40.0;
  @:Quantity("length", "mm") @:Range(0.0, 150.0) @:Doc("Exterior sill projection beyond wall face")
  public final sillProjection:Float = 50.0;
  @:Quantity("length", "mm") @:Range(0.0, 400.0) @:Doc("Lintel height above window head")
  public final lintelHeight:Float = 0.0;
  // Note: Float until StructDescriptor.valuesToJson emits JsonValue.Integer for whole numbers.
  @:Range(0.0, 6.0) @:Doc("Number of vertical mullions")
  public final mullions:Float = 0.0;
  @:Range(0.0, 6.0) @:Doc("Number of horizontal transoms")
  public final transoms:Float = 0.0;
  @:Choice("fixed,sliding,casement,tilt-and-turn") @:Doc("Window opening operation")
  public final operation:String = "fixed";
  @:Choice("aluminium,white,black,timber") @:Doc("Window frame finish")
  public final frameFinish:String = "aluminium";
}

/** ADR-006 Prototype #4: pure-data architectural window parameterized by authored type inputs
    and host wall context (`wallDepth`, optional `wallOpeningWidth`/`wallOpeningHeight`/`wallFace`).
    Has zero MachineKit and zero native CadKit dependencies. */
class WindowBlueprint {
  public static final ID = "archkit.window";
  public static final LABEL = "Architectural Window";
  public static final VERSION = "1.0";

  public static function descriptor():ComponentDescriptor {
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<WindowBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid WindowBlueprintParams: $error');
    };
    final hostInputs = [
      new HostInputSpec("wallDepth", "quantity:length", true, "Total thickness of the hosting wall"),
      new HostInputSpec("wallOpeningWidth", "quantity:length", false, "Available clear width in the hosting wall"),
      new HostInputSpec("wallOpeningHeight", "quantity:length", false, "Available clear height in the hosting wall"),
      new HostInputSpec("wallFace", "String", false, "Exterior wall orientation or face context")
    ];
    return new ComponentDescriptor(ID, LABEL, VERSION, Code, inputs, hostInputs, build, describe);
  }

  public static function host(wallDepth:Float, ?wallOpeningWidth:Float, ?wallOpeningHeight:Float,
      ?wallFace:String):Map<String, Value> {
    final values = new Map<String, Value>();
    values.set("wallDepth", Number(wallDepth, "length"));
    if (wallOpeningWidth != null) values.set("wallOpeningWidth", Number(wallOpeningWidth, "length"));
    if (wallOpeningHeight != null) values.set("wallOpeningHeight", Number(wallOpeningHeight, "length"));
    if (wallFace != null) values.set("wallFace", Text(wallFace));
    return values;
  }

  static function describe(inputs:Map<String, Value>, host:Map<String, Value>):InterfaceState {
    final operation = readText(inputs, "operation") ?? "fixed";
    final framePosition = readText(inputs, "framePosition") ?? "centre";
    final controls = new Map<String, FieldControl>();

    final widthBounds = switch operation {
      case "casement": {min: 450.0, max: 1800.0};
      case "tilt-and-turn": {min: 500.0, max: 1600.0};
      case "sliding": {min: 800.0, max: 3000.0};
      default: {min: 400.0, max: 3600.0};
    };
    final heightBounds = switch operation {
      case "casement", "tilt-and-turn": {min: 500.0, max: 2200.0};
      case "sliding": {min: 600.0, max: 2400.0};
      default: {min: 400.0, max: 2600.0};
    };
    final maxMullions = switch operation {
      case "casement", "tilt-and-turn": 2.0;
      case "sliding": 3.0;
      default: 6.0;
    };
    final maxTransoms = switch operation {
      case "casement", "tilt-and-turn", "sliding": 2.0;
      default: 6.0;
    };

    controls.set("width",
      new FieldControl(new ParameterHints([], widthBounds.min, widthBounds.max), true, true, Number(1200.0, "length")));
    controls.set("height",
      new FieldControl(new ParameterHints([], heightBounds.min, heightBounds.max), true, true,
      Number(1200.0, "length")));
    controls.set("mullions",
      new FieldControl(new ParameterHints([], 0.0, maxMullions), true, true, Number(0.0, "")));
    controls.set("transoms",
      new FieldControl(new ParameterHints([], 0.0, maxTransoms), true, true, Number(0.0, "")));
    final customPos = framePosition == "custom";
    controls.set("setback",
      new FieldControl(new ParameterHints([], 0.0, 350.0), customPos, customPos, Number(0.0, "length")));

    final findings:Array<ComponentDiagnostic> = [];
    switch decodeParams(inputs) {
      case Ok(params):
        final opening = toOpening(params);
        final wallDepth = readLength(host, "wallDepth");
        collectFindings(params, opening, wallDepth, host, findings);
      case Err(_):
    }
    return new InterfaceState(controls, findings);
  }

  static function build(inputs:Map<String, Value>, host:Map<String, Value>):Result<Blueprint, String> {
    final wallDepth = readLength(host, "wallDepth");
    if (wallDepth == null || !Math.isFinite(wallDepth) || wallDepth <= 0.0)
      return Err('Host input "wallDepth" must be a positive length');

    final params = try decodeParams(inputs);
    final opening = toOpening(params);
    final findings:Array<ComponentDiagnostic> = [];
    collectFindings(params, opening, wallDepth, host, findings);

    final effectiveFrameDepth = opening.depthIn(wallDepth);
    final exteriorReveal = opening.exteriorReveal(wallDepth);
    final interiorReveal = wallDepth - exteriorReveal - effectiveFrameDepth;
    final frameStart = opening.frameStart(wallDepth);
    final frameDepthGeom = Math.max(1.0, effectiveFrameDepth);
    final nominalFrameWidth = opening.frame();
    final safeFrameWidth = Math.max(1.0, Math.min(nominalFrameWidth, Math.min(params.width, params.height) * 0.45));
    final clearWidth = Math.max(1.0, params.width - 2.0 * safeFrameWidth);
    final clearHeight = Math.max(1.0, params.height - 2.0 * safeFrameWidth);
    final panelDepth = Math.max(1.0, opening.panelDepth(frameDepthGeom));

    final features:Array<BlueprintFeature> = [];
    // Perimeter frame body adapted to the host wall placement and frame depth.
    features.push(boxFeature("frame", params.width, frameDepthGeom, params.height, 0.0, frameStart, 0.0));
    // Clear aperture cut through the perimeter frame box.
    features.push(cutFeature("frame_opening", "frame", clearWidth, frameDepthGeom + 2.0, clearHeight, safeFrameWidth,
      frameStart - 1.0, safeFrameWidth));

    if (params.sillThickness > 0.0) {
      features.push(boxFeature("sill", params.width, wallDepth + params.sillProjection, params.sillThickness, 0.0,
        -params.sillProjection, -params.sillThickness));
    }

    final mullionCount = Math.round(params.mullions);
    for (i in 1...(mullionCount + 1)) {
      final x = (params.width - safeFrameWidth) * i / (mullionCount + 1);
      features.push(boxFeature('mullion_$i', safeFrameWidth, frameDepthGeom, clearHeight, x, frameStart,
        safeFrameWidth));
    }

    final transomCount = Math.round(params.transoms);
    for (j in 1...(transomCount + 1)) {
      final z = (params.height - safeFrameWidth) * j / (transomCount + 1);
      features.push(boxFeature('transom_$j', clearWidth, frameDepthGeom, safeFrameWidth, safeFrameWidth, frameStart,
        z));
    }

    features.push(boxFeature("glazing", clearWidth, panelDepth, clearHeight, safeFrameWidth,
      frameStart + (frameDepthGeom - panelDepth) / 2.0, safeFrameWidth));

    if (params.lintelHeight > 0.0) {
      features.push(boxFeature("lintel", params.width, wallDepth, params.lintelHeight, 0.0, 0.0, params.height));
    }

    final wallFace = readText(host, "wallFace");
    final openingMeta:Map<String, Value> = [
      "width" => Number(params.width, "length"),
      "height" => Number(params.height, "length"),
      "sill" => Number(params.sill, "length"),
      "wallDepth" => Number(wallDepth, "length"),
      "cutWidth" => Number(params.width, "length"),
      "cutHeight" => Number(params.height + params.sillThickness, "length"),
      "cutDepth" => Number(wallDepth + 2.0, "length"),
      "cutBelow" => Number(params.sillThickness, "length"),
      "lintelHeight" => Number(params.lintelHeight, "length")
    ];
    if (wallFace != null) openingMeta.set("wallFace", Text(wallFace));

    final ports = [
      BlueprintPort.datum("opening", "archkit.wall-opening",
        BlueprintPose.translate(params.width / 2.0, wallDepth / 2.0, params.height / 2.0), openingMeta),
      BlueprintPort.datum("sill_seat", "archkit.sill-seat",
        BlueprintPose.translate(params.width / 2.0, wallDepth / 2.0, -params.sillThickness), [
          "sillThickness" => Number(params.sillThickness, "length"),
          "sillProjection" => Number(params.sillProjection, "length"),
          "wallDepth" => Number(wallDepth, "length")
        ]),
      BlueprintPort.topology("exterior_face", "archkit.exterior-face", "frame", Face, "front", [
        "exteriorReveal" => Number(exteriorReveal, "length")
      ])
    ];

    // Schedule facet captures authored type properties only (independent of wallDepth)
    // so ADR-001 type schedule grouping stays identical across wall depths.
    final scheduleFacet = new BlueprintFacet("archkit.opening-schedule", [
      "kind" => Text("window"),
      "width" => Number(params.width, "length"),
      "height" => Number(params.height, "length"),
      "sill" => Number(params.sill, "length"),
      "area" => Number(params.width * 0.001 * params.height * 0.001, "area"),
      "operation" => Text(params.operation),
      "frameWidth" => Number(nominalFrameWidth, "length"),
      "frameDepth" => Number(params.frameDepth, "length"),
      "framePosition" => Text(params.framePosition),
      "setback" => Number(params.setback, "length"),
      "frameFinish" => Text(params.frameFinish),
      "mullions" => Number(mullionCount, ""),
      "transoms" => Number(transomCount, ""),
      "paneCount" => Number(opening.paneCount(), ""),
      "sillThickness" => Number(params.sillThickness, "length"),
      "sillProjection" => Number(params.sillProjection, "length"),
      "lintelHeight" => Number(params.lintelHeight, "length")
    ]);

    final wallOpeningHeight = readLength(host, "wallOpeningHeight");
    final lintelClearance = wallOpeningHeight != null ? wallOpeningHeight - params.height : params.lintelHeight;
    final wallFitFields:Map<String, Value> = [
      "wallDepth" => Number(wallDepth, "length"),
      "frameDepth" => Number(effectiveFrameDepth, "length"),
      "exteriorReveal" => Number(exteriorReveal, "length"),
      "interiorReveal" => Number(interiorReveal, "length"),
      "sillDepth" => Number(wallDepth + params.sillProjection, "length"),
      "sillProjection" => Number(params.sillProjection, "length"),
      "lintelHeight" => Number(params.lintelHeight, "length"),
      "lintelClearance" => Number(lintelClearance, "length"),
      "layoutKey" => Text(opening.layoutKey(wallDepth)),
      "fitsWall" => Boolean(opening.detailProblem(wallDepth) == null)
    ];
    if (wallFace != null) wallFitFields.set("wallFace", Text(wallFace));
    final wallFitFacet = new BlueprintFacet("archkit.wall-fit", wallFitFields);

    final materialFacet = new BlueprintFacet("materialkit.material", [
      "id" => Text(materialId(params.frameFinish)),
      "finish" => Text(params.frameFinish),
      "role" => Text("frame")
    ]);

    final totalArea = params.width * params.height;
    final glazingAreaMm2 = clearWidth * clearHeight;
    final frameFraction = totalArea > 0.0 ? Math.max(0.0, 1.0 - glazingAreaMm2 / totalArea) : 1.0;
    final thermalFacet = new BlueprintFacet("archkit.thermal", [
      "uValue" => Number(thermalUValue(params.frameFinish, params.operation), ""),
      "glazingType" => Text("double-low-e"),
      "gValue" => Number(0.50, ""),
      "glazingArea" => Number(glazingAreaMm2 * 1e-6, "area"),
      "frameFraction" => Number(frameFraction, "")
    ]);

    final ifcFacet = new BlueprintFacet("archkit.ifc", [
      "entity" => Text("IfcWindow"),
      "predefinedType" => Text("WINDOW"),
      "partitioningType" => Text(ifcPartitioningType(mullionCount, transomCount, params.operation)),
      "operation" => Text(params.operation),
      "overallWidth" => Number(params.width, "length"),
      "overallHeight" => Number(params.height, "length")
    ]);

    final supplyFacet = new BlueprintFacet("archkit.supply", [
      "category" => Text("window"),
      "nominalSize" => Text('${Math.round(params.width)}x${Math.round(params.height)}'),
      "width" => Number(params.width, "length"),
      "height" => Number(params.height, "length"),
      "finish" => Text(params.frameFinish),
      "operation" => Text(params.operation),
      "paneCount" => Number(opening.paneCount(), ""),
      "unit" => Text("un"),
      "quantity" => Number(1.0, "")
    ]);

    return Ok(new Blueprint(ID, VERSION, FeatureGraph(features), ports, [
      scheduleFacet,
      wallFitFacet,
      materialFacet,
      thermalFacet,
      ifcFacet,
      supplyFacet
    ], findings));
  }

  static function decodeParams(inputs:Map<String, Value>):Result<WindowBlueprintParams, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    return switch Json.decode<WindowBlueprintParams>(json) {
      case Ok(params): Ok(params);
      case Err(error): Err('Failed to decode WindowBlueprintParams: $error');
    };
  }

  static function toOpening(params:WindowBlueprintParams):Opening
    return new Opening("window", LABEL, "window", 0, Math.round(params.width), Math.round(params.height),
      Math.round(params.sill), Math.round(params.frameWidth), Math.round(params.mullions), Math.round(params.transoms),
      params.operation, frameFinish: params.frameFinish, frameDepth: Math.round(params.frameDepth),
      framePosition: params.framePosition, setback: Math.round(params.setback),
      lintelHeight: Math.round(params.lintelHeight), sillThickness: Math.round(params.sillThickness),
      sillProjection: Math.round(params.sillProjection));

  static function collectFindings(params:WindowBlueprintParams, opening:Opening, wallDepth:Null<Float>,
      host:Map<String, Value>, out:Array<ComponentDiagnostic>):Void {
    if (Math.floor(params.mullions) != params.mullions) {
      out.push(new ComponentDiagnostic("window.mullions", "mullions", "Mullion count must be a whole number", Error));
    }
    if (Math.floor(params.transoms) != params.transoms) {
      out.push(new ComponentDiagnostic("window.transoms", "transoms", "Transom count must be a whole number", Error));
    }
    final specProblem = opening.specificationProblem();
    if (specProblem != null) {
      out.push(new ComponentDiagnostic("window.specification", "window", specProblem, Error));
    }

    if (wallDepth != null && Math.isFinite(wallDepth) && wallDepth > 0.0) {
      final effectiveDepth = opening.depthIn(wallDepth);
      if (effectiveDepth > wallDepth) {
        out.push(new ComponentDiagnostic("window.frame-depth", "frameDepth",
          'Window frame depth (${effectiveDepth}mm) exceeds host wall depth (${wallDepth}mm)', Error));
      } else if (specProblem == null) {
        final detailProblem = opening.detailProblem(wallDepth);
        if (detailProblem != null) {
          out.push(new ComponentDiagnostic("window.wall-fit", "setback", detailProblem, Error));
        }
      }
    }

    final hostWidth = readLength(host, "wallOpeningWidth");
    if (hostWidth != null && params.width > hostWidth) {
      out.push(new ComponentDiagnostic("window.host-width", "width",
        'Window width (${params.width}mm) exceeds wall opening width (${hostWidth}mm)', Error));
    }

    final hostHeight = readLength(host, "wallOpeningHeight");
    if (hostHeight != null && params.height + params.lintelHeight > hostHeight) {
      out.push(new ComponentDiagnostic("window.host-height", "height",
        'Window height plus lintel (${params.height + params.lintelHeight}mm) exceeds wall opening height (${hostHeight}mm)',
        Error));
    }
  }

  static function boxFeature(id:String, x:Float, y:Float, z:Float, ox:Float, oy:Float, oz:Float):BlueprintFeature
    return new BlueprintFeature(id, "box", [
      "x" => Number(x, "length"),
      "y" => Number(y, "length"),
      "z" => Number(z, "length"),
      "align" => List([Text("min"), Text("min"), Text("min")]),
      "ox" => Number(ox, "length"),
      "oy" => Number(oy, "length"),
      "oz" => Number(oz, "length")
    ]);

  static function cutFeature(id:String, target:String, x:Float, y:Float, z:Float, ox:Float, oy:Float,
      oz:Float):BlueprintFeature
    return new BlueprintFeature(id, "cut", [
      "target" => Text(target),
      "x" => Number(x, "length"),
      "y" => Number(y, "length"),
      "z" => Number(z, "length"),
      "align" => List([Text("min"), Text("min"), Text("min")]),
      "ox" => Number(ox, "length"),
      "oy" => Number(oy, "length"),
      "oz" => Number(oz, "length")
    ]);

  static function thermalUValue(finish:String, operation:String):Float {
    final base = switch finish {
      case "timber": 1.3;
      case "white", "black": 1.4;
      case "aluminium": 1.6;
      default: 1.5;
    };
    final delta = switch operation {
      case "sliding": 0.15;
      case "casement", "tilt-and-turn": 0.05;
      default: 0.0;
    };
    return base + delta;
  }

  static function ifcPartitioningType(mullions:Int, transoms:Int, operation:String):String {
    if (operation == "sliding") return "DOUBLE_PANEL_VERTICAL";
    if (mullions == 0 && transoms == 0) return "SINGLE_PANEL";
    if (mullions == 1 && transoms == 0) return "DOUBLE_PANEL_VERTICAL";
    if (mullions == 0 && transoms == 1) return "DOUBLE_PANEL_HORIZONTAL";
    if (mullions == 2 && transoms == 0) return "TRIPLE_PANEL_VERTICAL";
    if (mullions == 0 && transoms == 2) return "TRIPLE_PANEL_HORIZONTAL";
    return "USERDEFINED";
  }

  static function materialId(finish:String):String return switch finish {
    case "aluminium": "aluminium";
    case "timber": "plywood-birch";
    case "white": "abs-white";
    case "black": "abs-black";
    default: "aluminium";
  };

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
}
