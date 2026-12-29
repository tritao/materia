package materia.supply;

import materia.supply.SupplyCatalog.ShipmentInput;
import materia.supply.SupplyPlan.DeliveredOffer;
import materia.supply.SupplyPlan.ProductSupply;
import std.collections.ReadonlyArray;
import std.text.Numbers;

/** One product in a shipment. `offer` includes its share of the freight, and `local` is the same need bought nearby. */
struct ShipmentLine {
  public final product:String;
  public final offer:DeliveredOffer;
  public final local:DeliveredOffer;
  public final volume:Float;
  public final mass:Float;
}

/** The goods for a number of designs, bought together. */
struct ShipmentOrder {
  public final designs:Int;
  public final loads:Int;
  /** Share of the space or the weight limit in use, whichever is higher. */
  public final fill:Float;
  public final lines:Array<ShipmentLine>;

  public function imported():Float return sum(line -> line.offer.total());
  public function local():Float return sum(line -> line.local.total());

  function sum(cost:(ShipmentLine) -> Float):Float {
    var total = 0.0;
    for (line in lines) total += cost(line);
    return total;
  }
}

/** Compares a shared shipment with buying the same goods nearby. The freight is paid for whole loads, full or not. */
class ShipmentPlan {
  static final sizes:ReadonlyArray<Int> = [1, 2, 5, 10];

  public final orders:Array<ShipmentOrder> = [];
  /** Products left out, and why. */
  public final skipped:Array<String> = [];

  function new(final plan:SupplyPlan, public final shipment:ShipmentInput) {}

  public static function read(plan:SupplyPlan):Result<Array<ShipmentPlan>, String> {
    final result:Array<ShipmentPlan> = [];
    for (shipment in plan.catalog.input.shipment) {
      final entry = ShipmentPlan(plan, shipment);
      for (designs in sizes) entry.orders.push(try entry.order(designs));
      result.push(entry);
    }
    return Ok(result);
  }

  function order(designs:Int):Result<ShipmentOrder, String> {
    final lines:Array<ShipmentLine> = [];
    final seen:Array<String> = [];
    var volume = 0.0;
    var mass = 0.0;
    for (part in plan.parts) {
      for (item in part.items) {
        final id = item.supply.product.id();
        if (seen.contains(id)) continue;
        seen.push(id);
        final supply = try plan.supply(id, item.supply.need * designs);
        final line = candidate(supply, designs == 1);
        if (line == null) continue;
        lines.push(line);
        volume += line.volume;
        mass += line.mass;
      }
    }
    final fill = Math.max(volume / shipment.volume, mass / shipment.mass);
    final loads = Math.ceil(fill - 1e-9);
    final freight = loads * shipment.freight / plan.catalog.perEuro(shipment.currency);
    final charges = loads * shipment.charges;
    var weight = 0.0;
    for (line in lines) weight += load(line);
    final loaded:Array<ShipmentLine> = [];
    for (line in lines) {
      final share = load(line) / weight;
      final offer = try plan.deliver(line.offer.offer, line.offer.need, freight * share, charges * share);
      if (offer != null) loaded.push(line.with(offer:));
    }
    return Ok(ShipmentOrder(designs, loads, loads == 0 ? 0.0 : fill / loads, loaded));
  }

  /** The part of one load that a line fills, by space or weight. */
  function load(line:ShipmentLine):Float
    return Math.max(line.volume / shipment.volume, line.mass / shipment.mass);

  /** A product joins only if it saves money before freight. Otherwise it cannot help to pay for the load. */
  function candidate(supply:ProductSupply, report:Bool):Null<ShipmentLine> {
    var best:Null<DeliveredOffer> = null;
    var found = false;
    var duty = true;
    for (entry in supply.offers) {
      final offer = entry.offer;
      if (offer.shipment != shipment.header.id || !offer.suitable) continue;
      found = true;
      if (entry.supplier.customs() && offer.duty == null) duty = false;
      else if (best == null || entry.total() < best.total()) best = entry;
    }
    if (!found) return null;
    final name = supply.product.name();
    final local = supply.best(true);
    function skip(reason:String):Null<ShipmentLine> {
      if (report) skipped.push('**$name.** $reason');
      return null;
    }
    if (best == null) return skip(duty ? "No price" : "Its duty is not known");
    if (local == null) return skip("No complete local price to compare with");
    if (best.total() >= local.total()) {
      return skip('${SupplyPlan.euros(best.total())} for ${best.packs} packs before freight, against '
        + '${SupplyPlan.euros(local.total())} here');
    }
    return ShipmentLine(name, best, local, best.packs * (best.offer.volume ?? 0),
      best.packs * (best.offer.mass ?? 0));
  }

  public static function report(plans:Array<ShipmentPlan>):String {
    final euros = SupplyPlan.euros;
    final out = ["# Shared shipments"];
    for (entry in plans) {
      final shipment = entry.shipment;
      out.push("");
      out.push('## ${SupplyPlan.cell(shipment.name())}');
      out.push("");
      out.push('Prices on ${entry.plan.day()}, including duty and ${entry.plan.catalog.input.vat}% VAT. ${shipment.basis}');
      out.push("");
      out.push("| Designs | Loads | Full | Imported | Bought here | Saving | Goods |");
      out.push("| ---: | ---: | ---: | ---: | ---: | ---: | --- |");
      for (order in entry.orders) {
        out.push('| ${order.designs} | ${order.loads} | ${Numbers.fixed(order.fill * 100, 0)}% | '
          + '${euros(order.imported())} | ${euros(order.local())} | ${euros(order.local() - order.imported())} | '
          + '${order.lines.map(line -> SupplyPlan.cell(line.product)).join(", ")} |');
      }
      final first = entry.orders[0];
      if (first.lines.length > 0) {
        out.push("");
        out.push("What one design puts in:");
        out.push("");
        out.push("| Product | Packs | m³ | kg | Imported | Bought here | Check |");
        out.push("| --- | ---: | ---: | ---: | ---: | ---: | --- |");
      }
      for (line in first.lines) {
        out.push('| ${SupplyPlan.cell(line.product)} | ${line.offer.packs} | '
          + '${Numbers.fixed(line.volume, 2)} | ${Numbers.fixed(line.mass, 0)} | ${euros(line.offer.total())} | '
          + '${euros(line.local.total())} | ${line.offer.flags().filter(flag -> flag != "in a shipment").join(", ")} |');
      }
      if (entry.skipped.length > 0) {
        out.push("");
        out.push("Left out:");
        out.push("");
        for (line in entry.skipped) out.push('- $line');
      }
    }
    return out.join("\n") + "\n";
  }
}
