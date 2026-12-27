package deliverykit;

import archkit.Plan;
import framingkit.ManufacturingAudit;
import framingkit.ProductionPlan;
import framingkit.ResolvedFraming;
import framingkit.SteelReconciliation;
import supplykit.SupplyAccounting.AccountedItem;
import supplykit.SupplyAccounting.MeasuredQuantity;
import supplykit.SupplyAccounting.QuantityAccount;
import supplykit.SupplyAccounting.QuantityBasis;
import supplykit.SupplyAccounting.SupplyStatus;
import supplykit.SupplyPlan;

/**
 * Reconciles every modelled steel member, fixing, standard cabinet, cost line and supply item for one revision
 * and one assembly option (`"self"` or `"hired"`).
 */
class HousingAccounting {
  static final steelMemberLines = ["PT02", "PT03", "PT75", "PT76", "PT77"];

  /**
   * When `bars` is supplied, ordered shop bars replace net shop channel pricing, so any positive `PT04` stock-loss
   * allowance fails reconciliation instead of double-counting waste.
   */
  public static function read(plan:Plan, cost:HousingCost, ?bars:ProductionPlan, ?supply:SupplyPlan,
      option:String = "self", revision:String = ""):Result<QuantityAccount, String> {
    if (option != "self" && option != "hired")
      return Err('Unknown assembly option "$option" (expected "self" or "hired")');
    final account = new QuantityAccount(revision, option);
    final unselectedGroup = option == "self" ? "03" : "02";

    final frame = new ResolvedFraming(plan.building);
    final wallHosts:Map<String, Bool> = [];
    for (run in frame.walls) wallHosts.set(run.storey.id + "/" + run.wall.id, true);
    final audit = bars?.audit ?? ManufacturingAudit.resolve(frame);
    // Verify member-level uniqueness across shop and bought-in roof steel.
    _ = new SteelReconciliation(audit);

    if (bars != null) {
      try account.add(new AccountedItem("steel/shop-bars", "Ordered shop steel bars",
        new MeasuredQuantity(bars.orderedKg, "kg", QuantityBasis.Ordered), SupplyStatus.Supplied("shop-bars")));
    }

    for (family in audit.families) {
      for (part in family.parts) {
        final member = part.entry.member;
        final kg = member.length * family.kgPerMetre / 1000;
        final path = 'steel/shop/${part.storey}/${part.host}/${member.component.id}';
        final isWall = wallHosts.exists(part.storey + "/" + part.host);
        final status = bars != null
          ? (member.sheetPiece == null ? SupplyStatus.Included("shop-bars") : SupplyStatus.Supplied("PT03"))
          : SupplyStatus.Supplied(isWall ? "PT02" : "PT03");
        try account.add(new AccountedItem(path, member.profile, new MeasuredQuantity(kg, "kg", QuantityBasis.Net),
          status));
      }
    }

    for (roof in audit.roofs) {
      for (part in roof.parts) {
        final path = 'steel/roof/${roof.roof.spec.level}/${roof.roof.spec.id}/${part.id}';
        final entry = switch part.role {
          case "purlin":
            new AccountedItem(path, part.section.profile, new MeasuredQuantity(part.kg(), "kg", QuantityBasis.Net),
              SupplyStatus.Supplied("PT75"));
          case "carrier":
            new AccountedItem(path, part.section.profile,
              new MeasuredQuantity(part.length / 1000, "m", QuantityBasis.Net), SupplyStatus.Supplied("PT77"));
          default:
            new AccountedItem(path, part.section.profile, new MeasuredQuantity(part.kg(), "kg", QuantityBasis.Net),
              SupplyStatus.Supplied("PT76"));
        }
        try account.add(entry);
      }
    }

    for (line in cost.prices.rows) {
      if (steelMemberLines.contains(line.id)) continue;
      final qty = line.quantity(cost.measures);
      final basis = line.quantityBasis();
      final loss = line.isLossAllowance();
      final appliesTo = loss ? (bars != null ? "steel/shop-bars" : "steel/shop") : "";
      final status = line.group == unselectedGroup || qty == 0
        ? SupplyStatus.NotSupplied
        : SupplyStatus.Supplied(line.id);
      try account.add(new AccountedItem('cost/${line.id}', line.label, new MeasuredQuantity(qty, line.unit, basis),
        status, loss, appliesTo));
    }

    final rivets = cost.measures.get("rivets");
    if (rivets > 0) {
      try account.add(new AccountedItem("fixings/rivets", "Steel rivets",
        new MeasuredQuantity(rivets, "units", QuantityBasis.Net), SupplyStatus.Included("PT05")));
    }
    final anchors = cost.measures.get("anchors");
    if (anchors > 0) {
      try account.add(new AccountedItem("fixings/anchors", "Base anchors",
        new MeasuredQuantity(anchors, "units", QuantityBasis.Net), SupplyStatus.Included("PT05")));
    }

    for (fixture in new HousingFitout(plan.building).fixtures) {
      if (fixture.standard()) {
        try account.add(new AccountedItem('fitout/cabinet/${fixture.bounds.id}', fixture.label,
          new MeasuredQuantity(1, "units", QuantityBasis.Net), SupplyStatus.Included("PT39")));
      }
    }

    if (supply != null) {
      final supplyAccount = try supply.accounting(revision, option);
      for (entry in supplyAccount.unresolved()) {
        try account.add(new AccountedItem('supply/${entry.path}', entry.item, entry.quantity,
          SupplyStatus.Unresolved));
      }
    }

    try account.verify();
    return Ok(account);
  }
}
