package materia.building;

import materia.arch.QuantityExport;
import materia.bim.core.Site;
import materia.building.BuildingBudget.BuildingBudgetConfig;
import materia.building.HousingCost.HousingPrices;
import materia.building.WallLiningBudget.WallLiningConfig;
import materia.supply.SupplyAccounting.AccountedItem;
import materia.supply.SupplyAccounting.MeasuredQuantity;
import materia.supply.SupplyAccounting.QuantityAccount;
import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyAccounting.SupplyStatus;
import materia.supply.SupplyBudget;
import materia.supply.SupplyCatalog;
import materia.supply.SupplyPlan;
import std.collections.ReadonlyArray;
import std.text.Numbers;
import std.text.StringBuilder;
import std.time.DateTime;

/** Pricing model applied to a placed building on a multi-building site. */
enum BuildingBudgetKind:String {
  /** Residential building priced with the Pataias housing catalogue and its steel accounting. */
  Housing = "housing";
  /** General or industrial building priced via generalized materials + waste + labour BuildingBudget. */
  General = "general";
}

/** Per-building budget and quantity rollup inside a SiteBudget. */
struct BuildingBudgetEntry {
  public final id:String;
  public final label:String;
  public final kind:BuildingBudgetKind;
  public final footprintM2:Float;
  public final floorAreaM2:Float;
  public final cost:Null<HousingCost>;
  public final wallLining:Null<WallLiningBudget>;
  public final selfHouseEur:Float;
  public final hiredHouseEur:Float;
  public final wallLiningIncVatEur:Float;
  public final steelKg:Float;
  public final concreteM3:Float;
  public final note:String;
  public final buildingBudget:Null<BuildingBudget> = null;
}

/** Site-wide earthworks summary measured once across all placed buildings and grading platforms. */
struct SiteEarthworksSummary {
  public final present:Bool;
  public final gradingCutM3:Float;
  public final foundationExcavationM3:Float;
  public final totalExcavationM3:Float;
  public final formationFillM3:Float;
  public final backfillM3:Float;
  public final totalFillM3:Float;
  public final buriedConcreteM3:Float;
  public final channelCutM3:Float;
  public final netBalanceM3:Float;
  public final excavationAreaM2:Float;
  public final outsideSurveyM2:Float;
  public final platformOutsideM2:Float;
}

/** Optional pricing, catalog, and metadata settings for `SiteBudget.compute`. */
typedef SiteBudgetOptions = {
  ?prices:HousingPrices,
  ?option:String,
  ?wallConfig:WallLiningConfig,
  ?catalog:SupplyCatalog,
  ?date:DateTime,
  ?revision:String,
  ?buildingConfig:BuildingBudgetConfig
}

private typedef SiteBudgetTotals = {
  totalFootprintM2:Float,
  totalFloorAreaM2:Float,
  totalSelfEur:Float,
  totalHiredEur:Float,
  totalWallLiningEur:Float,
  totalSteelKg:Float,
  totalConcreteM3:Float,
  housingCount:Int,
  generalCount:Int
}

/**
 * Multi-building site budget and unified QuantityAccount across all placed buildings and shared earthworks.
 * Prefixes every building's accounted items with `building/<id>/` so paths stay unique and quantities never double-count.
 */
class SiteBudget {
  public final buildings:ReadonlyArray<BuildingBudgetEntry>;
  public final totalFootprintM2:Float;
  public final totalFloorAreaM2:Float;
  public final totalSelfEur:Float;
  public final totalHiredEur:Float;
  public final totalWallLiningEur:Float;
  public final totalSteelKg:Float;
  public final totalConcreteM3:Float;
  public final housingCount:Int;
  public final generalCount:Int;

  function new(public final site:Site, public final revision:String, public final option:String,
      buildings:Array<BuildingBudgetEntry>, public final earthworks:SiteEarthworksSummary,
      public final account:QuantityAccount, totals:SiteBudgetTotals) {
    this.buildings = buildings;
    totalFootprintM2 = totals.totalFootprintM2;
    totalFloorAreaM2 = totals.totalFloorAreaM2;
    totalSelfEur = totals.totalSelfEur;
    totalHiredEur = totals.totalHiredEur;
    totalWallLiningEur = totals.totalWallLiningEur;
    totalSteelKg = totals.totalSteelKg;
    totalConcreteM3 = totals.totalConcreteM3;
    housingCount = totals.housingCount;
    generalCount = totals.generalCount;
  }

  /** Compute a site-wide budget and unified reconciled QuantityAccount for a loaded SiteDocument. */
  public static function compute(doc:SiteDocument, ?options:SiteBudgetOptions):Result<SiteBudget, String> {
    final prices = options?.prices;
    final option = options?.option ?? "self";
    final wallConfig = options?.wallConfig;
    final catalog = options?.catalog;
    final date = options?.date;
    final revision = options?.revision ?? "";
    final buildingConfig = options?.buildingConfig;
    if (option != "self" && option != "hired")
      return Err('Unknown assembly option "$option" (expected "self" or "hired")');
    final resolvedWallCfg = wallConfig ?? WallLiningConfig();
    final resolvedBuildingCfg = buildingConfig
      ?? BuildingBudgetConfig(null, resolvedWallCfg, 0.0, revision, option);
    final resolvedDate = date ?? DateTime.now();
    final site = doc.site;
    final account = QuantityAccount(revision, option);
    final entries:Array<BuildingBudgetEntry> = [];

    var totalFootprint = 0.0;
    var totalFloor = 0.0;
    var totalSelf = 0.0;
    var totalHired = 0.0;
    var totalWallLining = 0.0;
    var totalSteel = 0.0;
    var totalConcrete = 0.0;
    var housingCount = 0;
    var generalCount = 0;

    for (placed in site.buildings) {
      final plan = doc.plans.get(placed.id);
      if (plan == null) return Err('Missing loaded plan for placed building #${placed.id}');
      final footprint = placed.footprintAreaM2();
      final floor = placed.building.areaM2();
      final budget = try BuildingBudget.compute(plan, resolvedBuildingCfg, catalog, resolvedDate, revision,
        doc.domains);
      final lining = budget.wallLining;
      final liningTotal = lining?.grandTotalIncVat ?? 0.0;
      final steelKg = budget.totalSteelKg;
      final concreteM3 = budget.totalConcreteM3;
      final baseRates = budget.rateSheet;
      final cost = if (baseRates != null)(if (prices != null) budget.priceWith(prices) else baseRates) else null;

      if (cost != null) {
        final steel = doc.domains.steel;
        if (steel == null) return Err('Building #${placed.id} has a rate sheet but no steel to account for');
        final buildingAccount = try steel.accounting(plan, cost, option, revision);
        try account.merge(buildingAccount, 'building/${placed.id}', '${placed.id}:');
        final selfEur = cost.get("self_house");
        final hiredEur = cost.get("hired_house");
        entries.push(BuildingBudgetEntry(placed.id, placed.displayLabel(), Housing, footprint, floor, cost,
          lining, selfEur, hiredEur, liningTotal, steelKg, concreteM3, "Pataias housing catalogue", budget));
        totalSelf = SupplyBudget.money(totalSelf + selfEur);
        totalHired = SupplyBudget.money(totalHired + hiredEur);
        housingCount++;
      } else {
        try account.merge(budget.account, 'building/${placed.id}', '${placed.id}:');
        final totalEur = budget.grandTotalIncVat;
        final note = 'General building (${budget.byCategory.length} categories, materials + labour)';
        entries.push(BuildingBudgetEntry(placed.id, placed.displayLabel(), General, footprint, floor, null,
          lining, totalEur, totalEur, liningTotal, steelKg, concreteM3, note, budget));
        totalSelf = SupplyBudget.money(totalSelf + totalEur);
        totalHired = SupplyBudget.money(totalHired + totalEur);
        generalCount++;
      }

      totalWallLining = SupplyBudget.money(totalWallLining + liningTotal);
      totalSteel += steelKg;
      totalConcrete += concreteM3;
      totalFootprint += footprint;
      totalFloor += floor;
    }

    final earthworks = summariseEarthworks(site);
    try addEarthworksAccount(account, earthworks);
    try account.verify();

    return Ok(SiteBudget(site, revision, option, entries, earthworks, account, {
      totalFootprintM2: totalFootprint,
      totalFloorAreaM2: totalFloor,
      totalSelfEur: totalSelf,
      totalHiredEur: totalHired,
      totalWallLiningEur: totalWallLining,
      totalSteelKg: totalSteel,
      totalConcreteM3: totalConcrete,
      housingCount: housingCount,
      generalCount: generalCount
    }));
  }

  static function summariseEarthworks(site:Site):SiteEarthworksSummary {
    final work = site.earthworks;
    if (work == null)
      return SiteEarthworksSummary(false, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
    final stages = work.stages;
    final gradingCut = stages?.gradingCutM3 ?? work.cutM3;
    final foundationCut = stages?.extraCutM3() ?? 0.0;
    final totalExc = stages?.excavationM3 ?? work.cutM3;
    final formationFill = stages?.formationFillM3 ?? work.fillM3;
    final backfill = stages?.backfillM3 ?? 0.0;
    final totalFill = stages?.placedM3() ?? work.fillM3;
    final buriedConcrete = stages?.foundationM3 ?? 0.0;
    return SiteEarthworksSummary(true, gradingCut, foundationCut, totalExc, formationFill, backfill, totalFill,
      buriedConcrete, work.channelM3, work.balanceM3(), work.excavationAreaM2, work.outsideM2, work.platformOutsideM2);
  }

  static function addEarthworksAccount(account:QuantityAccount, work:SiteEarthworksSummary):Result<Void, String> {
    if (!work.present) return Ok();
    final excPath = "site/earthworks/excavation";
    final fillPath = "site/earthworks/fill";
    if (work.totalExcavationM3 > 1e-9) {
      try account.add(AccountedItem(excPath, "Site total excavation",
        MeasuredQuantity(work.totalExcavationM3, "m³", QuantityBasis.Net),
        SupplyStatus.Supplied("site-earthworks")));
      if (work.gradingCutM3 > 1e-9) {
        try account.add(AccountedItem("site/earthworks/grading-cut", "Site grading cut",
          MeasuredQuantity(work.gradingCutM3, "m³", QuantityBasis.Net), SupplyStatus.Included(excPath)));
      }
      if (work.foundationExcavationM3 > 1e-9) {
        try account.add(AccountedItem("site/earthworks/foundation-excavation", "Site foundation excavation",
          MeasuredQuantity(work.foundationExcavationM3, "m³", QuantityBasis.Net),
          SupplyStatus.Included(excPath)));
      }
      if (work.channelCutM3 > 1e-9) {
        try account.add(AccountedItem("site/earthworks/channel-cut", "Drainage channel cut",
          MeasuredQuantity(work.channelCutM3, "m³", QuantityBasis.Net), SupplyStatus.Included(excPath)));
      }
    }
    if (work.totalFillM3 > 1e-9) {
      try account.add(AccountedItem(fillPath, "Site total placed fill",
        MeasuredQuantity(work.totalFillM3, "m³", QuantityBasis.Net), SupplyStatus.Supplied("site-earthworks")));
      if (work.formationFillM3 > 1e-9) {
        try account.add(AccountedItem("site/earthworks/formation-fill", "Site formation fill",
          MeasuredQuantity(work.formationFillM3, "m³", QuantityBasis.Net), SupplyStatus.Included(fillPath)));
      }
      if (work.backfillM3 > 1e-9) {
        try account.add(AccountedItem("site/earthworks/backfill", "Foundation backfill",
          MeasuredQuantity(work.backfillM3, "m³", QuantityBasis.Net), SupplyStatus.Included(fillPath)));
      }
    }
    if (work.excavationAreaM2 > 1e-9) {
      try account.add(AccountedItem("site/earthworks/excavation-area", "Merged excavation footprint",
        MeasuredQuantity(work.excavationAreaM2, "m²", QuantityBasis.Net),
        SupplyStatus.Supplied("site-earthworks")));
    }
    return Ok();
  }

  /** Renders a CSV rollup of buildings, site earthworks and site totals. */
  public function csv():String {
    final text = QuantityExport.field;
    final rows = [
      "type,id,label,kind,footprint_m2,floor_area_m2,self_eur,hired_eur,wall_lining_eur,steel_kg,concrete_m3,notes"
    ];
    for (b in buildings) {
      rows.push('building,${text(b.id)},${text(b.label)},${b.kind.rawValue},${round3(b.footprintM2)},'
        + '${round3(b.floorAreaM2)},${b.selfHouseEur},${b.hiredHouseEur},${b.wallLiningIncVatEur},'
        + '${round3(b.steelKg)},${round3(b.concreteM3)},${text(b.note)}');
    }
    if (earthworks.present) {
      final notes = 'excavation ${round3(earthworks.totalExcavationM3)} m3, '
        + 'fill ${round3(earthworks.totalFillM3)} m3, net ${round3(earthworks.netBalanceM3)} m3';
      rows.push('earthworks,${text(site.id)},${text(site.label)},site,${round3(earthworks.excavationAreaM2)},'
        + '0,0,0,0,0,${round3(earthworks.buriedConcreteM3)},${text(notes)}');
    }
    final summaryNote = '$housingCount housing, $generalCount general';
    rows.push('total,${text(site.id)},${text(site.label)},site,${round3(totalFootprintM2)},'
      + '${round3(totalFloorAreaM2)},$totalSelfEur,$totalHiredEur,$totalWallLiningEur,'
      + '${round3(totalSteelKg)},${round3(totalConcreteM3)},${text(summaryNote)}');
    return rows.join("\n") + "\n";
  }

  /** Renders a detailed CSV of site earthworks stages and grading platform areas. */
  public function earthworksCsv():String {
    final text = QuantityExport.field;
    final rows = ["metric,value,unit,notes"];
    if (!earthworks.present) {
      rows.push("status,0,m3,No earthworks configured");
      return rows.join("\n") + "\n";
    }
    rows.push('grading_cut,${round3(earthworks.gradingCutM3)},m3,Platform and site grading cut');
    rows.push('foundation_excavation,${round3(earthworks.foundationExcavationM3)},m3,Additional cut for foundations');
    rows.push('total_excavation,${round3(earthworks.totalExcavationM3)},m3,Merged whole-site excavation');
    rows.push('formation_fill,${round3(earthworks.formationFillM3)},m3,Platform formation fill');
    rows.push('backfill,${round3(earthworks.backfillM3)},m3,Backfill around foundations');
    rows.push('total_fill,${round3(earthworks.totalFillM3)},m3,Total placed fill');
    rows.push('buried_concrete,${round3(earthworks.buriedConcreteM3)},m3,Buried foundation concrete');
    rows.push('channel_cut,${round3(earthworks.channelCutM3)},m3,Drainage swales and channels');
    rows.push('net_balance,${round3(earthworks.netBalanceM3)},m3,Positive export / negative import');
    rows.push('excavation_area,${round3(earthworks.excavationAreaM2)},m2,Union of pit and trench bases');
    rows.push('outside_survey,${round3(earthworks.outsideSurveyM2)},m2,Foundation excavation outside survey');
    rows.push('platform_outside_survey,${round3(earthworks.platformOutsideM2)},m2,Grading platforms outside survey');
    for (plat in site.platforms) {
      final area = site.platformAreaM2(plat.id);
      rows.push('platform_${slug(plat.id)},${round3(area)},m2,${text("Platform " + plat.id)}');
    }
    return rows.join("\n") + "\n";
  }

  /** Renders a human-readable Markdown summary of the multi-building site budget and earthworks. */
  public function summary():String {
    final out = StringBuilder();
    out.append('# Site budget · ${SupplyPlan.cell(site.label)} (#${site.id})\n\n');
    out.append('Option: **$option** · ${buildings.length} buildings '
      + '($housingCount housing, $generalCount general) · '
      + 'footprint ${Numbers.fixed(totalFootprintM2, 1)} m² · floor ${Numbers.fixed(totalFloorAreaM2, 1)} m².\n\n');
    out.append("## Buildings\n\n");
    out.append("| ID | Building | Kind | Footprint m² | Floor m² | Self EUR | Hired EUR | Wall lining | Steel kg | Concrete m³ |\n");
    out.append("| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |\n");
    for (b in buildings) {
      out.append('| ${b.id} | ${SupplyPlan.cell(b.label)} | ${b.kind.rawValue} | '
        + '${Numbers.fixed(b.footprintM2, 1)} | ${Numbers.fixed(b.floorAreaM2, 1)} | '
        + '${SupplyPlan.euros(b.selfHouseEur)} | ${SupplyPlan.euros(b.hiredHouseEur)} | '
        + '${SupplyPlan.euros(b.wallLiningIncVatEur)} | ${Numbers.fixed(b.steelKg, 1)} | '
        + '${Numbers.fixed(b.concreteM3, 2)} |\n');
    }
    out.append('| **Total** | | | **${Numbers.fixed(totalFootprintM2, 1)}** | '
      + '**${Numbers.fixed(totalFloorAreaM2, 1)}** | **${SupplyPlan.euros(totalSelfEur)}** | '
      + '**${SupplyPlan.euros(totalHiredEur)}** | **${SupplyPlan.euros(totalWallLiningEur)}** | '
      + '**${Numbers.fixed(totalSteelKg, 1)}** | **${Numbers.fixed(totalConcreteM3, 2)}** |\n');

    out.append("\n## Site earthworks\n\n");
    if (!earthworks.present) {
      out.append("No site earthworks configured.\n");
    } else {
      out.append('- Total excavation: **${Numbers.fixed(earthworks.totalExcavationM3, 1)} m³** '
        + '(grading cut ${Numbers.fixed(earthworks.gradingCutM3, 1)} m³, '
        + 'foundation excavation +${Numbers.fixed(earthworks.foundationExcavationM3, 1)} m³)\n');
      out.append('- Total fill: **${Numbers.fixed(earthworks.totalFillM3, 1)} m³** '
        + '(formation ${Numbers.fixed(earthworks.formationFillM3, 1)} m³, '
        + 'backfill ${Numbers.fixed(earthworks.backfillM3, 1)} m³)\n');
      out.append('- Buried concrete: **${Numbers.fixed(earthworks.buriedConcreteM3, 1)} m³**'
        + (earthworks.channelCutM3 > 0
        ? ' · drainage channels ${Numbers.fixed(earthworks.channelCutM3, 1)} m³' : "") + "\n");
      final sign = earthworks.netBalanceM3 < 0 ? "-" : "+";
      out.append('- Net soil balance: **$sign${Numbers.fixed(Math.abs(earthworks.netBalanceM3), 1)} m³**\n');
    }

    out.append("\n## Unified quantity accounting\n\n");
    final netKg = account.total("kg", QuantityBasis.Net);
    final netM3 = account.total("m³", QuantityBasis.Net);
    final unresolved = account.unresolved().length;
    out.append('- Accounted items: **${account.items.length}** (unresolved: $unresolved)\n');
    out.append('- Supplied net steel: **${Numbers.fixed(netKg, 2)} kg** · supplied net volume: '
      + '**${Numbers.fixed(netM3, 2)} m³**\n');
    return out.toString();
  }

  static function slug(text:String):String return SupplyBudget.slug(text, "item");

  static function round3(n:Float):Float return SupplyBudget.round3(n);
}
