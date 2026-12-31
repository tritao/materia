package materia.building;

import materia.arch.Plan;
import materia.bim.core.Building;
import materia.bim.core.PolygonRoom;
import materia.bim.core.Roof;
import materia.bim.core.WallLayer;
import materia.building.HousingCost.HousingPrices;
import materia.building.BuildingSteel.BuildingSteelTakeoff;
import materia.building.WallLiningBudget.WallLiningConfig;
import std.collections.ReadonlyArray;
import std.text.Numbers;
import std.text.StringBuilder;
import std.time.DateTime;
import materia.supply.SupplyAccounting.QuantityAccount;
import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyBudget;
import materia.supply.SupplyBudget.BudgetLine;
import materia.supply.SupplyBudget.CatalogOfferMatch;
import materia.supply.SupplyBudget.SupplyBudgetBuilder;
import materia.supply.SupplyCatalog;
import materia.supply.SupplyPlan;

/** Top-level cost category inside a generalized, Pataias-independent BuildingBudget. */
enum BudgetCategory:String {
  StructuralSteel = "structural_steel";
  FoundationsAndSlabs = "foundations_slabs";
  FloorFinishes = "floor_finishes";
  RoofAndCladding = "roof_cladding";
  WallLinings = "wall_linings";
  Openings = "openings";

  public function title():String return switch this {
    case StructuralSteel: "Structural steel framing";
    case FoundationsAndSlabs: "Foundations & concrete slabs";
    case FloorFinishes: "Floor finishes";
    case RoofAndCladding: "Roof panels & exterior cladding";
    case WallLinings: "Interior wall linings";
    case Openings: "Doors & windows";
  }
}

/** Generic materials, waste, and explicit labour unit rates (ex-VAT in EUR). */
struct BuildingBudgetRates {
  public final steelSupplyPerKg:Float = 2.85;
  public final steelLabourPerKg:Float = 1.65;
  public final steelWastePercent:Float = 5.0;

  public final concreteSupplyPerM3:Float = 125.0;
  public final concreteLabourPerM3:Float = 55.0;
  public final concreteWastePercent:Float = 5.0;

  public final floorFinishSupplyPerM2:Float = 24.0;
  public final floorFinishLabourPerM2:Float = 18.0;
  public final floorFinishWastePercent:Float = 8.0;

  public final roofPanelSupplyPerM2:Float = 46.0;
  public final roofPanelLabourPerM2:Float = 22.0;
  public final roofPanelWastePercent:Float = 7.0;

  public final wallCladdingSupplyPerM2:Float = 38.0;
  public final wallCladdingLabourPerM2:Float = 20.0;
  public final wallCladdingWastePercent:Float = 7.0;

  public final windowSupplyPerM2:Float = 260.0;
  public final windowLabourPerUnit:Float = 95.0;

  public final doorInternalSupplyPerUnit:Float = 380.0;
  public final doorExternalSupplyPerUnit:Float = 680.0;
  public final doorIndustrialSupplyPerM2:Float = 220.0;
  public final doorLabourPerUnit:Float = 120.0;
  public final doorIndustrialLabourPerUnit:Float = 480.0;

  public final vatPercent:Float = 23.0;

  public function valid():Bool {
    final nonNeg = [
      steelSupplyPerKg, steelLabourPerKg, steelWastePercent,
      concreteSupplyPerM3, concreteLabourPerM3, concreteWastePercent,
      floorFinishSupplyPerM2, floorFinishLabourPerM2, floorFinishWastePercent,
      roofPanelSupplyPerM2, roofPanelLabourPerM2, roofPanelWastePercent,
      wallCladdingSupplyPerM2, wallCladdingLabourPerM2, wallCladdingWastePercent,
      windowSupplyPerM2, windowLabourPerUnit,
      doorInternalSupplyPerUnit, doorExternalSupplyPerUnit, doorIndustrialSupplyPerM2,
      doorLabourPerUnit, doorIndustrialLabourPerUnit, vatPercent
    ];
    for (v in nonNeg) {
      if (!v.isFinite() || v < 0) return false;
    }
    return vatPercent <= 100.0 && steelWastePercent <= 200.0 && concreteWastePercent <= 200.0
      && floorFinishWastePercent <= 200.0 && roofPanelWastePercent <= 200.0 && wallCladdingWastePercent <= 200.0;
  }
}

/** Configuration for `BuildingBudget.compute`. */
class BuildingBudgetConfig {
  public final rates:BuildingBudgetRates;
  public final wallLining:WallLiningConfig;
  public final prices:Null<HousingPrices>;

  public function new(?rates:BuildingBudgetRates, ?wallLining:WallLiningConfig,
      public final extraLossAllowancePercent:Float = 0.0, public final revision:String = "",
      public final option:String = "general",
      ?prices:HousingPrices) {
    this.rates = rates ?? BuildingBudgetRates();
    this.wallLining = wallLining ?? WallLiningConfig({
      cutWastePercent: 10.0,
      labourVatPercent: this.rates.vatPercent,
      fallbackToAnyBoardOffer: true,
      extraLossAllowancePercent: 0.0,
      revision: revision,
      option: option
    });
    this.prices = prices;
  }
}

/** One priced budget line item with explicit net vs ordered quantities, waste %, materials, and labour. */
struct BudgetLineItem {
  public final category:BudgetCategory;
  public final id:String;
  public final label:String;
  public final unit:String;
  public final netQuantity:Float;
  public final orderedQuantity:Float;
  public final wastePercent:Float;
  public final basis:QuantityBasis;
  public final materialRateExVat:Float;
  public final labourRateExVat:Float;
  public final materialsExVat:Float;
  public final materialsVat:Float;
  public final materialsIncVat:Float;
  public final labourExVat:Float;
  public final labourVat:Float;
  public final labourIncVat:Float;
  public final totalExVat:Float;
  public final totalIncVat:Float;
  public final supplyLine:String;
}

/** Per-category rollup inside a `BuildingBudget`. */
struct BudgetCategorySummary {
  public final category:BudgetCategory;
  public final title:String;
  public final lineCount:Int;
  public final materialsExVat:Float;
  public final materialsVat:Float;
  public final materialsIncVat:Float;
  public final labourExVat:Float;
  public final labourVat:Float;
  public final labourIncVat:Float;
  public final totalExVat:Float;
  public final totalIncVat:Float;
}

private class OpeningGroup {
  public var count:Int = 0;

  public function new(public final key:String, public final kind:String, public final scope:String,
      public final operation:String, public final widthMm:Int, public final heightMm:Int) {}
}

private class AreaGroup {
  public var areaM2:Float = 0.0;

  public function new(public final id:String, public final label:String) {}
}

private typedef BuildingBudgetTotals = {
  floorAreaM2:Float,
  shopSteelKg:Float,
  roofSteelKg:Float,
  totalConcreteM3:Float,
  totalFloorFinishM2:Float,
  totalRoofAreaM2:Float,
  totalWallCladdingM2:Float,
  totalWallLiningM2:Float,
  totalOpenings:Int,
  millwork:Null<BuildingMillworkSummary>
}

/**
 * Generalized, Pataias-independent materials + waste + explicit labour budget for both residential
 * and industrial/warehouse buildings. Covers structural steel framing (shop + bought-in roof purlins/beams
 * + general roof framing), foundations & concrete slabs, floor finishes, roof panels & exterior cladding,
 * interior wall linings (delegated to `WallLiningBudget`), and doors/windows, reconciled into a single
 * verified `materia.supply.SupplyAccounting.QuantityAccount`.
 */
class BuildingBudget {
  static final categoryOrder:ReadonlyArray<BudgetCategory> = [
    BudgetCategory.StructuralSteel,
    BudgetCategory.FoundationsAndSlabs,
    BudgetCategory.FloorFinishes,
    BudgetCategory.RoofAndCladding,
    BudgetCategory.WallLinings,
    BudgetCategory.Openings
  ];

  public final floorAreaM2:Float;
  public final lines:ReadonlyArray<BudgetLineItem>;
  public final byCategory:ReadonlyArray<BudgetCategorySummary>;
  public final account:QuantityAccount;

  public final shopSteelKg:Float;
  public final roofSteelKg:Float;
  public final totalSteelKg:Float;
  public final totalConcreteM3:Float;
  public final totalFloorFinishM2:Float;
  public final totalRoofAreaM2:Float;
  public final totalWallCladdingM2:Float;
  public final totalWallLiningM2:Float;

  public final totalMaterialsExVat:Float;
  public final totalMaterialsVat:Float;
  public final totalMaterialsIncVat:Float;
  public final totalLabourExVat:Float;
  public final totalLabourVat:Float;
  public final totalLabourIncVat:Float;
  public final grandTotalExVat:Float;
  public final grandTotalIncVat:Float;

  public final totalOpenings:Int;
  /** Companion pure-data millwork takeoff (nested sheets, hardware BOM, edge banding, MEP audit) when cabinetry exists. */
  public final millwork:Null<BuildingMillworkSummary>;

  function new(public final buildingId:String, public final buildingLabel:String,
      public final measures:HousingMeasures, public final rateSheet:Null<HousingCost>,
      public final supplyBudget:SupplyBudget, public final wallLining:Null<WallLiningBudget>,
      totals:BuildingBudgetTotals) {
    this.floorAreaM2 = round3(totals.floorAreaM2);
    this.lines = [for (l in supplyBudget.lines) toBudgetLineItem(l)];
    this.byCategory = [for (c in supplyBudget.byCategory) BudgetCategorySummary(BudgetCategory.fromRaw(c.category)
      ?? Openings, c.title, c.lineCount, c.materialsExVat, c.materialsVat,
      c.materialsIncVat, c.labourExVat, c.labourVat, c.labourIncVat, c.totalExVat, c.totalIncVat)];
    this.account = supplyBudget.account;
    this.shopSteelKg = round3(totals.shopSteelKg);
    this.roofSteelKg = round3(totals.roofSteelKg);
    this.totalSteelKg = round3(totals.shopSteelKg + totals.roofSteelKg);
    this.totalConcreteM3 = round3(totals.totalConcreteM3);
    this.totalFloorFinishM2 = round3(totals.totalFloorFinishM2);
    this.totalRoofAreaM2 = round3(totals.totalRoofAreaM2);
    this.totalWallCladdingM2 = round3(totals.totalWallCladdingM2);
    this.totalWallLiningM2 = round3(totals.totalWallLiningM2);
    this.totalOpenings = totals.totalOpenings;
    this.millwork = totals.millwork;
    totalMaterialsExVat = supplyBudget.totalMaterialsExVat;
    totalMaterialsVat = supplyBudget.totalMaterialsVat;
    totalMaterialsIncVat = supplyBudget.totalMaterialsIncVat;
    totalLabourExVat = supplyBudget.totalLabourExVat;
    totalLabourVat = supplyBudget.totalLabourVat;
    totalLabourIncVat = supplyBudget.totalLabourIncVat;
    grandTotalExVat = supplyBudget.grandTotalExVat;
    grandTotalIncVat = supplyBudget.grandTotalIncVat;
  }

  static function toBudgetLineItem(l:BudgetLine):BudgetLineItem
    return BudgetLineItem(BudgetCategory.fromRaw(l.category) ?? Openings, l.id, l.label, l.unit, l.netQuantity,
      l.orderedQuantity, l.wastePercent, l.basis, l.materialRateExVat, l.labourRateExVat, l.materialsExVat,
      l.materialsVat, l.materialsIncVat, l.labourExVat, l.labourVat, l.labourIncVat, l.totalExVat, l.totalIncVat,
      l.supplyLine);

  /** Retrieve the summary row for one category, or null when that category has no lines. */
  public function category(kind:BudgetCategory):Null<BudgetCategorySummary>
    return byCategory.find(c -> c.category == kind);

  /** Whether `building` is a framed residential dwelling eligible for residential rate-sheet comparison. */
  public static function isResidential(building:Building):Bool return HousingMeasures.isResidential(building);

  /** Team-assembled total inc. VAT (from rate sheet when applicable, otherwise generalized grand total). */
  public function teamTotalIncVat():Float return rateSheet?.get("self_house") ?? grandTotalIncVat;

  /** Hired-crew total inc. VAT (from rate sheet when applicable, otherwise generalized grand total). */
  public function hiredTotalIncVat():Float return rateSheet?.get("hired_house") ?? grandTotalIncVat;

  /** Reprice this building's unified takeoff against an explicit rate-sheet catalogue. */
  public function priceWith(prices:HousingPrices):HousingCost return HousingCost(measures, prices);

  /** Concise Markdown summary of companion millwork board counts, edge banding, and hardware BOM. */
  public function millworkSummary():String {
    final mw = millwork;
    return mw == null ? "" : mw.markdown;
  }

  /** Build `SupplyMeasures` for `SupplyPlan` (`--shopping`, `--comparison`, `--shipments`) from this budget. */
  public function supplies(plan:Plan, ?prices:HousingPrices,
      ?domains:BuildingDomains):Result<HousingSupplies, String> {
    final cost = prices != null ? HousingCost(measures, prices)
      : rateSheet ?? HousingCost(measures, try HousingPrices.parse(HousingPrices.defaults()));
    return HousingSupplies.read(plan, cost, domains);
  }

  /** Compute a complete materials + waste + labour budget, unified takeoff, and reconciled QuantityAccount for `plan`. */
  public static function compute(plan:Plan, ?config:BuildingBudgetConfig, ?catalog:SupplyCatalog,
      ?date:DateTime, revision:String = "", ?domains:BuildingDomains):Result<BuildingBudget, String> {
    final cfg = config ?? BuildingBudgetConfig(null, null, 0.0, revision);
    final rates = cfg.rates;
    if (!rates.valid()) return Err("BuildingBudgetRates must contain finite, nonnegative rates and valid percentages");
    if (!cfg.extraLossAllowancePercent.isFinite() || cfg.extraLossAllowancePercent < 0)
      return Err("BuildingBudgetConfig.extraLossAllowancePercent must be nonnegative");

    final rev = revision.trim() != "" ? revision.trim() : cfg.revision;
    final today = date ?? DateTime.now();
    final building = plan.building;
    final vatRate = rates.vatPercent / 100.0;

    final builder = SupplyBudgetBuilder(rev, cfg.option);

    // 1. Structural steel framing (shop-cut walls/floors/cassettes/general roofs + bought-in Z-purlins/girders)
    //    and unified building takeoff across all storeys.
    final steel = domains?.steel;
    final takeoff:BuildingSteelTakeoff = if (steel != null) try steel.takeoff(plan) else unframed(plan);
    final measures = takeoff.measures;
    final shopSteelKg = takeoff.shopKg;
    final roofSteelKg = takeoff.roofKg;

    if (shopSteelKg > 1e-6) {
      final ordered = shopSteelKg * (1.0 + rates.steelWastePercent / 100.0);
      try builder.addOrderedLine({
        category: StructuralSteel.rawValue,
        id: "steel-shop",
        label: "Shop-cut structural steel framing",
        unit: "kg",
        netQuantity: shopSteelKg,
        orderedQuantity: ordered,
        materialRateExVat: rates.steelSupplyPerKg,
        labourRateExVat: rates.steelLabourPerKg,
        vatPercent: rates.vatPercent,
        supplyLine: "steel-shop",
        orderedPath: "steel/ordered/shop",
        netPath: "steel/net/shop",
        labourPath: "steel/labour/shop"
      });
      if (cfg.extraLossAllowancePercent > 0) {
        final lossKg = shopSteelKg * cfg.extraLossAllowancePercent / 100.0;
        try builder.addLossAllowance("steel/loss/shop", "Duplicate steel waste allowance", lossKg, "kg",
          "steel-loss-shop", "steel/ordered/shop");
      }
    }
    if (roofSteelKg > 1e-6) {
      final ordered = roofSteelKg * (1.0 + rates.steelWastePercent / 100.0);
      try builder.addOrderedLine({
        category: StructuralSteel.rawValue,
        id: "steel-roof-bought",
        label: "Roof steel purlins, girders & carriers",
        unit: "kg",
        netQuantity: roofSteelKg,
        orderedQuantity: ordered,
        materialRateExVat: rates.steelSupplyPerKg,
        labourRateExVat: rates.steelLabourPerKg,
        vatPercent: rates.vatPercent,
        supplyLine: "steel-roof-bought",
        orderedPath: "steel/ordered/roof-bought",
        netPath: "steel/net/roof-bought",
        labourPath: "steel/labour/roof-bought"
      });
    }

    // 2. Foundations & slabs concrete (raft, strip footings, column pads, plain slabs).
    final concreteParts = measureConcrete(building);
    var totalConcreteM3 = 0.0;
    for (part in concreteParts) {
      totalConcreteM3 += part.volumeM3;
      final ordered = part.volumeM3 * (1.0 + rates.concreteWastePercent / 100.0);
      try builder.addOrderedLine({
        category: FoundationsAndSlabs.rawValue,
        id: part.id,
        label: part.label,
        unit: "m³",
        netQuantity: part.volumeM3,
        orderedQuantity: ordered,
        materialRateExVat: rates.concreteSupplyPerM3,
        labourRateExVat: rates.concreteLabourPerM3,
        vatPercent: rates.vatPercent,
        supplyLine: part.id,
        orderedPath: 'foundations/ordered/${part.id}',
        netPath: 'foundations/net/${part.id}',
        labourPath: 'foundations/labour/${part.id}'
      });
    }

    // 3. Floor finishes (room clear floor finish areas grouped by assembly).
    final floorGroups = measureFloorFinishes(building);
    var totalFloorFinishM2 = 0.0;
    for (group in floorGroups) {
      totalFloorFinishM2 += group.areaM2;
      final key = slug(group.id);
      final lineId = 'floor-$key';
      final ordered = group.areaM2 * (1.0 + rates.floorFinishWastePercent / 100.0);
      try builder.addOrderedLine({
        category: FloorFinishes.rawValue,
        id: lineId,
        label: group.label,
        unit: "m²",
        netQuantity: group.areaM2,
        orderedQuantity: ordered,
        materialRateExVat: rates.floorFinishSupplyPerM2,
        labourRateExVat: rates.floorFinishLabourPerM2,
        vatPercent: rates.vatPercent,
        supplyLine: lineId,
        orderedPath: 'floors/ordered/$key',
        netPath: 'floors/net/$key',
        labourPath: 'floors/labour/$key'
      });
    }

    // 4. Roof panels & exterior wall cladding.
    var totalRoofAreaM2 = 0.0;
    for (i in 0...building.roofs.length) {
      final roof = building.roofs[i];
      final areaM2 = measureRoofAreaM2(roof);
      if (areaM2 <= 1e-6) continue;
      totalRoofAreaM2 += areaM2;
      final key = slug(roof.spec.id);
      final lineId = 'roof-$key';
      final coverLabel = roof.spec.cassetteCover?.label ?? roof.spec.assembly?.label ?? roof.spec.label;
      final ordered = areaM2 * (1.0 + rates.roofPanelWastePercent / 100.0);
      try builder.addOrderedLine({
        category: RoofAndCladding.rawValue,
        id: lineId,
        label: 'Roof covering · $coverLabel',
        unit: "m²",
        netQuantity: areaM2,
        orderedQuantity: ordered,
        materialRateExVat: rates.roofPanelSupplyPerM2,
        labourRateExVat: rates.roofPanelLabourPerM2,
        vatPercent: rates.vatPercent,
        supplyLine: lineId,
        orderedPath: 'roof/ordered/$key',
        netPath: 'roof/net/$key',
        labourPath: 'roof/labour/$key'
      });
    }

    final claddingGroups = measureExteriorWallCladding(building);
    var totalWallCladdingM2 = 0.0;
    for (group in claddingGroups) {
      totalWallCladdingM2 += group.areaM2;
      final key = slug(group.id);
      final lineId = 'cladding-$key';
      final ordered = group.areaM2 * (1.0 + rates.wallCladdingWastePercent / 100.0);
      try builder.addOrderedLine({
        category: RoofAndCladding.rawValue,
        id: lineId,
        label: 'Exterior wall cladding · ${group.label}',
        unit: "m²",
        netQuantity: group.areaM2,
        orderedQuantity: ordered,
        materialRateExVat: rates.wallCladdingSupplyPerM2,
        labourRateExVat: rates.wallCladdingLabourPerM2,
        vatPercent: rates.vatPercent,
        supplyLine: lineId,
        orderedPath: 'cladding/ordered/$key',
        netPath: 'cladding/net/$key',
        labourPath: 'cladding/labour/$key'
      });
    }

    // 5. Interior wall linings (delegated to WallLiningBudget when Building.wallFinishes is populated).
    var wallLiningBudget:Null<WallLiningBudget> = null;
    var totalWallLiningM2 = 0.0;
    if (building.wallFinishes.keys().hasNext()) {
      final lining = try WallLiningBudget.compute(plan, cfg.wallLining, catalog, today);
      wallLiningBudget = lining;
      totalWallLiningM2 = lining.totalNetAreaM2;
      for (m in lining.byMaterial) {
        final key = slug(m.material);
        final lineId = 'lining-$key';
        final matRate = m.orderedAreaM2 > 0 ? m.materialsExVat / m.orderedAreaM2 : 0.0;
        final labRate = m.netAreaM2 > 0 ? m.labourExVat / m.netAreaM2 : 0.0;
        final supplyLine = m.productId != "" ? m.productId : lineId;
        builder.addPrecomputedLine(BudgetLine(WallLinings.rawValue, lineId,
          'Wall lining · ${m.material} (${m.orderedSheets} sheets)', "m²", round6(m.netAreaM2),
          round6(m.orderedAreaM2), m.wastePercent, QuantityBasis.Ordered, round2(matRate), round2(labRate), 0.0,
          m.materialsExVat, m.materialsVat, m.materialsTotal, m.labourExVat, m.labourVat, m.labourTotal, 0.0, 0.0, 0.0,
          m.totalExVat, m.totalIncVat, supplyLine));
      }
      try builder.mergeAccount(lining.account);
    }

    // 6. Openings (windows & doors grouped by type, operation, and nominal size).
    final openingGroups = measureOpenings(building);
    var totalOpenings = 0;
    for (g in openingGroups) {
      totalOpenings += g.count;
      final areaEachM2 = g.widthMm * 1.0 * g.heightMm / 1e6;
      final key = slug(g.key);
      final lineId = 'opening-$key';
      final label = openingLabel(g);
      var matEx = 0.0;
      var matVat = 0.0;
      var matInc = 0.0;
      var matRate = 0.0;
      var labRate = 0.0;
      var supplyLine = lineId;

      final catalogWindow = g.kind == "window" && catalog != null
        ? try resolveCatalogWindow(catalog, g, today) : null;
      if (catalogWindow != null) {
        final delivered = catalogWindow.delivered;
        matEx = money(delivered.goods + delivered.freight + delivered.duty);
        matVat = money(delivered.vat);
        matInc = money(delivered.total());
        matRate = g.count > 0 ? round2(matEx / g.count) : 0.0;
        labRate = rates.windowLabourPerUnit;
        supplyLine = catalogWindow.product.id();
      } else {
        switch g.scope {
          case "window":
            matRate = round2(areaEachM2 * rates.windowSupplyPerM2);
            labRate = rates.windowLabourPerUnit;
          case "industrial":
            matRate = round2(areaEachM2 * rates.doorIndustrialSupplyPerM2);
            labRate = rates.doorIndustrialLabourPerUnit;
          case "external":
            matRate = rates.doorExternalSupplyPerUnit;
            labRate = rates.doorLabourPerUnit;
          default:
            matRate = rates.doorInternalSupplyPerUnit;
            labRate = rates.doorLabourPerUnit;
        }
        matEx = money(g.count * matRate);
        matVat = money(matEx * vatRate);
        matInc = money(matEx + matVat);
      }

      try builder.addDirectLine({
        category: Openings.rawValue,
        id: lineId,
        label: label,
        unit: "units",
        quantity: g.count * 1.0,
        basis: QuantityBasis.Net,
        materialRateExVat: matRate,
        materialsExVat: matEx,
        materialsVat: matVat,
        materialsIncVat: matInc,
        labourRateExVat: labRate,
        vatPercent: rates.vatPercent,
        supplyLine: supplyLine,
        itemPath: 'openings/$key',
        labourPath: 'openings/labour/$key',
        labourLabel: '$label installation labour'
      });
    }

    final titles = [for (cat in categoryOrder) cat.rawValue => cat.title()];
    final order = [for (cat in categoryOrder) cat.rawValue];
    final built = try builder.build(order, titles);

    final rateSheet:Null<HousingCost> = if (cfg.prices != null) {
      HousingCost(measures, cfg.prices);
    } else if (steel != null && HousingMeasures.isResidential(building)) {
      HousingCost(measures, try HousingPrices.parse(HousingPrices.defaults()));
    } else {
      null;
    };

    final mw = domains?.millwork?.summarize(plan) ?? BuildingMillworkSummary.empty();
    final millworkReport = mw.hasMillwork() ? mw : null;

    return Ok(BuildingBudget(building.id, building.label, measures, rateSheet, built, wallLiningBudget, {
      floorAreaM2: building.areaM2(),
      shopSteelKg: shopSteelKg,
      roofSteelKg: roofSteelKg,
      totalConcreteM3: totalConcreteM3,
      totalFloorFinishM2: totalFloorFinishM2,
      totalRoofAreaM2: totalRoofAreaM2,
      totalWallCladdingM2: totalWallCladdingM2,
      totalWallLiningM2: totalWallLiningM2,
      totalOpenings: totalOpenings,
      millwork: millworkReport
    }));
  }

  /** The measures of a building without structural framing. */
  static function unframed(plan:Plan):BuildingSteelTakeoff {
    final measures = HousingMeasures();
    measures.add("grid_m2", plan.areaM2());
    measures.add("usable_m2", plan.usableAreaM2());
    return BuildingSteelTakeoff(measures, 0.0, 0.0);
  }

  /** Renders a deterministic CSV breakdown of all line items, category totals, and grand total. */
  public function csv():String return supplyBudget.csv(buildingLabel);

  /** Renders a human-readable Markdown summary of materials, waste, labour, and totals. */
  public function summary():String {
    final out = StringBuilder();
    out.append('# Building budget · ${SupplyPlan.cell(buildingLabel)} (#$buildingId)\n\n');
    out.append('Floor area **${Numbers.fixed(floorAreaM2, 1)} m²** · '
      + 'steel **${Numbers.fixed(totalSteelKg, 1)} kg** · '
      + 'concrete **${Numbers.fixed(totalConcreteM3, 2)} m³** · '
      + 'roof **${Numbers.fixed(totalRoofAreaM2, 1)} m²** · '
      + 'openings **$totalOpenings**.\n\n');

    out.append("## By category\n\n");
    out.append("| Category | Lines | Materials (ex-VAT) | Labour (ex-VAT) | Total (ex-VAT) | Total (inc-VAT) |\n");
    out.append("| --- | ---: | ---: | ---: | ---: | ---: |\n");
    for (c in byCategory) {
      out.append('| ${SupplyPlan.cell(c.title)} | ${c.lineCount} | '
        + '${SupplyPlan.euros(c.materialsExVat)} | ${SupplyPlan.euros(c.labourExVat)} | '
        + '${SupplyPlan.euros(c.totalExVat)} | ${SupplyPlan.euros(c.totalIncVat)} |\n');
    }
    out.append('| **Grand total** | **${lines.length}** | **${SupplyPlan.euros(totalMaterialsExVat)}** | '
      + '**${SupplyPlan.euros(totalLabourExVat)}** | **${SupplyPlan.euros(grandTotalExVat)}** | '
      + '**${SupplyPlan.euros(grandTotalIncVat)}** |\n\n');

    out.append("## Line items\n\n");
    out.append("| Category | Item | Net | Ordered | Waste % | Materials | Labour | Total (inc-VAT) |\n");
    out.append("| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |\n");
    for (l in lines) {
      out.append('| ${l.category.rawValue} | ${SupplyPlan.cell(l.label)} | '
        + '${Numbers.fixed(l.netQuantity, 2)} ${l.unit} | ${Numbers.fixed(l.orderedQuantity, 2)} ${l.unit} | '
        + '${Numbers.fixed(l.wastePercent, 1)}% | ${SupplyPlan.euros(l.materialsIncVat)} | '
        + '${SupplyPlan.euros(l.labourIncVat)} | ${SupplyPlan.euros(l.totalIncVat)} |\n');
    }

    final eurPerM2 = floorAreaM2 > 0 ? grandTotalIncVat / floorAreaM2 : 0.0;
    final unresolved = account.unresolved().length;
    out.append('\n**Total:** ${SupplyPlan.euros(grandTotalIncVat)} inc. VAT '
      + '(${SupplyPlan.euros(grandTotalExVat)} ex-VAT · ${SupplyPlan.euros(eurPerM2)}/m² · '
      + '${account.items.length} accounted items, $unresolved unresolved).\n');
    return out.toString();
  }

  public static function measureConcrete(building:Building):Array<{id:String, label:String, volumeM3:Float}> {
    final parts:Array<{id:String, label:String, volumeM3:Float}> = [];
    final raft = building.raft;
    if (raft != null && raft.volume() > 1e-6)
      parts.push({id: "concrete-raft", label: "Reinforced concrete raft foundation", volumeM3: raft.volume() / 1e9});
    final strip = building.foundation;
    if (strip != null && strip.volume() > 1e-6)
      parts.push({id: "concrete-strip", label: "Strip foundations concrete", volumeM3: strip.volume() / 1e9});
    var padsVol = 0.0;
    for (pad in building.pads) {
      for (p in pad.parts) padsVol += p.volume() / 1e9;
    }
    if (padsVol > 1e-6)
      parts.push({id: "concrete-pads", label: "Column pad footings concrete", volumeM3: padsVol});
    var slabsVol = 0.0;
    for (level in building.storeys) {
      for (s in level.slabs) {
        if (s.floorProfile == "") slabsVol += s.volume() / 1e9;
      }
    }
    if (slabsVol > 1e-6)
      parts.push({id: "concrete-slabs", label: "Concrete floor slabs", volumeM3: slabsVol});
    return parts;
  }

  static function measureFloorFinishes(building:Building):Array<AreaGroup> {
    final groups = Map<String, AreaGroup>();
    final keys:Array<String> = [];
    for (level in building.storeys) {
      final roomIds = [for (s in level.spaces) s.id].concat([for (p in level.polygons) p.id]);
      for (roomId in roomIds) {
        final parts = building.floorFinishes.get(roomId);
        if (parts == null) continue;
        for (part in parts) {
          final areaM2 = Math.abs(PolygonRoom.area(part.path)) / 1e6;
          if (areaM2 <= 1e-6) continue;
          final key = part.assembly?.id ?? "floor-finish";
          final label = part.assembly?.label ?? "Floor finish";
          var g = groups.get(key);
          if (g == null) {
            g = AreaGroup(key, label);
            groups.set(key, g);
            keys.push(key);
          }
          g.areaM2 += areaM2;
        }
      }
    }
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    return [for (k in keys) groups.get(k) ?? AreaGroup(k, k)];
  }

  static function measureRoofAreaM2(roof:Roof):Float {
    if (roof.netSurfaceM2 > 1e-6) return roof.netSurfaceM2;
    var cover = 0.0;
    final coverAsm = roof.spec.cassetteCover;
    if (coverAsm != null && coverAsm.layers.length > 0) {
      final topId = coverAsm.layers[coverAsm.layers.length - 1].id;
      for (part in roof.trim) {
        if (part.covering && part.layer.id == topId)
          cover += part.panels.area * roof.spec.slopeFactor() / 1e6;
      }
    }
    return cover;
  }

  public static function exteriorWallAreaM2(building:Building):Float {
    var total = 0.0;
    for (group in measureExteriorWallCladding(building)) total += group.areaM2;
    return total;
  }

  static function measureExteriorWallCladding(building:Building):Array<AreaGroup> {
    final groups = Map<String, AreaGroup>();
    final keys:Array<String> = [];
    for (level in building.storeys) {
      for (wall in level.walls) {
        if (wall.neighbor != "") continue;
        final head = Roof.headFor(building, wall);
        final ordered = WallLayer.ordered(wall);
        if (ordered.length == 0) continue;
        final outerPart = ordered.find(p -> p.layer.face == "exterior") ?? ordered[0];
        final thick = outerPart.layer.thickness;
        if (thick <= 0) continue;
        final netM2 = outerPart.volume(wall, level.clearHeight, head) / thick / 1e6;
        if (netM2 <= 1e-6) continue;
        final key = wall.assembly.id;
        final label = wall.assembly.label;
        var g = groups.get(key);
        if (g == null) {
          g = AreaGroup(key, label);
          groups.set(key, g);
          keys.push(key);
        }
        g.areaM2 += netM2;
      }
    }
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    return [for (k in keys) groups.get(k) ?? AreaGroup(k, k)];
  }

  static function measureOpenings(building:Building):Array<OpeningGroup> {
    final groups = Map<String, OpeningGroup>();
    final keys:Array<String> = [];
    for (level in building.storeys) {
      for (wall in level.walls) {
        for (o in wall.openings) {
          final scope = if (o.kind == "window") "window"
            else if (o.width >= 2500 || o.width * 1.0 * o.height >= 6e6) "industrial"
            else if (wall.neighbor == "") "external"
            else "internal";
          final op = o.operation.trim() == "" ? "standard" : o.operation.trim();
          final key = '${o.kind}-$scope-$op-${o.width}x${o.height}';
          var g = groups.get(key);
          if (g == null) {
            g = OpeningGroup(key, o.kind, scope, op, o.width, o.height);
            groups.set(key, g);
            keys.push(key);
          }
          g.count++;
        }
      }
    }
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    return [for (k in keys) groups.get(k) ?? OpeningGroup(k, "door", "internal", "standard", 0, 0)];
  }

  static function openingLabel(g:OpeningGroup):String {
    final dim = '${g.widthMm}×${g.heightMm} mm';
    return switch g.scope {
      case "window": 'Window (${g.operation}) $dim';
      case "industrial": 'Industrial sectional/roller door $dim';
      case "external": 'External personnel door $dim';
      default: 'Internal door $dim';
    };
  }

  static function resolveCatalogWindow(catalog:SupplyCatalog, g:OpeningGroup,
      date:DateTime):Result<Null<CatalogOfferMatch>, String> {
    final opLower = g.operation.toLowerCase();
    final sizeToken = '${g.widthMm}';
    for (cat in catalog.input.category) {
      for (product in cat.product) {
        if (product.unit != "unit" && product.unit != "un") continue;
        final nameLower = product.name().toLowerCase();
        if (!nameLower.contains("window")) continue;
        final opMatch = nameLower.contains(opLower) || nameLower.contains(opLower.replace("-", " "));
        if (!opMatch || !nameLower.contains(sizeToken)) continue;
        final match = try SupplyBudget.bestCatalogOffer(catalog, product, g.count * 1.0, date, false, false);
        if (match != null) return Ok(match);
      }
    }
    return Ok(null);
  }

  static function slug(text:String):String return SupplyBudget.slug(text, "item");
  static function money(n:Float):Float return SupplyBudget.money(n);
  static function round2(n:Float):Float return SupplyBudget.round2(n);
  static function round3(n:Float):Float return SupplyBudget.round3(n);
  static function round6(n:Float):Float return SupplyBudget.round6(n);
}
