package app.ui;

import app.editor.SceneHierarchyProvider;
import app.editor.SceneHierarchyProvider.SceneHierarchyGroup;
import app.editor.SceneTreeRow;
import app.editor.cad.AssemblyHierarchy;
import app.editor.cad.LegacyAssemblyVisibility;
import app.editor.viewport.SceneVisibility;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.widgets.collections.TreeView;
import haxeon.ui.widgets.collections.TreeView.TreeController;
import haxeon.ui.widgets.collections.TreeView.TreeRootMetadata;
import haxeon.ui.widgets.collections.TreeView.TreeViewModel;
import materia.assembly.AssemblyDefinition;

/** Authored assembly ownership and CAD features. Physical motion does not reparent part occurrences. */
class EditorSceneTree implements TreeViewModel {
  public var canChangeVisibility:Null<() -> Bool>;
  public var onVisibilityChanged:Null<() -> Void>;
  public final scrollController = new haxeon.ui.widgets.scroll.ScrollController();
  /** The hierarchy's selection and expansion, kept past its mount; a search shows its own (`filteredTreeController`). */
  public final treeController = new TreeController();
  /** The selection and expansion of the hierarchy while it shows search results. */
  public final filteredTreeController = new TreeController();
  var selectedGroup:Null<String>;
  var groupSelectionRevision:Int = -1;
  public function selectionKey():String {
    var group = selectedGroup;
    return group != null && groupSelectionRevision == scene.selectionRevision ? group : scene.treeSelectionKey();
  }
  /** Complete root-to-row path; includes every authored assembly and a CAD feature's owning part. */
  public function selectionPath():Array<String> {
    return objectPath(selectionKey());
  }
  /** Authored tree path for a physical object, independent of expansion and search. */
  function sourceFeature(key:String):Null<materia.project.SceneSourceMap.SceneSourceFeature> {
    var map = scene.sourceMap;
    if (!key.startsWith("source:") || map == null) return null;
    for (feature in map.features) {
      if (key == "source:" + feature.id) return feature;
    }
    return null;
  }
  public function sourceFeatures():Array<materia.project.SceneSourceMap.SceneSourceFeature> {
    var map = scene.sourceMap;
    if (map == null) return [];
    var feature = sourceFeature(selectionKey());
    if (feature != null) return [feature];
    var id = scene.selectedId.removePrefix(PROJECT);
    if (scene.selectedCadFaceIndex >= 0) {
      var matches = map.features.filter(candidate -> candidate.occurrence == id
        && candidate.faces.contains(scene.selectedCadFaceIndex));
      if (matches.length > 1) {
        var rootIds = materia.project.SceneSourceMap.SceneSourceMaps.sources(map, id);
        matches = matches.filter(candidate -> !rootIds.contains(candidate.id));
      }
      if (matches.length > 0) return matches;
    }
    var ids = materia.project.SceneSourceMap.SceneSourceMaps.sources(map, id);
    return map.features.filter(candidate -> ids.contains(candidate.id));
  }
  public function objectPath(key:String):Array<String> {
    syncProvider();
    var source = sourceFeature(key);
    if (source != null) return objectPath(PROJECT + source.occurrence).concat([key]);
    if (key == "scene") return ["scene"];
    var path = [key], cursor = key;
    var pair = cursor.splitOnce(":feature:");
    if (pair != null) {
      cursor = pair.before;
      path.unshift(cursor);
    }
    while (parentOf.exists(cursor)) {
      cursor = parentOf.get(cursor);
      path.unshift(cursor);
    }
    path.unshift("scene");
    return path;
  }
  public function selectKey(key:String):Void {
    var previous = selectionKey();
    var source = sourceFeature(key);
    if (source != null) {
      scene.select(PROJECT + source.occurrence);
      selectedGroup = key;
      scene.refreshSelectionRevision();
      groupSelectionRevision = scene.selectionRevision;
    } else if (isGroup(key)) {
      scene.select("scene");
      selectedGroup = key;
      groupSelectionRevision = scene.selectionRevision;
      if (previous != key) {
        // Publish the new tree-only selection as well as its 3D highlight.
        groupSelectionRevision = scene.selectionRevision + 1;
        scene.refreshSelectionRevision();
      }
    } else {
      selectedGroup = null;
      if (!scene.selectTreeKey(key) && previous != selectionKey()) scene.refreshSelectionRevision();
    }
  }
  var selectedMembersKey = "";
  var selectedMembers:Array<String> = [];
  public function selectedObjects():Array<String> {
    var key = selectionKey();
    var map = scene.sourceMap;
    if (map != null && (sourceFeature(key) != null || scene.selectedCadFaceIndex >= 0)) {
      var result:Array<String> = [];
      for (feature in sourceFeatures()) {
        for (id in materia.project.SceneSourceMap.SceneSourceMaps.tooling(map,
          feature.id)) {
          if (id != feature.occurrence && !result.contains(PROJECT + id)) result.push(PROJECT + id);
        }
      }
      return result;
    }
    // Authored membership is fixed for this tree's lifetime; moving or hiding a member does not change it.
    if (key != selectedMembersKey) {
      selectedMembersKey = key;
      selectedMembers = key == "scene" ? [] : visibilityMembers(key);
    }
    return selectedMembers;
  }
  /** Resolve the whole subtree, independent of filtering and expansion. CAD features have no separate object visibility. */
  public function visibilityMembers(key:String):Array<String> {
    syncProvider();
    key = key.splitOnce(":feature:")?.before ?? key;
    if (key == "scene") return [for (item in scene.items()) item.id];
    var set = setMembers.get(key);
    if (set != null) return set.copy();
    if (!visibilityGroup(key)) return scene.object(key) == null ? [] : [key];
    var objectIds:Map<String, Bool> = [];
    for (item in scene.items()) objectIds.set(item.id, true);
    var visited:Map<String, Bool> = [], result:Array<String> = [];
    function visit(id:String):Void {
      if (visited.exists(id)) return;
      visited.set(id, true);
      if (objectIds.exists(id)) result.push(id);
      var descendants = children.get(id);
      if (descendants != null) {
        for (child in descendants) visit(child);
      }
    }
    visit(key);
    return result;
  }
  public function visibilityGroup(key:String):Bool {
    syncProvider();
    var descendants = children.get(key);
    return key == "scene" || isGroup(key) || (descendants != null && descendants.length > 0);
  }
  /** Unfiltered hierarchy for secondary visibility controls; excludes CAD feature rows. */
  public function visibilityChildren(key:String):Array<String> {
    syncProvider();
    if (key == "scene") {
      return rootChildren();
    }
    var result = children.get(key);
    return result?.copy() ?? [];
  }
  public function visibilityLabel(key:String):String {
    if (key == "scene") return "All components";
    if (isGroup(key)) {
      var group = groups.get(key);
      return group?.label ?? key;
    }
    return displayLabel(key);
  }
  public function visibilityState(key:String):{shown:Bool, mixed:Bool, own:Bool} {
    var members = visibilityMembers(key), count = 0;
    for (id in members) {
      if (scene.isVisible(id)) count++;
    }
    var item = scene.object(key);
    return {
      shown: count > 0,
      mixed: count > 0 && count < members.length,
      own: visibilityGroup(key) ? !SceneVisibility.groupHidden(scene, key, members) : item != null && item.visible
    };
  }
  public function toggleVisibility(key:String):Bool {
    if (canChangeVisibility != null && !canChangeVisibility()) return false;
    var changed = SceneVisibility.toggle(scene, key, visibilityMembers(key), visibilityGroup(key));
    if (changed && onVisibilityChanged != null) onVisibilityChanged();
    return changed;
  }
  public function showAll():Bool {
    if (canChangeVisibility != null && !canChangeVisibility()) return false;
    var changed = SceneVisibility.showAll(scene);
    if (changed && onVisibilityChanged != null) onVisibilityChanged();
    return changed;
  }
  public function isolateSelected():Bool {
    if (canChangeVisibility != null && !canChangeVisibility()) return false;
    var key = selectionKey(), ancestors = ["scene", key], cursor = key;
    while (parentOf.exists(cursor)) {
      cursor = parentOf.get(cursor);
      ancestors.push(cursor);
    }
    var changed = SceneVisibility.isolate(scene, visibilityMembers(key), ancestors, !visibilityGroup(key));
    if (changed && onVisibilityChanged != null) onVisibilityChanged();
    return changed;
  }
  static inline final PROJECT:String = "project:";
  final scene:EditorScene;
  /** Assemblies contain other assemblies and part occurrences. */
  final children:Map<String, Array<String>> = [];
  /** Occurrence to its authored owning assembly. */
  final partsOf:Map<String, String> = [];
  final parentOf:Map<String, String> = [];
  final groups:Map<String, SceneHierarchyGroup> = [];
  var hierarchy:Null<AssemblyHierarchy>;
  final provider:Null<SceneHierarchyProvider>;
  var providerRevision:Int = -1;
  final shortLabels:Map<String, String> = [];
  var providerRootOrder:Array<String> = [];
  final setMembers:Map<String, Array<String>> = [];
  var setsRoot:Null<String>;

  /** A derived set's name as the narrow Hierarchy shows it, with room left for the joint it is about. */
  static function setLabel(label:String):String {
    final prefix = "Moves with ";
    return label.startsWith(prefix) ? "Moves: " + label.removePrefix(prefix) : label;
  }

  public function setKey(id:String):String return hierarchy == null ? "" : "set:" + hierarchy.definition.id + ":" + id;
  /** Body root to the kind of moving joint that carries it. */
  final jointOf:Map<String, String> = [];
  final childCache:Map<String, Array<String>> = [];
  /** Accessible names of the rows whose shown name repeats in the tree, as of `distinctNamesRevision`. */
  final distinctNames:Map<String, String> = [];
  var distinctNamesRevision:Int = -1;
  var cachedSceneRevision:Int = -1;
  var cachedFilterRevision:Int = -1;
  var cachedSelectionKey:String = "";
  var filter:String = "";
  var filterRevision:Int = 0;
  public function setFilter(value:String):Void {
    var next = (value ?? "").trim().toLowerCase();
    if (next != filter) {
      filter = next;
      filterRevision++;
    }
  }
  public function isGroup(key:String):Bool {
    syncProvider();
    return groups.exists(key);
  }
  public function assemblyKey(path:String = ""):String return hierarchy?.key(path) ?? "scene";
  public function groupInfo(key:String):Null<{label:String, path:String, kind:String, count:Int, shown:Int}> {
    syncProvider();
    var group = groups.get(key);
    if (group == null) return null;
    var members = visibilityMembers(key), shown = 0;
    for (id in members) {
      if (scene.isVisible(id)) shown++;
    }
    return {
      label: group.label,
      path: group.path,
      kind: group.kind,
      count: members.length,
      shown: shown
    };
  }
  /** Copyable row name without visibility, motion or occurrence-count decorations. */
  public function itemName(key:String):String {
    if (key == "scene") return "Scene";
    var group = groups.get(key);
    if (group != null) return group.label;
    var source = sourceFeature(key);
    if (source != null) return source.label;
    var item = scene.object(key);
    if (item != null) return item.label;
    var pair = key.splitOnce(":feature:");
    if (pair != null) {
      var id = pair.before,
        index = (switch Int.parse(pair.after.trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
      if (index != null && index >= 0 && index < scene.cadFeatureCount(id))
        return "Feature " + (index + 1) + " · " + scene.cadFeatureNameAt(id, index);
      return "Feature";
    }
    return displayLabel(key);
  }
  /** The name a row shows, without its visibility, motion or occurrence-count decorations. */
  function rowName(key:String):String
    return !groups.exists(key) && scene.object(key) != null ? displayLabel(key) : itemName(key);
  /**
   * The row's name for assistive technology: the name it shows, unless other rows of the tree show the same one. Those
   * also say which level or parent they are in, and are numbered among siblings that share the name.
   */
  public function accessibleLabel(key:String):Null<String> {
    syncProvider();
    if (distinctNamesRevision != scene.contentRevision) {
      distinctNamesRevision = scene.contentRevision;
      nameRepeatedRows();
    }
    return distinctNames.get(key) ?? rowName(key);
  }
  /** Names every row that shares its shown name with another, in time linear in the size of the whole tree. */
  function nameRepeatedRows():Void {
    distinctNames.clear();
    // Tree order, so that a parent is named before the rows that mention it. An empty parent or level means none.
    final order:Array<String> = [], shownNames:Map<String, String> = [];
    final parentKeys:Map<String, String> = [], levelKeys:Map<String, String> = [];
    final sharing:Map<String, Int> = [], onLevel:Map<String, Int> = [], inParent:Map<String, Int> = [];
    function count(counts:Map<String, Int>, name:String):Void counts.set(name, (counts.get(name) ?? 0) + 1);
    function add(key:String, name:String, parent:String, level:String):Void {
      order.push(key);
      shownNames.set(key, name);
      parentKeys.set(key, parent);
      levelKeys.set(key, level);
      count(sharing, name);
      count(onLevel, level + "\n" + name);
      count(inParent, parent + "\n" + name);
    }
    final sources:Map<String, Array<materia.project.SceneSourceMap.SceneSourceFeature>> = [];
    final map = scene.sourceMap;
    if (map != null) {
      for (feature in map.features) {
        final owner = PROJECT + feature.occurrence;
        var owned = sources.get(owner);
        if (owned == null) {
          owned = [];
          sources.set(owner, owned);
        }
        owned.push(feature);
      }
    }
    function visit(key:String, parent:String, level:String):Void {
      if (shownNames.exists(key)) return;
      add(key, rowName(key), parent, level);
      final group = groups.get(key);
      final within = group != null && group.kind == "Storey" ? key : level;
      final members = children.get(key);
      if (members != null) {
        for (child in members) visit(child, key, within);
      }
      final features = sources.get(key);
      if (features != null) {
        for (feature in features) add("source:" + feature.id, feature.label, key, within);
      }
      if (group == null) {
        for (index in 0...scene.cadFeatureCount(key)) {
          final feature = key + ":feature:" + index;
          add(feature, itemName(feature), key, within);
        }
      }
    }
    for (key in rootChildren()) visit(key, "", "");

    final taken:Map<String, Bool> = [for (name in sharing.keys()) name => true];
    final numbered:Map<String, Int> = [];
    for (key in order) {
      final shown = shownNames.get(key) ?? key;
      final total = sharing.get(shown) ?? 0;
      if (total < 2) continue;
      final parent = parentKeys.get(key) ?? "", level = levelKeys.get(key) ?? "";
      final sibling = parent + "\n" + shown;
      final siblings = inParent.get(sibling) ?? 0;
      var name = shown;
      if (level != "" && onLevel.get(level + "\n" + shown) == 1) {
        name += " on " + (distinctNames.get(level) ?? shownNames.get(level) ?? level);
      } else {
        if (siblings > 1) {
          count(numbered, sibling);
          name += " " + (numbered.get(sibling) ?? 1);
        }
        if (parent != "" && siblings < total)
          name += " in " + (distinctNames.get(parent) ?? shownNames.get(parent) ?? parent);
        // The only root of this name keeps it: every other row that shares it says where it is.
        if (name == shown) continue;
      }
      // Another row can already show the composed name, as an authored "Stud 1" beside two called "Stud".
      var distinct = name, attempt = 2;
      while (taken.exists(distinct)) {
        distinct = name + " (" + attempt + ")";
        attempt++;
      }
      taken.set(distinct, true);
      distinctNames.set(key, distinct);
    }
  }
  /** Object names are resolved when project overrides are materialized, never in the tree. */
  function displayLabel(key:String):String {
    var source = sourceFeature(key);
    if (source != null) return source.label;
    var shortLabel = shortLabels.get(key);
    if (shortLabel != null) return shortLabel;
    var item = scene.object(key);
    return item?.label ?? key;
  }
  function matches(key:String):Bool {
    if (filter == "" || key == selectionKey()) return true;
    var source = sourceFeature(key);
    if (source != null) return source.label.toLowerCase().contains(filter);
    var group = children.get(key);
    if (isGroup(key)) {
      var info = groups.get(key);
      if (info != null && info.label.toLowerCase().contains(filter)) return true;
      if (group != null) {
        for (child in group) {
          if (matches(child)) return true;
        }
      }
      return false;
    }
    var item = scene.object(key);
    if (item != null) {
      if (displayLabel(key).toLowerCase().contains(filter)
        || item.label.toLowerCase().contains(filter)
        || scene.objectDetail(key).toLowerCase().contains(filter)
        || item.kind.toLowerCase().contains(filter)) {
        return true;
      }
      if (group != null) {
        for (child in group) {
          if (matches(child)) return true;
        }
      }
      var map = scene.sourceMap;
      if (map != null) {
        for (mapped in map.features) {
          if (PROJECT + mapped.occurrence == key
            && mapped.label.toLowerCase().contains(filter)) {
            return true;
          }
        }
      }
      for (index in 0...scene.cadFeatureCount(key)) {
        if (scene.cadFeatureNameAt(key,
          index).toLowerCase().contains(filter)) {
          return true;
        }
      }
      return false;
    }
    return key == "scene";
  }
  function visibleChildren(parentKey:String):Array<String> {
    syncProvider();
    if (cachedSceneRevision != scene.contentRevision
      || cachedFilterRevision != filterRevision || cachedSelectionKey != selectionKey()) {
      childCache.clear();
      cachedSceneRevision = scene.contentRevision;
      cachedFilterRevision = filterRevision;
      cachedSelectionKey = selectionKey();
    }
    var cached = childCache.get(parentKey);
    if (cached != null) return cached;
    var result:Array<String> = [];
    if (parentKey == "scene") {
      for (key in rootChildren()) {
        if (matches(key)) result.push(key);
      }
    } else {
      var members = children.get(parentKey);
      if (members != null) {
        for (child in members) {
          if (matches(child)) result.push(child);
        }
      }
      var sourceMap = scene.sourceMap;
      if (sourceMap != null) {
        for (feature in sourceMap.features) {
          if (PROJECT + feature.occurrence == parentKey
            && matches("source:" + feature.id)) {
            result.push("source:" + feature.id);
          }
        }
      }
      if (!isGroup(parentKey)) {
        for (index in 0...scene.cadFeatureCount(parentKey)) {
          var key = parentKey + ":feature:" + index;
          if (filter == "" || key == selectionKey() || scene.cadFeatureNameAt(parentKey,
            index).toLowerCase().contains(filter)) {
            result.push(key);
          }
        }
      }
    }
    childCache.set(parentKey, result);
    return result;
  }
  inline function syncProvider():Void {
    if (hierarchy != null || provider == null || providerRevision == scene.contentRevision) return;
    rebuildFromProvider();
  }
  function rebuildFromProvider():Void {
    providerRevision = scene.contentRevision;
    groups.clear();
    children.clear();
    parentOf.clear();
    shortLabels.clear();
    providerRootOrder = [];
    childCache.clear();
    selectedMembersKey = "";
    var active = provider;
    if (active == null) return;
    var snapshot = active.build([for (item in scene.items()) item.id], id -> {
      var item = scene.object(id);
      return item?.label ?? id;
    });
    if (snapshot == null) return;
    for (key => group in snapshot.groups) groups.set(key, group);
    for (key => members in snapshot.children) children.set(key, members);
    for (key => parent in snapshot.parents) {
      if (parent != "scene") parentOf.set(key, parent);
    }
    for (key => label in snapshot.shortLabels) shortLabels.set(key, label);
    providerRootOrder = snapshot.rootOrder;
  }
  /** Hierarchy membership is independent of object names. */
  public function new(scene:EditorScene, ?definition:AssemblyDefinition, ?provider:SceneHierarchyProvider) {
    this.scene = scene;
    this.provider = provider;
    scene.selectionObjects = selectedObjects;
    scene.sourceSelection = sourceFeatures;
    if (provider != null || definition == null) {
      if (provider != null) {
        rebuildFromProvider();
        if (groups.keys().hasNext()) {
          var visibilityGroups:Map<String, Array<String>> = ["scene" => visibilityMembers("scene")];
          for (key in groups.keys()) visibilityGroups.set(key, visibilityMembers(key));
          SceneVisibility.rebind(scene, visibilityGroups, null);
        }
      }
      return;
    }
    var authored = new AssemblyHierarchy(definition, [for (item in scene.items()) item.id]);
    hierarchy = authored;
    for (key => group in authored.groups) {
      groups.set(key, {
        label: group.label,
        path: group.path,
        kind: group.path == "" ? "Assembly" : "Group",
        icon: IconName.Hierarchy,
        defaultExpanded: false,
        unitLabel: "part occurrences"
      });
    }
    for (key => members in authored.children) children.set(key, members);
    for (key => parent in authored.parents) {
      if (parent != "scene") parentOf.set(key, parent);
    }
    for (occurrence in authored.definition.occurrences) {
      var id = PROJECT + occurrence.id;
      if (parentOf.exists(id)) {
        partsOf.set(id, parentOf.get(id));
      }
    }
    for (joint in authored.definition.joints) {
      if (joint.role == "tree"
        && joint.type != "fixed") {
        jointOf.set(PROJECT + joint.child,
          '${joint.type}');
      }
    }
    var available = [for (item in scene.items()) item.id => true];
    var selections = machinekit.assembly.AssemblySets.derive(authored.definition);
    if (selections.length > 0) {
      var root = setKey("all"), entries:Array<String> = [];
      setsRoot = root;
      groups.set(root, {
        label: "Sets",
        path: "Sets",
        kind: "Set",
        icon: IconName.Hierarchy,
        defaultExpanded: false,
        unitLabel: "part occurrences"
      });
      children.set(root, entries);
      var all:Array<String> = [];
      for (selection in selections) {
        var members = [for (id in selection.members) if (available.exists(PROJECT + id)) PROJECT + id];
        if (members.length == 0) continue;
        var key = setKey(selection.id);
        setMembers.set(key, members);
        for (id in members) {
          if (!all.contains(id)) all.push(id);
        }
        final label = setLabel(selection.label);
        groups.set(key, {
          label: label,
          path: label,
          kind: "Set",
          icon: IconName.Hierarchy,
          defaultExpanded: false,
          unitLabel: "part occurrences"
        });
        children.set(key, []);
        entries.push(key);
        parentOf.set(key, root);
      }
      setMembers.set(root, all);
    }
    var visibilityGroups:Map<String, Array<String>> = ["scene" => visibilityMembers("scene")];
    for (key in groups.keys()) visibilityGroups.set(key, visibilityMembers(key));
    var legacy = false;
    for (item in scene.items()) {
      for (key in item.hiddenBy) {
        if (key.startsWith("parts:")
          || key.startsWith(PROJECT)) {
          legacy = true;
        }
      }
    }
    SceneVisibility.rebind(scene,
      visibilityGroups,
      legacy ? LegacyAssemblyVisibility.groups(authored.definition) : null);
  }

  /** Preserve scene order, inserting each assembly where its first occurrence appears. */
  function rootChildren():Array<String> {
    syncProvider();
    var result:Array<String> = [], seen:Map<String, Bool> = [];
    if (hierarchy == null && providerRootOrder.length > 0) {
      for (key in providerRootOrder) {
        if (!seen.exists(key)) {
          seen.set(key, true);
          result.push(key);
        }
      }
    }
    for (item in scene.items()) {
      var key = item.id;
      while (parentOf.exists(key)) key = parentOf.get(key);
      if (!seen.exists(key)) {
        seen.set(key, true);
        result.push(key);
      }
    }
    var root = setsRoot;
    if (root != null) {
      var entries = children.get(root);
      if (entries != null && entries.length > 0) result.push(root);
    }
    return result;
  }

  function revealedGroup():String {
    var group = partsOf.get(scene.selectedId);
    return group ?? "";
  }
  /** Top-level items are the tree's roots; an empty scene shows its Scene row. */
  function rootKeys():Array<String> {
    var top = visibleChildren("scene");
    return top.length > 0 ? top : ["scene"];
  }
  public function rootCount():Int return rootKeys().length;
  public function rootRange(start:Int, count:Int):Array<TreeRootMetadata>
    return [for (key in rootKeys().slice(Math.max(start, 0).toInt(), Math.max(start + count, 0).toInt()))
      new TreeRootMetadata(key, visibleChildren(key).length > 0)];
  public function childCount(parentKey:String):Int {
    return visibleChildren(parentKey).length;
  }
  public function childKeyAt(parentKey:String, index:Int):String {
    var result = visibleChildren(parentKey);
    if (index < 0 || index >= result.length) throw "Scene tree child index is out of range";
    return result[index];
  }
  public function initiallyExpanded(key:String):Bool {
    syncProvider();
    if (filter != "") return true;
    if (key == "scene") return true;
    var group = groups.get(key);
    if (group != null) return group.defaultExpanded || revealedGroup() == key;
    if (scene.sourceMap != null && scene.items().length == 1 && childCount(key) > 0) return true;
    if (provider != null) return false;
    var item = scene.object(key);
    return item != null && (scene.isCadPart(item.id) || children.exists(item.id));
  }
  public function estimatedExtent():Float return 28.0;
  public function extentIsUniform():Bool return true;
  public function extentAt(key:String):Float return 28.0;
  function iconLabeledItem(key:String, label:String, icon:IconName, ?detail:String):View {
    var members = visibilityMembers(key), shown = 0;
    for (id in members) {
      if (scene.isVisible(id)) shown++;
    }
    var item = scene.object(key);
    var own = visibilityGroup(key) ? !SceneVisibility.groupHidden(scene, key, members) : item == null || item.visible;
    var accessible = accessibleLabel(key);
    var base = rowName(key);
    var actionLabel:Null<String> = accessible != null && accessible != base && label.startsWith(base)
      ? accessible + label.removePrefix(base) : null;
    return new SceneTreeRow(key, label, icon, detail, shown > 0 || members.length == 0,
      own, shown > 0 && shown < members.length, members.length == 0 ? null : () -> {
        toggleVisibility(key);
      }, isGroup(key) && members.length > 0 ? () -> {
      selectKey(key);
      isolateSelected();
    } : null, actionLabel);
  }
  public function buildItem(key:String):View {
    syncProvider();
    var source = sourceFeature(key);
    if (source != null) {
      var map = scene.sourceMap;
      var linked = map == null ? [] : materia.project.SceneSourceMap.SceneSourceMaps.tooling(map, source.id);
      return iconLabeledItem(key,
        source.label,
        IconName.Grid,
        linked.length == 0 ? "Source feature" : "Source feature · " + linked.length + " tooling occurrences");
    }
    var group = groups.get(key);
    var info = groupInfo(key);
    if (info != null && group != null) {
      return iconLabeledItem(key,
        info.label + " (" + info.count + ")",
        group.icon,
        info.kind + (info.path == "" ? "" : " · " + info.path) + " · " + info.count + " " + group.unitLabel);
    }
    var item = scene.object(key);
    if (item != null) {
      var joint = jointOf.get(key);
      var shown = displayLabel(key);
      return iconLabeledItem(key,
        shown + (joint == null ? "" : " · " + joint) + (scene.isVisible(key) ? "" : " (hidden)"),
        IconName.Cube,
        scene.objectDetail(item.id));
    }
    if (key.contains(":feature:")) {
      return iconLabeledItem(key,
        itemName(key),
        IconName.Grid);
    }
    return iconLabeledItem(key, "Scene", IconName.Hierarchy);
  }
}
