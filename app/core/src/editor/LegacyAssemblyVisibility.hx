package app.core.editor;

import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition;

/** Resolve old body-based masks once when opening scenes saved before ownership-based trees. */
class LegacyAssemblyVisibility {
  public static function groups(definition:AssemblyDefinition):Map<String, Array<String>> {
    final result:Map<String, Array<String>> = [];
    final bodies = AssemblyBodies.of(definition);
    final ownership = [for (o in definition.occurrences) o.id => o.includePath];
    function descendants(root:String):Array<String> {
      final ids:Array<String> = [];
      for (body in bodies) {
        if (body.id == root) {
          for (id in body.occurrences) ids.push("project:" + id);
        }
      }
      for (body in bodies) {
        if (body.parent == root) {
          for (id in descendants(body.id)) ids.push(id);
        }
      }
      return ids;
    }
    function addPaths(container:String, path:Null<String>, ids:Array<String>):Void {
      if (path == null || path == "") return;
      var prefix = "";
      for (segment in path.split("/")) {
        prefix += (prefix == "" ? "" : "/") + segment;
        final key = "parts:" + container + ":" + prefix;
        var list = result.get(key);
        if (list == null) {
          list = [];
          result.set(key, list);
        }
        for (id in ids) {
          if (!list.contains(id)) list.push(id);
        }
      }
    }
    for (body in bodies) {
      final members = descendants(body.id);
      result.set("project:" + body.id, members);
      result.set("parts:" + body.id, [for (id in body.occurrences.slice(1)) "project:" + id]);
      for (id in body.occurrences.slice(1)) addPaths("parts:" + body.id, ownership.get(id), ["project:" + id]);
      if (body.parent == null) addPaths("scene", ownership.get(body.id), members);
    }
    return result;
  }
}
