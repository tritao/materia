package materia.machine.extrusion;

import materia.machine.component.Bom;
import materia.machine.component.MachineComponent;

typedef ExtrusionCutLine = {
  var profile:String;
  var length:Float;
  var quantity:Int;
  var totalLength:Float;
}

/** Stock cut lengths exclude saw kerf and waste; hardware quantities include every occurrence. */
class ExtrusionSchedule {
  public final bom:Bom = Bom();
  final supplierByPartNumber:Map<String, materia.machine.catalog.MotedisCatalog.MotedisProduct> = [];
  final cuts:Map<String, ExtrusionCutLine> = [];
  public private(set) var totalLength:Float = 0;
  public private(set) var memberCount:Int = 0;
  public private(set) var componentCount:Int = 0;

  public function new() {}

  public function add(component:MachineComponent,
      ?supplier:materia.machine.catalog.MotedisCatalog.MotedisProduct):Void {
    bom.addComponent(component);
    componentCount++;
    if (supplier != null) supplierByPartNumber.set(component.bom.partNumber, supplier);
    final member = component as? ExtrusionMember;
    if (member == null) return;
    final key = member.section.spec.designation + ":" + '${member.length}';
    final line = cuts.get(key);
    if (line == null) {
      cuts.set(key, {
        profile: member.section.spec.designation,
        length: member.length,
        quantity: 1,
        totalLength: member.length
      });
    }
    else {
      cuts.set(key, {
        profile: line.profile,
        length: line.length,
        quantity: line.quantity + 1,
        totalLength: line.totalLength + member.length
      });
    }
    totalLength += member.length;
    memberCount++;
  }

  /** Supplier STEP parts retain actual purchasing identity; no material is inferred. */
  public function addSupplierProduct(product:materia.machine.catalog.MotedisCatalog.MotedisProduct):Void {
    var material:Null<String> = null;
    for (property in product.properties) {
      if (property.name.toLowerCase() == "material") material = property.value;
    }
    bom.add({partNumber: product.id, description: product.name, quantity: 1, material: material});
    supplierByPartNumber.set(product.id, product);
    componentCount++;
  }

  public function cutList():Array<ExtrusionCutLine> {
    final result = [for (line in cuts) {
      profile: line.profile,
      length: line.length,
      quantity: line.quantity,
      totalLength: line.totalLength
    }];
    result.sort((a, b) -> a.profile != b.profile ? std.Comparison.compare(a.profile, b.profile)
      : std.Comparison.compare(a.length, b.length));
    return result;
  }

  public function cutCsv():String {
    final rows = ["profile,length_mm,quantity,total_length_mm"];
    for (line in cutList()) {
      rows.push([
        cell(line.profile),
        '${line.length}',
        '${line.quantity}',
        '${line.totalLength}'
      ].join(","));
    }
    rows.push('TOTAL,,$memberCount,$totalLength');
    return rows.join("\r\n") + "\r\n";
  }

  public function bomCsv():String {
    final rows = ["part_number,description,quantity,material,supplier,sku,article_number,product_url"];
    final lines = bom.lines();
    lines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    for (line in lines) {
      final supplier = supplierByPartNumber.get(line.partNumber);
      rows.push([
        cell(line.partNumber),
        cell(line.description),
        '${line.quantity}',
        cell(line.material ?? ""),
        cell(supplier?.supplier ?? ""),
        cell(supplier?.sku ?? ""),
        cell(supplier?.articleNumber ?? ""),
        cell(supplier?.productUrl ?? "")
      ].join(","));
    }
    rows.push('TOTAL,,$componentCount,,,,,');
    return rows.join("\r\n") + "\r\n";
  }

  static function cell(value:String):String return '"' + value.replace('"', '""') + '"';
}
