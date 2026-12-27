package aec.web;

import std.document.ImportResolver;

/** One canonical embedded AEC building preset. */
struct AecBuildingPreset {
  public final id:String;
  public final name:String;
  public final category:String;
  public final summary:String;
  public final sourcePath:String;
  public final source:String;
}

/**
 * Compile-time embedded catalog of the 5 canonical Materia AEC buildings and their imported kits.
 * Zero disk I/O at runtime so host, wasm32, and wasm-gc behave identically.
 */
class AecBuildingCatalog {
  static final KIT_CASA_PATIO_LGS = Embed.text("../../../../archkit/examples/kits/casa-patio-lgs.hxon");
  static final KIT_CASA_PATIO_T2_PLAN = Embed.text("../../../../framingkit/examples/kits/casa-patio-t2-plan.hxon");

  static final SRC_HOUSING_T1 = Embed.text("../../../../framingkit/examples/housing-t1.hxon");
  static final SRC_HOUSING_T2 = Embed.text("../../../../framingkit/examples/housing-t2.hxon");
  static final SRC_HOUSING_T3 = Embed.text("../../../../framingkit/examples/housing-t3.hxon");
  static final SRC_HOUSING_TWO_STOREY_HIP = Embed.text("../../../../framingkit/examples/housing-two-storey-hip.hxon");
  static final SRC_WAREHOUSE_500 = Embed.text("../../../../deliverykit/examples/warehouse-500.hxon");

  static final PRESETS:Array<AecBuildingPreset> = [
    new AecBuildingPreset("housing-t1",
      "Casa Pátio T1",
      "Residential LGS",
      "7.2 × 8.4 m · 1 storey · Warren gable · T1",
      "aec/framingkit/examples/housing-t1.hxon",
      SRC_HOUSING_T1),
    new AecBuildingPreset("housing-t2",
      "Casa Pátio T2",
      "Residential LGS",
      "10.8 × 8.4 m · 1 storey · Warren gable · T2",
      "aec/framingkit/examples/housing-t2.hxon",
      SRC_HOUSING_T2),
    new AecBuildingPreset("housing-t3",
      "Casa Pátio T3",
      "Residential LGS",
      "12.3 × 8.4 m · 1 storey · Warren gable · T3",
      "aec/framingkit/examples/housing-t3.hxon",
      SRC_HOUSING_T3),
    new AecBuildingPreset("housing-two-storey-hip",
      "Casa Serra T3 — 2-Storey Hip",
      "Multi-Storey LGS",
      "10.2 × 9.3 m L-plan · 2 storeys · hip + dormer",
      "aec/framingkit/examples/housing-two-storey-hip.hxon",
      SRC_HOUSING_TWO_STOREY_HIP),
    new AecBuildingPreset("warehouse-500",
      "Warehouse 500",
      "Industrial Steel",
      "25 × 20 m · 500 m² · 6 m clear height · 3-phase MEP",
      "aec/deliverykit/examples/warehouse-500.hxon",
      SRC_WAREHOUSE_500)
  ];

  static final EMBEDDED_IMPORTS:Map<String, String> = [
    "aec/archkit/examples/kits/casa-patio-lgs.hxon" => KIT_CASA_PATIO_LGS,
    "../../archkit/examples/kits/casa-patio-lgs.hxon" => KIT_CASA_PATIO_LGS,
    "kits/casa-patio-lgs.hxon" => KIT_CASA_PATIO_LGS,
    "aec/framingkit/examples/kits/casa-patio-t2-plan.hxon" => KIT_CASA_PATIO_T2_PLAN,
    "kits/casa-patio-t2-plan.hxon" => KIT_CASA_PATIO_T2_PLAN
  ];

  public static function all():Array<AecBuildingPreset> return PRESETS;

  public static function find(id:String):Null<AecBuildingPreset> {
    for (p in PRESETS) {
      if (p.id == id) return p;
    }
    return null;
  }

  /** In-memory import resolver for embedded kits (zero filesystem access). */
  public static function importResolver():ImportResolver {
    return (path:String) -> {
      final normalized = path.replace("\\", "/");
      final direct = EMBEDDED_IMPORTS.get(normalized);
      if (direct != null) return Ok(direct);
      if (normalized.endsWith("/casa-patio-lgs.hxon") || normalized == "casa-patio-lgs.hxon") {
        return Ok(KIT_CASA_PATIO_LGS);
      }
      if (normalized.endsWith("/casa-patio-t2-plan.hxon") || normalized == "casa-patio-t2-plan.hxon") {
        return Ok(KIT_CASA_PATIO_T2_PLAN);
      }
      return Err('Embedded kit not found: "$path"');
    };
  }
}
