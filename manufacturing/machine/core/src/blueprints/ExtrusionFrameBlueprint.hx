package materia.machine.blueprints;

import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.StructDescriptor;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.BoltedFaceFacet.BoltHole2D;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.units.Area;
import std.units.Length;
import std.units.Mass;

/** Single-source parameter struct for the reusable T-slot aluminum extrusion frame blueprint. */
struct ExtrusionFrameParams {
  @:Range(min: 200mm, max: 3000mm) @:Doc(text: "Outer frame width along X")
  public final width:Length = 800mm;
  @:Range(min: 200mm, max: 3000mm) @:Doc(text: "Outer frame depth along Y")
  public final depth:Length = 1000mm;
  @:Range(min: 150mm, max: 2000mm) @:Doc(text: "Overall frame height along Z from floor to top rail face")
  public final height:Length = 750mm;
  @:Catalog(enabled: true) @:Choice(values: "2020,3030,4040") @:Doc(text: "T-slot aluminum extrusion profile series")
  public final series:String = "4040";
  @:Doc(text: "Include four leveling feet beneath the corner posts")
  public final hasLevelingFeet:Bool = true;
  @:Doc(text: "Include a central X-span cross-brace at top rail level")
  public final hasCrossBrace:Bool = false;
}

/** Catalog row for a T-slot aluminum extrusion profile family. */
struct ExtrusionSeriesRow {
  public final series:String;
  public final profile:Length;
  public final slotWidth:Length;
  public final crossSection:Area;
  public final massPerMeter:Mass;
  public final footHeight:Length;
  public final footDiameter:Length;
  public final boltSize:String;
  public final holeClearance:Length;
}

/**
 * Reusable pure-data T-slot aluminum extrusion machine frame (`machinekit:extrusion-frame`).
 *
 * Emits non-overlapping `FeatureGraph` solid primitives (4 corner posts, 4 bottom perimeter rails,
 * 4 top perimeter rails, optional center cross-brace, optional leveling feet), exact outer-surface
 * `DatumFrame` ports, `BoltedFaceFacet` mounting surfaces, and `std.units` cut-length / mass specs.
 */
class ExtrusionFrameBlueprint {
  public static inline final ID = "machinekit:extrusion-frame";
  public static inline final LABEL = "Extrusion Frame";
  public static inline final DEFAULT_VERSION = "1";

  static final CROSS_BRACE_WIDTH_THRESHOLD:Length = Length.mm(1000.0);
  static final CROSS_BRACE_DEPTH_THRESHOLD:Length = Length.mm(1200.0);
  static final LIGHT_DUTY_SPAN_THRESHOLD:Length = Length.mm(1200.0);
  static final FOOT_UNIT_MASS:Mass = Mass.kg(0.15);

  static final SERIES:ReadonlyArray<ExtrusionSeriesRow> = [
    ExtrusionSeriesRow("2020", Length.mm(20.0), Length.mm(6.0), Area.mm2(165.0), Mass.kg(0.45), Length.mm(25.0),
      Length.mm(26.0), "M5", Length.mm(5.5)),
    ExtrusionSeriesRow("3030", Length.mm(30.0), Length.mm(8.0), Area.mm2(350.0), Mass.kg(0.95), Length.mm(30.0),
      Length.mm(36.0), "M6", Length.mm(6.6)),
    ExtrusionSeriesRow("4040", Length.mm(40.0), Length.mm(8.0), Area.mm2(610.0), Mass.kg(1.65), Length.mm(35.0),
      Length.mm(44.0), "M8", Length.mm(9.0))
  ];

  public static function seriesRow(series:String):Null<ExtrusionSeriesRow> {
    for (row in SERIES) {
      if (row.series == series) return row;
    }
    return null;
  }

  public static function seriesChoices():Array<String> return [for (row in SERIES) row.series];

  /** Whether a center cross-brace is recommended for the given frame dimensions. */
  public static function recommendsCrossBrace(width:Length, depth:Length):Bool
    return width > CROSS_BRACE_WIDTH_THRESHOLD || depth > CROSS_BRACE_DEPTH_THRESHOLD;

  /** Total aluminum extrusion cut length across posts, perimeter rails, and optional cross-brace. */
  public static function totalExtrusionLength(width:Length, depth:Length, height:Length, row:ExtrusionSeriesRow,
      hasLevelingFeet:Bool, hasCrossBrace:Bool):Length {
    final footH = hasLevelingFeet ? row.footHeight : Length.zero();
    final postLen = height - footH;
    final xRailLen = width - row.profile * 2.0;
    final yRailLen = depth - row.profile * 2.0;
    final braceLen = hasCrossBrace ? xRailLen : Length.zero();
    return postLen * 4.0 + xRailLen * 4.0 + yRailLen * 4.0 + braceLen;
  }

  /** Estimated assembly mass including extrusions and optional leveling feet. */
  public static function estimatedMass(width:Length, depth:Length, height:Length, row:ExtrusionSeriesRow,
      hasLevelingFeet:Bool, hasCrossBrace:Bool):Mass {
    final cutLen = totalExtrusionLength(width, depth, height, row, hasLevelingFeet, hasCrossBrace);
    final meters = cutLen / Length.mm(1000.0);
    final feetMass = hasLevelingFeet ? FOOT_UNIT_MASS * 4.0 : Mass.zero();
    return row.massPerMeter * meters + feetMass;
  }

  /** Create a pure-data `ComponentDescriptor` for the extrusion frame. */
  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<ExtrusionFrameParams>()) {
      case Ok(specs): specs;
      case Err(error): throw Exception('Invalid ExtrusionFrameParams: $error');
    };
    return ComponentDescriptor({id: ID, label: LABEL, version: ver, sourceKind: Code}, inputs, [],
      (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final width = Length.mm(readNumber(inputs, "width", 800.0));
    final depth = Length.mm(readNumber(inputs, "depth", 1000.0));
    final height = Length.mm(readNumber(inputs, "height", 750.0));
    final series = switch inputs.get("series") {
      case Text(s): s;
      default: "4040";
    };
    final hasLevelingFeet = switch inputs.get("hasLevelingFeet") {
      case Boolean(b): b;
      default: true;
    };
    final hasCrossBrace = switch inputs.get("hasCrossBrace") {
      case Boolean(b): b;
      default: false;
    };

    final row = seriesRow(series);
    final needBrace = recommendsCrossBrace(width, depth);
    final minHeight = row == null ? 150.0 : Math.max(150.0,
      ((hasLevelingFeet ? row.footHeight : Length.zero()) + row.profile * 2.0 + Length.mm(20.0)).toMm());

    final controls:Map<String, FieldControl> = [
      "width" => FieldControl(ParameterHints([], 200.0, 3000.0, false), true, true,
        Number(800.0, Length.DIMENSION)),
      "depth" => FieldControl(ParameterHints([], 200.0, 3000.0, false), true, true,
        Number(1000.0, Length.DIMENSION)),
      "height" => FieldControl(ParameterHints([], minHeight, 2000.0, false), true, true,
        Number(750.0, Length.DIMENSION)),
      "series" => FieldControl(ParameterHints(seriesChoices(), null, null, true), true, true, Text("4040")),
      "hasLevelingFeet" => FieldControl(ParameterHints(), true, true, Boolean(true)),
      "hasCrossBrace" => FieldControl(ParameterHints(), true, true, Boolean(needBrace))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (row == null) {
      findings.push(ComponentDiagnostic("extrusion-frame.series.unknown", "series",
        'Unknown extrusion series "$series"', Error));
    } else {
      final braceWarn = crossBraceFinding(width, depth, hasCrossBrace);
      if (braceWarn != null) findings.push(braceWarn);
      final lightWarn = lightDutyFinding(width, depth, height, row);
      if (lightWarn != null) findings.push(lightWarn);
    }
    return InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try StructDescriptor.fromValueMap<ExtrusionFrameParams>(inputs)
      .mapErr(e -> 'Invalid extrusion frame parameters: $e');

    final row = seriesRow(params.series);
    if (row == null) return Err('Unknown extrusion series "${params.series}"');

    final width = params.width;
    final depth = params.depth;
    final height = params.height;
    final widthMm = width.toMm();
    final depthMm = depth.toMm();
    final heightMm = height.toMm();
    final p = row.profile.toMm();
    final footH = params.hasLevelingFeet ? row.footHeight.toMm() : 0.0;
    final postH = heightMm - footH;
    final innerX = widthMm - 2.0 * p;
    final innerY = depthMm - 2.0 * p;

    if (innerX <= 0.0 || innerY <= 0.0) {
      return Err('Frame dimensions (${widthMm}x${depthMm} mm) are too small for ${row.series} profile');
    }
    if (postH < 2.0 * p + 10.0) {
      return Err('Frame height (${heightMm} mm) leaves insufficient clearance between top and bottom rails');
    }

    final halfW = widthMm * 0.5;
    final halfD = depthMm * 0.5;
    final postX = round3(halfW - p * 0.5);
    final postY = round3(halfD - p * 0.5);
    final topRailZ = round3(heightMm - p);

    final features:Array<BlueprintFeature> = [];

    // Optional leveling feet directly beneath the four corner posts: Z in [0, footH].
    if (params.hasLevelingFeet) {
      final footDia = row.footDiameter.toMm();
      features.push(cylinderZ("foot_fl", -postX, -postY, 0.0, footH, footDia));
      features.push(cylinderZ("foot_fr", postX, -postY, 0.0, footH, footDia));
      features.push(cylinderZ("foot_rl", -postX, postY, 0.0, footH, footDia));
      features.push(cylinderZ("foot_rr", postX, postY, 0.0, footH, footDia));
    }

    // Four vertical corner posts: Z in [footH, height].
    features.push(box("post_fl", p, p, postH, -postX, -postY, footH));
    features.push(box("post_fr", p, p, postH, postX, -postY, footH));
    features.push(box("post_rl", p, p, postH, -postX, postY, footH));
    features.push(box("post_rr", p, p, postH, postX, postY, footH));

    // Four bottom perimeter rails cleanly between the posts: Z in [footH, footH + p].
    features.push(box("bottom_rail_front", innerX, p, p, 0.0, -postY, footH));
    features.push(box("bottom_rail_rear", innerX, p, p, 0.0, postY, footH));
    features.push(box("bottom_rail_left", p, innerY, p, -postX, 0.0, footH));
    features.push(box("bottom_rail_right", p, innerY, p, postX, 0.0, footH));

    // Four top perimeter rails cleanly between the posts: Z in [height - p, height].
    features.push(box("top_rail_front", innerX, p, p, 0.0, -postY, topRailZ));
    features.push(box("top_rail_rear", innerX, p, p, 0.0, postY, topRailZ));
    features.push(box("top_rail_left", p, innerY, p, -postX, 0.0, topRailZ));
    features.push(box("top_rail_right", p, innerY, p, postX, 0.0, topRailZ));

    // Optional center cross-brace spanning between top_rail_left and top_rail_right at Y = 0.
    if (params.hasCrossBrace) {
      features.push(box("cross_brace", innerX, p, p, 0.0, 0.0, topRailZ));
    }

    // Exact outer-surface DatumFrame ports so mated parts touch with zero gap and zero overlap.
    final topRailLeftPose = BlueprintPose.translate(-postX, 0.0, round3(heightMm));
    final topRailRightPose = BlueprintPose.translate(postX, 0.0, round3(heightMm));
    final topCenterPose = BlueprintPose.translate(0.0, 0.0, round3(heightMm));
    final frontRailPose = BlueprintPose(0.0, round3(-halfD), round3(heightMm - p * 0.5), 1.0, 0.0, 0.0, 0.0,
      0.0, 1.0, 0.0, -1.0, 0.0);
    final rearRailPose = BlueprintPose(0.0, round3(halfD), round3(heightMm - p * 0.5), -1.0, 0.0, 0.0, 0.0,
      0.0, 1.0, 0.0, 1.0, 0.0);
    final baseCenterPose = BlueprintPose.identity();
    final cabinetInPose = BlueprintPose(0.0, round3(halfD), round3(footH + p * 0.5), -1.0, 0.0, 0.0, 0.0, 0.0,
      1.0, 0.0, 1.0, 0.0);
    final chillerOutPose = BlueprintPose(round3(halfW), 0.0, round3(footH + p * 0.5), 0.0, 1.0, 0.0, 0.0, 0.0,
      1.0, 1.0, 0.0, 0.0);

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("top_rail_left", "machinekit.rail-mount", topRailLeftPose, [
        "railLength" => Number(round3(depthMm), Length.DIMENSION),
        "profile" => Number(p, Length.DIMENSION),
        "slotWidth" => Number(row.slotWidth.toMm(), Length.DIMENSION)
      ]),
      BlueprintPort.datum("top_rail_right", "machinekit.rail-mount", topRailRightPose, [
        "railLength" => Number(round3(depthMm), Length.DIMENSION),
        "profile" => Number(p, Length.DIMENSION),
        "slotWidth" => Number(row.slotWidth.toMm(), Length.DIMENSION)
      ]),
      BlueprintPort.datum("top_center", "machinekit.mount", topCenterPose, [
        "width" => Number(round3(widthMm), Length.DIMENSION),
        "depth" => Number(round3(depthMm), Length.DIMENSION)
      ]),
      BlueprintPort.datum("front_rail", "machinekit.rail-mount", frontRailPose, [
        "railLength" => Number(round3(widthMm), Length.DIMENSION),
        "profile" => Number(p, Length.DIMENSION)
      ]),
      BlueprintPort.datum("rear_rail", "machinekit.rail-mount", rearRailPose, [
        "railLength" => Number(round3(widthMm), Length.DIMENSION),
        "profile" => Number(p, Length.DIMENSION)
      ]),
      BlueprintPort.datum("base_center", "machinekit.mount", baseCenterPose, [
        "width" => Number(round3(widthMm), Length.DIMENSION),
        "depth" => Number(round3(depthMm), Length.DIMENSION),
        "hasLevelingFeet" => Boolean(params.hasLevelingFeet)
      ]),
      BlueprintPort.datum("cabinet_in", "machinekit.electrical.cabinet", cabinetInPose, [
        "service" => Text("electrical.cabinet")
      ]),
      BlueprintPort.datum("chiller_out", "machinekit.fluid.coolant", chillerOutPose, [
        "service" => Text("fluid.coolant")
      ])
    ];

    final railHoleSpan = Length.mm(innerY * 0.75);
    final railHoles:Array<BoltHole2D> = [
      BoltHole2D(Length.zero(), -railHoleSpan / 2.0),
      BoltHole2D(Length.zero(), -railHoleSpan / 6.0),
      BoltHole2D(Length.zero(), railHoleSpan / 6.0),
      BoltHole2D(Length.zero(), railHoleSpan / 2.0)
    ];

    final leftBoltedFace = BoltedFaceFacet.tapped("top_rail_left", topRailLeftPose, railHoles, row.boltSize,
      Length.mm(10.0), row.profile, {material: Aluminium, portName: "top_rail_left"});
    final rightBoltedFace = BoltedFaceFacet.tapped("top_rail_right", topRailRightPose, railHoles, row.boltSize,
      Length.mm(10.0), row.profile, {material: Aluminium, portName: "top_rail_right"});

    final cutLen = totalExtrusionLength(width, depth, height, row, params.hasLevelingFeet, params.hasCrossBrace);
    final mass = estimatedMass(width, depth, height, row, params.hasLevelingFeet, params.hasCrossBrace);
    final memberCount = 12 + (params.hasCrossBrace ? 1 : 0);
    final sku = partNumber(params);

    final facets:Array<BlueprintFacet> = [
      leftBoltedFace.toFacet(),
      rightBoltedFace.toFacet(),
      BlueprintFacet("machinekit.frame-spec", [
        "series" => Text(row.series),
        "width" => Number(round3(widthMm), Length.DIMENSION),
        "depth" => Number(round3(depthMm), Length.DIMENSION),
        "height" => Number(round3(heightMm), Length.DIMENSION),
        "profileSize" => Number(p, Length.DIMENSION),
        "profileCrossSection" => Number(round3(row.crossSection.toMm2()), Area.DIMENSION),
        "totalExtrusionLength" => Number(round3(cutLen.toMm()), Length.DIMENSION),
        "estimatedMass" => Number(round3(mass.toKg()), Mass.DIMENSION),
        "hasLevelingFeet" => Boolean(params.hasLevelingFeet),
        "hasCrossBrace" => Boolean(params.hasCrossBrace),
        "memberCount" => Number(memberCount, "")
      ]),
      BlueprintFacet("machinekit.purchasing", [
        "policy" => Text("make-assembly"),
        "category" => Text("frame"),
        "manufacturer" => Text("MachineKit Structural"),
        "partNumber" => Text(sku),
        "sku" => Text(sku),
        "profileSeries" => Text(row.series),
        "totalCutLengthMm" => Number(round3(cutLen.toMm()), Length.DIMENSION),
        "levelingFeetCount" => Number(params.hasLevelingFeet ? 4.0 : 0.0, ""),
        "cornerBracketCount" => Number(params.hasCrossBrace ? 20.0 : 16.0, ""),
        "mass" => Number(round3(mass.toKg()), Mass.DIMENSION)
      ]),
      BlueprintFacet("materialkit.material", [
        "id" => Text("aluminum-6063-t5"),
        "frame" => Text("aluminum-6063-t5"),
        "finish" => Text("clear-anodized")
      ])
    ];

    final findings:Array<ComponentDiagnostic> = [];
    final braceWarn = crossBraceFinding(width, depth, params.hasCrossBrace);
    if (braceWarn != null) findings.push(braceWarn);
    final lightWarn = lightDutyFinding(width, depth, height, row);
    if (lightWarn != null) findings.push(lightWarn);

    return Ok(Blueprint(ID, version, Blueprint.featuresBody(features), ports, facets, findings));
  }

  static function crossBraceFinding(width:Length, depth:Length,
      hasCrossBrace:Bool):Null<ComponentDiagnostic> {
    if (hasCrossBrace || !recommendsCrossBrace(width, depth)) return null;
    return ComponentDiagnostic("extrusion-frame.cross-brace.recommended", "hasCrossBrace",
      'Center cross-brace recommended when width (${width.toMm()} mm) > 1000 mm or depth (${depth.toMm()} mm) > 1200 mm',
      Warning);
  }

  static function lightDutyFinding(width:Length, depth:Length, height:Length,
      row:ExtrusionSeriesRow):Null<ComponentDiagnostic> {
    if (row.series != "2020") return null;
    final maxDim = width.max(depth.max(height));
    if (maxDim <= LIGHT_DUTY_SPAN_THRESHOLD) return null;
    return ComponentDiagnostic("extrusion-frame.series.light-duty", "series",
      '2020 profile over ${maxDim.toMm()} mm span may deflect; consider "3030" or "4040"', Warning);
  }

  static function partNumber(params:ExtrusionFrameParams):String {
    final ft = params.hasLevelingFeet ? "FT" : "NF";
    final cb = params.hasCrossBrace ? "CB" : "NB";
    return 'MK-FRM-${params.series}-${Math.round(params.width.toMm())}X${Math.round(params.depth.toMm())}X${Math.round(params.height.toMm())}-$ft-$cb';
  }

  static function box(id:String, x:Float, y:Float, z:Float, ox:Float, oy:Float, oz:Float):BlueprintFeature {
    return BlueprintFeature(id, "box", [
      "x" => Number(round3(x), Length.DIMENSION),
      "y" => Number(round3(y), Length.DIMENSION),
      "z" => Number(round3(z), Length.DIMENSION),
      "ox" => Number(round3(ox), Length.DIMENSION),
      "oy" => Number(round3(oy), Length.DIMENSION),
      "oz" => Number(round3(oz), Length.DIMENSION)
    ]);
  }

  static function cylinderZ(id:String, ox:Float, oy:Float, fromZ:Float, toZ:Float,
      diameter:Float):BlueprintFeature {
    return BlueprintFeature(id, "cylinder", [
      "diameter" => Number(round3(diameter), Length.DIMENSION),
      "ox" => Number(round3(ox), Length.DIMENSION),
      "oy" => Number(round3(oy), Length.DIMENSION),
      "from" => Number(round3(fromZ), Length.DIMENSION),
      "to" => Number(round3(toZ), Length.DIMENSION)
    ]);
  }

  static function readNumber(inputs:Map<String, Value>, key:String, fallback:Float):Float {
    return switch inputs.get(key) {
      case Number(n, _): n;
      default: fallback;
    };
  }

  static function round3(value:Float):Float return value.roundTo(3);
}
