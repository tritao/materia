import machinekit.component.Bom;
import machinekit.component.BomItem;
import materia.casting.CastingRecordCodec as R;
import materia.project.FileAccess;
import sourcing.SourcingPlan;
import sourcing.SupplierOffer;

/** Tray proposal BOM through the normal BOM/sourcing overlay; not added to the installed machine twice. */
class HobberTrayBom {
  static function csv(value:Null<String>):String {
    var s = value ?? "";
    return '"' + s.split('"').join('""') + '"';
  }
  public static function main():Void {
    var proposal = new HobberTrayProposal(), folder = proposal.folder;
    var data = R.parseJsonObject(proposal.read("tray-bom.json")),
      sources = R.parseJsonObject(proposal.read("tray-anchor-sourcing.json"));
    var lineNotes = R.requireFieldObject(data, "lineNotes", "tray BOM");
    if (R.jsonString(data, "revision") != proposal.revision) throw "Stale tray BOM revision";
    var items = R.jsonArray(data, "items"),
      bom = new Bom(),
      assembly = new machinekit.assembly.MachineAssembly(),
      ids:Map<String, Bool> = [];
    assembly.group("Floor tray");
    var materials:Map<String, Null<String>> = [];
    for (entry in items) {
      var raw = R.requireObject(entry, "tray BOM item");
      var baseItem:BomItem = {
        partNumber: R.jsonString(raw, "partNumber"),
        description: R.jsonString(raw, "description"),
        quantity: R.jsonInteger(raw, "quantity"),
        material: raw.string("material")
      };
      if (ids.exists(baseItem.partNumber)
        || baseItem.quantity <= 0) {
        throw "Tray BOM needs unique positive requirements";
      }
      ids.set(baseItem.partNumber, true);
      materials.set(baseItem.partNumber, baseItem.material);
      var item:BomItem = {
        partNumber: baseItem.partNumber,
        description: baseItem.description,
        quantity: baseItem.quantity,
        material: baseItem.material,
        fingerprint: machinekit.component.BomRevision.fingerprint(materia.project.CanonicalJson.write(baseItem), 1),
        procurement: baseItem.partNumber == "HOBBER-TRAY-SHEET-RECT-V2" ? Make("routing") : Buy(null, null, null),
        maturity: "Assumed",
        requirements: [machinekit.component.Procurement.ProcurementCodec.choice("proposalDescription",
          baseItem.description)],
        measure: baseItem.partNumber == "HOBBER-TRAY-GASKET-TAPE-CANDIDATE" ? {value: 1, unit: "m"} : null
      };
      bom.add(item);
      assembly.addBomItem(item);
      if (!lineNotes.has(item.partNumber))
        throw "BOM quantity needs a unit and review notes";
    }
    var count = proposal.socketCount;
    for (number in [
      R.jsonString(R.requireFieldObject(sources, "requirement", "tray sourcing"), "partNumber"),
      "HOBBER-TRAY-SCREW-ISO4762-M6X25",
      "HOBBER-TRAY-WASHER-14X6.6X1",
      "HOBBER-TRAY-COMPRESSION-SLEEVE-PROPOSAL"
    ]) {
      if (bom.quantity(number) != count) throw 'Hardware quantity mismatch: $number';
    }
    if (bom.quantity("HOBBER-TRAY-SHEET-RECT-V2") != 1 || bom.quantity("HOBBER-TRAY-GASKET-TAPE-CANDIDATE")
      != proposal.gasketPurchaseLengthM) {
      throw "Sheet/gasket quantity mismatch";
    }
    var view =
      machinekit.component.BomJson.parse(materia.project.CanonicalJson.write(assembly.bomDocument("tray-proposal",
      "proposal", "2026-01-01T00:00:00Z"))).procurement;
    var plan = new SourcingPlan(), offers = R.jsonArray(sources, "offers");
    for (entry in offers) {
      var raw = R.requireObject(entry, "tray offer");
      var offer:SupplierOffer = {
        id: R.jsonString(raw, "id"),
        partNumber: R.jsonString(raw, "partNumber"),
        supplierId: R.jsonString(raw, "supplierId"),
        supplierSku: R.jsonString(raw, "supplierSku"),
        productUrl: R.jsonString(raw, "productUrl"),
        observedAt: R.jsonString(raw, "observedAt"),
        currency: R.jsonString(raw, "currency"),
        unitPriceMinor: raw.int("unitPriceMinor"),
        currencyMinorUnit: R.jsonInteger(raw, "currencyMinorUnit"),
        taxBasis: R.jsonString(raw, "taxBasis"),
        inStock: R.jsonBool(raw, "inStock"),
        compatibilityVerified: R.jsonBool(raw, "compatibilityVerified")
      };
      if (!ids.exists(offer.partNumber)) throw 'Unmapped supplier reference ${offer.id}';
      plan.add(offer, SourcingPlan.find(view, offer.partNumber));
    }
    for (entry in R.jsonArray(sources, "selections")) {
      var selection = R.requireObject(entry, "tray selection");
      plan.select(SourcingPlan.find(view, R.jsonString(selection, "partNumber")), R.jsonString(selection, "offerId"));
    }
    var rows = plan.lines(view),
      sleeve = [for (r in rows) if (r.requirement.partNumber == "HOBBER-TRAY-COMPRESSION-SLEEVE-PROPOSAL") r][0];
    if (sleeve.offers.length != 1 || sleeve.offers[0].supplierSku != "007.66.089" || sleeve.offers[0]
      .compatibilityVerified) {
      throw "Spacer candidate must retain its SKU and unverified compatibility";
    }
    var out = folder + "/build/tray-mounting";
    FileAccess.createDirectory(out);
    FileAccess.writeText(out + "/tray-bom-sourced.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        scope: data.field("scope"),
        revision: data.field("revision"),
        status: data.field("status"),
        lines: rows,
        lineNotes: data.field("lineNotes"),
        offerNotes: sources.field("offerNotes"),
        supplierLeads: sources.field("supplierLeads"),
        openItems: data.field("openItems"),
        availabilityPolicy: sources.field("availabilityPolicy")
      }),
      "  "));
    var table =
      ["part_number,description,quantity,unit,material,sourcing_status,supplier_references,source_urls,review_status"];
    for (row in rows) {
      var item = row.requirement, notes = R.requireFieldObject(lineNotes, item.partNumber, "tray line notes");
      table.push([for (v in [
        item.partNumber,
        item.description,
        '${item.quantity.value}',
        R.jsonString(notes, "unit"),
        materials.get(item.partNumber),
        row.status,
        [for (o in row.offers) o.supplierId + ":" + o.supplierSku].join(" | "),
        [for (o in row.offers) o.productUrl].join(" | "),
        R.jsonString(notes, "status")
      ]) csv(v)].join(","));
    }
    FileAccess.writeText(out + "/tray-bom.csv", table.join("\n") + "\n");
    println('Tray BOM: ${rows.length} requirements, ${offers.length} supplier candidates; hardware quantities, units and unverified spacer mapping checked.');
  }
}
