package materia.building.delivery;

import materia.arch.Plan;
import materia.building.HousingCost;
import materia.building.HousingFitout;
import materia.framing.ManufacturingAudit;
import materia.framing.ProductionPlan;
import materia.framing.ResolvedFraming;
import materia.framing.SteelReconciliation;
import materia.supply.SupplyAccounting.AccountedItem;
import materia.supply.SupplyAccounting.MeasuredQuantity;
import materia.supply.SupplyAccounting.QuantityAccount;
import materia.supply.SupplyAccounting.QuantityBasis;
import materia.supply.SupplyAccounting.SupplyStatus;
import materia.supply.SupplyPlan;
import std.collections.ReadonlyArray;

/**
 * Reconciles every modelled steel member, fixing, standard cabinet, cost line and supply item for one revision
 * and one assembly option (`"self"` or `"hired"`).
 */
class HousingAccounting {
  static final steelMemberLines:ReadonlyArray<String> = ["PT02", "PT03", "PT75", "PT76", "PT77"];

  /**
   * When `bars` is supplied, ordered shop bars replace net shop channel pricing, so any positive `PT04` stock-loss
   * allowance fails reconciliation instead of double-counting waste.
   */
  public static function read(plan:Plan, cost:HousingCost, ?bars:ProductionPlan, ?supply:SupplyPlan,
      option:String = "self", revision:String = ""):Result<QuantityAccount, String> {
    if (option != "self" && option != "hired")
      return Err('Unknown assembly option "$option" (expected "self" or "hired")');
    final account = QuantityAccount(revision, option);
    final unselectedGroup = option == "self" ? "03" : "02";

    final frame = ResolvedFraming(plan.building);
    final wallHosts:Map<String, Bool> = [];
    for (run in frame.walls) wallHosts.set(run.storey.id + "/" + run.wall.id, true);
    final audit = bars?.audit ?? ManufacturingAudit.resolve(frame);
    // Verify member-level uniqueness across shop and bought-in roof steel.
    _ = SteelReconciliation(audit);

    if (bars != null) {
      try account.add(AccountedItem("steel/shop-bars", "Ordered shop steel bars",
        MeasuredQuantity(bars.orderedKg, "kg", QuantityBasis.Ordered), SupplyStatus.Supplied("shop-bars")));
    }

    for (family in audit.families) {
      for (part in family.parts) {
        final member = part.entry.member;
        final kg = member.length * family.kgPerMetre / 1000;
        final path = 'steel/shop/${part.storey}/${part.host}/${member.component.id}';
        final isWall = wallHosts.exists(part.storey + "/" + part.host);
        final status = if (bars != null)(if (member.sheetPiece == null) SupplyStatus.Included("shop-bars")
          else SupplyStatus.Supplied("PT03")) else SupplyStatus.Supplied(if (isWall) "PT02" else "PT03");
        try account.add(AccountedItem(path, member.profile, MeasuredQuantity(kg, "kg", QuantityBasis.Net),
          status));
      }
    }

    for (roof in audit.roofs) {
      for (part in roof.parts) {
        final path = 'steel/roof/${roof.roof.spec.level}/${roof.roof.spec.id}/${part.id}';
        final entry = switch part.role {
          case "purlin":
            AccountedItem(path, part.section.profile, MeasuredQuantity(part.kg(), "kg", QuantityBasis.Net),
              SupplyStatus.Supplied("PT75"));
          case "carrier":
            AccountedItem(path, part.section.profile,
              MeasuredQuantity(part.length / 1000, "m", QuantityBasis.Net), SupplyStatus.Supplied("PT77"));
          default:
            AccountedItem(path, part.section.profile, MeasuredQuantity(part.kg(), "kg", QuantityBasis.Net),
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
      final appliesTo = if (loss)(if (bars != null) "steel/shop-bars" else "steel/shop") else "";
      final status = line.group == unselectedGroup || qty == 0
        ? SupplyStatus.NotSupplied
        : SupplyStatus.Supplied(line.id);
      try account.add(AccountedItem('cost/${line.id}', line.label, MeasuredQuantity(qty, line.unit, basis),
        status, loss, appliesTo));
    }

    final rivets = cost.measures.get("rivets");
    if (rivets > 0) {
      try account.add(AccountedItem("fixings/rivets", "Steel rivets",
        MeasuredQuantity(rivets, "units", QuantityBasis.Net), SupplyStatus.Included("PT05")));
    }
    final anchors = cost.measures.get("anchors");
    if (anchors > 0) {
      try account.add(AccountedItem("fixings/anchors", "Base anchors",
        MeasuredQuantity(anchors, "units", QuantityBasis.Net), SupplyStatus.Included("PT05")));
    }

    for (fixture in HousingFitout(plan.building).fixtures) {
      if (fixture.standard()) {
        try account.add(AccountedItem('fitout/cabinet/${fixture.bounds.id}', fixture.label,
          MeasuredQuantity(1, "units", QuantityBasis.Net), SupplyStatus.Included("PT39")));
      }
    }

    if (supply != null) {
      final supplyAccount = try supply.accounting(revision, option);
      for (entry in supplyAccount.unresolved()) {
        try account.add(AccountedItem('supply/${entry.path}', entry.item, entry.quantity,
          SupplyStatus.Unresolved));
      }
    }

    try account.verify();
    return Ok(account);
  }
}
