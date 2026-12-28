package machinekit.assembly;

import machinekit.component.MachineComponent;
import materia.assembly.AssemblyDefinition;

typedef AssemblySet = materia.assembly.AssemblySets.AssemblySet;

/** Cross-cutting selections. IDs and order are deterministic; no hand-maintained member lists. */
class AssemblySets {
  public static function derive(definition:AssemblyDefinition):Array<AssemblySet> {
    return materia.assembly.AssemblySets.derive(definition);
  }

  /** Category rules use BOM recipe identity, procurement and typed electrical ports, never instance names. */
  public static function kinds(component:MachineComponent):Array<String> {
    final bom = component.bom;
    final result:Array<String> = [];
    final identity =
      ((bom.typeId ?? "") + "." + (bom.familyId ?? "")).toLowerCase();
    function has(tokens:Array<String>):Bool {
      for (token in tokens) {
        if (identity.contains(token)) return true;
      }
      return false;
    }
    final standardFastener = identity.startsWith("machinekit.standard.") && has([
      "screw",
      "nut",
      "washer",
      "bolt"
    ]);
    if (standardFastener || (component is machinekit.standard.ScrewFastener)
      || (component is machinekit.standard.HexNut)
      || (component is machinekit.standard.FinePitchNut)
      || (component is machinekit.standard.FlatWasher)
      || has(["slide-in-slot-nut"])) {
      result.push("Fasteners");
    }
    if (has(["dowel"])) result.push("Dowels");
    if (has(["cover", "wiper", "bellows", "guard"])) result.push("Covers and wipers");
    if (has(["casting", "cast-", "mineral", "insert"])) result.push("Castings and inserts");
    switch bom.procurement {
      case Buy(_, _, _): result.push("Purchased");
      case Make(_): result.push("Made");
      default:
        if (machinekit.component.IncludedInPurchase.of(component) != null) result.push("Purchased");
    }
    var electrical = component.axisMotor() != null || component.motorDrive() != null
      || component.electricalSource() != null;
    for (port in component.ports()) {
      switch port.kind {
        case ElectricalPower, Signal: electrical = true;
        default:
      }
    }
    if (electrical) result.push("Electrical");
    return result;
  }
}
