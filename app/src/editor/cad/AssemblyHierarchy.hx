package app.editor.cad;

import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;

typedef AssemblyTreeGroup = {
  final label:String;
  final path:String;
}

/** Authored occurrence ownership, independent of the solver's rigid bodies and joint roots. */
class AssemblyHierarchy {
  public final definition:AssemblyDefinition;
  public final groups:Map<String, AssemblyTreeGroup> = [];
  public final children:Map<String, Array<String>> = [];
  public final parents:Map<String, String> = [];

  public function key(path:String = ""):String return "assembly:" + definition.id + (path == "" ? "" : ":" + path);

  public function new(source:AssemblyDefinition, objectIds:Array<String>) {
    definition = AssemblyDefinitionFlattener.flattenView(source);
    final available = [for (id in objectIds) id => true];
    for (occurrence in definition.occurrences) {
      final object = "project:" + occurrence.id;
      if (!available.exists(object)) continue;
      ensureGroup("");
      final path = occurrence.groupPath ?? (occurrence.includePath == null
        ? "" : occurrence.includePath);
      ensureGroup(path);
      final groupChildren = children.get(key(path));
      groupChildren?.push(object);
      parents.set(object, key(path));
    }
  }

  function ensureGroup(path:String):Void {
    final id = key(path);
    if (groups.exists(id)) return;
    final pair = path.splitOnceLast("/");
    final parentPath = pair?.before ?? "";
    if (path != "") ensureGroup(parentPath);
    final label = path == "" ? definition.id : pair?.after ?? path;
    groups.set(id, {label: AssemblyBodies.displayName(label), path: path});
    children.set(id, []);
    final parent = path == "" ? "scene" : key(parentPath);
    parents.set(id, parent);
    var list = children.get(parent);
    if (list == null) {
      list = [];
      children.set(parent, list);
    }
    list.push(id);
  }
}
