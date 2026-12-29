import materia.casting.CastingRecordCodec as R;
import materia.machine.component.Bom;
import materia.machine.component.BomItem;
import materia.project.FileAccess;
import materia.sourcing.SourcingPlan;
import materia.sourcing.SupplierOffer;

/** Tray proposal BOM through the normal BOM/sourcing overlay; not added to the installed machine twice. */
class HobberTrayBom {
  static function csv(value:Null<String>):String {
    final s = value ?? "";
    return '"' + s.split('"').join('""') + '"';
  }
  public static function main():Void {
    final proposal = HobberTrayProposal();
    final folder = proposal.folder;
    final data = R.parseJsonObject(proposal.read("tray-bom.json"));
    final sources = R.parseJsonObject(proposal.read("tray-anchor-sourcing.json"));
    final lineNotes = R.requireFieldObject(data, "lineNotes", "tray BOM");
    if (R.jsonString(data, "revision") != proposal.revision) throw "Stale tray BOM revision";
    final items = R.jsonArray(data, "items");
    final bom = Bom();
    final assembly = materia.machine.assembly.MachineAssembly();
    final ids:Map<String, Bool> = [];
    assembly.group("Floor tray");
    final materials:Map<String, Null<String>> = [];
    for (entry in items) {
      final raw = R.requireObject(entry, "tray BOM item");
      final baseItem:BomItem = {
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
      final item:BomItem = {
        partNumber: baseItem.partNumber,
        description: baseItem.description,
        quantity: baseItem.quantity,
        material: baseItem.material,
        fingerprint: materia.machine.component.BomRevision.fingerprint(materia.project.CanonicalJson.write(baseItem),
          1),
        procurement: baseItem.partNumber == "HOBBER-TRAY-SHEET-RECT-V2" ? Make("routing") : Buy(null, null, null),
        maturity: "Assumed",
        requirements: [materia.machine.component.Procurement.ProcurementCodec.choice("proposalDescription",
          baseItem.description)],
        measure: baseItem.partNumber == "HOBBER-TRAY-GASKET-TAPE-CANDIDATE" ? {value: 1, unit: "m"} : null
      };
      bom.add(item);
      assembly.addBomItem(item);
      if (!lineNotes.has(item.partNumber))
        throw "BOM quantity needs a unit and review notes";
    }
    final count = proposal.socketCount;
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
    final view =
      materia.machine.component.BomJson.parse(materia.project.CanonicalJson.write(assembly.bomDocument("tray-proposal",
      "proposal", "2026-01-01T00:00:00Z"))).procurement;
    final plan = SourcingPlan();
    final offers = R.jsonArray(sources, "offers");
    for (entry in offers) {
      final raw = R.requireObject(entry, "tray offer");
      final offer:SupplierOffer = {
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
      final selection = R.requireObject(entry, "tray selection");
      plan.select(SourcingPlan.find(view, R.jsonString(selection, "partNumber")), R.jsonString(selection, "offerId"));
    }
    final rows = plan.lines(view);
    final sleeve = [for (r in rows) if (r.requirement.partNumber == "HOBBER-TRAY-COMPRESSION-SLEEVE-PROPOSAL") r][0];
    if (sleeve.offers.length != 1 || sleeve.offers[0].supplierSku != "007.66.089" || sleeve.offers[0]
      .compatibilityVerified) {
      throw "Spacer candidate must retain its SKU and unverified compatibility";
    }
    final out = folder + "/build/tray-mounting";
    FileAccess.createDirectory(out);
    FileAccess.writeText(out + "/tray-bom-sourced.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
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
    final table =
      ["part_number,description,quantity,unit,material,sourcing_status,supplier_references,source_urls,review_status"];
    for (row in rows) {
      final item = row.requirement;
      final notes = R.requireFieldObject(lineNotes, item.partNumber, "tray line notes");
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
