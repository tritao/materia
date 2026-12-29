package materia.machine.mechanisms;

import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.StructDescriptor;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.mechanisms.MechanismHelpers.Vec3;
import std.expression.Value;
import std.units.Length;
import std.units.Mass;
import std.units.Volume;

/** Single-source parameter struct for the modular machine safety enclosure blueprint. */
struct EnclosureParams {
  @:Range(min: 600mm, max: 4000mm) @:Doc(text: "Outer enclosure width")
  public final widthMm:Length = 1400mm;
  @:Range(min: 600mm, max: 3500mm) @:Doc(text: "Outer enclosure depth")
  public final depthMm:Length = 1200mm;
  @:Range(min: 800mm, max: 3000mm) @:Doc(text: "Outer enclosure height")
  public final heightMm:Length = 1900mm;
  @:Doc(text: "Include front safety-interlocked access door")
  public final hasInterlockDoor:Bool = true;
  @:Doc(text: "Include roof fume extraction duct collar")
  public final hasFumePort:Bool = true;
  @:Choice(values: "3030,4040") @:Doc(text: "Extrusion frame profile series")
  public final series:String = "4040";
}

/**
 * Pure-data ADR-006 modular safety enclosure blueprint (`machinekit:enclosure`).
 *
 * Builds strictly non-overlapping corner posts, top/bottom perimeter headers, and perimeter guard
 * panels while keeping the interior volume completely open so enclosed machines have zero overlap.
 */
class EnclosureBlueprint {
  public static inline final ID = "machinekit:enclosure";
  public static inline final LABEL = "Machine Safety Enclosure";
  public static inline final DEFAULT_VERSION = "1";

  static final PANEL_THICKNESS:Length = Length.mm(6.0);
  static final FUME_DUCT_DIAMETER:Length = Length.mm(125.0);
  static final FUME_COLLAR_HEIGHT:Length = Length.mm(60.0);

  public static function seriesChoices():Array<String> return ["3030", "4040"];

  public static function profileSize(series:String):Length
    return series == "3030" ? Length.mm(30.0) : Length.mm(40.0);

  /** Clear interior volume inside the frame posts and top/bottom rails. */
  public static function interiorVolume(width:Length, depth:Length, height:Length, series:String):Volume {
    final p = profileSize(series);
    final clearW = width - p * 2.0;
    final clearD = depth - p * 2.0;
    final clearH = height - p * 2.0;
    return (clearW * clearD) * clearH;
  }

  /** Estimated enclosure assembly mass from linear extrusion length and polycarbonate panel area. */
  public static function estimatedMass(width:Length, depth:Length, height:Length, series:String,
      hasDoor:Bool):Mass {
    final extrusionKgPerM = series == "3030" ? 0.95 : 1.75;
    final totalExtrusionM = (height.toM() * 4.0) + (width.toM() * 4.0) + (depth.toM() * 4.0);
    final sideAreaM2 = depth.toM() * height.toM() * 2.0;
    final backAreaM2 = width.toM() * height.toM();
    final roofAreaM2 = width.toM() * depth.toM();
    final doorAreaM2 = hasDoor ? backAreaM2 : 0.0;
    final panelKg = (sideAreaM2 + backAreaM2 + roofAreaM2 + doorAreaM2) * 7.2;
    return Mass.kg(MechanismHelpers.round3(totalExtrusionM * extrusionKgPerM + panelKg));
  }

  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<EnclosureParams>()) {
      case Ok(specs): specs;
      case Err(error): throw Exception('Invalid EnclosureParams: $error');
    };
    return ComponentDescriptor({id: ID, label: LABEL, version: ver, sourceKind: Code}, inputs, [],
      (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final widthMm = MechanismHelpers.readNumber(inputs, "widthMm", 1400.0);
    final depthMm = MechanismHelpers.readNumber(inputs, "depthMm", 1200.0);
    final heightMm = MechanismHelpers.readNumber(inputs, "heightMm", 1900.0);
    final series = MechanismHelpers.readText(inputs, "series", "4040");

    final maxDim = Math.max(widthMm, Math.max(depthMm, heightMm));
    final allowed = maxDim > 2400.0 ? ["4040"] : seriesChoices();

    final controls:Map<String, FieldControl> = [
      "series" => FieldControl(ParameterHints(allowed, null, null, false), true, true, Text("4040"))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (!seriesChoices().contains(series)) {
      findings.push(ComponentDiagnostic("enclosure.series.unknown", "series",
        'Unknown extrusion series "$series"', Error));
    } else if (series == "3030" && maxDim > 1800.0) {
      findings.push(ComponentDiagnostic("enclosure.series.light-frame", "series",
        '3030 extrusion on ${Math.round(maxDim)} mm span may flex; consider 4040 series', Warning));
    }
    return InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final params = try StructDescriptor.fromValueMap<EnclosureParams>(inputs)
      .mapErr(e -> 'Invalid enclosure parameters: $e');
    if (!seriesChoices().contains(params.series)) {
      return Err('Unknown extrusion series "${params.series}"');
    }

    final w = MechanismHelpers.round3(params.widthMm.toMm());
    final d = MechanismHelpers.round3(params.depthMm.toMm());
    final h = MechanismHelpers.round3(params.heightMm.toMm());
    final p = profileSize(params.series).toMm();
    final pt = PANEL_THICKNESS.toMm();
    final innerW = w - 2.0 * p;
    final innerD = d - 2.0 * p;
    final innerH = h - 2.0 * p;
    final postX = w * 0.5 - p * 0.5;
    final postY = d * 0.5 - p * 0.5;

    final features:Array<BlueprintFeature> = [
      // 4 full-height corner posts
      MechanismHelpers.boxFeature("post_fl", p, p, h, -postX, -postY, 0.0),
      MechanismHelpers.boxFeature("post_fr", p, p, h, postX, -postY, 0.0),
      MechanismHelpers.boxFeature("post_bl", p, p, h, -postX, postY, 0.0),
      MechanismHelpers.boxFeature("post_br", p, p, h, postX, postY, 0.0),
      // 4 X-axis perimeter rails strictly between corner posts
      MechanismHelpers.boxFeature("rail_bottom_front", innerW, p, p, 0.0, -postY, 0.0),
      MechanismHelpers.boxFeature("rail_bottom_back", innerW, p, p, 0.0, postY, 0.0),
      MechanismHelpers.boxFeature("rail_top_front", innerW, p, p, 0.0, -postY, h - p),
      MechanismHelpers.boxFeature("rail_top_back", innerW, p, p, 0.0, postY, h - p),
      // 4 Y-axis perimeter rails strictly between corner posts
      MechanismHelpers.boxFeature("rail_bottom_left", p, innerD, p, -postX, 0.0, 0.0),
      MechanismHelpers.boxFeature("rail_bottom_right", p, innerD, p, postX, 0.0, 0.0),
      MechanismHelpers.boxFeature("rail_top_left", p, innerD, p, -postX, 0.0, h - p),
      MechanismHelpers.boxFeature("rail_top_right", p, innerD, p, postX, 0.0, h - p),
      // Guard wall panels & roof seated flush inside outer perimeter (interior remains 100% open)
      MechanismHelpers.boxFeature("panel_back", innerW, pt, innerH, 0.0, d * 0.5 - pt * 0.5, p),
      MechanismHelpers.boxFeature("panel_left", pt, innerD, innerH, -(w * 0.5 - pt * 0.5), 0.0, p),
      MechanismHelpers.boxFeature("panel_right", pt, innerD, innerH, w * 0.5 - pt * 0.5, 0.0, p),
      MechanismHelpers.boxFeature("panel_roof", innerW, innerD, pt, 0.0, 0.0, h - pt)
    ];

    if (params.hasInterlockDoor) {
      features.push(MechanismHelpers.boxFeature("door_panel", innerW, pt, innerH, 0.0, -(d * 0.5 - pt * 0.5), p));
    }
    if (params.hasFumePort) {
      features.push(MechanismHelpers.cylinderFeature("fume_collar", FUME_DUCT_DIAMETER.toMm(),
        FUME_COLLAR_HEIGHT.toMm(), Vec3(0.0, 0.0, h), Vec3(0.0, 0.0, 1.0)));
    }

    final widthQty = Length.mm(w);
    final depthQty = Length.mm(d);
    final heightQty = Length.mm(h);
    final vol = interiorVolume(widthQty, depthQty, heightQty, params.series);
    final mass = estimatedMass(widthQty, depthQty, heightQty, params.series, params.hasInterlockDoor);
    final exhaustZ = params.hasFumePort ? h + FUME_COLLAR_HEIGHT.toMm() : h;

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("floor_mount", "machinekit.mount", BlueprintPose.identity(), [
        "widthMm" => Number(w, Length.DIMENSION),
        "depthMm" => Number(d, Length.DIMENSION)
      ]),
      BlueprintPort.datum("interior_floor", "machinekit.interior-mount", BlueprintPose.identity(), [
        "clearWidthMm" => Number(MechanismHelpers.round3(innerW), Length.DIMENSION),
        "clearDepthMm" => Number(MechanismHelpers.round3(innerD), Length.DIMENSION),
        "clearHeightMm" => Number(MechanismHelpers.round3(innerH), Length.DIMENSION),
        "interiorVolumeLiters" => Number(MechanismHelpers.round3(vol.toLitres()), "")
      ]),
      BlueprintPort.datum("exhaust_port", "fluid.exhaust", BlueprintPose.translate(0.0, 0.0, exhaustZ), [
        "enabled" => Boolean(params.hasFumePort),
        "ductDiameterMm" => Number(FUME_DUCT_DIAMETER.toMm(), Length.DIMENSION)
      ]),
      BlueprintPort.datum("interlock_io", "electrical.safety-io",
        MechanismHelpers.poseFacingNegY(-postX, -d * 0.5, h * 0.55), [
          "hasInterlockDoor" => Boolean(params.hasInterlockDoor),
          "category" => Text("PLd-Cat3")
        ]),
      BlueprintPort.datum("power_in", "electrical.power",
        MechanismHelpers.poseFacingPosX(w * 0.5, postY, Math.min(300.0, h * 0.3)))
    ];

    final floorBoltFace = BoltedFaceFacet.clamped("floor_mount", BlueprintPose.identity(),
      BoltedFaceFacet.rectangularHoles(Length.mm(w - p), Length.mm(d - p)), Length.mm(11.0), Length.mm(12.0), {
        size: "M10",
        washer: true,
        portName: "floor_mount"
      });

    final sku = 'MK-ENC-${params.series}-${Math.round(w)}X${Math.round(d)}X${Math.round(h)}';
    final bomItems:Array<Value> = [
      MechanismHelpers.bomItem('MK-EXT-${params.series}-POST',
        '${params.series} Vertical Corner Post (${Math.round(h)}mm)', 4),
      MechanismHelpers.bomItem('MK-EXT-${params.series}-XRAIL',
        '${params.series} Horizontal X-Rail (${Math.round(innerW)}mm)', 4),
      MechanismHelpers.bomItem('MK-EXT-${params.series}-YRAIL',
        '${params.series} Horizontal Y-Rail (${Math.round(innerD)}mm)', 4),
      MechanismHelpers.bomItem('MK-PNL-PC6', '6mm Polycarbonate Guard Panel Set', params.hasInterlockDoor ? 5 : 4)
    ];
    if (params.hasInterlockDoor) {
      bomItems.push(MechanismHelpers.bomItem("MK-SAFE-INTLK", "Dual-Channel Magnetic Safety Door Interlock", 1));
    }
    if (params.hasFumePort) {
      bomItems.push(MechanismHelpers.bomItem("MK-EXH-125", "125mm Roof Fume Extraction Collar", 1));
    }

    final facets:Array<BlueprintFacet> = [
      floorBoltFace.toFacet(),
      BlueprintFacet("machinekit.enclosure-spec", [
        "series" => Text(params.series),
        "widthMm" => Number(w, Length.DIMENSION),
        "depthMm" => Number(d, Length.DIMENSION),
        "heightMm" => Number(h, Length.DIMENSION),
        "clearWidthMm" => Number(MechanismHelpers.round3(innerW), Length.DIMENSION),
        "clearDepthMm" => Number(MechanismHelpers.round3(innerD), Length.DIMENSION),
        "clearHeightMm" => Number(MechanismHelpers.round3(innerH), Length.DIMENSION),
        "interiorVolumeLiters" => Number(MechanismHelpers.round3(vol.toLitres()), ""),
        "hasInterlockDoor" => Boolean(params.hasInterlockDoor),
        "hasFumePort" => Boolean(params.hasFumePort)
      ]),
      BlueprintFacet("materialkit.material", [
        "id" => Text("aluminum-6063"),
        "panels" => Text("polycarbonate-clear")
      ])
    ].concat(MechanismHelpers.purchasingAndBomFacets(sku,
      'Machine Safety Enclosure ${params.series} (${Math.round(w)}x${Math.round(d)}x${Math.round(h)}mm)',
      "make-assembly", "MachineKit Enclosures", mass, bomItems));

    final findings = describe(inputs, _host).findings;
    return Ok(Blueprint(ID, version, Blueprint.featuresBody(features), ports, facets, findings));
  }
}
