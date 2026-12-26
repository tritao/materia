package deliverykit;

import archkit.Plan;
import archkit.QuantityExport;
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

/** Configurable labour rates in euros per net m² (ex-VAT) for wall-lining installation and finishing. */
struct LayerLabourRates {
  public final installPerM2:Float = 14.0;
  public final tapeAndJointPerM2:Float = 6.0;
  public final paintPerM2:Float = 8.0;

  public function totalPerM2():Float return installPerM2 + tapeAndJointPerM2 + paintPerM2;

  public function valid():Bool
    return installPerM2.isFinite() && installPerM2 >= 0
      && tapeAndJointPerM2.isFinite() && tapeAndJointPerM2 >= 0
      && paintPerM2.isFinite() && paintPerM2 >= 0;
}

/** Explicit board / lining sheet offer specification used when no external `SupplyCatalog` offer overrides it. */
struct BoardOfferSpec {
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

  /** Standard 1200 × 2500 mm plasterboard sheet priced at €6.00 ex-VAT (€7.38 inc. 23% VAT). */
  public static function standardPlasterboard():BoardOfferSpec
    return new BoardOfferSpec("board", "Plasterboard 12.5 mm", "Standard board 1200x2500", "Default", 1200, 2500, 1,
      6.0, 23.0, 0.0, 1);
}

/** Configuration for `WallLiningBudget.compute`. */
class WallLiningConfig {
  public final rates:LayerLabourRates;
  public final materialRates:Map<String, LayerLabourRates>;
  public final defaultBoard:Null<BoardOfferSpec>;
  public final materialBoards:Map<String, BoardOfferSpec>;
  public final materialProducts:Map<String, String>;
  public final cutWastePercent:Float;
  public final labourVatPercent:Float;
  public final fallbackToAnyBoardOffer:Bool;
  public final extraLossAllowancePercent:Float;
  public final revision:String;
  public final option:String;

  public function new(?rates:LayerLabourRates, ?materialRates:Map<String, LayerLabourRates>,
      ?defaultBoard:BoardOfferSpec, ?materialBoards:Map<String, BoardOfferSpec>,
      ?materialProducts:Map<String, String>, cutWastePercent:Float = 10.0, labourVatPercent:Float = 23.0,
      fallbackToAnyBoardOffer:Bool = true, extraLossAllowancePercent:Float = 0.0, revision:String = "",
      option:String = "wall-linings") {
    this.rates = rates ?? new LayerLabourRates();
    this.materialRates = materialRates ?? new Map();
    this.defaultBoard = defaultBoard;
    this.materialBoards = materialBoards ?? new Map();
    this.materialProducts = materialProducts ?? new Map();
    this.cutWastePercent = cutWastePercent;
    this.labourVatPercent = labourVatPercent;
    this.fallbackToAnyBoardOffer = fallbackToAnyBoardOffer;
    this.extraLossAllowancePercent = extraLossAllowancePercent;
    this.revision = revision;
    this.option = option;
  }

  public function ratesFor(material:String):LayerLabourRates {
    final direct = materialRates.get(material);
    if (direct != null) return direct;
    final lower = material.toLowerCase();
    for (key => value in materialRates) if (key.toLowerCase() == lower) return value;
    return rates;
  }
}

/** One room × lining layer budget row with exact net area around openings, sheet count, waste, materials, and labour. */
struct RoomLayerBudget {
  public final storeyId:String;
  public final storeyLabel:String;
  public final roomId:String;
  public final roomLabel:String;
  public final assemblyId:String;
  public final assemblyLabel:String;
  public final layerId:String;
  public final material:String;
  public final thicknessMm:Float;
  public final netAreaM2:Float;
  public final maxCoverHeightMm:Float;
  public final boardWidthMm:Float;
  public final boardLengthMm:Float;
  public final needsHorizontalJoint:Bool;
  public final orderedSheets:Int;
  public final orderedAreaM2:Float;
  public final wasteAreaM2:Float;
  public final wastePercent:Float;
  public final productId:String;
  public final offerName:String;
  public final supplierName:String;
  public final supplied:Bool;
  public final materialsExVat:Float;
  public final materialsVat:Float;
  public final materialsTotal:Float;
  public final installLabour:Float;
  public final tapeJointLabour:Float;
  public final paintLabour:Float;
  public final labourExVat:Float;
  public final labourVat:Float;
  public final labourTotal:Float;
  public final totalExVat:Float;
  public final totalIncVat:Float;
}

/** Pooled per-material wall-lining rollup (sheets ordered once across all rooms using the same material). */
struct MaterialLayerBudget {
  public final material:String;
  public final productId:String;
  public final productName:String;
  public final offerName:String;
  public final supplierName:String;
  public final supplied:Bool;
  public final roomCount:Int;
  public final netAreaM2:Float;
  public final maxCoverHeightMm:Float;
  public final boardWidthMm:Float;
  public final boardLengthMm:Float;
  public final needsHorizontalJoint:Bool;
  public final orderedSheets:Int;
  public final orderedPacks:Int;
  public final orderedAreaM2:Float;
  public final wasteAreaM2:Float;
  public final wastePercent:Float;
  public final materialsExVat:Float;
  public final materialsVat:Float;
  public final materialsTotal:Float;
  public final installLabour:Float;
  public final tapeJointLabour:Float;
  public final paintLabour:Float;
  public final labourExVat:Float;
  public final labourVat:Float;
  public final labourTotal:Float;
  public final totalExVat:Float;
  public final totalIncVat:Float;
}

/** Per-room wall-lining cost summary across all lining layers applied to that room. */
struct RoomBudgetSummary {
  public final storeyId:String;
  public final roomId:String;
  public final roomLabel:String;
  public final layerCount:Int;
  public final netWallAreaM2:Float;
  public final totalLayerNetAreaM2:Float;
  public final orderedSheets:Int;
  public final materialsTotal:Float;
  public final labourTotal:Float;
  public final totalIncVat:Float;
}

private enum ResolvedBoardSource {
  CatalogOffer(product:ProductInput, offer:OfferInput, supplier:SupplierInput, vat:Float, perEuro:Float, old:Bool);
  ExplicitSpec(spec:BoardOfferSpec);
  MissingOffer;
}

private struct RawRoomLayer {
  public final storeyId:String;
  public final storeyLabel:String;
  public final roomId:String;
  public final roomLabel:String;
  public final assemblyId:String;
  public final assemblyLabel:String;
  public final layerId:String;
  public final material:String;
  public final thicknessMm:Float;
  public final netAreaM2:Float;
  public final maxCoverHeightMm:Float;
}

/**
 * Computes a materials + sheet-count/waste + labour wall-linings budget directly from
 * `bimkit.core.Building.wallFinishes` (net room wall finish areas around openings) and `SupplyKit`
 * board offers, reconciled into `supplykit.SupplyAccounting.QuantityAccount`.
 */
class WallLiningBudget {
  public final buildingLabel:String;
  public final roomLayers:ReadonlyArray<RoomLayerBudget>;
  public final byMaterial:ReadonlyArray<MaterialLayerBudget>;
  public final byRoom:ReadonlyArray<RoomBudgetSummary>;
  public final account:QuantityAccount;
  public final totalNetAreaM2:Float;
  public final totalOrderedAreaM2:Float;
  public final totalOrderedSheets:Int;
  public final totalMaterialsExVat:Float;
  public final totalMaterialsVat:Float;
  public final totalMaterialsIncVat:Float;
  public final totalLabourExVat:Float;
  public final totalLabourVat:Float;
  public final totalLabourIncVat:Float;
  public final grandTotalExVat:Float;
  public final grandTotalIncVat:Float;

  function new(buildingLabel:String, roomLayers:Array<RoomLayerBudget>, byMaterial:Array<MaterialLayerBudget>,
      byRoom:Array<RoomBudgetSummary>, account:QuantityAccount) {
    this.buildingLabel = buildingLabel;
    this.roomLayers = roomLayers;
    this.byMaterial = byMaterial;
    this.byRoom = byRoom;
    this.account = account;

    var net = 0.0, ordered = 0.0, sheets = 0;
    var matEx = 0.0, matVat = 0.0, matInc = 0.0;
    var labEx = 0.0, labVat = 0.0, labInc = 0.0;
    for (m in byMaterial) {
      net += m.netAreaM2;
      ordered += m.orderedAreaM2;
      sheets += m.orderedSheets;
      matEx += m.materialsExVat;
      matVat += m.materialsVat;
      matInc += m.materialsTotal;
      labEx += m.labourExVat;
      labVat += m.labourVat;
      labInc += m.labourTotal;
    }
    totalNetAreaM2 = round6(net);
    totalOrderedAreaM2 = round6(ordered);
    totalOrderedSheets = sheets;
    totalMaterialsExVat = money(matEx);
    totalMaterialsVat = money(matVat);
    totalMaterialsIncVat = money(matInc);
    totalLabourExVat = money(labEx);
    totalLabourVat = money(labVat);
    totalLabourIncVat = money(labInc);
    grandTotalExVat = money(matEx + labEx);
    grandTotalIncVat = money(matInc + labInc);
  }

  /**
   * Computes the wall-linings materials + sheet-count + labour budget for `plan.building`.
   * Reconciles every material layer (`Ordered` full sheets) and room layer (`Net` installed m²)
   * into a verified `QuantityAccount`. Rejects double-counted loss allowances on `Ordered` sheets.
   */
  public static function compute(plan:Plan, ?config:WallLiningConfig, ?catalog:SupplyCatalog,
      ?date:DateTime):Result<WallLiningBudget, String> {
    final cfg = config ?? new WallLiningConfig();
    if (!cfg.rates.valid()) return Err("WallLiningConfig labour rates must be finite and nonnegative");
    for (mat => r in cfg.materialRates) if (!r.valid())
      return Err('Invalid labour rates for material "$mat"');
    if (!cfg.cutWastePercent.isFinite() || cfg.cutWastePercent < 0 || cfg.cutWastePercent > 200)
      return Err("WallLiningConfig.cutWastePercent must be between 0 and 200");
    if (!cfg.labourVatPercent.isFinite() || cfg.labourVatPercent < 0 || cfg.labourVatPercent > 100)
      return Err("WallLiningConfig.labourVatPercent must be between 0 and 100");
    if (!cfg.extraLossAllowancePercent.isFinite() || cfg.extraLossAllowancePercent < 0)
      return Err("WallLiningConfig.extraLossAllowancePercent must be nonnegative");
    if (cfg.defaultBoard != null && !cfg.defaultBoard.valid())
      return Err("WallLiningConfig.defaultBoard has invalid dimensions or pricing");
    for (mat => b in cfg.materialBoards) if (!b.valid())
      return Err('WallLiningConfig board offer for "$mat" has invalid dimensions or pricing');

    final today = date ?? DateTime.now();
    final building = plan.building;

    // 1. Collect all room wall-finish layers deterministically from Building.wallFinishes.
    final rawLayers:Array<RawRoomLayer> = [];
    final roomInfo = new Map<String, {storeyId:String, storeyLabel:String, roomLabel:String}>();
    for (storey in building.storeys) {
      for (space in storey.spaces)
        roomInfo.set(space.id, {storeyId: storey.id, storeyLabel: storey.label, roomLabel: space.label});
      for (poly in storey.polygons)
        roomInfo.set(poly.id, {storeyId: storey.id, storeyLabel: storey.label, roomLabel: poly.label});
    }

    final roomIds = [for (id in building.wallFinishes.keys()) id];
    roomIds.sort((a, b) -> std.Comparison.compare(a, b));

    for (roomId in roomIds) {
      final finish = building.wallFinishes.get(roomId);
      if (finish == null || finish.area <= 0) continue;
      final info = roomInfo.get(roomId) ?? {storeyId: "", storeyLabel: "", roomLabel: roomId};
      final netAreaM2 = finish.area / 1e6;
      var minBottom = Math.POSITIVE_INFINITY;
      var maxTop = Math.NEGATIVE_INFINITY;
      for (part in finish.parts) {
        if (part.bottom < minBottom) minBottom = part.bottom;
        final top = part.bottom + part.height;
        if (top > maxTop) maxTop = top;
      }
      final maxCoverHeightMm = (minBottom.isFinite() && maxTop.isFinite() && maxTop > minBottom)
        ? (maxTop - minBottom) : 0.0;
      for (layer in finish.assembly.layers) {
        final mat = layer.material.trim() != "" ? layer.material.trim() : layer.id;
        rawLayers.push(new RawRoomLayer(info.storeyId, info.storeyLabel, roomId, info.roomLabel,
          finish.assembly.id, finish.assembly.label, layer.id, mat, layer.thickness, netAreaM2, maxCoverHeightMm));
      }
    }

    if (rawLayers.length == 0)
      return Err('Building "${building.label}" has no wallFinishes to budget');

    // 2. Group layers by material so full-sheet ordering and freight are pooled across rooms.
    final byMatRaw = new Map<String, Array<RawRoomLayer>>();
    final matNames:Array<String> = [];
    for (row in rawLayers) {
      final bucket = byMatRaw.get(row.material);
      if (bucket != null) bucket.push(row)
      else {
        matNames.push(row.material);
        byMatRaw.set(row.material, [row]);
      }
    }
    matNames.sort((a, b) -> std.Comparison.compare(a, b));

    final roomLayerBudgets:Array<RoomLayerBudget> = [];
    final materialBudgets:Array<MaterialLayerBudget> = [];
    final account = new QuantityAccount(cfg.revision, cfg.option);

    for (mat in matNames) {
      final rows = byMatRaw.get(mat) ?? [];
      var matNetM2 = 0.0;
      var matMaxCoverMm = 0.0;
      for (r in rows) {
        matNetM2 += r.netAreaM2;
        if (r.maxCoverHeightMm > matMaxCoverMm) matMaxCoverMm = r.maxCoverHeightMm;
      }

      final boardSource = try resolveBoard(mat, cfg, catalog, today);
      final rates = cfg.ratesFor(mat);
      final needWithWasteM2 = matNetM2 * (1.0 + cfg.cutWastePercent / 100.0);

      var productId = "";
      var productName = mat;
      var offerName = "–";
      var supplierName = "–";
      var supplied = false;
      var widthMm = 0.0;
      var lengthMm = 0.0;
      var sheetAreaM2 = 0.0;
      var packSheets = 1;
      var orderedPacks = 0;
      var orderedSheets = 0;
      var orderedAreaM2 = 0.0;
      var matExVat = 0.0;
      var matVat = 0.0;
      var matTotal = 0.0;

      switch boardSource {
        case CatalogOffer(product, offer, supplier, vat, perEuro, old):
          final delivered = DeliveredOffer.price(offer, supplier, offer.price ?? 0.0, needWithWasteM2, perEuro, vat,
            old);
          productId = product.id();
          productName = product.name();
          offerName = offer.name();
          supplierName = supplier.name();
          supplied = true;
          widthMm = offer.width?.amount ?? 0.0;
          lengthMm = offer.length?.amount ?? 0.0;
          sheetAreaM2 = offer.sheet() ?? 0.0;
          packSheets = offer.sheets() > 0 ? offer.sheets() : 1;
          orderedPacks = delivered.packs;
          orderedSheets = orderedPacks * packSheets;
          orderedAreaM2 = orderedSheets * sheetAreaM2;
          matExVat = money(delivered.goods + delivered.freight + delivered.duty);
          matVat = money(delivered.vat);
          matTotal = money(delivered.total());

        case ExplicitSpec(spec):
          productId = spec.productId;
          productName = spec.productName;
          offerName = spec.offerName;
          supplierName = spec.supplierName;
          supplied = true;
          widthMm = spec.widthMm;
          lengthMm = spec.lengthMm;
          sheetAreaM2 = spec.sheetAreaM2();
          packSheets = spec.packSheets;
          final packAreaM2 = sheetAreaM2 * packSheets;
          orderedPacks = Math.ceil(needWithWasteM2 / packAreaM2 - 1e-9).max(spec.minimumPacks);
          orderedSheets = orderedPacks * packSheets;
          orderedAreaM2 = orderedSheets * sheetAreaM2;
          matExVat = money(orderedPacks * spec.packPriceExVat + spec.freightExVat);
          matVat = money(matExVat * spec.vatPercent / 100.0);
          matTotal = money(matExVat + matVat);

        case MissingOffer:
          supplied = false;
      }

      final matWasteM2 = supplied ? Math.max(0.0, orderedAreaM2 - matNetM2) : 0.0;
      final matWastePct = (supplied && matNetM2 > 0) ? (matWasteM2 / matNetM2) * 100.0 : 0.0;
      final matNeedsJoint = supplied && lengthMm > 0 && matMaxCoverMm > lengthMm;

      final matInstallLab = money(matNetM2 * rates.installPerM2);
      final matTapeLab = money(matNetM2 * rates.tapeAndJointPerM2);
      final matPaintLab = money(matNetM2 * rates.paintPerM2);
      final matLabEx = money(matInstallLab + matTapeLab + matPaintLab);
      final matLabVat = money(matLabEx * cfg.labourVatPercent / 100.0);
      final matLabTotal = money(matLabEx + matLabVat);

      materialBudgets.push(new MaterialLayerBudget(mat, productId, productName, offerName, supplierName, supplied,
        rows.length, round6(matNetM2), matMaxCoverMm, widthMm, lengthMm, matNeedsJoint, orderedSheets, orderedPacks,
        round6(orderedAreaM2), round6(matWasteM2), round2(matWastePct), matExVat, matVat, matTotal, matInstallLab,
        matTapeLab, matPaintLab, matLabEx, matLabVat, matLabTotal, money(matExVat + matLabEx),
        money(matTotal + matLabTotal)));

      // 3. Allocate per-room-layer rows with exact net areas and share of pooled material cost + per-room sheet counts.
      for (r in rows) {
        final share = matNetM2 > 0 ? r.netAreaM2 / matNetM2 : 0.0;
        final roomNeedWithWaste = r.netAreaM2 * (1.0 + cfg.cutWastePercent / 100.0);
        final roomSheets = (supplied && sheetAreaM2 > 0) ? Math.ceil(roomNeedWithWaste / sheetAreaM2 - 1e-9) : 0;
        final roomOrderedM2 = supplied ? roomSheets * sheetAreaM2 : 0.0;
        final roomWasteM2 = supplied ? Math.max(0.0, roomOrderedM2 - r.netAreaM2) : 0.0;
        final roomWastePct = (supplied && r.netAreaM2 > 0) ? (roomWasteM2 / r.netAreaM2) * 100.0 : 0.0;
        final roomNeedsJoint = supplied && lengthMm > 0 && r.maxCoverHeightMm > lengthMm;

        final rMatEx = money(matExVat * share);
        final rMatVat = money(matVat * share);
        final rMatTot = money(matTotal * share);
        final rInst = money(r.netAreaM2 * rates.installPerM2);
        final rTape = money(r.netAreaM2 * rates.tapeAndJointPerM2);
        final rPaint = money(r.netAreaM2 * rates.paintPerM2);
        final rLabEx = money(rInst + rTape + rPaint);
        final rLabVat = money(rLabEx * cfg.labourVatPercent / 100.0);
        final rLabTot = money(rLabEx + rLabVat);

        roomLayerBudgets.push(new RoomLayerBudget(r.storeyId, r.storeyLabel, r.roomId, r.roomLabel, r.assemblyId,
          r.assemblyLabel, r.layerId, r.material, r.thicknessMm, round6(r.netAreaM2), r.maxCoverHeightMm, widthMm,
          lengthMm, roomNeedsJoint, roomSheets, round6(roomOrderedM2), round6(roomWasteM2), round2(roomWastePct),
          productId, offerName, supplierName, supplied, rMatEx, rMatVat, rMatTot, rInst, rTape, rPaint, rLabEx,
          rLabVat, rLabTot, money(rMatEx + rLabEx), money(rMatTot + rLabTot)));
      }

      // 4. Reconcile into SupplyAccounting.QuantityAccount:
      //    - Ordered full sheets (QuantityBasis.Ordered) own the material supply.
      //    - Each room's installed net m² (QuantityBasis.Net) is Included under the ordered line (or Unresolved).
      //    - Labour lines carry Net installed m².
      //    - Any extra percentage loss allowance on top of Ordered sheets is explicitly added and rejected by verify()!
      final matKey = slug(mat);
      final orderedPath = 'lining/ordered/$matKey';
      final supplyLine = productId != "" ? productId : 'lining-$matKey';

      if (supplied) {
        try account.add(new AccountedItem(orderedPath,
          '$productName ($orderedSheets sheets, ${Numbers.fixed(matWastePct, 1)}% waste)',
          new MeasuredQuantity(round6(orderedAreaM2), "m²", QuantityBasis.Ordered),
          SupplyStatus.Supplied(supplyLine)));
        for (r in rows) {
          try account.add(new AccountedItem('lining/room/${r.roomId}/${r.layerId}',
            '${r.roomLabel} / ${r.material} (${Numbers.fixed(r.thicknessMm, 0)}mm)',
            new MeasuredQuantity(round6(r.netAreaM2), "m²", QuantityBasis.Net),
            SupplyStatus.Included(supplyLine)));
        }
      } else {
        for (r in rows) {
          try account.add(new AccountedItem('lining/room/${r.roomId}/${r.layerId}',
            '${r.roomLabel} / ${r.material} (${Numbers.fixed(r.thicknessMm, 0)}mm)',
            new MeasuredQuantity(round6(r.netAreaM2), "m²", QuantityBasis.Net),
            SupplyStatus.Unresolved));
        }
      }

      if (cfg.extraLossAllowancePercent > 0 && supplied) {
        final lossArea = round6(matNetM2 * cfg.extraLossAllowancePercent / 100.0);
        try account.add(new AccountedItem('lining/loss/$matKey', 'Extra waste allowance for $mat',
          new MeasuredQuantity(lossArea, "m²", QuantityBasis.Net),
          SupplyStatus.Supplied('lining-loss-$matKey'), true, orderedPath));
      }

      try account.add(new AccountedItem('lining/labour/$matKey/install', '$mat installation labour',
        new MeasuredQuantity(round6(matNetM2), "m²", QuantityBasis.Net),
        rates.installPerM2 > 0 ? SupplyStatus.Supplied('labour-install-$matKey') : SupplyStatus.NotSupplied));
      try account.add(new AccountedItem('lining/labour/$matKey/tape-joint', '$mat tape and jointing labour',
        new MeasuredQuantity(round6(matNetM2), "m²", QuantityBasis.Net),
        rates.tapeAndJointPerM2 > 0 ? SupplyStatus.Supplied('labour-tape-$matKey') : SupplyStatus.NotSupplied));
      try account.add(new AccountedItem('lining/labour/$matKey/paint', '$mat painting labour',
        new MeasuredQuantity(round6(matNetM2), "m²", QuantityBasis.Net),
        rates.paintPerM2 > 0 ? SupplyStatus.Supplied('labour-paint-$matKey') : SupplyStatus.NotSupplied));
    }

    // Rejects double-counted loss allowances on Ordered sheet quantities and validates every Included owner.
    try account.verify();

    roomLayerBudgets.sort((a, b) -> {
      final c1 = std.Comparison.compare(a.roomId, b.roomId);
      return c1 != 0 ? c1 : std.Comparison.compare(a.layerId, b.layerId);
    });

    // 5. Roll up per-room summaries.
    final roomSummaries:Array<RoomBudgetSummary> = [];
    for (roomId in roomIds) {
      final finish = building.wallFinishes.get(roomId);
      if (finish == null || finish.area <= 0) continue;
      final rows = roomLayerBudgets.filter(r -> r.roomId == roomId);
      if (rows.length == 0) continue;
      var totalNet = 0.0, sheets = 0, matTot = 0.0, labTot = 0.0, tot = 0.0;
      for (r in rows) {
        totalNet += r.netAreaM2;
        sheets += r.orderedSheets;
        matTot += r.materialsTotal;
        labTot += r.labourTotal;
        tot += r.totalIncVat;
      }
      roomSummaries.push(new RoomBudgetSummary(rows[0].storeyId, roomId, rows[0].roomLabel, rows.length,
        round6(finish.area / 1e6), round6(totalNet), sheets, money(matTot), money(labTot), money(tot)));
    }

    return Ok(new WallLiningBudget(building.label, roomLayerBudgets, materialBudgets, roomSummaries, account));
  }

  /** Renders a deterministic CSV breakdown by room layer, pooled material layer, and grand total. */
  public function csv():String {
    final rows = [
      "row_type,storey,room_id,room,material,layer_id,thickness_mm,net_m2,max_cover_mm,board_mm,needs_joint,ordered_sheets,ordered_m2,waste_pct,product,offer,materials_ex_vat,materials_vat,materials_eur,install_eur,tape_joint_eur,paint_eur,labour_ex_vat,labour_vat,labour_eur,total_eur"
    ];
    final text = QuantityExport.field;
    for (r in roomLayers) {
      final boardStr = r.supplied ? '${Numbers.fixed(r.boardWidthMm, 0)}x${Numbers.fixed(r.boardLengthMm, 0)}' : "";
      rows.push('room_layer,${text(r.storeyId)},${text(r.roomId)},${text(r.roomLabel)},${text(r.material)},${text(r.layerId)},'
        + '${Numbers.fixed(r.thicknessMm, 0)},${round6(r.netAreaM2)},${Numbers.fixed(r.maxCoverHeightMm, 0)},$boardStr,'
        + '${r.needsHorizontalJoint},${r.orderedSheets},${round6(r.orderedAreaM2)},${r.wastePercent},'
        + '${text(r.productId)},${text(r.offerName)},${r.materialsExVat},${r.materialsVat},${r.materialsTotal},'
        + '${r.installLabour},${r.tapeJointLabour},${r.paintLabour},${r.labourExVat},${r.labourVat},${r.labourTotal},'
        + '${r.totalIncVat}');
    }
    for (m in byMaterial) {
      final boardStr = m.supplied ? '${Numbers.fixed(m.boardWidthMm, 0)}x${Numbers.fixed(m.boardLengthMm, 0)}' : "";
      rows.push('material_total,,,,${text(m.material)},,,${round6(m.netAreaM2)},${Numbers.fixed(m.maxCoverHeightMm, 0)},'
        + '$boardStr,${m.needsHorizontalJoint},${m.orderedSheets},${round6(m.orderedAreaM2)},${m.wastePercent},'
        + '${text(m.productId)},${text(m.offerName)},${m.materialsExVat},${m.materialsVat},${m.materialsTotal},'
        + '${m.installLabour},${m.tapeJointLabour},${m.paintLabour},${m.labourExVat},${m.labourVat},${m.labourTotal},'
        + '${m.totalIncVat}');
    }
    final overallWastePct = totalNetAreaM2 > 0
      ? round2(Math.max(0.0, totalOrderedAreaM2 - totalNetAreaM2) / totalNetAreaM2 * 100.0) : 0.0;
    rows.push('grand_total,,,,,,,${totalNetAreaM2},,,,${totalOrderedSheets},${totalOrderedAreaM2},$overallWastePct,,,'
      + '${totalMaterialsExVat},${totalMaterialsVat},${totalMaterialsIncVat},,,,${totalLabourExVat},${totalLabourVat},'
      + '${totalLabourIncVat},${grandTotalIncVat}');
    return rows.join("\n") + "\n";
  }

  /** Renders a human-readable Markdown summary of rooms, materials, sheet counts, waste %, and labour. */
  public function summary():String {
    final out = new StringBuilder();
    out.append('# Wall-linings budget · ${SupplyPlan.cell(buildingLabel)}\n\n');
    out.append("## By material layer (pooled sheets)\n\n");
    out.append("| Material | Rooms | Net m² | Board | Sheets | Ordered m² | Waste % | Joint | Materials | Labour | Total |\n");
    out.append("| --- | ---: | ---: | --- | ---: | ---: | ---: | --- | ---: | ---: | ---: |\n");
    for (m in byMaterial) {
      final board = m.supplied
        ? '${Numbers.fixed(m.boardWidthMm, 0)}×${Numbers.fixed(m.boardLengthMm, 0)} mm' : "unresolved";
      final joint = !m.supplied ? "–"
        : (m.needsHorizontalJoint ? 'yes (${Numbers.fixed(m.maxCoverHeightMm, 0)} mm)' : "no");
      out.append('| ${SupplyPlan.cell(m.material)} | ${m.roomCount} | ${Numbers.fixed(m.netAreaM2, 2)} | $board | '
        + '${m.orderedSheets} | ${Numbers.fixed(m.orderedAreaM2, 2)} | ${Numbers.fixed(m.wastePercent, 1)}% | $joint | '
        + '${SupplyPlan.euros(m.materialsTotal)} | ${SupplyPlan.euros(m.labourTotal)} | '
        + '${SupplyPlan.euros(m.totalIncVat)} |\n');
    }
    out.append("\n## By room\n\n");
    out.append("| Room | Layers | Net face m² | Layer m² | Sheets | Materials | Labour | Total |\n");
    out.append("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |\n");
    for (r in byRoom) {
      out.append('| ${SupplyPlan.cell(r.roomLabel)} (#${r.roomId}) | ${r.layerCount} | '
        + '${Numbers.fixed(r.netWallAreaM2, 2)} | ${Numbers.fixed(r.totalLayerNetAreaM2, 2)} | ${r.orderedSheets} | '
        + '${SupplyPlan.euros(r.materialsTotal)} | ${SupplyPlan.euros(r.labourTotal)} | '
        + '${SupplyPlan.euros(r.totalIncVat)} |\n');
    }
    out.append('\n**Total:** ${SupplyPlan.euros(grandTotalIncVat)} inc. VAT '
      + '(materials ${SupplyPlan.euros(totalMaterialsIncVat)}, labour ${SupplyPlan.euros(totalLabourIncVat)}, '
      + '$totalOrderedSheets sheets / ${Numbers.fixed(totalOrderedAreaM2, 2)} m² ordered for '
      + '${Numbers.fixed(totalNetAreaM2, 2)} m² net).\n');
    final unresolved = account.unresolved();
    if (unresolved.length > 0) {
      out.append('**Unresolved supply items:** ${unresolved.length} (${unresolved.map(e -> e.path).join(", ")}).\n');
    }
    return out.toString();
  }

  static function resolveBoard(material:String, cfg:WallLiningConfig, catalog:Null<SupplyCatalog>,
      date:DateTime):Result<ResolvedBoardSource, String> {
    final explicitBoard = findMapCaseInsensitive(cfg.materialBoards, material);
    if (explicitBoard != null) return Ok(ExplicitSpec(explicitBoard));

    if (catalog != null) {
      final mappedId = findStringCaseInsensitive(cfg.materialProducts, material);
      if (mappedId != null) {
        final product = catalog.product(mappedId);
        if (product == null) return Err('WallLiningConfig maps material "$material" to unknown product "$mappedId"');
        return selectBestCatalogOffer(catalog, product, date);
      }
      final matched = findMatchingCatalogProduct(catalog, material, cfg.fallbackToAnyBoardOffer);
      if (matched != null) return selectBestCatalogOffer(catalog, matched, date);
      if (cfg.defaultBoard != null) return Ok(ExplicitSpec(cfg.defaultBoard));
      return Ok(MissingOffer);
    }

    return Ok(ExplicitSpec(cfg.defaultBoard ?? BoardOfferSpec.standardPlasterboard()));
  }

  static function findMatchingCatalogProduct(catalog:SupplyCatalog, material:String,
      fallbackAny:Bool):Null<ProductInput> {
    final lower = material.toLowerCase();
    var firstBoard:Null<ProductInput> = null;
    for (category in catalog.input.category) for (product in category.product) {
      if (product.unit != "m²") continue;
      final hasBoardOffer = product.offer.exists(o -> o.sheet() != null && o.price != null && o.suitable);
      if (!hasBoardOffer) continue;
      if (firstBoard == null) firstBoard = product;
      final nameLower = product.name().toLowerCase();
      final idLower = product.id().toLowerCase();
      if (nameLower.contains(lower) || idLower.contains(lower)
        || (lower.contains("plaster") && (nameLower.contains("plaster") || nameLower.contains("gypsum")))
        || (lower.contains("gypsum") && (nameLower.contains("plaster") || nameLower.contains("gypsum")))) {
        return product;
      }
    }
    return fallbackAny ? firstBoard : null;
  }

  static function selectBestCatalogOffer(catalog:SupplyCatalog, product:ProductInput,
      date:DateTime):Result<ResolvedBoardSource, String> {
    var bestOffer:Null<OfferInput> = null;
    var bestSupplier:Null<SupplierInput> = null;
    var bestDelivered:Null<DeliveredOffer> = null;
    var bestPerEuro = 1.0;
    var bestOld = true;

    for (offer in product.offer) {
      if (offer.sheet() == null || !offer.suitable) continue;
      final quote = offer.price;
      final supplier = catalog.supplier(offer.supplier);
      if (quote == null || supplier == null) continue;
      var old = true;
      if (offer.date != "") {
        final parsed = try DateTime.parseIso(offer.date).mapErr(_ -> 'Invalid offer date "${offer.date}"');
        final days = date.secondsSince(parsed) / 86400.0;
        if (days < 0) {
          final iso = date.toIso();
          final sep = iso.find("T");
          final day = sep == null ? iso : iso.slice(iso.startIndex(), sep);
          return Err('Offer "${offer.name()}" is dated after $day');
        }
        old = days > catalog.input.maxAgeDays;
      }
      final perEuro = catalog.perEuro(offer.currency);
      final candidate = DeliveredOffer.price(offer, supplier, quote, offer.packed(), perEuro, catalog.input.vat, old);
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
    if (bestOffer == null || bestSupplier == null) return Ok(MissingOffer);
    return Ok(CatalogOffer(product, bestOffer, bestSupplier, catalog.input.vat, bestPerEuro, bestOld));
  }

  static function findMapCaseInsensitive<T>(map:Map<String, T>, key:String):Null<T> {
    final direct = map.get(key);
    if (direct != null) return direct;
    final lower = key.toLowerCase();
    for (k => v in map) if (k.toLowerCase() == lower) return v;
    return null;
  }

  static function findStringCaseInsensitive(map:Map<String, String>, key:String):Null<String> {
    final direct = map.get(key);
    if (direct != null) return direct;
    final lower = key.toLowerCase();
    for (k => v in map) if (k.toLowerCase() == lower) return v;
    return null;
  }

  static function slug(text:String):String {
    final out = new StringBuilder();
    final lower = text.trim().toLowerCase();
    for (c in lower.codePoints()) {
      final ok = (c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "z".code) || c == "-".code;
      out.appendChar(ok ? c : "-".code);
    }
    final s = out.toString();
    return s == "" ? "layer" : s;
  }

  static function money(n:Float):Float return Math.fround(n * 100.0) / 100.0;
  static function round2(n:Float):Float return Math.fround(n * 100.0) / 100.0;
  static function round6(n:Float):Float return Math.fround(n * 1e6) / 1e6;
}
