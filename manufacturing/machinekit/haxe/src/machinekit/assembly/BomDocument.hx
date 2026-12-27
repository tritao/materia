package machinekit.assembly;

import machinekit.component.Bom;
import machinekit.component.BomItem;
import machinekit.component.BomItem.BomCut;
import machinekit.component.BomItem.BomProperties;

enum abstract BomUseKind(String) to String {
  var Member = "member";
  var Inventory = "inventory";
}

enum abstract BomUnit(String) to String {
  var Piece = "piece";
  var Metre = "m";
  var SquareMetre = "m2";
  var Kilogram = "kg";
  var Litre = "l";
}

typedef BomQuantity = {
  var value:Float;
  var unit:BomUnit;
}
typedef BomUse = {
  var kind:BomUseKind;
  var path:String;
  var quantity:BomQuantity;
}
typedef BomProcurement = machinekit.component.Procurement.ProcurementData;
typedef BomRequirement = machinekit.component.Procurement.ProcurementRequirement;

typedef BomDocumentItem = {
  var partNumber:String;
  var description:String;
  var quantity:BomQuantity;
  var material:Null<String>;
  var typeId:Null<String>;
  var valuesKey:Null<String>;
  var familyId:Null<String>;
  var manufacturingVariant:Null<String>;
  var manufacturingProcess:Null<String>;
  var properties:Null<BomProperties>;
  var cuts:Array<BomCut>;
  var includedIn:Null<String>;
  var procurement:Null<BomProcurement>;
  var maturity:Null<String>;
  var requirements:Array<BomRequirement>;
  var fingerprint:Null<String>;
  var releasedRevision:Null<String>;
  var releaseCurrent:Null<Bool>;
}

typedef BomDocumentLine = {
  var item:BomDocumentItem;
  var uses:Array<BomUse>;
}

class BomAssemblyNode {
  public final path:String;
  public final lines:Array<BomDocumentLine> = [];
  public final children:Array<BomAssemblyNode> = [];
  public function new(path:String) this.path = path;
}

/** The assembly tree retains all modelled occurrences; purchase lines are derived from it. */
class BomDocument {
  public final schema:String = "machinekit.bom";
  public final version:Int = 1;
  public final machineId:String;
  public final sourceCommit:String;
  public final generatedAt:String;
  public final assembly:BomAssemblyNode;
  public final procurement:Array<BomDocumentLine>;

  public function new(machineId:String, sourceCommit:String, generatedAt:String, assembly:BomAssemblyNode,
      ?releases:machinekit.component.BomReleases) {
    if (machineId == null || machineId == "" || sourceCommit == null || sourceCommit == ""
      || generatedAt == null || generatedAt == "") {
      throw "BOM provenance is required";
    }
    this.machineId = machineId;
    this.sourceCommit = sourceCommit;
    this.generatedAt = generatedAt;
    this.assembly = assembly;
    if (releases != null) applyReleases(assembly, releases);
    this.procurement = procurementView(assembly);
  }

  public static function occurrence(item:BomItem, kind:BomUseKind, path:String, count:Int,
      owner:Null<String>):BomDocumentLine {
    if (item == null || count <= 0 || item.quantity <= 0) throw "BOM occurrence needs positive quantity";
    var properties = Bom.copyPanel(item.properties);
    if (properties != null && item.measure != null) throw "Panel area and explicit measure conflict";
    var unit:BomUnit = properties != null ? SquareMetre : item.measure == null ? Piece : switch item.measure.unit {
      case "piece": Piece;
      case "m": Metre;
      case "m2": SquareMetre;
      case "kg": Kilogram;
      case "l": Litre;
      case _: throw "Unknown BOM quantity unit";
    };
    var perItem = properties != null ? properties.areaM2 : item.measure?.value ?? 1.0;
    if (!Math.isFinite(perItem) || perItem <= 0) throw "BOM measure must be finite and positive";
    var amount = item.quantity * count * perItem;
    var cuts:Array<BomCut> = [], cutLength = 0.0;
    if (item.cuts != null) {
      for (cut in item.cuts) {
        if (unit != Metre || !Math.isFinite(cut.length) || cut.length <= 0 || cut.count <= 0)
          throw "BOM cuts need positive lengths and counts in metres";
        cutLength += cut.length * cut.count;
        cuts.push({length: cut.length, count: cut.count * item.quantity * count});
      }
    }
    if (cutLength > perItem + 0.000000001) throw "BOM cuts exceed the ordered length";
    var requirements = machinekit.component.Procurement.ProcurementCodec.copyRequirements(item.requirements);
    if (item.procurement == null) throw 'BOM item "${item.partNumber}" requires procurement intent';
    if (item.maturity == null || item.maturity.trim() == "")
      throw 'BOM item "${item.partNumber}" requires engineering maturity';
    // An assumed part that is bought or made states what to select; one not supplied on its own (inside another
    // purchase) is selected by its owner's requirements.
    var supplied = switch item.procurement {
      case NotSupplied: false;
      case _: true;
    };
    if (item.maturity == "Assumed" && supplied && requirements.length == 0)
      throw 'Assumed BOM item "${item.partNumber}" requires structured selection requirements';
    var material = item.material;
    switch item.procurement {
      case Buy(_, _, _) | NotSupplied: material = null;
      default:
    }
    var quantity:BomQuantity = {value: amount, unit: unit};
    return {
      item: {
        partNumber: item.partNumber,
        description: item.description,
        quantity: quantity,
        material: material,
        typeId: item.typeId,
        valuesKey: item.valuesKey,
        familyId: item.familyId,
        manufacturingVariant: item.manufacturingVariant,
        manufacturingProcess: item.manufacturingProcess,
        properties: properties,
        cuts: cuts,
        includedIn: owner,
        procurement: item.procurement == null
          ? null : machinekit.component.Procurement.ProcurementCodec.document(item.procurement),
        maturity: item.maturity,
        requirements: requirements,
        fingerprint: item.fingerprint,
        releasedRevision: null,
        releaseCurrent: null
      },
      uses: [{kind: kind, path: path, quantity: {value: amount, unit: unit}}]
    };
  }

  static function applyReleases(node:BomAssemblyNode, releases:machinekit.component.BomReleases):Void {
    for (i in 0...node.lines.length) {
      var line = node.lines[i];
      var release = releases.find(line.item.partNumber);
      if (release != null) {
        var item = line.item;
        node.lines[i] = {
          item: {
            partNumber: item.partNumber,
            description: item.description,
            quantity: item.quantity,
            material: item.material,
            typeId: item.typeId,
            valuesKey: item.valuesKey,
            familyId: item.familyId,
            manufacturingVariant: item.manufacturingVariant,
            manufacturingProcess: item.manufacturingProcess,
            properties: item.properties,
            cuts: item.cuts,
            includedIn: item.includedIn,
            procurement: item.procurement,
            maturity: item.maturity,
            requirements: item.requirements,
            fingerprint: item.fingerprint,
            releasedRevision: release.revision,
            releaseCurrent: item.fingerprint != null && item.fingerprint == release.fingerprint
          },
          uses: line.uses
        };
      }
    }
    for (child in node.children) applyReleases(child, releases);
  }

  /** Roll up whole purchases from the retained engineering occurrences. */
  public static function procurementView(root:BomAssemblyNode):Array<BomDocumentLine> {
    validatePurchaseOwners(root);
    var order:Array<BomDocumentLine> = [], byNumber:Map<String, BomDocumentLine> = [], owners:Array<String> = [];
    collect(root, order, byNumber, owners);
    for (owner in owners) {
      if (!byNumber.exists(owner)) throw 'Included purchase owner missing from BOM: $owner';
    }
    return order;
  }

  /** A repeated part number in another subassembly cannot satisfy an orphan. */
  static function validatePurchaseOwners(node:BomAssemblyNode):Void {
    var local:Map<String, Bool> = [];
    for (line in node.lines) {
      if (line.item.includedIn == null
        && line.item.procurement != null && line.item.procurement.kind != "NotSupplied") {
        local.set(line.item.partNumber,
          true);
      }
    }
    for (line in node.lines) {
      if (line.item.includedIn != null && !local.exists(line.item.includedIn))
        throw 'Included purchase owner missing from assembly "${node.path}": ${line.item.includedIn}';
    }
    for (child in node.children) validatePurchaseOwners(child);
  }

  static function collect(node:BomAssemblyNode, order:Array<BomDocumentLine>, byNumber:Map<String, BomDocumentLine>,
      owners:Array<String>):Void {
    for (line in node.lines) {
      var item = line.item;
      if (item.includedIn != null) {
        owners.push(item.includedIn);
        continue;
      }
      if (item.procurement != null && item.procurement.kind == "NotSupplied") continue;
      var existing = byNumber.get(item.partNumber);
      if (existing == null) {
        var copy:BomDocumentItem = {
          partNumber: item.partNumber,
          description: item.description,
          quantity: {value: item.quantity.value, unit: item.quantity.unit},
          material: item.material,
          typeId: item.typeId,
          valuesKey: item.valuesKey,
          familyId: item.familyId,
          manufacturingVariant: item.manufacturingVariant,
          manufacturingProcess: item.manufacturingProcess,
          properties: Bom.copyPanel(item.properties),
          cuts: [for (cut in item.cuts) {length: cut.length, count: cut.count}],
          includedIn: null,
          procurement: item.procurement,
          maturity: item.maturity,
          requirements: machinekit.component.Procurement.ProcurementCodec.copyRequirements(item.requirements),
          fingerprint: item.fingerprint,
          releasedRevision: item.releasedRevision,
          releaseCurrent: item.releaseCurrent
        };
        var added:BomDocumentLine = {item: copy, uses: [for (use in line.uses) copyUse(use)]};
        byNumber.set(item.partNumber, added);
        order.push(added);
      } else {
        var old = existing.item;
        if (old.description != item.description || old.material != item.material || old.typeId != item.typeId
          || old.valuesKey != item.valuesKey || old.familyId != item.familyId
          || old.manufacturingVariant != item.manufacturingVariant
          || old.manufacturingProcess != item.manufacturingProcess
          || old.quantity.unit != item.quantity.unit
          || materia.project.CanonicalJson.write(old.properties) != materia.project.CanonicalJson.write(item.properties)
          || materia.project.CanonicalJson.write(old.procurement)
          != materia.project.CanonicalJson.write(item.procurement)
          || old.maturity != item.maturity
          || materia.project.CanonicalJson.write(old.requirements)
          != materia.project.CanonicalJson.write(item.requirements)
          || old.fingerprint != item.fingerprint || old.releasedRevision != item.releasedRevision
          || old.releaseCurrent != item.releaseCurrent) {
          throw 'BOM part number "${item.partNumber}" has conflicting metadata or values';
        }
        var updatedItem:BomDocumentItem = {
          partNumber: old.partNumber,
          description: old.description,
          quantity: {value: old.quantity.value + item.quantity.value, unit: old.quantity.unit},
          material: old.material,
          typeId: old.typeId,
          valuesKey: old.valuesKey,
          familyId: old.familyId,
          manufacturingVariant: old.manufacturingVariant,
          manufacturingProcess: old.manufacturingProcess,
          properties: old.properties,
          cuts: old.cuts,
          includedIn: old.includedIn,
          procurement: old.procurement,
          maturity: old.maturity,
          requirements: old.requirements,
          fingerprint: old.fingerprint,
          releasedRevision: old.releasedRevision,
          releaseCurrent: old.releaseCurrent
        };
        for (use in line.uses) existing.uses.push(copyUse(use));
        for (cut in item.cuts) updatedItem.cuts.push({length: cut.length, count: cut.count});
        var updatedLine:BomDocumentLine = {item: updatedItem, uses: existing.uses};
        byNumber.set(item.partNumber, updatedLine);
        var orderIndex = order.indexOf(existing);
        if (orderIndex >= 0) order[orderIndex] = updatedLine;
      }
    }
    for (child in node.children) collect(child, order, byNumber, owners);
  }

  static function copyUse(use:BomUse):BomUse return {
    kind: use.kind, path: use.path, quantity: {
      value: use.quantity.value,
      unit: use.quantity.unit
    }
  };
}
