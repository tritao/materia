package aec.web;

import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.document.ImportResolver;

/** One canonical embedded AEC building or multi-building site preset. */
struct AecBuildingPreset {
  public final id:String;
  public final name:String;
  public final category:String;
  public final summary:String;
  public final sourcePath:String;
  public final source:String;
  /** `"building"` or `"site"`. */
  public final kind:String;
}

/**
 * Compile-time embedded catalog of the 5 canonical Materia AEC buildings, the multi-building
 * mixed-use estate site (`plot-two-houses-warehouse.hxon`), and their imported kits.
 * Zero disk I/O at runtime so host, wasm32, and wasm-gc behave identically.
 */
class AecBuildingCatalog {
  static final KIT_CASA_PATIO_LGS = Embed.text("../../archkit/examples/kits/casa-patio-lgs.hxon");
  static final KIT_CASA_PATIO_T2_PLAN = Embed.text("../../framingkit/examples/kits/casa-patio-t2-plan.hxon");

  static final SRC_HOUSING_T1 = Embed.text("../../framingkit/examples/housing-t1.hxon");
  static final SRC_HOUSING_T2 = Embed.text("../../framingkit/examples/housing-t2.hxon");
  static final SRC_HOUSING_T3 = Embed.text("../../framingkit/examples/housing-t3.hxon");
  static final SRC_HOUSING_TWO_STOREY_HIP = Embed.text("../../framingkit/examples/housing-two-storey-hip.hxon");
  static final SRC_WAREHOUSE_500 = Embed.text("../../buildingkit/examples/warehouse-500.hxon");
  static final SRC_SITE_ESTATE = Embed.text("../../buildingkit/examples/plot-two-houses-warehouse.hxon");

  static final PRESETS:ReadonlyArray<AecBuildingPreset> = [
    AecBuildingPreset("housing-t1",
      "Casa Pátio T1",
      "Residential LGS",
      "7.2 × 8.4 m · 1 storey · Warren gable · T1",
      "aec/framingkit/examples/housing-t1.hxon",
      SRC_HOUSING_T1,
      "building"),
    AecBuildingPreset("housing-t2",
      "Casa Pátio T2",
      "Residential LGS",
      "10.8 × 8.4 m · 1 storey · Warren gable · T2",
      "aec/framingkit/examples/housing-t2.hxon",
      SRC_HOUSING_T2,
      "building"),
    AecBuildingPreset("housing-t3",
      "Casa Pátio T3",
      "Residential LGS",
      "12.3 × 8.4 m · 1 storey · Warren gable · T3",
      "aec/framingkit/examples/housing-t3.hxon",
      SRC_HOUSING_T3,
      "building"),
    AecBuildingPreset("housing-two-storey-hip",
      "Casa Serra T3 — 2-Storey Hip",
      "Multi-Storey LGS",
      "10.2 × 9.3 m L-plan · 2 storeys · hip + dormer",
      "aec/framingkit/examples/housing-two-storey-hip.hxon",
      SRC_HOUSING_TWO_STOREY_HIP,
      "building"),
    AecBuildingPreset("warehouse-500",
      "Warehouse 500",
      "Industrial Steel",
      "25 × 20 m · 500 m² · 6 m clear height · 3-phase MEP",
      "aec/buildingkit/examples/warehouse-500.hxon",
      SRC_WAREHOUSE_500,
      "building"),
    AecBuildingPreset("plot-two-houses-warehouse",
      "Estate: T1 + T2 + Warehouse",
      "Multi-Building Site",
      "70 × 50 m plot · 3 buildings · grading & truck access",
      "aec/buildingkit/examples/plot-two-houses-warehouse.hxon",
      SRC_SITE_ESTATE,
      "site")
  ];

  static final EMBEDDED_FILES:ReadonlyMap<String, String> = [
    "aec/archkit/examples/kits/casa-patio-lgs.hxon" => KIT_CASA_PATIO_LGS,
    "../../archkit/examples/kits/casa-patio-lgs.hxon" => KIT_CASA_PATIO_LGS,
    "kits/casa-patio-lgs.hxon" => KIT_CASA_PATIO_LGS,
    "aec/framingkit/examples/kits/casa-patio-t2-plan.hxon" => KIT_CASA_PATIO_T2_PLAN,
    "kits/casa-patio-t2-plan.hxon" => KIT_CASA_PATIO_T2_PLAN,
    "aec/framingkit/examples/housing-t1.hxon" => SRC_HOUSING_T1,
    "../../framingkit/examples/housing-t1.hxon" => SRC_HOUSING_T1,
    "aec/framingkit/examples/housing-t2.hxon" => SRC_HOUSING_T2,
    "../../framingkit/examples/housing-t2.hxon" => SRC_HOUSING_T2,
    "aec/framingkit/examples/housing-t3.hxon" => SRC_HOUSING_T3,
    "../../framingkit/examples/housing-t3.hxon" => SRC_HOUSING_T3,
    "aec/framingkit/examples/housing-two-storey-hip.hxon" => SRC_HOUSING_TWO_STOREY_HIP,
    "../../framingkit/examples/housing-two-storey-hip.hxon" => SRC_HOUSING_TWO_STOREY_HIP,
    "aec/buildingkit/examples/warehouse-500.hxon" => SRC_WAREHOUSE_500,
    "warehouse-500.hxon" => SRC_WAREHOUSE_500,
    "aec/buildingkit/examples/plot-two-houses-warehouse.hxon" => SRC_SITE_ESTATE
  ];

  public static function all():Array<AecBuildingPreset> return PRESETS.copy();

  public static function find(id:String):Null<AecBuildingPreset> {
    for (p in PRESETS) {
      if (p.id == id) return p;
    }
    return null;
  }

  /** In-memory file loader for embedded kits and canonical buildings (zero filesystem access). */
  public static function fileLoader():(String) -> Result<String, String> {
    return (path:String) -> {
      final normalized = path.replace("\\", "/");
      final direct = EMBEDDED_FILES.get(normalized);
      if (direct != null) return Ok(direct);
      if (normalized.endsWith("/casa-patio-lgs.hxon") || normalized == "casa-patio-lgs.hxon") {
        return Ok(KIT_CASA_PATIO_LGS);
      }
      if (normalized.endsWith("/casa-patio-t2-plan.hxon") || normalized == "casa-patio-t2-plan.hxon") {
        return Ok(KIT_CASA_PATIO_T2_PLAN);
      }
      if (normalized.endsWith("/housing-t1.hxon") || normalized == "housing-t1.hxon") return Ok(SRC_HOUSING_T1);
      if (normalized.endsWith("/housing-t2.hxon") || normalized == "housing-t2.hxon") return Ok(SRC_HOUSING_T2);
      if (normalized.endsWith("/housing-t3.hxon") || normalized == "housing-t3.hxon") return Ok(SRC_HOUSING_T3);
      if (normalized.endsWith("/housing-two-storey-hip.hxon") || normalized == "housing-two-storey-hip.hxon") {
        return Ok(SRC_HOUSING_TWO_STOREY_HIP);
      }
      if (normalized.endsWith("/warehouse-500.hxon") || normalized == "warehouse-500.hxon") {
        return Ok(SRC_WAREHOUSE_500);
      }
      return Err('Embedded file not found: "$path"');
    };
  }

  /** In-memory import resolver for embedded kits (zero filesystem access). */
  public static function importResolver():ImportResolver return fileLoader();
}
