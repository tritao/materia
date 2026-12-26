package machinekit.mechanisms;

import componentkit.Blueprint;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.StructDescriptor;
import machinekit.facets.BoltedFaceFacet;
import machinekit.facets.WeldingFacet;
import std.expression.Value;
import std.json.Json;
import std.units.Area;
import std.units.Length;
import std.units.Mass;

/** Single-source parameter struct for the modular worktable / weld table / storage rack blueprint. */
struct WorktableParams {
  @:Choice(values: "slotted,weld,rack") @:Doc(text: "Table construction style")
  public final kind:String = "slotted";
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 500.0, max: 3000.0) @:Doc(text: "Table width along X")
  public final widthMm:Float = 1200.0;
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 400.0, max: 1800.0) @:Doc(text: "Table depth along Y")
  public final depthMm:Float = 800.0;
  @:Quantity(dimension: "length", unit: "mm") @:Range(min: 500.0, max: 2200.0) @:Doc(text: "Working surface height")
  public final heightMm:Float = 850.0;
  @:Range(min: 1.0, max: 6.0) @:Doc(text: "Number of lower shelves (used when kind is rack)")
  public final shelfCount:Int = 2;
}

/**
 * Pure-data ADR-006 worktable / weld table / rack blueprint (`machinekit:worktable`).
 *
 * Builds non-overlapping 4 legs, perimeter aprons, top workplate, and optional multi-tier rack
 * shelves, with `BoltedFaceFacet` on `top_surface` and `WeldingFacet.workReturn` when `kind == "weld"`.
 */
class WorktableBlueprint {
  public static inline final ID = "machinekit:worktable";
  public static inline final LABEL = "Industrial Worktable";
  public static inline final DEFAULT_VERSION = "1";

  public static function tableKinds():Array<String> return ["slotted", "weld", "rack"];

  public static function topArea(width:Length, depth:Length):Area return width * depth;

  public static function topThickness(kind:String):Length {
    return switch kind {
      case "weld": Length.mm(20.0);
      case "slotted": Length.mm(25.0);
      default: Length.mm(18.0);
    };
  }

  public static function estimatedMass(kind:String, width:Length, depth:Length, height:Length,
      shelfCount:Int):Mass {
    final areaM2 = topArea(width, depth).toM2();
    final topDensityKgPerM3 = kind == "slotted" ? 2700.0 : 7850.0;
    final topKg = areaM2 * topThickness(kind).toM() * topDensityKgPerM3;
    final frameM = height.toM() * 4.0 + width.toM() * 2.0 + depth.toM() * 2.0;
    final frameKg = frameM * (kind == "weld" ? 5.2 : 3.4);
    final shelfKg = kind == "rack" ? shelfCount * areaM2 * 14.0 : 0.0;
    return Mass.kg(MechanismHelpers.round3(topKg + frameKg + shelfKg));
  }

  public static function descriptor(?version:String):ComponentDescriptor {
    final ver = version ?? DEFAULT_VERSION;
    final inputs = switch StructDescriptor.inputsFrom(typeInfo<WorktableParams>()) {
      case Ok(specs): specs;
      case Err(error): throw new Exception('Invalid WorktableParams: $error');
    };
    return new ComponentDescriptor(ID, LABEL, ver, Code, inputs, [], (resolved, host) -> build(ver, resolved, host),
      (resolved, host) -> describe(resolved, host));
  }

  static function describe(inputs:Map<String, Value>, _host:Map<String, Value>):InterfaceState {
    final kind = MechanismHelpers.readText(inputs, "kind", "slotted");
    final heightMm = MechanismHelpers.readNumber(inputs, "heightMm", 850.0);
    final isRack = kind == "rack";

    final controls:Map<String, FieldControl> = [
      "kind" => new FieldControl(new ParameterHints(tableKinds(), null, null, false), true, true, Text("slotted")),
      "shelfCount" => new FieldControl(new ParameterHints([], 1.0, 6.0, false), isRack, isRack, Number(2.0, ""))
    ];

    final findings:Array<ComponentDiagnostic> = [];
    if (!tableKinds().contains(kind)) {
      findings.push(new ComponentDiagnostic("worktable.kind.unknown", "kind", 'Unknown worktable kind "$kind"',
        Error));
    }
    if (kind == "weld" && heightMm > 1100.0) {
      findings.push(new ComponentDiagnostic("worktable.weld.ergonomic-height", "heightMm",
        'Weld table height ${heightMm} mm exceeds typical 750-1050 mm ergonomic range', Warning));
    }
    return new InterfaceState(controls, findings);
  }

  static function build(version:String, inputs:Map<String, Value>,
      _host:Map<String, Value>):Result<Blueprint, String> {
    final json = try StructDescriptor.valuesToJson(inputs);
    final params = try Json.decode<WorktableParams>(json).mapErr(e -> 'Invalid worktable parameters: $e');
    if (!tableKinds().contains(params.kind)) {
      return Err('Unknown worktable kind "${params.kind}"');
    }

    final w = params.widthMm;
    final d = params.depthMm;
    final h = params.heightMm;
    final topT = topThickness(params.kind).toMm();
    final legSize = params.kind == "weld" ? 60.0 : 50.0;
    final legH = h - topT;
    final legX = w * 0.5 - legSize * 0.5;
    final legY = d * 0.5 - legSize * 0.5;
    final apronH = Math.min(60.0, legH * 0.15);
    final apronT = legSize * 0.6;
    final innerW = w - 2.0 * legSize;
    final innerD = d - 2.0 * legSize;

    final features:Array<BlueprintFeature> = [
      // 4 legs resting on z = 0 up to legH
      MechanismHelpers.boxFeature("leg_fl", legSize, legSize, legH, -legX, -legY, 0.0),
      MechanismHelpers.boxFeature("leg_fr", legSize, legSize, legH, legX, -legY, 0.0),
      MechanismHelpers.boxFeature("leg_bl", legSize, legSize, legH, -legX, legY, 0.0),
      MechanismHelpers.boxFeature("leg_br", legSize, legSize, legH, legX, legY, 0.0),
      // 4 perimeter aprons strictly between legs and below top plate
      MechanismHelpers.boxFeature("apron_front", innerW, apronT, apronH, 0.0, -legY, legH - apronH),
      MechanismHelpers.boxFeature("apron_back", innerW, apronT, apronH, 0.0, legY, legH - apronH),
      MechanismHelpers.boxFeature("apron_left", apronT, innerD, apronH, -legX, 0.0, legH - apronH),
      MechanismHelpers.boxFeature("apron_right", apronT, innerD, apronH, legX, 0.0, legH - apronH),
      // Top workplate resting cleanly on legs and aprons
      MechanismHelpers.boxFeature("top_plate", w, d, topT, 0.0, 0.0, legH)
    ];

    if (params.kind == "rack") {
      final shelfT = 16.0;
      final minZ = 100.0;
      final maxZ = legH - apronH - shelfT - 20.0;
      final spanZ = Math.max(maxZ - minZ, 0.0);
      for (i in 0...params.shelfCount) {
        final frac = params.shelfCount == 1 ? 0.5 : (i * 1.0) / ((params.shelfCount - 1) * 1.0);
        final shelfZ = minZ + spanZ * frac;
        features.push(MechanismHelpers.boxFeature('shelf_${i + 1}', innerW, innerD, shelfT, 0.0, 0.0, shelfZ));
      }
    }

    final widthQty = Length.mm(w);
    final depthQty = Length.mm(d);
    final heightQty = Length.mm(h);
    final area = topArea(widthQty, depthQty);
    final mass = estimatedMass(params.kind, widthQty, depthQty, heightQty, params.shelfCount);

    final topPose = BlueprintPose.translate(0.0, 0.0, MechanismHelpers.round3(h));
    final datumPose = BlueprintPose.translate(MechanismHelpers.round3(-(w * 0.5 - 50.0)),
      MechanismHelpers.round3(-(d * 0.5 - 50.0)), MechanismHelpers.round3(h));

    final ports:Array<BlueprintPort> = [
      BlueprintPort.datum("floor_mount", "machinekit.mount", BlueprintPose.identity(), [
        "widthMm" => Number(w, Length.DIMENSION),
        "depthMm" => Number(d, Length.DIMENSION)
      ]),
      BlueprintPort.datum("top_surface", "machinekit.work-surface", topPose, [
        "widthMm" => Number(w, Length.DIMENSION),
        "depthMm" => Number(d, Length.DIMENSION),
        "areaM2" => Number(MechanismHelpers.round3(area.toM2()), "")
      ]),
      BlueprintPort.datum("fixture_datum", "machinekit.fixture-datum", datumPose, [
        "kind" => Text(params.kind)
      ])
    ];

    if (params.kind == "weld") {
      ports.push(BlueprintPort.datum("work_return", "welding.work-return",
        MechanismHelpers.poseFacingPosX(w * 0.5, 0.0, legH + topT * 0.5), [
          "connector" => Text("Dinse-50"),
          "ratedCurrentA" => Number(500.0, "")
        ]));
    }

    final boltSize = params.kind == "weld" ? "M10" : (params.kind == "slotted" ? "M8" : "M6");
    final threadMat:ThreadMaterialKind = params.kind == "slotted" ? Aluminium : Steel;
    final topBoltedFace = BoltedFaceFacet.tapped("top_surface", topPose,
      BoltedFaceFacet.rectangularHoles(Length.mm(w - 160.0), Length.mm(d - 160.0)), boltSize, Length.mm(14.0),
      Length.mm(topT), false, threadMat, true, "top_surface");

    final kindCode = switch params.kind {
      case "weld": "WLD";
      case "rack": "RCK";
      default: "SLT";
    };
    final sku = 'MK-TBL-$kindCode-${Math.round(w)}X${Math.round(d)}X${Math.round(h)}';
    final bomItems:Array<Value> = [
      MechanismHelpers.bomItem('MK-TBL-LEG-${Math.round(legSize)}',
        '${Math.round(legSize)}x${Math.round(legSize)}mm Structural Table Leg (${Math.round(legH)}mm)', 4),
      MechanismHelpers.bomItem('MK-TBL-TOP-$kindCode',
        '${params.kind} Top Plate (${Math.round(w)}x${Math.round(d)}x${Math.round(topT)}mm)', 1)
    ];
    if (params.kind == "rack") {
      bomItems.push(MechanismHelpers.bomItem("MK-TBL-SHLF",
        'Rack Shelf Deck (${Math.round(innerW)}x${Math.round(innerD)}mm)', params.shelfCount));
    }
    if (params.kind == "weld") {
      bomItems.push(MechanismHelpers.bomItem("MK-WLD-GND-500", "500A Brass Welding Work-Return Ground Lug", 1));
    }

    final materialId = switch params.kind {
      case "weld": "steel-s355";
      case "slotted": "aluminum-6061";
      default: "steel-a36";
    };

    final facets:Array<BlueprintFacet> = [
      topBoltedFace.toFacet(),
      new BlueprintFacet("machinekit.worktable-spec", [
        "kind" => Text(params.kind),
        "widthMm" => Number(w, Length.DIMENSION),
        "depthMm" => Number(d, Length.DIMENSION),
        "heightMm" => Number(h, Length.DIMENSION),
        "topThicknessMm" => Number(topT, Length.DIMENSION),
        "topAreaM2" => Number(MechanismHelpers.round3(area.toM2()), ""),
        "shelfCount" => Number((params.kind == "rack" ? params.shelfCount : 0) * 1.0, "")
      ]),
      new BlueprintFacet("materialkit.material", [
        "id" => Text(materialId)
      ])
    ];
    if (params.kind == "weld") {
      facets.push(WeldingFacet.workReturn("work_return", "top_surface").toFacet());
    }
    for (f in MechanismHelpers.purchasingAndBomFacets(sku,
      'Industrial ${params.kind} Worktable (${Math.round(w)}x${Math.round(d)}x${Math.round(h)}mm)', "make-assembly",
      "MachineKit Workcell", mass, bomItems)) {
      facets.push(f);
    }

    final findings = describe(inputs, _host).findings;
    return Ok(new Blueprint(ID, version, FeatureGraph(features), ports, facets, findings));
  }
}
