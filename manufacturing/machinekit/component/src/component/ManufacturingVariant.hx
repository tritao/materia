package machinekit.component;

import std.collections.ReadonlyArray;

/** Declared manufacturing intent, not a certificate of process or load capability. */
class ManufacturingVariant {
  final requiredHardware:Array<{partNumber:String, quantity:Int, description:String, material:String}>;
  final pending:Array<String>;
  public function new(public final id:String,
      public final process:String,
      public final material:String,
      public final status:String,
      hardware:Array<{partNumber:String, quantity:Int, description:String, material:String}>,
      pendingChecks:Array<String>) {
    if (id == null || id == "" || process == null || process == "" || material == null || material == ""
      || (status != "prototype" && status != "validated")) {
      throw "Invalid manufacturing variant";
    }
    if (hardware == null || pendingChecks == null
      || (status == "validated" && pendingChecks.length > 0)) {
      throw "Inconsistent manufacturing validation status";
    }
    for (item in hardware) {
      if (item.partNumber == "" || item.quantity <= 0) throw "Invalid variant hardware";
      materialkit.MaterialLibrary.fromSpec(item.material);
    }
    requiredHardware = [for (item in hardware) {
      partNumber: item.partNumber, quantity: item.quantity, description: item.description, material: item.material
    }];
    pending = pendingChecks.copy();
  }
  public function hardware():Array<{partNumber:String,
    quantity:Int, description:String, material:String}> return [for (item in requiredHardware) {
      partNumber: item.partNumber, quantity: item.quantity, description: item.description, material: item.material
    }];
  public function pendingChecks():ReadonlyArray<String> return pending;
}
