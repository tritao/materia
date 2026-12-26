package deliverykit;

import archkit.Plan;
import archkit.QuantityExport;
import bimkit.core.Building;
import bimkit.core.PolygonRoom;
import bimkit.core.Roof;
import bimkit.core.WallLayer;
import deliverykit.WallLiningBudget.WallLiningConfig;
import framingkit.ManufacturingAudit;
import framingkit.ResolvedFraming;
import std.collections.ReadonlyArray;
import std.text.Numbers;
import std.text.StringBuilder;
import std.time.DateTime;
import supplykit.SupplyAccounting.AccountedItem;
import supplykit.SupplyAccounting.MeasuredQuantity;
import supplykit.SupplyAccounting.QuantityAccount;
import supplykit.SupplyAccounting.QuantityBasis;
import supplykit.SupplyAccounting.SupplyStatus;
import supplykit.SupplyCatalog;
import supplykit.SupplyCatalog.OfferInput;
import supplykit.SupplyCatalog.ProductInput;
import supplykit.SupplyCatalog.SupplierInput;
import supplykit.SupplyPlan;
import supplykit.SupplyPlan.DeliveredOffer;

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
    for (v in nonNeg) if (!v.isFinite() || v < 0) return false;
    return vatPercent <= 100.0 && steelWastePercent <= 200.0 && concreteWastePercent <= 200.0
      && floorFinishWastePercent <= 200.0 && roofPanelWastePercent <= 200.0 && wallCladdingWastePercent <= 200.0;
  }
}

/** Configuration for `BuildingBudget.compute`. */
class BuildingBudgetConfig {
  public final rates:BuildingBudgetRates;
  public final wallLining:WallLiningConfig;
  public final extraLossAllowancePercent:Float;
  public final revision:String;
  public final option:String;

  public function new(?rates:BuildingBudgetRates, ?wallLining:WallLiningConfig,
      extraLossAllowancePercent:Float = 0.0, revision:String = "", option:String = "general") {
    this.rates = rates ?? new BuildingBudgetRates();
    this.wallLining = wallLining ?? new WallLiningConfig(null, null, null, null, null, 10.0, this.rates.vatPercent,
      true, 0.0, revision, option);
    this.extraLossAllowancePercent = extraLossAllowancePercent;
    this.revision = revision;
    this.option = option;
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
  public final key:String;
  public final kind:String;
  public final scope:String;
  public final operation:String;
  public final widthMm:Int;
  public final heightMm:Int;
  public var count:Int = 0;

  public function new(key:String, kind:String, scope:String, operation:String, widthMm:Int, heightMm:Int) {
    this.key = key;
    this.kind = kind;
    this.scope = scope;
    this.operation = operation;
    this.widthMm = widthMm;
    this.heightMm = heightMm;
  }
}

private class AreaGroup {
  public final id:String;
  public final label:String;
  public var areaM2:Float = 0.0;

  public function new(id:String, label:String) {
    this.id = id;
    this.label = label;
  }
}

/**
 * Generalized, Pataias-independent materials + waste + explicit labour budget for both residential
 * and industrial/warehouse buildings. Covers structural steel framing (shop + bought-in roof purlins/beams
 * + general roof framing), foundations & concrete slabs, floor finishes, roof panels & exterior cladding,
 * interior wall linings (delegated to `WallLiningBudget`), and doors/windows, reconciled into a single
 * verified `supplykit.SupplyAccounting.QuantityAccount`.
 */
class BuildingBudget {
  static function __init__():Void framingkit.authoring.FramingAuthoring.register();

  static final categoryOrder = [
    BudgetCategory.StructuralSteel,
    BudgetCategory.FoundationsAndSlabs,
    BudgetCategory.FloorFinishes,
    BudgetCategory.RoofAndCladding,
    BudgetCategory.WallLinings,
    BudgetCategory.Openings
  ];

  public final buildingId:String;
  public final buildingLabel:String;
  public final floorAreaM2:Float;
  public final lines:ReadonlyArray<BudgetLineItem>;
  public final byCategory:ReadonlyArray<BudgetCategorySummary>;
  public final wallLining:Null<WallLiningBudget>;
  public final account:QuantityAccount;

  public final shopSteelKg:Float;
  public final roofSteelKg:Float;
  public final totalSteelKg:Float;
  public final totalConcreteM3:Float;
  public final totalFloorFinishM2:Float;
  public final totalRoofAreaM2:Float;
  public final totalWallCladdingM2:Float;
  public final totalWallLiningM2:Float;
  public final totalOpenings:Int;

  public final totalMaterialsExVat:Float;
  public final totalMaterialsVat:Float;
  public final totalMaterialsIncVat:Float;
  public final totalLabourExVat:Float;
  public final totalLabourVat:Float;
  public final totalLabourIncVat:Float;
  public final grandTotalExVat:Float;
  public final grandTotalIncVat:Float;

  function new(buildingId:String, buildingLabel:String, floorAreaM2:Float, lines:Array<BudgetLineItem>,
      byCategory:Array<BudgetCategorySummary>, wallLining:Null<WallLiningBudget>, account:QuantityAccount,
      shopSteelKg:Float, roofSteelKg:Float, totalConcreteM3:Float, totalFloorFinishM2:Float, totalRoofAreaM2:Float,
      totalWallCladdingM2:Float, totalWallLiningM2:Float, totalOpenings:Int) {
    this.buildingId = buildingId;
    this.buildingLabel = buildingLabel;
    this.floorAreaM2 = round3(floorAreaM2);
    this.lines = lines;
    this.byCategory = byCategory;
    this.wallLining = wallLining;
    this.account = account;
    this.shopSteelKg = round3(shopSteelKg);
    this.roofSteelKg = round3(roofSteelKg);
    this.totalSteelKg = round3(shopSteelKg + roofSteelKg);
    this.totalConcreteM3 = round3(totalConcreteM3);
    this.totalFloorFinishM2 = round3(totalFloorFinishM2);
    this.totalRoofAreaM2 = round3(totalRoofAreaM2);
    this.totalWallCladdingM2 = round3(totalWallCladdingM2);
    this.totalWallLiningM2 = round3(totalWallLiningM2);
    this.totalOpenings = totalOpenings;

    var matEx = 0.0, matVat = 0.0, matInc = 0.0;
    var labEx = 0.0, labVat = 0.0, labInc = 0.0;
    for (c in byCategory) {
      matEx += c.materialsExVat;
      matVat += c.materialsVat;
      matInc += c.materialsIncVat;
      labEx += c.labourExVat;
      labVat += c.labourVat;
      labInc += c.labourIncVat;
    }
    totalMaterialsExVat = money(matEx);
    totalMaterialsVat = money(matVat);
    totalMaterialsIncVat = money(matInc);
    totalLabourExVat = money(labEx);
    totalLabourVat = money(labVat);
    totalLabourIncVat = money(labInc);
    grandTotalExVat = money(matEx + labEx);
    grandTotalIncVat = money(matInc + labInc);
  }

  /** Retrieve the summary row for one category, or null when that category has no lines. */
  public function category(kind:BudgetCategory):Null<BudgetCategorySummary>
    return byCategory.find(c -> c.category == kind);

  /** Compute a complete materials + waste + labour budget and reconciled QuantityAccount for `plan`. */
  public static function compute(plan:Plan, ?config:BuildingBudgetConfig, ?catalog:SupplyCatalog,
      ?date:DateTime, revision:String = ""):Result<BuildingBudget, String> {
    final cfg = config ?? new BuildingBudgetConfig(null, null, 0.0, revision);
    final rates = cfg.rates;
    if (!rates.valid()) return Err("BuildingBudgetRates must contain finite, nonnegative rates and valid percentages");
    if (!cfg.extraLossAllowancePercent.isFinite() || cfg.extraLossAllowancePercent < 0)
      return Err("BuildingBudgetConfig.extraLossAllowancePercent must be nonnegative");

    final rev = revision.trim() != "" ? revision.trim() : cfg.revision;
    final today = date ?? DateTime.now();
    final building = plan.building;
    final vatRate = rates.vatPercent / 100.0;

    final lines:Array<BudgetLineItem> = [];
    final account = new QuantityAccount(rev, cfg.option);

    // 1. Structural steel framing (shop-cut walls/floors/cassettes/general roofs + bought-in Z-purlins/girders).
    final frame = new ResolvedFraming(building);
    final audit = ManufacturingAudit.resolve(frame);
    final shopSteelKg = audit.kg;
    final roofSteelKg = audit.roofKg;

    if (shopSteelKg > 1e-6) {
      final ordered = shopSteelKg * (1.0 + rates.steelWastePercent / 100.0);
      final line = makeOrderedLine(StructuralSteel, "steel-shop", "Shop-cut structural steel framing", "kg",
        shopSteelKg, ordered, rates.steelSupplyPerKg, rates.steelLabourPerKg, vatRate, "steel-shop");
      lines.push(line);
      try addOrderedAccount(account, "steel/ordered/shop", "steel/net/shop", "steel/labour/shop", line);
      if (cfg.extraLossAllowancePercent > 0) {
        final lossKg = round6(shopSteelKg * cfg.extraLossAllowancePercent / 100.0);
        try account.add(new AccountedItem("steel/loss/shop", "Duplicate steel waste allowance",
          new MeasuredQuantity(lossKg, "kg", QuantityBasis.Net),
          SupplyStatus.Supplied("steel-loss-shop"), true, "steel/ordered/shop"));
      }
    }
    if (roofSteelKg > 1e-6) {
      final ordered = roofSteelKg * (1.0 + rates.steelWastePercent / 100.0);
      final line = makeOrderedLine(StructuralSteel, "steel-roof-bought", "Roof steel purlins, girders & carriers",
        "kg", roofSteelKg, ordered, rates.steelSupplyPerKg, rates.steelLabourPerKg, vatRate, "steel-roof-bought");
      lines.push(line);
      try addOrderedAccount(account, "steel/ordered/roof-bought", "steel/net/roof-bought",
        "steel/labour/roof-bought", line);
    }

    // 2. Foundations & slabs concrete (raft, strip footings, column pads, plain slabs).
    final concreteParts = measureConcrete(building);
    var totalConcreteM3 = 0.0;
    for (part in concreteParts) {
      totalConcreteM3 += part.volumeM3;
      final ordered = part.volumeM3 * (1.0 + rates.concreteWastePercent / 100.0);
      final line = makeOrderedLine(FoundationsAndSlabs, part.id, part.label, "m³", part.volumeM3, ordered,
        rates.concreteSupplyPerM3, rates.concreteLabourPerM3, vatRate, part.id);
      lines.push(line);
      try addOrderedAccount(account, 'foundations/ordered/${part.id}', 'foundations/net/${part.id}',
        'foundations/labour/${part.id}', line);
    }

    // 3. Floor finishes (room clear floor finish areas grouped by assembly).
    final floorGroups = measureFloorFinishes(building);
    var totalFloorFinishM2 = 0.0;
    for (group in floorGroups) {
      totalFloorFinishM2 += group.areaM2;
      final key = slug(group.id);
      final lineId = 'floor-$key';
      final ordered = group.areaM2 * (1.0 + rates.floorFinishWastePercent / 100.0);
      final line = makeOrderedLine(FloorFinishes, lineId, group.label, "m²", group.areaM2, ordered,
        rates.floorFinishSupplyPerM2, rates.floorFinishLabourPerM2, vatRate, lineId);
      lines.push(line);
      try addOrderedAccount(account, 'floors/ordered/$key', 'floors/net/$key', 'floors/labour/$key', line);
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
      final line = makeOrderedLine(RoofAndCladding, lineId, 'Roof covering · $coverLabel', "m²", areaM2, ordered,
        rates.roofPanelSupplyPerM2, rates.roofPanelLabourPerM2, vatRate, lineId);
      lines.push(line);
      try addOrderedAccount(account, 'roof/ordered/$key', 'roof/net/$key', 'roof/labour/$key', line);
    }

    final claddingGroups = measureExteriorWallCladding(building);
    var totalWallCladdingM2 = 0.0;
    for (group in claddingGroups) {
      totalWallCladdingM2 += group.areaM2;
      final key = slug(group.id);
      final lineId = 'cladding-$key';
      final ordered = group.areaM2 * (1.0 + rates.wallCladdingWastePercent / 100.0);
      final line = makeOrderedLine(RoofAndCladding, lineId, 'Exterior wall cladding · ${group.label}', "m²",
        group.areaM2, ordered, rates.wallCladdingSupplyPerM2, rates.wallCladdingLabourPerM2, vatRate, lineId);
      lines.push(line);
      try addOrderedAccount(account, 'cladding/ordered/$key', 'cladding/net/$key', 'cladding/labour/$key', line);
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
        lines.push(new BudgetLineItem(WallLinings, lineId,
          'Wall lining · ${m.material} (${m.orderedSheets} sheets)', "m²", round6(m.netAreaM2),
          round6(m.orderedAreaM2), m.wastePercent, QuantityBasis.Ordered, round2(matRate), round2(labRate),
          m.materialsExVat, m.materialsVat, m.materialsTotal, m.labourExVat, m.labourVat, m.labourTotal,
          m.totalExVat, m.totalIncVat, supplyLine));
      }
      try account.merge(lining.account);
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
        final delivered = DeliveredOffer.price(catalogWindow.offer, catalogWindow.supplier,
          catalogWindow.offer.price ?? 0.0, g.count * 1.0, catalogWindow.perEuro, catalogWindow.vat,
          catalogWindow.old);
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

      final labEx = money(g.count * labRate);
      final labVat = money(labEx * vatRate);
      final labInc = money(labEx + labVat);

      lines.push(new BudgetLineItem(Openings, lineId, label, "units", g.count * 1.0, g.count * 1.0, 0.0,
        QuantityBasis.Net, matRate, labRate, matEx, matVat, matInc, labEx, labVat, labInc, money(matEx + labEx),
        money(matInc + labInc), supplyLine));
      try account.add(new AccountedItem('openings/$key', label,
        new MeasuredQuantity(g.count * 1.0, "units", QuantityBasis.Net), SupplyStatus.Supplied(supplyLine)));
      try account.add(new AccountedItem('openings/labour/$key', '$label installation labour',
        new MeasuredQuantity(g.count * 1.0, "labour/units", QuantityBasis.Net),
        labRate > 0 ? SupplyStatus.Supplied('labour-$lineId') : SupplyStatus.NotSupplied));
    }

    try account.verify();

    // Roll up category summaries in deterministic display order.
    final byCategory:Array<BudgetCategorySummary> = [];
    for (cat in categoryOrder) {
      final subset = lines.filter(l -> l.category == cat);
      if (subset.length == 0) continue;
      var matEx = 0.0, matVat = 0.0, matInc = 0.0;
      var labEx = 0.0, labVat = 0.0, labInc = 0.0;
      for (l in subset) {
        matEx += l.materialsExVat;
        matVat += l.materialsVat;
        matInc += l.materialsIncVat;
        labEx += l.labourExVat;
        labVat += l.labourVat;
        labInc += l.labourIncVat;
      }
      byCategory.push(new BudgetCategorySummary(cat, cat.title(), subset.length, money(matEx), money(matVat),
        money(matInc), money(labEx), money(labVat), money(labInc), money(matEx + labEx), money(matInc + labInc)));
    }

    return Ok(new BuildingBudget(building.id, building.label, building.areaM2(), lines, byCategory,
      wallLiningBudget, account, shopSteelKg, roofSteelKg, totalConcreteM3, totalFloorFinishM2, totalRoofAreaM2,
      totalWallCladdingM2, totalWallLiningM2, totalOpenings));
  }

  /** Renders a deterministic CSV breakdown of all line items, category totals, and grand total. */
  public function csv():String {
    final text = QuantityExport.field;
    final rows = [
      "row_type,category,id,label,unit,net_qty,ordered_qty,waste_pct,basis,materials_ex_vat,materials_vat,materials_eur,labour_ex_vat,labour_vat,labour_eur,total_ex_vat,total_eur,supply_line"
    ];
    for (l in lines) {
      rows.push('line,${l.category.rawValue},${text(l.id)},${text(l.label)},${text(l.unit)},${round6(l.netQuantity)},'
        + '${round6(l.orderedQuantity)},${l.wastePercent},${l.basis.rawValue},${l.materialsExVat},${l.materialsVat},'
        + '${l.materialsIncVat},${l.labourExVat},${l.labourVat},${l.labourIncVat},${l.totalExVat},${l.totalIncVat},'
        + '${text(l.supplyLine)}');
    }
    for (c in byCategory) {
      rows.push('category_total,${c.category.rawValue},,${text(c.title)},,,,,,,${c.materialsExVat},${c.materialsVat},'
        + '${c.materialsIncVat},${c.labourExVat},${c.labourVat},${c.labourIncVat},${c.totalExVat},${c.totalIncVat},');
    }
    rows.push('grand_total,,,${text(buildingLabel)},,,,,,,${totalMaterialsExVat},${totalMaterialsVat},'
      + '${totalMaterialsIncVat},${totalLabourExVat},${totalLabourVat},${totalLabourIncVat},${grandTotalExVat},'
      + '${grandTotalIncVat},');
    return rows.join("\n") + "\n";
  }

  /** Renders a human-readable Markdown summary of materials, waste, labour, and totals. */
  public function summary():String {
    final out = new StringBuilder();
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

  static function makeOrderedLine(category:BudgetCategory, id:String, label:String, unit:String, netQty:Float,
      orderedQty:Float, matRate:Float, labRate:Float, vatRate:Float, supplyLine:String):BudgetLineItem {
    final wastePct = netQty > 0 ? round2(Math.max(0.0, orderedQty - netQty) / netQty * 100.0) : 0.0;
    final matEx = money(orderedQty * matRate);
    final matVat = money(matEx * vatRate);
    final matInc = money(matEx + matVat);
    final labEx = money(netQty * labRate);
    final labVat = money(labEx * vatRate);
    final labInc = money(labEx + labVat);
    return new BudgetLineItem(category, id, label, unit, round6(netQty), round6(orderedQty), wastePct,
      QuantityBasis.Ordered, round2(matRate), round2(labRate), matEx, matVat, matInc, labEx, labVat, labInc,
      money(matEx + labEx), money(matInc + labInc), supplyLine);
  }

  static function addOrderedAccount(account:QuantityAccount, orderedPath:String, netPath:String, labourPath:String,
      line:BudgetLineItem):Result<Void, String> {
    try account.add(new AccountedItem(orderedPath, '${line.label} (ordered)',
      new MeasuredQuantity(round6(line.orderedQuantity), line.unit, QuantityBasis.Ordered),
      SupplyStatus.Supplied(line.supplyLine)));
    try account.add(new AccountedItem(netPath, '${line.label} (net geometry)',
      new MeasuredQuantity(round6(line.netQuantity), line.unit, QuantityBasis.Net),
      SupplyStatus.Included(line.supplyLine)));
    try account.add(new AccountedItem(labourPath, '${line.label} labour',
      new MeasuredQuantity(round6(line.netQuantity), 'labour/${line.unit}', QuantityBasis.Net),
      line.labourRateExVat > 0 ? SupplyStatus.Supplied('labour-${line.id}') : SupplyStatus.NotSupplied));
    return Ok();
  }

  static function measureConcrete(building:Building):Array<{id:String, label:String, volumeM3:Float}> {
    final parts:Array<{id:String, label:String, volumeM3:Float}> = [];
    final raft = building.raft;
    if (raft != null && raft.volume() > 1e-6)
      parts.push({id: "concrete-raft", label: "Reinforced concrete raft foundation", volumeM3: raft.volume() / 1e9});
    final strip = building.foundation;
    if (strip != null && strip.volume() > 1e-6)
      parts.push({id: "concrete-strip", label: "Strip foundations concrete", volumeM3: strip.volume() / 1e9});
    var padsVol = 0.0;
    for (pad in building.pads) for (p in pad.parts) padsVol += p.volume() / 1e9;
    if (padsVol > 1e-6)
      parts.push({id: "concrete-pads", label: "Column pad footings concrete", volumeM3: padsVol});
    var slabsVol = 0.0;
    for (level in building.storeys) for (s in level.slabs)
      if (s.floorProfile == "") slabsVol += s.volume() / 1e9;
    if (slabsVol > 1e-6)
      parts.push({id: "concrete-slabs", label: "Concrete floor slabs", volumeM3: slabsVol});
    return parts;
  }

  static function measureFloorFinishes(building:Building):Array<AreaGroup> {
    final groups = new Map<String, AreaGroup>();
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
            g = new AreaGroup(key, label);
            groups.set(key, g);
            keys.push(key);
          }
          g.areaM2 += areaM2;
        }
      }
    }
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    return [for (k in keys) groups.get(k) ?? new AreaGroup(k, k)];
  }

  static function measureRoofAreaM2(roof:Roof):Float {
    if (roof.netSurfaceM2 > 1e-6) return roof.netSurfaceM2;
    var cover = 0.0;
    final coverAsm = roof.spec.cassetteCover;
    if (coverAsm != null && coverAsm.layers.length > 0) {
      final topId = coverAsm.layers[coverAsm.layers.length - 1].id;
      for (part in roof.trim) if (part.covering && part.layer.id == topId)
        cover += part.panels.area * roof.spec.slopeFactor() / 1e6;
    }
    return cover;
  }

  static function measureExteriorWallCladding(building:Building):Array<AreaGroup> {
    final groups = new Map<String, AreaGroup>();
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
          g = new AreaGroup(key, label);
          groups.set(key, g);
          keys.push(key);
        }
        g.areaM2 += netM2;
      }
    }
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    return [for (k in keys) groups.get(k) ?? new AreaGroup(k, k)];
  }

  static function measureOpenings(building:Building):Array<OpeningGroup> {
    final groups = new Map<String, OpeningGroup>();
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
            g = new OpeningGroup(key, o.kind, scope, op, o.width, o.height);
            groups.set(key, g);
            keys.push(key);
          }
          g.count++;
        }
      }
    }
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    return [for (k in keys) groups.get(k) ?? new OpeningGroup(k, "door", "internal", "standard", 0, 0)];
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

  static function resolveCatalogWindow(catalog:SupplyCatalog, g:OpeningGroup, date:DateTime):Result<Null<{
    product:ProductInput, offer:OfferInput, supplier:SupplierInput, vat:Float, perEuro:Float, old:Bool
  }>, String> {
    final opLower = g.operation.toLowerCase();
    final sizeToken = '${g.widthMm}';
    for (cat in catalog.input.category) for (product in cat.product) {
      if (product.unit != "unit" && product.unit != "un") continue;
      final nameLower = product.name().toLowerCase();
      if (!nameLower.contains("window")) continue;
      final opMatch = nameLower.contains(opLower) || nameLower.contains(opLower.replace("-", " "));
      if (!opMatch || !nameLower.contains(sizeToken)) continue;
      var bestOffer:Null<OfferInput> = null;
      var bestSupplier:Null<SupplierInput> = null;
      var bestDelivered:Null<DeliveredOffer> = null;
      var bestPerEuro = 1.0;
      var bestOld = true;
      for (offer in product.offer) {
        if (!offer.suitable || offer.price == null) continue;
        final supplier = catalog.supplier(offer.supplier);
        if (supplier == null) continue;
        var old = true;
        if (offer.date != "") {
          final parsed = try DateTime.parseIso(offer.date).mapErr(_ -> 'Invalid offer date "${offer.date}"');
          final days = date.secondsSince(parsed) / 86400.0;
          if (days < 0) continue;
          old = days > catalog.input.maxAgeDays;
        }
        final perEuro = catalog.perEuro(offer.currency);
        final candidate = DeliveredOffer.price(offer, supplier, offer.price, g.count * 1.0, perEuro,
          catalog.input.vat, old);
        if (!candidate.usable()) continue;
        final better = bestDelivered == null
          || (old == bestOld ? candidate.unit() < bestDelivered.unit() : !old);
        if (better) {
          bestOffer = offer;
          bestSupplier = supplier;
          bestDelivered = candidate;
          bestPerEuro = perEuro;
          bestOld = old;
        }
      }
      if (bestOffer != null && bestSupplier != null)
        return Ok({
          product: product,
          offer: bestOffer,
          supplier: bestSupplier,
          vat: catalog.input.vat,
          perEuro: bestPerEuro,
          old: bestOld
        });
    }
    return Ok(null);
  }

  static function slug(text:String):String {
    final out = new StringBuilder();
    final lower = text.trim().toLowerCase();
    for (c in lower.codePoints()) {
      final ok = (c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "z".code) || c == "-".code;
      out.appendChar(ok ? c : "-".code);
    }
    final s = out.toString();
    return s == "" ? "item" : s;
  }

  static function money(n:Float):Float return Math.fround(n * 100.0) / 100.0;
  static function round2(n:Float):Float return Math.fround(n * 100.0) / 100.0;
  static function round3(n:Float):Float return Math.fround(n * 1000.0) / 1000.0;
  static function round6(n:Float):Float return Math.fround(n * 1e6) / 1e6;
}
