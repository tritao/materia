package deliverykit;

import archkit.Plan;
import archkit.QuantityExport;
import bimkit.core.QuantitySchedule;
import bimkit.core.Site;
import deliverykit.HousingCost.HousingPrices;
import deliverykit.WallLiningBudget.WallLiningConfig;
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
import supplykit.SupplyPlan;

/** Pricing model applied to a placed building on a multi-building site. */
enum BuildingBudgetKind:String {
  /** Residential building priced with the Pataias housing catalogue and HousingAccounting. */
  Housing = "housing";
  /** Non-housing building rolled up from wall-lining budgets (when present) and QuantitySchedule quantities. */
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

/**
 * Multi-building site budget and unified QuantityAccount across all placed buildings and shared earthworks.
 * Prefixes every building's accounted items with `building/<id>/` so paths stay unique and quantities never double-count.
 */
class SiteBudget {
  public final site:Site;
  public final revision:String;
  public final option:String;
  public final buildings:ReadonlyArray<BuildingBudgetEntry>;
  public final earthworks:SiteEarthworksSummary;
  public final account:QuantityAccount;
  public final totalFootprintM2:Float;
  public final totalFloorAreaM2:Float;
  public final totalSelfEur:Float;
  public final totalHiredEur:Float;
  public final totalWallLiningEur:Float;
  public final totalSteelKg:Float;
  public final totalConcreteM3:Float;
  public final housingCount:Int;
  public final generalCount:Int;

  function new(site:Site, revision:String, option:String, buildings:Array<BuildingBudgetEntry>,
      earthworks:SiteEarthworksSummary, account:QuantityAccount, totalFootprintM2:Float, totalFloorAreaM2:Float,
      totalSelfEur:Float, totalHiredEur:Float, totalWallLiningEur:Float, totalSteelKg:Float, totalConcreteM3:Float,
      housingCount:Int, generalCount:Int) {
    this.site = site;
    this.revision = revision;
    this.option = option;
    this.buildings = buildings;
    this.earthworks = earthworks;
    this.account = account;
    this.totalFootprintM2 = totalFootprintM2;
    this.totalFloorAreaM2 = totalFloorAreaM2;
    this.totalSelfEur = totalSelfEur;
    this.totalHiredEur = totalHiredEur;
    this.totalWallLiningEur = totalWallLiningEur;
    this.totalSteelKg = totalSteelKg;
    this.totalConcreteM3 = totalConcreteM3;
    this.housingCount = housingCount;
    this.generalCount = generalCount;
  }

  /** Compute a site-wide budget and unified reconciled QuantityAccount for a loaded SiteDocument. */
  public static function compute(doc:SiteDocument, ?prices:HousingPrices, option:String = "self",
      ?wallConfig:WallLiningConfig, ?catalog:SupplyCatalog, ?date:DateTime,
      revision:String = ""):Result<SiteBudget, String> {
    if (option != "self" && option != "hired")
      return Err('Unknown assembly option "$option" (expected "self" or "hired")');
    final resolvedPrices = prices ?? try HousingPrices.parse(HousingPrices.defaults());
    final resolvedWallCfg = wallConfig ?? new WallLiningConfig();
    final resolvedDate = date ?? DateTime.now();
    final site = doc.site;
    final account = new QuantityAccount(revision, option);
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
      final lining = tryWallLining(plan, resolvedWallCfg, catalog, resolvedDate);
      final liningTotal = lining?.grandTotalIncVat ?? 0.0;

      switch HousingMeasures.read(plan) {
        case Ok(measures):
          final cost = new HousingCost(measures, resolvedPrices);
          final buildingAccount = try HousingAccounting.read(plan, cost, option: option, revision: revision);
          try mergeScoped(account, buildingAccount, placed.id);
          final selfEur = cost.get("self_house");
          final hiredEur = cost.get("hired_house");
          final steelKg = measures.get("steel_kg") + measures.get("purlin_kg") + measures.get("roof_beam_kg");
          final concreteM3 = measures.get("raft_m3");
          entries.push(new BuildingBudgetEntry(placed.id, placed.displayLabel(), Housing, footprint, floor, cost,
            lining, selfEur, hiredEur, liningTotal, steelKg, concreteM3, "Pataias housing catalogue"));
          totalSelf = HousingCost.money(totalSelf + selfEur);
          totalHired = HousingCost.money(totalHired + hiredEur);
          totalSteel += steelKg;
          totalConcrete += concreteM3;
          housingCount++;
        case Err(_):
          final concreteM3 = foundationConcreteM3(plan);
          final linedMaterials:Map<String, Bool> = [];
          if (lining != null && lining.byRoom.length > 0) {
            try mergeScoped(account, lining.account, placed.id);
            for (m in lining.byMaterial) linedMaterials.set(m.material.toLowerCase(), true);
          }
          try addScheduleQuantities(account, placed.id, plan, linedMaterials);
          final selfEur = liningTotal;
          final note = lining != null && lining.byRoom.length > 0
            ? "General building (wall linings + schedule quantities)"
            : "General building (schedule quantities only)";
          entries.push(new BuildingBudgetEntry(placed.id, placed.displayLabel(), General, footprint, floor, null,
            lining, selfEur, selfEur, liningTotal, 0.0, concreteM3, note));
          totalSelf = HousingCost.money(totalSelf + selfEur);
          totalHired = HousingCost.money(totalHired + selfEur);
          totalConcrete += concreteM3;
          generalCount++;
      }

      totalFootprint += footprint;
      totalFloor += floor;
      totalWallLining = HousingCost.money(totalWallLining + liningTotal);
    }

    final earthworks = summariseEarthworks(site);
    try addEarthworksAccount(account, earthworks);
    try account.verify();

    return Ok(new SiteBudget(site, revision, option, entries, earthworks, account, totalFootprint, totalFloor,
      totalSelf, totalHired, totalWallLining, totalSteel, totalConcrete, housingCount, generalCount));
  }

  static function tryWallLining(plan:Plan, cfg:WallLiningConfig, catalog:Null<SupplyCatalog>,
      date:DateTime):Null<WallLiningBudget> {
    return switch WallLiningBudget.compute(plan, cfg, catalog, date) {
      case Ok(budget): budget.byRoom.length > 0 ? budget : null;
      case Err(_): null;
    };
  }

  static function foundationConcreteM3(plan:Plan):Float {
    var volume = 0.0;
    final b = plan.building;
    final raft = b.raft;
    if (raft != null) volume += raft.volume() / 1e9;
    final strip = b.foundation;
    if (strip != null) volume += strip.volume() / 1e9;
    for (pad in b.pads) for (part in pad.parts) volume += part.volume() / 1e9;
    return volume;
  }

  static function mergeScoped(target:QuantityAccount, source:QuantityAccount, buildingId:String):Result<Void, String> {
    final pathPrefix = 'building/$buildingId/';
    final linePrefix = '$buildingId:';
    for (entry in source.items) {
      final path = pathPrefix + entry.path;
      final status = switch entry.status {
        case Supplied(line):
          SupplyStatus.Supplied(linePrefix + line);
        case Included(owner):
          source.byPath(owner) != null
            ? SupplyStatus.Included(pathPrefix + owner)
            : SupplyStatus.Included(linePrefix + owner);
        case NotSupplied:
          SupplyStatus.NotSupplied;
        case Unresolved:
          SupplyStatus.Unresolved;
      };
      final appliesTo = if (entry.appliesTo == "") {
        "";
      } else if (source.byPath(entry.appliesTo) != null
        || source.items.exists(other -> other.path.startsWith(entry.appliesTo + "/"))) {
        pathPrefix + entry.appliesTo;
      } else {
        linePrefix + entry.appliesTo;
      };
      try target.add(new AccountedItem(path, entry.item, entry.quantity, status, entry.lossAllowance, appliesTo));
    }
    return Ok();
  }

  static function addScheduleQuantities(account:QuantityAccount, buildingId:String, plan:Plan,
      linedMaterials:Map<String, Bool>):Result<Void, String> {
    final summary = new QuantitySchedule(plan.building).summarize();
    final usedSlugs:Map<String, Int> = [];
    for (row in summary.rows) {
      if (linedMaterials.exists(row.name.toLowerCase())) continue;
      final baseSlug = slug(row.key == "" ? row.name : row.key);
      final count = (usedSlugs.get(baseSlug) ?? 0) + 1;
      usedSlugs.set(baseSlug, count);
      final uniqueSlug = count == 1 ? baseSlug : '$baseSlug-$count';
      final pathBase = 'building/$buildingId/schedule/$uniqueSlug';
      final line = '$buildingId:schedule';
      if (row.volumeM3 > 1e-9) {
        try account.add(new AccountedItem('$pathBase/volume', row.name,
          new MeasuredQuantity(row.volumeM3, "m³", QuantityBasis.Net), SupplyStatus.Supplied(line)));
      } else if (row.netLayerM2 > 1e-9) {
        try account.add(new AccountedItem('$pathBase/area', row.name,
          new MeasuredQuantity(row.netLayerM2, "m²", QuantityBasis.Net), SupplyStatus.Supplied(line)));
      } else if (row.lengthM > 1e-9) {
        try account.add(new AccountedItem('$pathBase/length', row.name,
          new MeasuredQuantity(row.lengthM, "m", QuantityBasis.Net), SupplyStatus.Supplied(line)));
      }
    }
    return Ok();
  }

  static function summariseEarthworks(site:Site):SiteEarthworksSummary {
    final work = site.earthworks;
    if (work == null)
      return new SiteEarthworksSummary(false, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
    final stages = work.stages;
    final gradingCut = stages == null ? work.cutM3 : stages.gradingCutM3;
    final foundationCut = stages == null ? 0.0 : stages.extraCutM3();
    final totalExc = stages == null ? work.cutM3 : stages.excavationM3;
    final formationFill = stages == null ? work.fillM3 : stages.formationFillM3;
    final backfill = stages == null ? 0.0 : stages.backfillM3;
    final totalFill = stages == null ? work.fillM3 : stages.placedM3();
    final buriedConcrete = stages == null ? 0.0 : stages.foundationM3;
    return new SiteEarthworksSummary(true, gradingCut, foundationCut, totalExc, formationFill, backfill, totalFill,
      buriedConcrete, work.channelM3, work.balanceM3(), work.excavationAreaM2, work.outsideM2, work.platformOutsideM2);
  }

  static function addEarthworksAccount(account:QuantityAccount, work:SiteEarthworksSummary):Result<Void, String> {
    if (!work.present) return Ok();
    final excPath = "site/earthworks/excavation";
    final fillPath = "site/earthworks/fill";
    if (work.totalExcavationM3 > 1e-9) {
      try account.add(new AccountedItem(excPath, "Site total excavation",
        new MeasuredQuantity(work.totalExcavationM3, "m³", QuantityBasis.Net),
        SupplyStatus.Supplied("site-earthworks")));
      if (work.gradingCutM3 > 1e-9)
        try account.add(new AccountedItem("site/earthworks/grading-cut", "Site grading cut",
          new MeasuredQuantity(work.gradingCutM3, "m³", QuantityBasis.Net), SupplyStatus.Included(excPath)));
      if (work.foundationExcavationM3 > 1e-9)
        try account.add(new AccountedItem("site/earthworks/foundation-excavation", "Site foundation excavation",
          new MeasuredQuantity(work.foundationExcavationM3, "m³", QuantityBasis.Net),
          SupplyStatus.Included(excPath)));
      if (work.channelCutM3 > 1e-9)
        try account.add(new AccountedItem("site/earthworks/channel-cut", "Drainage channel cut",
          new MeasuredQuantity(work.channelCutM3, "m³", QuantityBasis.Net), SupplyStatus.Included(excPath)));
    }
    if (work.totalFillM3 > 1e-9) {
      try account.add(new AccountedItem(fillPath, "Site total placed fill",
        new MeasuredQuantity(work.totalFillM3, "m³", QuantityBasis.Net), SupplyStatus.Supplied("site-earthworks")));
      if (work.formationFillM3 > 1e-9)
        try account.add(new AccountedItem("site/earthworks/formation-fill", "Site formation fill",
          new MeasuredQuantity(work.formationFillM3, "m³", QuantityBasis.Net), SupplyStatus.Included(fillPath)));
      if (work.backfillM3 > 1e-9)
        try account.add(new AccountedItem("site/earthworks/backfill", "Foundation backfill",
          new MeasuredQuantity(work.backfillM3, "m³", QuantityBasis.Net), SupplyStatus.Included(fillPath)));
    }
    if (work.excavationAreaM2 > 1e-9) {
      try account.add(new AccountedItem("site/earthworks/excavation-area", "Merged excavation footprint",
        new MeasuredQuantity(work.excavationAreaM2, "m²", QuantityBasis.Net),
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
    final out = new StringBuilder();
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

  static function slug(text:String):String {
    final out = new StringBuilder();
    final lower = text.trim().toLowerCase();
    for (i in 0...lower.length) {
      final c = lower.charCodeAt(i) ?? 0;
      final ok = (c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "z".code) || c == "-".code;
      out.append(ok ? lower.charAt(i) : "-");
    }
    final s = out.toString();
    return s == "" ? "item" : s;
  }

  static function round3(n:Float):Float return Math.fround(n * 1000.0) / 1000.0;
}
