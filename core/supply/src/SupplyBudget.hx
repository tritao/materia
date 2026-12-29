package materia.supply;

import materia.supply.SupplyAccounting.AccountedItem;
import materia.supply.SupplyAccounting.MeasuredQuantity;
import materia.supply.SupplyAccounting.QuantityAccount;
import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyAccounting.SupplyStatus;
import materia.supply.SupplyCatalog.OfferInput;
import materia.supply.SupplyCatalog.ProductInput;
import materia.supply.SupplyCatalog.SupplierInput;
import materia.supply.SupplyPlan.DeliveredOffer;
import materia.supply.SupplyPlan.PartSupply;
import std.collections.ReadonlyArray;
import std.text.Numbers;
import std.text.StringBuilder;
import std.time.DateTime;

/** Best usable catalog offer resolved for one product and required quantity. */
struct CatalogOfferMatch {
  public final product:ProductInput;
  public final offer:OfferInput;
  public final supplier:SupplierInput;
  public final delivered:DeliveredOffer;
  public final vat:Float;
  public final perEuro:Float;
  public final old:Bool;
}

/** Explicit sheet/board offer specification used when pricing sheet goods outside a `SupplyCatalog`. */
struct SheetOrderSpec {
  public final productId:String;
  public final productName:String;
  public final offerName:String;
  public final supplierName:String;
  public final widthMm:Float;
  public final lengthMm:Float;
  public final packSheets:Int = 1;
  public final packPriceExVat:Float;
  public final vatPercent:Float = 23.0;
  public final freightExVat:Float = 0.0;
  public final minimumPacks:Int = 1;

  public function sheetAreaM2():Float return widthMm * lengthMm / 1e6;

  public function valid():Bool
    return productId.trim() != "" && widthMm.isFinite() && widthMm > 0 && lengthMm.isFinite() && lengthMm > 0
      && packSheets >= 1 && packPriceExVat.isFinite() && packPriceExVat >= 0
      && vatPercent.isFinite() && vatPercent >= 0 && freightExVat.isFinite() && freightExVat >= 0 && minimumPacks >= 1;
}

/** Computed whole-pack / whole-sheet order with waste and VAT totals. */
struct SheetOrderQuote {
  public final productId:String;
  public final productName:String;
  public final offerName:String;
  public final supplierName:String;
  public final widthMm:Float;
  public final lengthMm:Float;
  public final sheetAreaM2:Float;
  public final packSheets:Int;
  public final orderedPacks:Int;
  public final orderedSheets:Int;
  public final orderedAreaM2:Float;
  public final wasteAreaM2:Float;
  public final wastePercent:Float;
  public final materialsExVat:Float;
  public final materialsVat:Float;
  public final materialsIncVat:Float;
}

/** Material cost of one supply part from one market. `total` leaves out `missing` items. */
struct MarketCost {
  public final total:Float;
  public final missing:Array<String>;
  public final old:Bool;
}

/** Target budget allowance line against which a `SupplyPlan` part is compared. */
struct AllowanceTarget {
  public final quantity:Float;
  public final unit:String;
  public final rate:Float;
  public final allowance:Float;
}

/** Comparison of one budgeted allowance (split into labour, sundries, and materials) against market offers. */
struct AllowanceComparison {
  public final supply:PartSupply;
  public final quantity:Float;
  public final unit:String;
  public final allowance:Float;
  public final labour:Float;
  public final sundries:Float;
  public final contracted:Float;
  public final local:MarketCost;
  public final imported:MarketCost;

  public function materials():Float return allowance - labour - sundries;
}

/** One priced budget line item carrying net vs ordered quantities, waste %, materials, labour, and sundries. */
struct BudgetLine {
  public final category:String;
  public final id:String;
  public final label:String;
  public final unit:String;
  public final netQuantity:Float;
  public final orderedQuantity:Float;
  public final wastePercent:Float;
  public final basis:QuantityBasis;
  public final materialRateExVat:Float;
  public final labourRateExVat:Float;
  public final sundriesRateExVat:Float;
  public final materialsExVat:Float;
  public final materialsVat:Float;
  public final materialsIncVat:Float;
  public final labourExVat:Float;
  public final labourVat:Float;
  public final labourIncVat:Float;
  public final sundriesExVat:Float;
  public final sundriesVat:Float;
  public final sundriesIncVat:Float;
  public final totalExVat:Float;
  public final totalIncVat:Float;
  public final supplyLine:String;
}

/** Per-category rollup inside a `SupplyBudget`. */
struct BudgetCategoryRollup {
  public final category:String;
  public final title:String;
  public final lineCount:Int;
  public final materialsExVat:Float;
  public final materialsVat:Float;
  public final materialsIncVat:Float;
  public final labourExVat:Float;
  public final labourVat:Float;
  public final labourIncVat:Float;
  public final sundriesExVat:Float;
  public final sundriesVat:Float;
  public final sundriesIncVat:Float;
  public final totalExVat:Float;
  public final totalIncVat:Float;
}

/** Specification for an ordered-material budget line with waste and net labour/sundries. */
typedef OrderedLineSpec = {
  category:String,
  id:String,
  label:String,
  unit:String,
  netQuantity:Float,
  orderedQuantity:Float,
  materialRateExVat:Float,
  labourRateExVat:Float,
  vatPercent:Float,
  supplyLine:String,
  orderedPath:String,
  netPath:String,
  labourPath:String,
  ?sundriesRateExVat:Float,
  ?sundriesPath:String
}

/** Specification for a direct-material budget line with explicit material totals and labour/sundries. */
typedef DirectLineSpec = {
  category:String,
  id:String,
  label:String,
  unit:String,
  quantity:Float,
  basis:QuantityBasis,
  materialRateExVat:Float,
  materialsExVat:Float,
  materialsVat:Float,
  materialsIncVat:Float,
  labourRateExVat:Float,
  vatPercent:Float,
  supplyLine:String,
  itemPath:String,
  labourPath:String,
  ?labourLabel:String,
  ?sundriesRateExVat:Float
}

/**
 * Domain-agnostic builder that accumulates materials, waste, explicit labour, sundries, and VAT
 * lines alongside a single verified `QuantityAccount`. Shared by AEC buildings/sites and non-AEC
 * workshops or machines.
 */
class SupplyBudgetBuilder {
  public final lines:Array<BudgetLine> = [];
  public final account:QuantityAccount;

  public function new(revision:String = "", option:String = "default") {
    account = QuantityAccount(revision, option);
  }

  /**
   * Adds a line priced on an `Ordered` material quantity (with waste %) and `Net` labour/sundries,
   * recording ordered supply, included net geometry, and labour entries in `account`.
   */
  public function addOrderedLine(spec:OrderedLineSpec):Result<BudgetLine, String> {
    final sundriesRateExVat = spec.sundriesRateExVat ?? 0.0;
    final sundriesPath = spec.sundriesPath ?? "";
    final vatRate = spec.vatPercent / 100.0;
    final wastePct = spec.netQuantity > 0
      ? SupplyBudget.round2(Math.max(0.0, spec.orderedQuantity - spec.netQuantity) / spec.netQuantity * 100.0) : 0.0;
    final matEx = SupplyBudget.money(spec.orderedQuantity * spec.materialRateExVat);
    final matVat = SupplyBudget.money(matEx * vatRate);
    final matInc = SupplyBudget.money(matEx + matVat);
    final labEx = SupplyBudget.money(spec.netQuantity * spec.labourRateExVat);
    final labVat = SupplyBudget.money(labEx * vatRate);
    final labInc = SupplyBudget.money(labEx + labVat);
    final sunEx = SupplyBudget.money(spec.netQuantity * sundriesRateExVat);
    final sunVat = SupplyBudget.money(sunEx * vatRate);
    final sunInc = SupplyBudget.money(sunEx + sunVat);
    final line = BudgetLine(spec.category, spec.id, spec.label, spec.unit, SupplyBudget.round6(spec.netQuantity),
      SupplyBudget.round6(spec.orderedQuantity), wastePct, QuantityBasis.Ordered,
      SupplyBudget.round2(spec.materialRateExVat), SupplyBudget.round2(spec.labourRateExVat),
      SupplyBudget.round2(sundriesRateExVat), matEx, matVat, matInc, labEx, labVat, labInc, sunEx, sunVat, sunInc,
      SupplyBudget.money(matEx + labEx + sunEx), SupplyBudget.money(matInc + labInc + sunInc), spec.supplyLine);
    lines.push(line);

    try account.add(AccountedItem(spec.orderedPath, '${spec.label} (ordered)',
      MeasuredQuantity(line.orderedQuantity, spec.unit, QuantityBasis.Ordered),
      SupplyStatus.Supplied(spec.supplyLine)));
    try account.add(AccountedItem(spec.netPath, '${spec.label} (net geometry)',
      MeasuredQuantity(line.netQuantity, spec.unit, QuantityBasis.Net), SupplyStatus.Included(spec.supplyLine)));
    try account.add(AccountedItem(spec.labourPath, '${spec.label} labour',
      MeasuredQuantity(line.netQuantity, 'labour/${spec.unit}', QuantityBasis.Net),
      spec.labourRateExVat > 0 ? SupplyStatus.Supplied('labour-${spec.id}') : SupplyStatus.NotSupplied));
    if (sundriesPath != "") {
      try account.add(AccountedItem(sundriesPath, '${spec.label} sundries',
        MeasuredQuantity(line.netQuantity, 'sundries/${spec.unit}', QuantityBasis.Net),
        sundriesRateExVat > 0 ? SupplyStatus.Supplied('sundries-${spec.id}') : SupplyStatus.NotSupplied));
    }
    return Ok(line);
  }

  /**
   * Adds a line with explicit material totals (e.g. from a catalog `DeliveredOffer` or direct unit rate)
   * and labour/sundries on a `Net` or `Lot` basis, recording material and labour entries in `account`.
   */
  public function addDirectLine(spec:DirectLineSpec):Result<BudgetLine, String> {
    final labourLabel = spec.labourLabel ?? "";
    final sundriesRateExVat = spec.sundriesRateExVat ?? 0.0;
    final vatRate = spec.vatPercent / 100.0;
    final labEx = SupplyBudget.money(spec.quantity * spec.labourRateExVat);
    final labVat = SupplyBudget.money(labEx * vatRate);
    final labInc = SupplyBudget.money(labEx + labVat);
    final sunEx = SupplyBudget.money(spec.quantity * sundriesRateExVat);
    final sunVat = SupplyBudget.money(sunEx * vatRate);
    final sunInc = SupplyBudget.money(sunEx + sunVat);
    final roundedQty = SupplyBudget.round6(spec.quantity);
    final line = BudgetLine(spec.category, spec.id, spec.label, spec.unit, roundedQty, roundedQty, 0.0, spec.basis,
      SupplyBudget.round2(spec.materialRateExVat), SupplyBudget.round2(spec.labourRateExVat),
      SupplyBudget.round2(sundriesRateExVat), SupplyBudget.money(spec.materialsExVat),
      SupplyBudget.money(spec.materialsVat), SupplyBudget.money(spec.materialsIncVat), labEx, labVat, labInc, sunEx,
      sunVat, sunInc, SupplyBudget.money(spec.materialsExVat + labEx + sunEx),
      SupplyBudget.money(spec.materialsIncVat + labInc + sunInc), spec.supplyLine);
    lines.push(line);

    try account.add(AccountedItem(spec.itemPath, spec.label, MeasuredQuantity(roundedQty, spec.unit, spec.basis),
      SupplyStatus.Supplied(spec.supplyLine)));
    try account.add(AccountedItem(spec.labourPath, labourLabel != "" ? labourLabel : '${spec.label} labour',
      MeasuredQuantity(roundedQty, 'labour/${spec.unit}', QuantityBasis.Net),
      spec.labourRateExVat > 0 ? SupplyStatus.Supplied('labour-${spec.id}') : SupplyStatus.NotSupplied));
    return Ok(line);
  }

  /** Appends an already-priced line (such as a merged sub-budget line) without touching `account`. */
  public function addPrecomputedLine(line:BudgetLine):Void lines.push(line);

  /** Records a percentage stock-loss allowance in `account` (rejected by `verify` if targeting `Ordered`/`Lot`). */
  public function addLossAllowance(path:String, label:String, quantity:Float, unit:String, supplyLine:String,
      appliesTo:String):Result<Void, String>
    return account.add(AccountedItem(path, label,
      MeasuredQuantity(SupplyBudget.round6(quantity), unit, QuantityBasis.Net),
      SupplyStatus.Supplied(supplyLine), true, appliesTo));

  /** Merges a child `QuantityAccount` into this budget's account. */
  public function mergeAccount(other:QuantityAccount, prefix:String = "", linePrefix:String = ""):Result<Void, String>
    return account.merge(other, prefix, linePrefix);

  /** Verifies `account` and produces an immutable `SupplyBudget` rolled up in `categoryOrder`. */
  public function build(categoryOrder:Array<String>,
      categoryTitles:Map<String, String>):Result<SupplyBudget, String> {
    try account.verify();
    final orderedCategories = categoryOrder.copy();
    for (line in lines) {
      if (!orderedCategories.contains(line.category)) orderedCategories.push(line.category);
    }

    final byCategory:Array<BudgetCategoryRollup> = [];
    for (cat in orderedCategories) {
      final subset = lines.filter(l -> l.category == cat);
      if (subset.length == 0) continue;
      var matEx = 0.0;
      var matVat = 0.0;
      var matInc = 0.0;
      var labEx = 0.0;
      var labVat = 0.0;
      var labInc = 0.0;
      var sunEx = 0.0;
      var sunVat = 0.0;
      var sunInc = 0.0;
      for (l in subset) {
        matEx += l.materialsExVat;
        matVat += l.materialsVat;
        matInc += l.materialsIncVat;
        labEx += l.labourExVat;
        labVat += l.labourVat;
        labInc += l.labourIncVat;
        sunEx += l.sundriesExVat;
        sunVat += l.sundriesVat;
        sunInc += l.sundriesIncVat;
      }
      byCategory.push(BudgetCategoryRollup(cat, categoryTitles.get(cat) ?? cat, subset.length,
        SupplyBudget.money(matEx), SupplyBudget.money(matVat), SupplyBudget.money(matInc), SupplyBudget.money(labEx),
        SupplyBudget.money(labVat), SupplyBudget.money(labInc), SupplyBudget.money(sunEx), SupplyBudget.money(sunVat),
        SupplyBudget.money(sunInc), SupplyBudget.money(matEx + labEx + sunEx),
        SupplyBudget.money(matInc + labInc + sunInc)));
    }
    return Ok(SupplyBudget(account.revision, account.option, lines.copy(), byCategory, account));
  }
}

/**
 * Reconciled, domain-agnostic budget rollup combining materials, waste, labour, sundries, VAT,
 * and a verified `QuantityAccount`.
 */
class SupplyBudget {
  public final lines:ReadonlyArray<BudgetLine>;
  public final byCategory:ReadonlyArray<BudgetCategoryRollup>;

  public final totalMaterialsExVat:Float;
  public final totalMaterialsVat:Float;
  public final totalMaterialsIncVat:Float;
  public final totalLabourExVat:Float;
  public final totalLabourVat:Float;
  public final totalLabourIncVat:Float;
  public final totalSundriesExVat:Float;
  public final totalSundriesVat:Float;
  public final totalSundriesIncVat:Float;
  public final grandTotalExVat:Float;
  public final grandTotalIncVat:Float;

  internal function new(public final revision:String, public final option:String, lines:Array<BudgetLine>,
      byCategory:Array<BudgetCategoryRollup>, public final account:QuantityAccount) {
    this.lines = lines;
    this.byCategory = byCategory;

    var matEx = 0.0;
    var matVat = 0.0;
    var matInc = 0.0;
    var labEx = 0.0;
    var labVat = 0.0;
    var labInc = 0.0;
    var sunEx = 0.0;
    var sunVat = 0.0;
    var sunInc = 0.0;
    for (c in byCategory) {
      matEx += c.materialsExVat;
      matVat += c.materialsVat;
      matInc += c.materialsIncVat;
      labEx += c.labourExVat;
      labVat += c.labourVat;
      labInc += c.labourIncVat;
      sunEx += c.sundriesExVat;
      sunVat += c.sundriesVat;
      sunInc += c.sundriesIncVat;
    }
    totalMaterialsExVat = money(matEx);
    totalMaterialsVat = money(matVat);
    totalMaterialsIncVat = money(matInc);
    totalLabourExVat = money(labEx);
    totalLabourVat = money(labVat);
    totalLabourIncVat = money(labInc);
    totalSundriesExVat = money(sunEx);
    totalSundriesVat = money(sunVat);
    totalSundriesIncVat = money(sunInc);
    grandTotalExVat = money(matEx + labEx + sunEx);
    grandTotalIncVat = money(matInc + labInc + sunInc);
  }

  public function category(key:String):Null<BudgetCategoryRollup>
    return byCategory.find(c -> c.category == key);

  /** Renders a deterministic CSV breakdown of all lines, category rollups, and grand total. */
  public function csv(grandTotalLabel:String = ""):String {
    final rows = [
      "row_type,category,id,label,unit,net_qty,ordered_qty,waste_pct,basis,materials_ex_vat,materials_vat,materials_eur,labour_ex_vat,labour_vat,labour_eur,total_ex_vat,total_eur,supply_line"
    ];
    for (l in lines) {
      rows.push('line,${csvField(l.category)},${csvField(l.id)},${csvField(l.label)},${csvField(l.unit)},'
        + '${round6(l.netQuantity)},${round6(l.orderedQuantity)},${l.wastePercent},${l.basis.rawValue},'
        + '${l.materialsExVat},${l.materialsVat},${l.materialsIncVat},${l.labourExVat},${l.labourVat},'
        + '${l.labourIncVat},${l.totalExVat},${l.totalIncVat},${csvField(l.supplyLine)}');
    }
    for (c in byCategory) {
      rows.push('category_total,${csvField(c.category)},,${csvField(c.title)},,,,,,,${c.materialsExVat},'
        + '${c.materialsVat},${c.materialsIncVat},${c.labourExVat},${c.labourVat},${c.labourIncVat},'
        + '${c.totalExVat},${c.totalIncVat},');
    }
    rows.push('grand_total,,,${csvField(grandTotalLabel)},,,,,,,${totalMaterialsExVat},${totalMaterialsVat},'
      + '${totalMaterialsIncVat},${totalLabourExVat},${totalLabourVat},${totalLabourIncVat},${grandTotalExVat},'
      + '${grandTotalIncVat},');
    return rows.join("\n") + "\n";
  }

  /** Renders a human-readable Markdown summary of categories, line items, and totals. */
  public function summary(title:String, subtitle:String = ""):String {
    final out = StringBuilder();
    out.append('# ${SupplyPlan.cell(title)}\n\n');
    if (subtitle.trim() != "") out.append('$subtitle\n\n');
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
      out.append('| ${SupplyPlan.cell(l.category)} | ${SupplyPlan.cell(l.label)} | '
        + '${Numbers.fixed(l.netQuantity, 2)} ${l.unit} | ${Numbers.fixed(l.orderedQuantity, 2)} ${l.unit} | '
        + '${Numbers.fixed(l.wastePercent, 1)}% | ${SupplyPlan.euros(l.materialsIncVat)} | '
        + '${SupplyPlan.euros(l.labourIncVat)} | ${SupplyPlan.euros(l.totalIncVat)} |\n');
    }
    final unresolved = account.unresolved().length;
    out.append('\n**Total:** ${SupplyPlan.euros(grandTotalIncVat)} inc. VAT '
      + '(${SupplyPlan.euros(grandTotalExVat)} ex-VAT · '
      + '${account.items.length} accounted items, $unresolved unresolved).\n');
    return out.toString();
  }

  /**
   * Selects the best usable delivered offer for `product` at `need` on `date`.
   * Current prices win over old ones, then the lowest delivered unit price wins.
   */
  public static function bestCatalogOffer(catalog:SupplyCatalog, product:ProductInput, need:Float, date:DateTime,
      sheetsOnly:Bool = false, rejectFutureDate:Bool = true):Result<Null<CatalogOfferMatch>, String> {
    var best:Null<CatalogOfferMatch> = null;
    for (offer in product.offer) {
      if (!offer.suitable) continue;
      if (sheetsOnly && offer.sheet() == null) continue;
      final quote = offer.price;
      final supplier = catalog.supplier(offer.supplier);
      if (quote == null || supplier == null) continue;
      var old = true;
      if (offer.date != "") {
        final parsed = try DateTime.parseIso(offer.date).mapErr(_ -> 'Invalid offer date "${offer.date}"');
        final days = date.secondsSince(parsed) / 86400.0;
        if (days < 0) {
          if (rejectFutureDate) {
            final iso = date.toIso();
            final sep = iso.find("T");
            final day = sep == null ? iso : iso.slice(iso.startIndex(), sep);
            return Err('Offer "${offer.name()}" is dated after $day');
          }
          continue;
        }
        old = days > catalog.input.maxAgeDays;
      }
      final perEuro = catalog.perEuro(offer.currency);
      final evalNeed = need > 0 ? need : offer.packed();
      final candidate = DeliveredOffer.price(offer, supplier, quote, evalNeed, {
        perEuro: perEuro,
        vat: catalog.input.vat,
        old: old
      });
      if (!candidate.usable()) continue;
      final better = best == null
        || (old == best.old ? candidate.unit() < best.delivered.unit() : !old);
      if (better) {
        best = CatalogOfferMatch(product, offer, supplier, candidate, catalog.input.vat, perEuro, old);
      }
    }
    return Ok(best);
  }

  /** Computes whole-pack and whole-sheet quantities, waste %, and VAT totals from an explicit `SheetOrderSpec`. */
  public static function orderSheets(spec:SheetOrderSpec, netAreaM2:Float, cutWastePercent:Float):SheetOrderQuote {
    final sheetArea = spec.sheetAreaM2();
    final packArea = sheetArea * spec.packSheets;
    final needWithWaste = netAreaM2 * (1.0 + cutWastePercent / 100.0);
    final orderedPacks = Math.ceil(needWithWaste / packArea - 1e-9).max(spec.minimumPacks);
    final orderedSheets = orderedPacks * spec.packSheets;
    final orderedArea = orderedSheets * sheetArea;
    final wasteArea = Math.max(0.0, orderedArea - netAreaM2);
    final wastePct = netAreaM2 > 0 ? (wasteArea / netAreaM2) * 100.0 : 0.0;
    final matEx = money(orderedPacks * spec.packPriceExVat + spec.freightExVat);
    final matVat = money(matEx * spec.vatPercent / 100.0);
    final matInc = money(matEx + matVat);
    return SheetOrderQuote(spec.productId, spec.productName, spec.offerName, spec.supplierName, spec.widthMm,
      spec.lengthMm, sheetArea, spec.packSheets, orderedPacks, orderedSheets, orderedArea, wasteArea, wastePct, matEx,
      matVat, matInc);
  }

  /** Computes whole-pack and whole-sheet quantities, waste %, and delivered VAT totals from a catalog match. */
  public static function orderCatalogSheets(match:CatalogOfferMatch, netAreaM2:Float,
      cutWastePercent:Float):SheetOrderQuote {
    final needWithWaste = netAreaM2 * (1.0 + cutWastePercent / 100.0);
    final delivered = DeliveredOffer.price(match.offer, match.supplier, match.offer.price ?? 0.0, needWithWaste, {
      perEuro: match.perEuro,
      vat: match.vat,
      old: match.old
    });
    final widthMm = match.offer.width?.amount ?? 0.0;
    final lengthMm = match.offer.length?.amount ?? 0.0;
    final sheetArea = match.offer.sheet() ?? 0.0;
    final packSheets = match.offer.sheets() > 0 ? match.offer.sheets() : 1;
    final orderedPacks = delivered.packs;
    final orderedSheets = orderedPacks * packSheets;
    final orderedArea = orderedSheets * sheetArea;
    final wasteArea = Math.max(0.0, orderedArea - netAreaM2);
    final wastePct = netAreaM2 > 0 ? (wasteArea / netAreaM2) * 100.0 : 0.0;
    final matEx = money(delivered.goods + delivered.freight + delivered.duty);
    final matVat = money(delivered.vat);
    final matInc = money(delivered.total());
    return SheetOrderQuote(match.product.id(), match.product.name(), match.offer.name(), match.supplier.name(),
      widthMm, lengthMm, sheetArea, packSheets, orderedPacks, orderedSheets, orderedArea, wasteArea, wastePct, matEx,
      matVat, matInc);
  }

  /** Compares every costed part in `plan` against budget allowances supplied by `lookup`. */
  public static function compareAllowances(plan:SupplyPlan,
      lookup:(String) -> Null<AllowanceTarget>):Result<Array<AllowanceComparison>, String> {
    final result:Array<AllowanceComparison> = [];
    final settings = plan.catalog.input;
    for (row in plan.parts) {
      final part = row.part;
      if (part.cost == "") continue;
      final target = lookup(part.cost);
      if (target == null) return Err('Unknown cost line ${part.cost}');
      if (part.labour + part.sundries > target.rate)
        return Err('${part.cost} splits more than its ${target.rate} allowance');
      final labour = money(target.quantity * part.labour);
      final sundries = money(target.quantity * part.sundries);
      final materials = target.allowance - labour - sundries;
      final contracted = part.contract ? materials * (100 + settings.contractVat) / (100 + settings.vat) : materials;
      result.push(AllowanceComparison(row, target.quantity, target.unit, target.allowance, labour, sundries,
        contracted, marketCost(row, true), marketCost(row, false)));
    }
    return Ok(result);
  }

  /** Computes the local or imported market material cost for one supply part. */
  public static function marketCost(row:PartSupply, local:Bool):MarketCost {
    var total = 0.0;
    var old = false;
    final missing:Array<String> = [];
    for (entry in row.items) {
      final best = entry.supply.best(local);
      if (best == null) {
        missing.push(entry.item.name());
      }
      else {
        total += best.unit() * entry.need;
        if (best.old) old = true;
      }
    }
    return MarketCost(money(total), missing, old);
  }

  /** Renders a Markdown comparison table of budgeted allowances vs local and imported market offers. */
  public static function renderAllowances(plan:SupplyPlan, rows:Array<AllowanceComparison>):String {
    final settings = plan.catalog.input;
    final euros = SupplyPlan.euros;
    final out = [
      '# Allowances and offers · ${SupplyPlan.cell(settings.header.labels[0])}',
      "",
      'Compared on ${plan.day()}. Prices older than ${settings.maxAgeDays} days or without a date are old. '
        + 'All amounts include ${settings.vat}% VAT except the contracted column.',
      "",
      '| Part | Quantity | Allowance | Labour | Sundries | Materials | Contracted at ${settings.contractVat}% | Best PT/ES | Best import |',
      "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"
    ];
    for (row in rows) {
      final part = row.supply.part;
      final items = row.supply.items.length;
      final contracted = part.contract ? euros(row.contracted) : "–";
      out.push('| ${part.cost} ${SupplyPlan.cell(part.name())} | ${Numbers.fixed(row.quantity, 2)} ${row.unit} | '
        + '${euros(row.allowance)} | ${euros(row.labour)} | ${euros(row.sundries)} | ${euros(row.materials())} | '
        + '$contracted | ${marketCell(row.local, items)} | ${marketCell(row.imported, items)} |');
    }
    out.push("");
    out.push("## Where each split comes from");
    out.push("");
    for (row in rows) out.push('- **${row.supply.part.cost}.** ${row.supply.part.basis}');
    return out.join("\n") + "\n";
  }

  static function marketCell(cost:MarketCost, items:Int):String {
    final priced = items - cost.missing.length;
    if (priced == 0) return "–";
    final note = cost.old ? " · old price" : "";
    final total = SupplyPlan.euros(cost.total);
    return priced == items ? total + note : '$total for $priced of $items$note';
  }

  public static function money(n:Float):Float return n.roundTo(2);
  public static function round2(n:Float):Float return n.roundTo(2);
  public static function round3(n:Float):Float return n.roundTo(3);
  public static function round6(n:Float):Float return n.roundTo(6);

  public static function slug(text:String, fallback:String = "item"):String {
    final out = StringBuilder();
    final lower = text.trim().toLowerCase();
    for (c in lower.codePoints()) {
      final ok = (c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "z".code) || c == "-".code;
      out.appendChar(ok ? c : "-".code);
    }
    final s = out.toString();
    return s == "" ? fallback : s;
  }

  public static function csvField(text:String):String
    return text.contains(",") || text.contains('"') || text.contains("\n") || text.contains("\r")
      ? '"' + text.replace('"', '""') + '"' : text;
}
