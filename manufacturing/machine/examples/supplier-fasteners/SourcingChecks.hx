import materia.machine.assembly.MachineAssembly;
import materia.machine.component.BomJson;
import materia.sourcing.SourcingPlan;
import materia.sourcing.SupplierOffer;

/** Sourcing invariants exercised through the public version-one document. */
class SourcingChecks {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function rejected(action:() -> Void):Bool {
    try action() catch (_:Exception) return true;
    return false;
  }
  public static function main():Void run();
  public static function run():Void {
    final fineAssembly = MachineAssembly();
    fineAssembly.addComponent("retainingNut", materia.machine.standard.FinePitchNut());
    final fine = BomJson.parse(materia.project.CanonicalJson.write(fineAssembly.bomDocument("fine-nut", "test",
      "2026-01-01T00:00:00Z")))
      .procurement[0].item;
    check(fine.maturity == "Assumed" && fine.requirements.length == 5,
      "Fine-pitch nut exports dimensions and property class");
    final assembly = MachineAssembly();
    final first = materia.machine.standard.Bushing(8, 12, 10);
    final second = materia.machine.standard.Bushing(10, 14, 10);
    assembly.addBomItem(first.bom, 4);
    assembly.addBomItem(second.bom);
    final json = materia.project.CanonicalJson.write(assembly.bomDocument("sourcing-check", "test",
      "2026-01-01T00:00:00Z"));
    final view = BomJson.parse(json).procurement;
    final item = SourcingPlan.find(view, first.bom.partNumber);
    final other = SourcingPlan.find(view, second.bom.partNumber);
    final plan = SourcingPlan();
    check(plan.lines(view)[0].status == "unselected", "Sourcing must be optional");
    var candidate:SupplierOffer = {
      id: "vallder:example", partNumber: item.partNumber, supplierId: "vallder", supplierSku: "example",
      productUrl: "https://vallder.com/product/example/", observedAt: "2026-10-19T00:00:00Z", currency: "EUR",
      currencyMinorUnit: 2, unitPriceMinor: 26, taxBasis: "unspecified", inStock: false, compatibilityVerified: false
    };
    plan.add(candidate, item);
    candidate = {
      id: candidate.id,
      partNumber: candidate.partNumber,
      supplierId: candidate.supplierId,
      supplierSku: candidate.supplierSku,
      productUrl: candidate.productUrl,
      observedAt: candidate.observedAt,
      currency: candidate.currency,
      currencyMinorUnit: candidate.currencyMinorUnit,
      unitPriceMinor: 999,
      taxBasis: candidate.taxBasis,
      inStock: candidate.inStock,
      compatibilityVerified: candidate.compatibilityVerified
    };
    check(rejected(() -> plan.add(candidate, item)), "Reject duplicate offer identity");
    check(rejected(() -> plan.select(other, candidate.id)), "Reject offers for a different engineering part");
    plan.select(item, candidate.id);
    final lines = plan.lines(view);
    check(lines[0].status == "review_required", "Nominal candidate must stay unverified");
    check(lines[0].estimatedLinePriceMinor == 104, "Minor-unit price uses BOM quantity and stored snapshot");
    check(lines[1].status == "unselected", "Unmapped part must remain visible");
    var selected = lines[0].selected;
    if (selected == null) throw "Expected selected offer";
    selected = {
      id: selected.id,
      partNumber: selected.partNumber,
      supplierId: selected.supplierId,
      supplierSku: selected.supplierSku,
      productUrl: selected.productUrl,
      observedAt: selected.observedAt,
      currency: selected.currency,
      currencyMinorUnit: selected.currencyMinorUnit,
      unitPriceMinor: 800,
      taxBasis: selected.taxBasis,
      inStock: selected.inStock,
      compatibilityVerified: selected.compatibilityVerified
    };
    check(plan.lines(view)[0].estimatedLinePriceMinor == 104, "Export must not mutate stored offers");
    candidate = {
      id: "another-supplier:example",
      partNumber: candidate.partNumber,
      supplierId: "another-supplier",
      supplierSku: candidate.supplierSku,
      productUrl: candidate.productUrl,
      observedAt: candidate.observedAt,
      currency: candidate.currency,
      currencyMinorUnit: candidate.currencyMinorUnit,
      unitPriceMinor: 30,
      taxBasis: candidate.taxBasis,
      inStock: candidate.inStock,
      compatibilityVerified: true
    };
    plan.add(candidate, item);
    plan.select(item, candidate.id);
    check(plan.lines(view)[0].status == "unavailable", "Verified out-of-stock offer remains unavailable");
    check(plan.lines(view)[0].offers.length == 2, "Multiple suppliers share one engineering requirement");
    check(json
      == materia.project.CanonicalJson.write(assembly.bomDocument("sourcing-check", "test", "2026-01-01T00:00:00Z")),
      "Sourcing preserves engineering BOM");
    final changed = BomJson.parse(json).procurement;
    final c0 = changed[0].item;
    changed[0] = {
      item: {
        partNumber: c0.partNumber,
        description: c0.description,
        quantity: c0.quantity,
        material: c0.material,
        typeId: c0.typeId,
        valuesKey: c0.valuesKey,
        familyId: c0.familyId,
        manufacturingVariant: c0.manufacturingVariant,
        manufacturingProcess: c0.manufacturingProcess,
        properties: c0.properties,
        cuts: c0.cuts,
        includedIn: c0.includedIn,
        procurement: c0.procurement,
        maturity: c0.maturity,
        requirements: c0.requirements,
        fingerprint: "different-fingerprint",
        releasedRevision: c0.releasedRevision,
        releaseCurrent: c0.releaseCurrent
      },
      uses: changed[0].uses
    };
    check(rejected(() -> plan.lines(changed)), "Changed fingerprint must orphan the old selection");
    final revised = BomJson.parse(json).procurement;
    final r0 = revised[0].item;
    revised[0] = {
      item: {
        partNumber: r0.partNumber,
        description: r0.description,
        quantity: r0.quantity,
        material: r0.material,
        typeId: r0.typeId,
        valuesKey: r0.valuesKey,
        familyId: r0.familyId,
        manufacturingVariant: r0.manufacturingVariant,
        manufacturingProcess: r0.manufacturingProcess,
        properties: r0.properties,
        cuts: r0.cuts,
        includedIn: r0.includedIn,
        procurement: r0.procurement,
        maturity: r0.maturity,
        requirements: r0.requirements,
        fingerprint: r0.fingerprint,
        releasedRevision: "B",
        releaseCurrent: r0.releaseCurrent
      },
      uses: revised[0].uses
    };
    check(rejected(() -> plan.lines(revised)), "Changed release must orphan the old selection");
    plan.clearSelection(item);
    check(plan.lines(changed)[0].offers.length == 0, "Offers must stay bound to their original fingerprint");
    check(plan.lines(revised)[0].offers.length == 0, "Offers must stay bound to their original release");
    check(plan.lines(view)[0].selected == null, "Supplier selection can be removed");
    candidate = {
      id: "available",
      partNumber: candidate.partNumber,
      supplierId: candidate.supplierId,
      supplierSku: candidate.supplierSku,
      productUrl: candidate.productUrl,
      observedAt: candidate.observedAt,
      currency: candidate.currency,
      currencyMinorUnit: candidate.currencyMinorUnit,
      unitPriceMinor: candidate.unitPriceMinor,
      taxBasis: candidate.taxBasis,
      inStock: true,
      compatibilityVerified: candidate.compatibilityVerified
    };
    plan.add(candidate, item);
    plan.select(item, candidate.id);
    check(plan.lines(view)[0].status == "selected", "Verified available offer resolves selection");
    check(rejected(() -> plan.lines([])), "Reject stale selection after part removal");
  }
}
