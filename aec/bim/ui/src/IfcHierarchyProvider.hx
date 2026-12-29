package materia.bim.ui;

import app.core.editor.SceneHierarchyProvider;
import app.core.editor.SceneHierarchyProvider.SceneHierarchyGroup;
import app.core.editor.SceneHierarchyProvider.SceneHierarchySnapshot;
import materia.bim.IfcReader.IfcElementInfo;
import materia.bim.IfcReader.IfcSpatialInfo;
import haxeon.ui.icons.IconName;

/**
 * Spatial tree of an IFC document: Project -> Site -> Building -> Storey -> elements grouped by IFC type. Openings and
 * parts are under the element that hosts them, and elements in a space are under the space. Entity rows have the key
 * `ifc:#<id>`.
 */
class IfcHierarchyProvider implements SceneHierarchyProvider {
  public function new(final sessionProvider:() -> Null<IfcSession>) {}

  public function build(objectIds:Array<String>, _labelOf:(String) -> String):Null<SceneHierarchySnapshot> {
    final session = sessionProvider();
    return session == null ? null : IfcTreeBuilder(session, objectIds).build();
  }
}

/** Accumulates one snapshot. Every entity is placed once, so cyclic relationships in a malformed file end. */
private class IfcTreeBuilder {
  final available:Map<String, Bool>;
  final groups:Map<String, SceneHierarchyGroup> = [];
  final children:Map<String, Array<String>> = [];
  final parents:Map<String, String> = [];
  final shortLabels:Map<String, String> = [];
  final rootOrder:Array<String> = [];
  final placed:Map<Int, Bool> = [];
  /** Elements by the STEP id of the element that they fill, are cut from or are a part of, or the space they are in. */
  final hosted:Map<Int, Array<IfcElementInfo>> = [];

  public function new(final session:IfcSession, objectIds:Array<String>) {
    available = [for (id in objectIds) id => true];
    for (element in session.document.elements) {
      final host = element.hostElementId;
      if (host != null && session.document.elementById(host) != null) addHosted(host, element);
    }
    // The reader resolves containment for storeys; elements can also be contained in a space.
    for (relation in session.document.entitiesOfType("IFCRELCONTAINEDINSPATIALSTRUCTURE")) {
      if (relation.args.length < 6) continue;
      switch [relation.args[4], relation.args[5]] {
        case [List(items), Ref(container)]:
          if (session.document.elementById(container) == null) continue;
          for (item in items) {
            if (item is Ref(id)) {
              final element = session.document.elementById(id);
              if (element != null) addHosted(container, element);
            }
          }
        default:
      }
    }
  }

  function addHosted(host:Int, element:IfcElementInfo):Void {
    final list = hosted.get(host);
    if (list == null) hosted.set(host, [element]);
    else list.push(element);
  }

  public function build():SceneHierarchySnapshot {
    // The nodes are outermost first, so one still unplaced here is not aggregated under another.
    for (node in session.spatialNodes()) placeSpatial(node, "", "");
    final hostedIds:Map<Int, Bool> = [];
    for (list in hosted) {
      for (element in list) hostedIds.set(element.entityId, true);
    }
    final loose = session.document.elements.filter(element -> !placed.exists(element.entityId));
    placeUncontained(loose.filter(element -> !hostedIds.exists(element.entityId)));
    // What is left is hosted in a cycle.
    placeUncontained(loose.filter(element -> !placed.exists(element.entityId)));
    return {
      groups: groups,
      children: children,
      parents: parents,
      shortLabels: shortLabels,
      rootOrder: rootOrder
    };
  }

  function placeSpatial(node:IfcSpatialInfo, parent:String, parentPath:String):Void {
    if (placed.exists(node.entityId)) return;
    placed.set(node.entityId, true);
    final label = IfcSession.spatialLabel(node);
    final path = join(parentPath, label);
    final key = placeEntity(node.entityId, label, path, parent, IfcSession.typeLabel(node.entityType),
      node.entityType == "IFCBUILDINGSTOREY" ? IconName.Grid : IconName.Building);
    final members:Array<IfcElementInfo> = [];
    for (id in node.childSpatialIds.concat(node.containedElementIds)) {
      final child = session.spatialNode(id);
      if (child != null) {
        placeSpatial(child, key, path);
        continue;
      }
      final element = session.document.elementById(id);
      if (element != null) members.push(element);
    }
    placeByType(members, key, path);
  }

  function placeUncontained(elements:Array<IfcElementInfo>):Void {
    if (elements.length == 0) return;
    final key = "ifc:uncontained";
    addGroup(key, "Not in a storey", "Not in a storey", "", "Group", IconName.Hierarchy);
    placeByType(elements, key, "Not in a storey");
  }

  /** Adds a group for each IFC type in `elements`, in the order in which the types first appear. */
  function placeByType(elements:Array<IfcElementInfo>, parent:String, path:String):Void {
    for (element in elements) {
      if (placed.exists(element.entityId)) continue;
      final type = IfcSession.typeLabel(element.entityType);
      final group = parent + ":" + type;
      final groupPath = join(path, type);
      addGroup(group, type, groupPath, parent, type, IconName.Hierarchy);
      placeElement(element, group, groupPath);
    }
  }

  function placeElement(element:IfcElementInfo, parent:String, parentPath:String):Void {
    if (placed.exists(element.entityId)) return;
    placed.set(element.entityId, true);
    final label = IfcSession.elementLabel(element);
    final path = join(parentPath, label);
    final key = placeEntity(element.entityId, label, path, parent, IfcSession.typeLabel(element.entityType),
      IconName.Cube);
    final inside = hosted.get(element.entityId);
    if (inside == null) return;
    if (element.entityType == "IFCSPACE") placeByType(inside, key, path);
    else for (child in inside) placeElement(child, key, path);
  }

  /** Adds the row of an entity: its scene object, or a group when the scene has no object for it. */
  function placeEntity(entityId:Int, label:String, path:String, parent:String, kind:String, icon:IconName):String {
    final key = IfcSession.keyOf(entityId);
    if (available.exists(key)) {
      shortLabels.set(key, label);
      link(key, parent);
    } else {
      addGroup(key, label, path, parent, kind, icon);
    }
    return key;
  }

  function addGroup(key:String, label:String, path:String, parent:String, kind:String, icon:IconName):Void {
    if (groups.exists(key)) return;
    groups.set(key, {
      label: label,
      path: path,
      kind: kind,
      icon: icon,
      defaultExpanded: false,
      unitLabel: "elements"
    });
    link(key, parent);
  }

  function link(key:String, parent:String):Void {
    if (!children.exists(key)) children.set(key, []);
    if (parent == "") {
      rootOrder.push(key);
      return;
    }
    parents.set(key, parent);
    children.get(parent)?.push(key);
  }

  static function join(path:String, label:String):String return path == "" ? label : path + "/" + label;
}
