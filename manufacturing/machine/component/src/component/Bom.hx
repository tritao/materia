package materia.machine.component;

import materia.machine.component.BomItem.BomProperties;
import materia.machine.panels.LaminatedPanel.PanelProperty;

/** Aggregates bill-of-materials lines by part number. */
class Bom {
  final byPartNumber:Map<String, BomItem> = [];
  final order:Array<String> = [];
  final includedOwners:Array<String> = [];

  public function new() {}

  public function add(item:BomItem, quantity:Int = 1):Void {
    if (item.partNumber == null || item.partNumber == "") throw "BOM item needs a part number";
    if (quantity <= 0) throw 'BOM quantity for "${item.partNumber}" must be positive';
    final existing = byPartNumber.get(item.partNumber);
    if (existing == null) {
      byPartNumber.set(item.partNumber,
        {
          partNumber: item.partNumber,
          description: item.description,
          quantity: item.quantity * quantity,
          material: item.material,
          familyId: item.familyId,
          manufacturingVariant: item.manufacturingVariant,
          manufacturingProcess: item.manufacturingProcess,
          typeId: item.typeId,
          valuesKey: item.valuesKey,
          fingerprint: item.fingerprint,
          procurement: item.procurement,
          maturity: item.maturity,
          requirements: materia.machine.component.Procurement.ProcurementCodec.copyRequirements(item.requirements),
          properties: copyPanel(item.properties),
          measure: copyMeasure(item.measure), cuts: copyCuts(item.cuts)
        });
      order.push(item.partNumber);
    } else {
      if (existing.description != item.description
        || existing.material != item.material || existing.typeId != item.typeId || existing.valuesKey != item.valuesKey
        || existing.fingerprint != item.fingerprint || existing.maturity != item.maturity
        || materia.project.CanonicalJson.write(existing.procurement)
        != materia.project.CanonicalJson.write(item.procurement)
        || materia.project.CanonicalJson.write(existing.requirements)
        != materia.project.CanonicalJson
        .write(materia.machine.component.Procurement.ProcurementCodec.copyRequirements(item.requirements))
        || materia.project.CanonicalJson.write(existing.properties)
        != materia.project.CanonicalJson.write(item.properties)
        || materia.project.CanonicalJson.write(existing.measure) != materia.project.CanonicalJson.write(item.measure)
        || materia.project.CanonicalJson.write(existing.cuts) != materia.project.CanonicalJson.write(item.cuts)
        || existing.familyId
        != item.familyId || existing.manufacturingVariant != item.manufacturingVariant || existing.manufacturingProcess
        != item.manufacturingProcess) {
        throw 'BOM part number "${item.partNumber}" has conflicting metadata or values';
      }
      byPartNumber.set(item.partNumber, {
        partNumber: existing.partNumber,
        description: existing.description,
        quantity: existing.quantity + item.quantity * quantity,
        material: existing.material,
        familyId: existing.familyId,
        manufacturingVariant: existing.manufacturingVariant,
        manufacturingProcess: existing.manufacturingProcess,
        typeId: existing.typeId,
        valuesKey: existing.valuesKey,
        fingerprint: existing.fingerprint,
        procurement: existing.procurement,
        maturity: existing.maturity,
        requirements: existing.requirements,
        properties: existing.properties,
        measure: existing.measure,
        cuts: existing.cuts
      });
    }
  }

  public function addComponent(component:MachineComponent, quantity:Int = 1):Void {
    if (quantity <= 0) throw "BOM component quantity must be positive";
    final included = IncludedInPurchase.of(component);
    if (included == null) add(component.bom, quantity);
    else includedOwners.push(included.ownerPartNumber);
  }

  /** Lines in first-added order. */
  public function lines():Array<BomItem> {
    for (owner in includedOwners) {
      if (!byPartNumber.exists(owner))
        throw 'Included purchase owner missing from BOM: $owner';
    }
    final result:Array<BomItem> = [];
    for (partNumber in order) {
      final item = byPartNumber.get(partNumber);
      if (item != null) {
        result.push({
          partNumber: item.partNumber,
          description: item.description,
          quantity: item.quantity,
          material: item.material,
          familyId: item.familyId,
          manufacturingVariant: item.manufacturingVariant,
          manufacturingProcess: item.manufacturingProcess,
          typeId: item.typeId,
          valuesKey: item.valuesKey,
          fingerprint: item.fingerprint,
          procurement: item.procurement,
          maturity: item.maturity,
          requirements: materia.machine.component.Procurement.ProcurementCodec.copyRequirements(item.requirements),
          properties: copyPanel(item.properties),
          measure: copyMeasure(item.measure), cuts: copyCuts(item.cuts)
        });
      }
    }
    return result;
  }

  public function quantity(partNumber:String):Int {
    final item = byPartNumber.get(partNumber);
    return item?.quantity ?? 0;
  }

  public static function copyMeasure(measure:Null<materia.machine.component.BomItem.BomMeasure>):Null<materia.machine.component.BomItem.BomMeasure>
    return measure == null ? null : {value: measure.value, unit: measure.unit};

  public static function copyCuts(cuts:Null<Array<materia.machine.component.BomItem.BomCut>>):Null<Array<materia.machine.component.BomItem.BomCut>>
    return cuts == null ? null : [for (cut in cuts) {length: cut.length, count: cut.count}];

  /** Copy nested panel data when inventory and BOM snapshots cross ownership boundaries. */
  public static function copyPanel(panel:Null<BomProperties>):Null<BomProperties> {
    if (panel == null) return null;
    final c = panel.construction;
    final q = c.qualifications;
    return {
      widthMm: panel.widthMm,
      heightMm: panel.heightMm,
      areaM2: panel.areaM2,
      massKg: panel.massKg,
      construction: {
        constructionId: c.constructionId,
        layers: [for (layer in c.layers) {materialId: layer.materialId, thicknessMm: layer.thicknessMm}],
        thicknessMm: c.thicknessMm,
        thicknessBasis: c.thicknessBasis,
        arealMassKgM2: c.arealMassKgM2,
        massBasis: c.massBasis,
        fabrication: c.fabrication,
        jointMethod: c.jointMethod,
        coating: c.coating,
        qualifications: {
          coolantRecord: q.coolantRecord,
          heatLimitC: copyProperty(q.heatLimitC),
          fireClass: q.fireClass,
          fireRecord: q.fireRecord,
          impactRecord: q.impactRecord
        },
        stiffnessPa: copyProperty(c.stiffnessPa),
        costPerM2: copyProperty(c.costPerM2)
      }
    };
  }

  static function copyProperty(value:Null<PanelProperty>):Null<PanelProperty> return value == null ? null : {
    value: value.value, basis: value.basis, source: value.source
  };
}
