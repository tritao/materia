package materia.assembly;

typedef AssemblySet = {
  final id:String;
  final label:String;
  final members:Array<String>;
}

/** Cross-cutting selections. IDs and order are deterministic; no hand-maintained member lists. */
class AssemblySets {
  public static function derive(definition:AssemblyDefinition):Array<AssemblySet> {
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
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
    for (kind in names) {
      final members = categories.get(kind);
      if (members != null) result.push({id: "kind:" + kind, label: kind, members: members});
    }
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
}
