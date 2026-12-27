package machinekit.assembly;

import machinekit.component.MachineComponent;
import materia.assembly.AssemblyDefinition;

typedef AssemblySet = {
  final id:String;
  final label:String;
  final members:Array<String>;
}

/** Cross-cutting selections. IDs and order are deterministic; no hand-maintained member lists. */
class AssemblySets {
  public static function derive(definition:AssemblyDefinition):Array<AssemblySet> {
    final flat = materia.assembly.AssemblyDefinitionFlattener.flattenView(definition);
    final result:Array<AssemblySet> = [];
    final categories:Map<String, Array<String>> = [];
    for (occurrence in flat.occurrences) {
      if (occurrence.selectionKinds != null) {
        for (kind in occurrence.selectionKinds) {
          var members = categories.get(kind);
          if (members == null) {
            members = [];
            categories.set(kind, members);
          }
          members.push(occurrence.id);
        }
      }
    }
    final names = [for (kind in categories.keys()) kind];
    std.Comparison.sort(names);
    for (kind in names) result.push({id: "kind:" + kind, label: kind, members: categories.get(kind)});
    final parents:Map<String, String> = [];
    for (joint in flat.joints) {
      if (joint.role == "tree") parents.set(joint.child, joint.parent);
    }
    for (joint in flat.joints) {
      if (joint.role == "tree" && joint.type != "fixed") {
        final members:Array<String> = [];
        for (occurrence in flat.occurrences) {
          var cursor = occurrence.id;
          final visited:Map<String, Bool> = [];
          while (!visited.exists(cursor)) {
            if (cursor == joint.child) {
              members.push(occurrence.id);
              break;
            }
            visited.set(cursor, true);
            final next = parents.get(cursor);
            if (next == null) break;
            cursor = next;
          }
        }
        result.push({id: "moves:" + joint.id, label: "Moves with " + joint.id, members: members});
      }
    }
    for (selection in result) std.Comparison.sort(selection.members);
    result.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return result;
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
