package app.editor;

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
    var available = [for (id in objectIds) id => true];
    for (occurrence in definition.occurrences) {
      var object = "project:" + occurrence.id;
      if (!available.exists(object)) continue;
      ensureGroup("");
      var path = occurrence.groupPath != null ? occurrence.groupPath : occurrence.includePath == null
        ? "" : occurrence.includePath;
      ensureGroup(path);
      var groupChildren = children.get(key(path));
      if (groupChildren != null) groupChildren.push(object);
      parents.set(object, key(path));
    }
  }

  function ensureGroup(path:String):Void {
    var id = key(path);
    if (groups.exists(id)) return;
    var slash = path.findLast("/");
    var parentPath = slash == null ? "" : path.slice(path.startIndex(), slash);
    if (path != "") ensureGroup(parentPath);
    var label = path == "" ? definition.id : slash == null ? path : path.slice(path.indexAfter(slash));
    groups.set(id, {label: AssemblyBodies.displayName(label), path: path});
    children.set(id, []);
    var parent = path == "" ? "scene" : key(parentPath);
    parents.set(id, parent);
    if (!children.exists(parent)) children.set(parent, []);
    children.get(parent).push(id);
  }
}
