package materia.machine.component;

import std.collections.ReadonlyArray;

/** Hardware a variant needs besides its own part. */
typedef VariantHardware = {
  final partNumber:String;
  final quantity:Int;
  final description:String;
  final material:String;
}

/** Declared manufacturing intent, not a certificate of process or load capability. */
class ManufacturingVariant {
  final requiredHardware:ReadonlyArray<VariantHardware>;
  final pending:ReadonlyArray<String>;
  public function new(public final id:String,
      public final process:String,
      public final material:String,
      public final status:String,
      hardware:ReadonlyArray<VariantHardware>,
      pendingChecks:ReadonlyArray<String>) {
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
      materia.material.MaterialLibrary.fromSpec(item.material);
    }
    requiredHardware = hardware.copy();
    pending = pendingChecks.copy();
  }
  public function hardware():ReadonlyArray<VariantHardware> return requiredHardware;
  public function pendingChecks():ReadonlyArray<String> return pending;
}
