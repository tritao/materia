import machinekit.component.Bom;
import machinekit.component.BomItem;
import sourcing.SourcingPlan;
import sourcing.SupplierOffer;

/** Tray proposal BOM through the normal BOM/sourcing overlay; not added to the installed machine twice. */
class HobberTrayBom {
  static function csv(value:Dynamic):String {
    var s = value == null ? "" : '$value';
    return '"' + s.split('"').join('""') + '"';
  }
  static function rows(value:Null<Array<Dynamic>>, what:String):Array<Dynamic>
    return value ?? throw 'Tray sourcing data has no $what';

  static function text(value:Null<String>, what:String):String
    return value ?? throw 'Tray sourcing data has no $what';

  public static function main():Void {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/machines/flexspline-hobber/studies/data/tray-bom.json").isOk()) {
      var parent = ({var _p = std.fs.Path.of(root).parent();
      _p == null ? "" : _p.toString();
      });
      if (parent == root || parent.length == 0) throw "Cannot find tray BOM";
      root = parent;
    }
    var folder = root + "/machines/flexspline-hobber";
    var data:Dynamic =
      cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(folder + "/studies/data/tray-bom.json").unwrap());
    var sources:Dynamic =
      cadkit.parametric.DocumentCodec
      .parseJson(std.fs.Files.readText(folder + "/studies/data/tray-anchor-sourcing.json").unwrap());
    var proposal:Dynamic =
      cadkit.parametric.DocumentCodec
      .parseJson(std.fs.Files.readText(folder + "/studies/data/tray-mounting-proposal.json").unwrap());
    if (data.revision != proposal.revision) throw "Stale tray BOM revision";
    var items = rows(data.items, "items"),
      bom = new Bom(),
      assembly = new machinekit.assembly.MachineAssembly(),
      ids:Map<String, Bool> = [];
    assembly.group("Floor tray");
    var materials:Map<String, Null<String>> = [];
    for (raw in items) {
      var baseItem:BomItem = {
        partNumber: text(raw.partNumber, "partNumber"),
        description: text(raw.description, "description"),
        quantity: raw.quantity,
        material: raw.material
      };
      if (ids.exists(baseItem.partNumber)
        || baseItem.quantity <= 0) throw "Tray BOM needs unique positive requirements";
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
      if (!materia.casting.CastingRecordCodec.has(data.lineNotes, item.partNumber))
        throw "BOM quantity needs a unit and review notes";
    }
    var count:Int = proposal.sockets.count;
    for (number in [
      text(sources.requirement.partNumber, "requirement part number"),
      "HOBBER-TRAY-SCREW-ISO4762-M6X25",
      "HOBBER-TRAY-WASHER-14X6.6X1",
      "HOBBER-TRAY-COMPRESSION-SLEEVE-PROPOSAL"
    ]) if (bom.quantity(number) != count) throw 'Hardware quantity mismatch: $number';
    if (bom.quantity("HOBBER-TRAY-SHEET-RECT-V2") != 1 || bom.quantity("HOBBER-TRAY-GASKET-TAPE-CANDIDATE")
      != proposal.gasket.suggestedPurchaseLengthM) throw "Sheet/gasket quantity mismatch";
    var view =
      machinekit.component.BomJson.parse(materia.project.CanonicalJson.write(assembly.bomDocument("tray-proposal",
      "proposal", "2026-01-01T00:00:00Z"))).procurement;
    var plan = new SourcingPlan(), offers = rows(sources.offers, "offers");
    for (raw in offers) {
      var offer:SupplierOffer = {
        id: text(raw.id, "id"),
        partNumber: text(raw.partNumber, "partNumber"),
        supplierId: text(raw.supplierId, "supplierId"),
        supplierSku: text(raw.supplierSku, "supplierSku"),
        productUrl: text(raw.productUrl, "productUrl"),
        observedAt: text(raw.observedAt, "observedAt"),
        currency: text(raw.currency, "currency"),
        unitPriceMinor: raw.unitPriceMinor,
        currencyMinorUnit: raw.currencyMinorUnit,
        taxBasis: text(raw.taxBasis, "taxBasis"),
        inStock: raw.inStock,
        compatibilityVerified: raw.compatibilityVerified
      };
      if (!ids.exists(offer.partNumber)) throw 'Unmapped supplier reference ${offer.id}';
      plan.add(offer, SourcingPlan.find(view, offer.partNumber));
    }
    var selections = rows(sources.selections, "selections");
    for (selection in selections) plan.select(SourcingPlan.find(view,
      text(selection.partNumber, "selected part number")),
      text(selection.offerId, "selected offer"));
    var lines = plan.lines(view),
      sleeve = [for (r in lines) if (r.requirement.partNumber == "HOBBER-TRAY-COMPRESSION-SLEEVE-PROPOSAL") r][0];
    if (sleeve.offers.length != 1 || sleeve.offers[0].supplierSku != "007.66.089" || sleeve.offers[0]
      .compatibilityVerified) throw "Spacer candidate must retain its SKU and unverified compatibility";
    var out = folder + "/build/tray-mounting";
    std.fs.Files.createDirectory(out).unwrap();
    std.fs.Files.writeText(out + "/tray-bom-sourced.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        scope: data.scope,
        revision: data.revision,
        status: data.status,
        lines: lines,
        lineNotes: data.lineNotes,
        offerNotes: sources.offerNotes,
        supplierLeads: sources.supplierLeads,
        openItems: data.openItems,
        availabilityPolicy: sources.availabilityPolicy
      }),
      "  ")).unwrap();
    var table =
      ["part_number,description,quantity,unit,material,sourcing_status,supplier_references,source_urls,review_status"];
    for (row in lines) {
      var item = row.requirement, notes = materia.casting.CastingRecordCodec.field(data.lineNotes, item.partNumber);
      table.push([for (v in [
        item.partNumber,
        item.description,
        '${item.quantity.value}',
        materia.casting.CastingRecordCodec.string(notes, "unit"),
        materials.get(item.partNumber),
        row.status,
        [for (o in row.offers) o.supplierId + ":" + o.supplierSku].join(" | "),
        [for (o in row.offers) o.productUrl].join(" | "),
        materia.casting.CastingRecordCodec.string(notes, "status")
      ]) csv(v)].join(","));
    }
    std.fs.Files.writeText(out + "/tray-bom.csv", table.join("\n") + "\n").unwrap();
    println('Tray BOM: ${lines.length} requirements, ${offers.length} supplier candidates; hardware quantities, units and unverified spacer mapping checked.');
  }
}
