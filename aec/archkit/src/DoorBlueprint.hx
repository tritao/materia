package archkit;

import bimkit.core.DoorTrim;
import bimkit.core.Opening;
import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import std.expression.Value;
import std.units.Length;

/** Single-source parameter contract for the ADR-006 architectural door component. */
struct DoorBlueprintParams {
  @:Range(min: 600mm, max: 2600mm) @:Doc("Nominal rough opening width")
  public final width:Length = 900mm;
  @:Range(min: 1800mm, max: 2600mm) @:Doc("Nominal rough opening height")
  public final height:Length = 2100mm;
  @:Range(min: 0mm, max: 150mm) @:Doc("Perimeter frame face width (0 for automatic)")
  public final frameWidth:Length = 55mm;
  @:Range(min: 0mm, max: 400mm) @:Doc("Frame depth in wall (0 adapts to wall depth up to 90 mm)")
  public final frameDepth:Length = 0mm;
  @:Choice("centre,exterior,interior,custom") @:Doc("Frame placement across the wall thickness")
  public final framePosition:String = "centre";
  @:Range(min: 0mm, max: 350mm) @:Doc("Exterior reveal setback when framePosition is custom")
  public final setback:Length = 0mm;
  @:Range(min: 0mm, max: 100mm) @:Doc("Door leaf thickness (0 adapts to operation and frame depth)")
  public final leafThickness:Length = 0mm;
  @:Range(min: 0mm, max: 60mm) @:Doc("Raised threshold strip height (0 for no raised threshold)")
  public final thresholdHeight:Length = 0mm;
  @:Choice("hinged,sliding,double") @:Doc("Door leaf operation")
  public final operation:String = "hinged";
  @:Choice("left,right") @:Doc("Hinge jamb side looking from exterior")
  public final hingeSide:String = "left";
  @:Choice("inward,outward") @:Doc("Door leaf swing direction")
  public final swing:String = "inward";
  @:Choice("timber,white,black,aluminium") @:Doc("Door frame and leaf finish")
  public final finish:String = "timber";
}

/** Pure-data ADR-006 architectural door parameterized by authored type inputs
    and host wall context (`wallDepth`, optional `wallOpeningWidth`/`wallOpeningHeight`/`wallFace`).
    Has zero MachineKit and zero native CadKit dependencies. */
class DoorBlueprint {
  public static final ID = "archkit.door";
  public static final LABEL = "Architectural Door";
  public static final VERSION = "1.0";
  public static inline final MIN_CLEAR_WIDTH = 600.0;
  public static inline final ACCESSIBLE_CLEAR_WIDTH = 770.0;

  public static function descriptor():ComponentDescriptor {
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<DoorBlueprintParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid DoorBlueprintParams: $error');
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
    final operation = readText(inputs, "operation") ?? "hinged";
    final framePosition = readText(inputs, "framePosition") ?? "centre";
    final controls = new Map<String, FieldControl>();

    final widthBounds = switch operation {
      case "double": {min: 1200.0, max: 2600.0, def: 1600.0};
      case "sliding": {min: 800.0, max: 2400.0, def: 1200.0};
      default: {min: 600.0, max: 1300.0, def: 900.0};
    };

    controls.set("width",
      new FieldControl(new ParameterHints([], widthBounds.min, widthBounds.max), true, true,
      Number(widthBounds.def, "length")));
    final customPos = framePosition == "custom";
    controls.set("setback",
      new FieldControl(new ParameterHints([], 0.0, 350.0), customPos, customPos, Number(0.0, "length")));
    final hingedSingle = operation == "hinged";
    controls.set("hingeSide",
      new FieldControl(new ParameterHints(["left", "right"]), hingedSingle, hingedSingle, Text("left")));
    final swings = operation != "sliding";
    controls.set("swing",
      new FieldControl(new ParameterHints(["inward", "outward"]), swings, swings, Text("inward")));

    final findings:Array<ComponentDiagnostic> = [];
    if (decodeParams(inputs) is Ok(params)) {
      final opening = toOpening(params);
      final wallDepth = readLength(host, "wallDepth");
      collectFindings(params, opening, wallDepth, host, findings);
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

    final widthMm = params.width.toMm();
    final heightMm = params.height.toMm();
    final frameDepthMm = params.frameDepth.toMm();
    final setbackMm = params.setback.toMm();
    final leafThicknessMm = params.leafThickness.toMm();
    final thresholdHeightMm = params.thresholdHeight.toMm();

    final effectiveFrameDepth = opening.depthIn(wallDepth);
    final exteriorReveal = opening.exteriorReveal(wallDepth);
    final interiorReveal = wallDepth - exteriorReveal - effectiveFrameDepth;
    final frameStart = opening.frameStart(wallDepth);
    final frameDepthGeom = Math.max(1.0, effectiveFrameDepth);
    final nominalFrameWidth = opening.frame();
    final safeFrameWidth = Math.max(1.0, Math.min(nominalFrameWidth, Math.min(widthMm, heightMm) * 0.45));
    final footZ = Math.max(0.0, thresholdHeightMm);
    final clearWidth = Math.max(1.0, widthMm - 2.0 * safeFrameWidth);
    final jambHeight = Math.max(1.0, heightMm - footZ);
    final leafHeight = Math.max(1.0, heightMm - safeFrameWidth - footZ);
    final panelDepth = Math.max(1.0, opening.panelDepth(frameDepthGeom));

    final features:Array<BlueprintFeature> = [];
    features.push(boxFeature("jamb_left", safeFrameWidth, frameDepthGeom, jambHeight, 0.0, frameStart, footZ));
    features.push(boxFeature("jamb_right", safeFrameWidth, frameDepthGeom, jambHeight, widthMm - safeFrameWidth,
      frameStart, footZ));
    features.push(boxFeature("head", clearWidth, frameDepthGeom, safeFrameWidth, safeFrameWidth, frameStart,
      heightMm - safeFrameWidth));

    if (thresholdHeightMm > 0.0) {
      features.push(boxFeature("threshold", widthMm, wallDepth, thresholdHeightMm, 0.0, 0.0, 0.0));
    }

    if (params.operation == "double") {
      final halfClear = clearWidth / 2.0;
      final leafY = frameStart + (frameDepthGeom - panelDepth) / 2.0;
      features.push(boxFeature("leaf_1", halfClear, panelDepth, leafHeight, safeFrameWidth, leafY, footZ));
      features.push(boxFeature("leaf_2", halfClear, panelDepth, leafHeight, safeFrameWidth + halfClear, leafY, footZ));
    } else if (params.operation == "sliding") {
      final halfClear = clearWidth / 2.0;
      final track0Y = frameStart + frameDepthGeom * 0.25 - panelDepth / 2.0;
      final track1Y = frameStart + frameDepthGeom * 0.75 - panelDepth / 2.0;
      features.push(boxFeature("leaf_1", halfClear, panelDepth, leafHeight, safeFrameWidth, track0Y, footZ));
      features.push(boxFeature("leaf_2", halfClear, panelDepth, leafHeight, safeFrameWidth + halfClear, track1Y,
        footZ));
    } else {
      final leafY = frameStart + (frameDepthGeom - panelDepth) / 2.0;
      features.push(boxFeature("leaf", clearWidth, panelDepth, leafHeight, safeFrameWidth, leafY, footZ));
    }

    final wallFace = readText(host, "wallFace");
    final openingMeta:Map<String, Value> = [
      "width" => Number(widthMm, "length"),
      "height" => Number(heightMm, "length"),
      "sill" => Number(0.0, "length"),
      "wallDepth" => Number(wallDepth, "length"),
      "cutWidth" => Number(widthMm, "length"),
      "cutHeight" => Number(heightMm, "length"),
      "cutDepth" => Number(wallDepth + 2.0, "length"),
      "cutBelow" => Number(0.0, "length"),
      "lintelHeight" => Number(0.0, "length")
    ];
    if (wallFace != null) openingMeta.set("wallFace", Text(wallFace));

    final ports = [
      BlueprintPort.datum("opening", "archkit.wall-opening",
        BlueprintPose.translate(widthMm / 2.0, wallDepth / 2.0, heightMm / 2.0), openingMeta),
      BlueprintPort.datum("threshold", "archkit.threshold-seat",
        BlueprintPose.translate(widthMm / 2.0, wallDepth / 2.0, 0.0), [
          "thresholdHeight" => Number(thresholdHeightMm, "length"),
          "clearWidth" => Number(clearWidth, "length"),
          "clearHeight" => Number(leafHeight, "length"),
          "wallDepth" => Number(wallDepth, "length")
        ]),
      BlueprintPort.topology("exterior_face", "archkit.exterior-face", "jamb_left", Face, "front", [
        "exteriorReveal" => Number(exteriorReveal, "length")
      ])
    ];

    final scheduleFacet = new BlueprintFacet("archkit.opening-schedule", [
      "kind" => Text("door"),
      "width" => Number(widthMm, "length"),
      "height" => Number(heightMm, "length"),
      "clearWidth" => Number(clearWidth, "length"),
      "clearHeight" => Number(leafHeight, "length"),
      "area" => Number(widthMm * 0.001 * heightMm * 0.001, "area"),
      "operation" => Text(params.operation),
      "hingeSide" => Text(params.hingeSide),
      "swing" => Text(params.swing),
      "frameWidth" => Number(nominalFrameWidth, "length"),
      "frameDepth" => Number(frameDepthMm, "length"),
      "framePosition" => Text(params.framePosition),
      "setback" => Number(setbackMm, "length"),
      "finish" => Text(params.finish),
      "leafThickness" => Number(leafThicknessMm, "length"),
      "effectiveLeafThickness" => Number(panelDepth, "length"),
      "thresholdHeight" => Number(thresholdHeightMm, "length"),
      "leafCount" => Number(opening.paneCount(), "")
    ]);

    final wallFitFields:Map<String, Value> = [
      "wallDepth" => Number(wallDepth, "length"),
      "frameDepth" => Number(effectiveFrameDepth, "length"),
      "exteriorReveal" => Number(exteriorReveal, "length"),
      "interiorReveal" => Number(interiorReveal, "length"),
      "thresholdHeight" => Number(thresholdHeightMm, "length"),
      "layoutKey" => Text(opening.layoutKey(wallDepth)),
      "fitsWall" => Boolean(opening.detailProblem(wallDepth) == null)
    ];
    if (wallFace != null) wallFitFields.set("wallFace", Text(wallFace));
    final wallFitFacet = new BlueprintFacet("archkit.wall-fit", wallFitFields);

    final materialFacet = new BlueprintFacet("materialkit.material", [
      "id" => Text(materialId(params.finish)),
      "finish" => Text(params.finish),
      "role" => Text("door")
    ]);

    final thermalFacet = new BlueprintFacet("archkit.thermal", [
      "uValue" => Number(thermalUValue(params.finish, params.operation, panelDepth), ""),
      "coreType" => Text(thermalCoreType(params.finish)),
      "leafThickness" => Number(panelDepth, "length"),
      "thresholdHeight" => Number(thresholdHeightMm, "length")
    ]);

    final ifcFacet = new BlueprintFacet("archkit.ifc", [
      "entity" => Text("IfcDoor"),
      "predefinedType" => Text("DOOR"),
      "operationType" => Text(ifcOperationType(params.operation, params.hingeSide)),
      "operation" => Text(params.operation),
      "overallWidth" => Number(widthMm, "length"),
      "overallHeight" => Number(heightMm, "length"),
      "clearWidth" => Number(clearWidth, "length"),
      "clearHeight" => Number(leafHeight, "length")
    ]);

    final supplyFacet = new BlueprintFacet("archkit.supply", [
      "category" => Text("door"),
      "nominalSize" => Text('${Math.round(widthMm)}x${Math.round(heightMm)}'),
      "width" => Number(widthMm, "length"),
      "height" => Number(heightMm, "length"),
      "finish" => Text(params.finish),
      "operation" => Text(params.operation),
      "leafCount" => Number(opening.paneCount(), ""),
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

  static function decodeParams(inputs:Map<String, Value>):Result<DoorBlueprintParams, String> {
    return StructDescriptor.fromValueMap<DoorBlueprintParams>(inputs);
  }

  static function toOpening(params:DoorBlueprintParams):Opening {
    final op = params.operation == "hinged" ? "single" : params.operation;
    final hinge = params.hingeSide == "right" ? "end" : "start";
    final inside = params.swing == "outward" ? -1 : 1;
    final thresholdMm = params.thresholdHeight.toMm();
    final trim = thresholdMm > 0.0
      ? new DoorTrim(threshold: "raised", thickness: Math.round(thresholdMm)) : null;
    return new Opening("door", LABEL, "door", 0, Math.round(params.width.toMm()), Math.round(params.height.toMm()), 0,
      Math.round(params.frameWidth.toMm()), 0, 0, op, frameFinish: params.finish, hinge:, inside:,
      frameDepth: Math.round(params.frameDepth.toMm()), framePosition: params.framePosition,
      setback: Math.round(params.setback.toMm()), trim:, panelThickness: Math.round(params.leafThickness.toMm()));
  }

  static function collectFindings(params:DoorBlueprintParams, opening:Opening, wallDepth:Null<Float>,
      host:Map<String, Value>, out:Array<ComponentDiagnostic>):Void {
    final widthMm = params.width.toMm();
    final heightMm = params.height.toMm();
    final leafThicknessMm = params.leafThickness.toMm();
    final specProblem = opening.specificationProblem();
    if (specProblem != null) {
      out.push(new ComponentDiagnostic("door.specification", "door", specProblem, Error));
    }

    final clearWidth = opening.clearWidth();
    if (specProblem == null) {
      if (clearWidth < MIN_CLEAR_WIDTH) {
        out.push(new ComponentDiagnostic("door.clear-width", "width",
          'Door clear passage width (${clearWidth}mm) is below ${MIN_CLEAR_WIDTH}mm minimum', Error));
      } else if (clearWidth < ACCESSIBLE_CLEAR_WIDTH) {
        out.push(new ComponentDiagnostic("door.accessible-width", "width",
          'Door clear passage width (${clearWidth}mm) is below ${ACCESSIBLE_CLEAR_WIDTH}mm accessible passage width',
          Warning));
      }
    }

    if (wallDepth != null && Math.isFinite(wallDepth) && wallDepth > 0.0) {
      final effectiveDepth = opening.depthIn(wallDepth);
      if (effectiveDepth > wallDepth) {
        out.push(new ComponentDiagnostic("door.frame-depth", "frameDepth",
          'Door frame depth (${effectiveDepth}mm) exceeds host wall depth (${wallDepth}mm)', Error));
      } else if (specProblem == null) {
        final detailProblem = opening.detailProblem(wallDepth);
        if (detailProblem != null) {
          final targetField = leafThicknessMm > 0.0 && detailProblem.contains("Panel")
            ? "leafThickness" : "setback";
          out.push(new ComponentDiagnostic("door.wall-fit", targetField, detailProblem, Error));
        }
      }
    }

    final hostWidth = readLength(host, "wallOpeningWidth");
    if (hostWidth != null && widthMm > hostWidth) {
      out.push(new ComponentDiagnostic("door.host-width", "width",
        'Door width (${widthMm}mm) exceeds wall opening width (${hostWidth}mm)', Error));
    }

    final hostHeight = readLength(host, "wallOpeningHeight");
    if (hostHeight != null && heightMm > hostHeight) {
      out.push(new ComponentDiagnostic("door.host-height", "height",
        'Door height (${heightMm}mm) exceeds wall opening height (${hostHeight}mm)', Error));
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

  static function materialId(finish:String):String return switch finish {
    case "timber": "plywood-birch";
    case "aluminium": "aluminium";
    case "white": "abs-white";
    case "black": "abs-black";
    default: "plywood-birch";
  };

  static function thermalCoreType(finish:String):String return switch finish {
    case "aluminium": "thermal-break-aluminium";
    case "white", "black": "insulated-composite";
    default: "solid-timber";
  };

  static function thermalUValue(finish:String, operation:String, leafThickness:Float):Float {
    final base = switch finish {
      case "timber": 1.4;
      case "white", "black": 1.3;
      case "aluminium": 1.7;
      default: 1.5;
    };
    final opDelta = switch operation {
      case "sliding": 0.2;
      case "double": 0.1;
      default: 0.0;
    };
    final thicknessAdjust = leafThickness >= 50.0 ? -0.1 : 0.0;
    return base + opDelta + thicknessAdjust;
  }

  static function ifcOperationType(operation:String, hingeSide:String):String return switch operation {
    case "double": "DOUBLE_DOOR_SINGLE_SWING";
    case "sliding": hingeSide == "right" ? "SLIDING_TO_RIGHT" : "SLIDING_TO_LEFT";
    default: hingeSide == "right" ? "SINGLE_SWING_RIGHT" : "SINGLE_SWING_LEFT";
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
