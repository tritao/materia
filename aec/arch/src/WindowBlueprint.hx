package materia.arch;

import materia.bim.core.Opening;
import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.StructDescriptor;
import std.expression.Value;
import std.units.Length;

private typedef FeatureBox = {
  final x:Float;
  final y:Float;
  final z:Float;
  final ox:Float;
  final oy:Float;
  final oz:Float;
}

/** Single-source parameter contract for the ADR-006 architectural window component. */
struct WindowBlueprintParams {
  @:Range(min: 400mm, max: 3600mm) @:Doc("Nominal rough opening width")
  public final width:Length = 1200mm;
  @:Range(min: 400mm, max: 2600mm) @:Doc("Nominal rough opening height")
  public final height:Length = 1200mm;
  @:Range(min: 0mm, max: 2400mm) @:Doc("Sill height above finished floor")
  public final sill:Length = 900mm;
  @:Range(min: 0mm, max: 200mm) @:Doc("Perimeter frame face width (0 for automatic)")
  public final frameWidth:Length = 55mm;
  @:Range(min: 0mm, max: 400mm) @:Doc("Frame depth in wall (0 adapts to wall depth up to 90 mm)")
  public final frameDepth:Length = 0mm;
  @:Choice("centre,exterior,interior,custom") @:Doc("Frame placement across the wall thickness")
  public final framePosition:String = "centre";
  @:Range(min: 0mm, max: 350mm) @:Doc("Exterior reveal setback when framePosition is custom")
  public final setback:Length = 0mm;
  @:Range(min: 0mm, max: 120mm) @:Doc("Window sill board thickness")
  public final sillThickness:Length = 40mm;
  @:Range(min: 0mm, max: 150mm) @:Doc("Exterior sill projection beyond wall face")
  public final sillProjection:Length = 50mm;
  @:Range(min: 0mm, max: 400mm) @:Doc("Lintel height above window head")
  public final lintelHeight:Length = 0mm;
  @:Range(min: 0, max: 6) @:Doc("Number of vertical mullions")
  public final mullions:Int = 0;
  @:Range(min: 0, max: 6) @:Doc("Number of horizontal transoms")
  public final transoms:Int = 0;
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
      case Err(error): throw Exception('Invalid WindowBlueprintParams: $error');
    };
    final hostInputs = [
      HostInputSpec("wallDepth", "quantity:length", true, "Total thickness of the hosting wall"),
      HostInputSpec("wallOpeningWidth", "quantity:length", false, "Available clear width in the hosting wall"),
      HostInputSpec("wallOpeningHeight", "quantity:length", false, "Available clear height in the hosting wall"),
      HostInputSpec("wallFace", "String", false, "Exterior wall orientation or face context")
    ];
    return ComponentDescriptor({id: ID, label: LABEL, version: VERSION, sourceKind: Code}, inputs, hostInputs, build,
      describe);
  }

  public static function host(wallDepth:Float, ?wallOpeningWidth:Float, ?wallOpeningHeight:Float,
      ?wallFace:String):Map<String, Value> {
    final values = Map<String, Value>();
    values.set("wallDepth", Number(wallDepth, "length"));
    if (wallOpeningWidth != null) values.set("wallOpeningWidth", Number(wallOpeningWidth, "length"));
    if (wallOpeningHeight != null) values.set("wallOpeningHeight", Number(wallOpeningHeight, "length"));
    if (wallFace != null) values.set("wallFace", Text(wallFace));
    return values;
  }

  static function describe(inputs:Map<String, Value>, host:Map<String, Value>):InterfaceState {
    final operation = readText(inputs, "operation") ?? "fixed";
    final framePosition = readText(inputs, "framePosition") ?? "centre";
    final controls = Map<String, FieldControl>();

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
      FieldControl(ParameterHints([], widthBounds.min, widthBounds.max), true, true, Number(1200.0, "length")));
    controls.set("height",
      FieldControl(ParameterHints([], heightBounds.min, heightBounds.max), true, true,
      Number(1200.0, "length")));
    controls.set("mullions",
      FieldControl(ParameterHints([], 0.0, maxMullions), true, true, Number(0.0, "")));
    controls.set("transoms",
      FieldControl(ParameterHints([], 0.0, maxTransoms), true, true, Number(0.0, "")));
    final customPos = framePosition == "custom";
    controls.set("setback",
      FieldControl(ParameterHints([], 0.0, 350.0), customPos, customPos, Number(0.0, "length")));

    final findings:Array<ComponentDiagnostic> = [];
    if (decodeParams(inputs) is Ok(params)) {
      final opening = toOpening(params);
      final wallDepth = readLength(host, "wallDepth");
      collectFindings(params, opening, wallDepth, host, findings);
    }
    return InterfaceState(controls, findings);
  }

  static function build(inputs:Map<String, Value>, host:Map<String, Value>):Result<Blueprint, String> {
    final wallDepth = readLength(host, "wallDepth");
    if (wallDepth == null || !Math.isFinite(wallDepth) || wallDepth <= 0.0)
      return Err('Host input "wallDepth" must be a positive length');

    final params = try decodeParams(inputs);
    final opening = toOpening(params);
    final findings:Array<ComponentDiagnostic> = [];
    collectFindings(params, opening, wallDepth, host, findings);

    final widthMm = params.width.toMm();
    final heightMm = params.height.toMm();
    final sillMm = params.sill.toMm();
    final frameDepthMm = params.frameDepth.toMm();
    final setbackMm = params.setback.toMm();
    final sillThicknessMm = params.sillThickness.toMm();
    final sillProjectionMm = params.sillProjection.toMm();
    final lintelHeightMm = params.lintelHeight.toMm();

    final effectiveFrameDepth = opening.depthIn(wallDepth);
    final exteriorReveal = opening.exteriorReveal(wallDepth);
    final interiorReveal = wallDepth - exteriorReveal - effectiveFrameDepth;
    final frameStart = opening.frameStart(wallDepth);
    final frameDepthGeom = Math.max(1.0, effectiveFrameDepth);
    final nominalFrameWidth = opening.frame();
    final safeFrameWidth = Math.max(1.0, Math.min(nominalFrameWidth, Math.min(widthMm, heightMm) * 0.45));
    final clearWidth = Math.max(1.0, widthMm - 2.0 * safeFrameWidth);
    final clearHeight = Math.max(1.0, heightMm - 2.0 * safeFrameWidth);
    final panelDepth = Math.max(1.0, opening.panelDepth(frameDepthGeom));

    final features:Array<BlueprintFeature> = [];
    // Perimeter frame body adapted to the host wall placement and frame depth.
    features.push(boxFeature("frame", widthMm, frameDepthGeom, heightMm, 0.0, frameStart, 0.0));
    // Clear aperture cut through the perimeter frame box.
    features.push(cutFeature("frame_opening", "frame", {
      x: clearWidth,
      y: frameDepthGeom + 2.0,
      z: clearHeight,
      ox: safeFrameWidth,
      oy: frameStart - 1.0,
      oz: safeFrameWidth
    }));

    if (sillThicknessMm > 0.0) {
      features.push(boxFeature("sill", widthMm, wallDepth + sillProjectionMm, sillThicknessMm, 0.0,
        -sillProjectionMm, -sillThicknessMm));
    }

    final mullionCount = params.mullions;
    for (i in 1...(mullionCount + 1)) {
      final x = (widthMm - safeFrameWidth) * i / (mullionCount + 1);
      features.push(boxFeature('mullion_$i', safeFrameWidth, frameDepthGeom, clearHeight, x, frameStart,
        safeFrameWidth));
    }

    final transomCount = params.transoms;
    for (j in 1...(transomCount + 1)) {
      final z = (heightMm - safeFrameWidth) * j / (transomCount + 1);
      features.push(boxFeature('transom_$j', clearWidth, frameDepthGeom, safeFrameWidth, safeFrameWidth, frameStart,
        z));
    }

    features.push(boxFeature("glazing", clearWidth, panelDepth, clearHeight, safeFrameWidth,
      frameStart + (frameDepthGeom - panelDepth) / 2.0, safeFrameWidth));

    if (lintelHeightMm > 0.0) {
      features.push(boxFeature("lintel", widthMm, wallDepth, lintelHeightMm, 0.0, 0.0, heightMm));
    }

    final wallFace = readText(host, "wallFace");
    final openingMeta:Map<String, Value> = [
      "width" => Number(widthMm, "length"),
      "height" => Number(heightMm, "length"),
      "sill" => Number(sillMm, "length"),
      "wallDepth" => Number(wallDepth, "length"),
      "cutWidth" => Number(widthMm, "length"),
      "cutHeight" => Number(heightMm + sillThicknessMm, "length"),
      "cutDepth" => Number(wallDepth + 2.0, "length"),
      "cutBelow" => Number(sillThicknessMm, "length"),
      "lintelHeight" => Number(lintelHeightMm, "length")
    ];
    if (wallFace != null) openingMeta.set("wallFace", Text(wallFace));

    final ports = [
      BlueprintPort.datum("opening", "archkit.wall-opening",
        BlueprintPose.translate(widthMm / 2.0, wallDepth / 2.0, heightMm / 2.0), openingMeta),
      BlueprintPort.datum("sill_seat", "archkit.sill-seat",
        BlueprintPose.translate(widthMm / 2.0, wallDepth / 2.0, -sillThicknessMm), [
          "sillThickness" => Number(sillThicknessMm, "length"),
          "sillProjection" => Number(sillProjectionMm, "length"),
          "wallDepth" => Number(wallDepth, "length")
        ]),
      BlueprintPort.topology("exterior_face", "archkit.exterior-face", "frame", Face, "front", [
        "exteriorReveal" => Number(exteriorReveal, "length")
      ])
    ];

    // Schedule facet captures authored type properties only (independent of wallDepth)
    // so ADR-001 type schedule grouping stays identical across wall depths.
    final scheduleFacet = BlueprintFacet("archkit.opening-schedule", [
      "kind" => Text("window"),
      "width" => Number(widthMm, "length"),
      "height" => Number(heightMm, "length"),
      "sill" => Number(sillMm, "length"),
      "area" => Number(widthMm * 0.001 * heightMm * 0.001, "area"),
      "operation" => Text(params.operation),
      "frameWidth" => Number(nominalFrameWidth, "length"),
      "frameDepth" => Number(frameDepthMm, "length"),
      "framePosition" => Text(params.framePosition),
      "setback" => Number(setbackMm, "length"),
      "frameFinish" => Text(params.frameFinish),
      "mullions" => Number(mullionCount, ""),
      "transoms" => Number(transomCount, ""),
      "paneCount" => Number(opening.paneCount(), ""),
      "sillThickness" => Number(sillThicknessMm, "length"),
      "sillProjection" => Number(sillProjectionMm, "length"),
      "lintelHeight" => Number(lintelHeightMm, "length")
    ]);

    final wallOpeningHeight = readLength(host, "wallOpeningHeight");
    final lintelClearance = wallOpeningHeight != null ? wallOpeningHeight - heightMm : lintelHeightMm;
    final wallFitFields:Map<String, Value> = [
      "wallDepth" => Number(wallDepth, "length"),
      "frameDepth" => Number(effectiveFrameDepth, "length"),
      "exteriorReveal" => Number(exteriorReveal, "length"),
      "interiorReveal" => Number(interiorReveal, "length"),
      "sillDepth" => Number(wallDepth + sillProjectionMm, "length"),
      "sillProjection" => Number(sillProjectionMm, "length"),
      "lintelHeight" => Number(lintelHeightMm, "length"),
      "lintelClearance" => Number(lintelClearance, "length"),
      "layoutKey" => Text(opening.layoutKey(wallDepth)),
      "fitsWall" => Boolean(opening.detailProblem(wallDepth) == null)
    ];
    if (wallFace != null) wallFitFields.set("wallFace", Text(wallFace));
    final wallFitFacet = BlueprintFacet("archkit.wall-fit", wallFitFields);

    final materialFacet = BlueprintFacet("materialkit.material", [
      "id" => Text(materialId(params.frameFinish)),
      "finish" => Text(params.frameFinish),
      "role" => Text("frame")
    ]);

    final totalArea = widthMm * heightMm;
    final glazingAreaMm2 = clearWidth * clearHeight;
    final frameFraction = totalArea > 0.0 ? Math.max(0.0, 1.0 - glazingAreaMm2 / totalArea) : 1.0;
    final thermalFacet = BlueprintFacet("archkit.thermal", [
      "uValue" => Number(thermalUValue(params.frameFinish, params.operation), ""),
      "glazingType" => Text("double-low-e"),
      "gValue" => Number(0.50, ""),
      "glazingArea" => Number(glazingAreaMm2 * 1e-6, "area"),
      "frameFraction" => Number(frameFraction, "")
    ]);

    final ifcFacet = BlueprintFacet("archkit.ifc", [
      "entity" => Text("IfcWindow"),
      "predefinedType" => Text("WINDOW"),
      "partitioningType" => Text(ifcPartitioningType(mullionCount, transomCount, params.operation)),
      "operation" => Text(params.operation),
      "overallWidth" => Number(widthMm, "length"),
      "overallHeight" => Number(heightMm, "length")
    ]);

    final supplyFacet = BlueprintFacet("archkit.supply", [
      "category" => Text("window"),
      "nominalSize" => Text('${Math.round(widthMm)}x${Math.round(heightMm)}'),
      "width" => Number(widthMm, "length"),
      "height" => Number(heightMm, "length"),
      "finish" => Text(params.frameFinish),
      "operation" => Text(params.operation),
      "paneCount" => Number(opening.paneCount(), ""),
      "unit" => Text("un"),
      "quantity" => Number(1.0, "")
    ]);

    return Ok(Blueprint(ID, VERSION, Blueprint.featuresBody(features), ports, [
      scheduleFacet,
      wallFitFacet,
      materialFacet,
      thermalFacet,
      ifcFacet,
      supplyFacet
    ], findings));
  }

  static function decodeParams(inputs:Map<String, Value>):Result<WindowBlueprintParams, String> {
    return StructDescriptor.fromValueMap<WindowBlueprintParams>(inputs);
  }

  static function toOpening(params:WindowBlueprintParams):Opening
    return Opening("window", LABEL, "window", 0, Math.round(params.width.toMm()), Math.round(params.height.toMm()),
      Math.round(params.sill.toMm()), Math.round(params.frameWidth.toMm()), params.mullions, params.transoms,
      params.operation, frameFinish: params.frameFinish, frameDepth: Math.round(params.frameDepth.toMm()),
      framePosition: params.framePosition, setback: Math.round(params.setback.toMm()),
      lintelHeight: Math.round(params.lintelHeight.toMm()), sillThickness: Math.round(params.sillThickness.toMm()),
      sillProjection: Math.round(params.sillProjection.toMm()));

  static function collectFindings(params:WindowBlueprintParams, opening:Opening, wallDepth:Null<Float>,
      host:Map<String, Value>, out:Array<ComponentDiagnostic>):Void {
    final widthMm = params.width.toMm();
    final heightMm = params.height.toMm();
    final lintelHeightMm = params.lintelHeight.toMm();
    final specProblem = opening.specificationProblem();
    if (specProblem != null) {
      out.push(ComponentDiagnostic("window.specification", "window", specProblem, Error));
    }

    if (wallDepth != null && Math.isFinite(wallDepth) && wallDepth > 0.0) {
      final effectiveDepth = opening.depthIn(wallDepth);
      if (effectiveDepth > wallDepth) {
        out.push(ComponentDiagnostic("window.frame-depth", "frameDepth",
          'Window frame depth (${effectiveDepth}mm) exceeds host wall depth (${wallDepth}mm)', Error));
      } else if (specProblem == null) {
        final detailProblem = opening.detailProblem(wallDepth);
        if (detailProblem != null) {
          out.push(ComponentDiagnostic("window.wall-fit", "setback", detailProblem, Error));
        }
      }
    }

    final hostWidth = readLength(host, "wallOpeningWidth");
    if (hostWidth != null && widthMm > hostWidth) {
      out.push(ComponentDiagnostic("window.host-width", "width",
        'Window width (${widthMm}mm) exceeds wall opening width (${hostWidth}mm)', Error));
    }

    final hostHeight = readLength(host, "wallOpeningHeight");
    if (hostHeight != null && heightMm + lintelHeightMm > hostHeight) {
      out.push(ComponentDiagnostic("window.host-height", "height",
        'Window height plus lintel (${heightMm + lintelHeightMm}mm) exceeds wall opening height (${hostHeight}mm)',
        Error));
    }
  }

  static function boxFeature(id:String, x:Float, y:Float, z:Float, ox:Float, oy:Float, oz:Float):BlueprintFeature
    return BlueprintFeature(id, "box", [
      "x" => Number(x, "length"),
      "y" => Number(y, "length"),
      "z" => Number(z, "length"),
      "align" => List([Text("min"), Text("min"), Text("min")]),
      "ox" => Number(ox, "length"),
      "oy" => Number(oy, "length"),
      "oz" => Number(oz, "length")
    ]);

  static function cutFeature(id:String, target:String, box:FeatureBox):BlueprintFeature
    return BlueprintFeature(id, "cut", [
      "target" => Text(target),
      "x" => Number(box.x, "length"),
      "y" => Number(box.y, "length"),
      "z" => Number(box.z, "length"),
      "align" => List([Text("min"), Text("min"), Text("min")]),
      "ox" => Number(box.ox, "length"),
      "oy" => Number(box.oy, "length"),
      "oz" => Number(box.oz, "length")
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
