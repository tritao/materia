package app.scene;

import app.core.editor.LegacyAssemblyVisibility;
import app.core.editor.AssemblyHierarchy;
import app.core.ui.SceneModelingSurface.SceneModelingSurfaces;
import app.core.editor.SceneHierarchyProvider;
import app.core.editor.SceneHierarchyProvider.SceneHierarchyGroup;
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
  public final scrollController = haxeon.ui.widgets.scroll.ScrollController();
  /** The hierarchy's selection and expansion, kept past its mount; a search shows its own (`filteredTreeController`). */
  public final treeController = TreeController();
  /** The selection and expansion of the hierarchy while it shows search results. */
  public final filteredTreeController = TreeController();
  var selectedGroup:Null<String>;
  var groupSelectionRevision:Int = -1;
  public function selectionKey():String {
    final group = selectedGroup;
    return group != null && groupSelectionRevision == scene.selectionRevision ? group : scene.treeSelectionKey();
  }
  /** Complete root-to-row path; includes every authored assembly and a CAD feature's owning part. */
  public function selectionPath():Array<String> {
    return objectPath(selectionKey());
  }
  /** Authored tree path for a physical object, independent of expansion and search. */
  function sourceFeature(key:String):Null<materia.project.SceneSourceMap.SceneSourceFeature> {
    final map = scene.sourceMap;
    if (!key.startsWith("source:") || map == null) return null;
    for (feature in map.features) {
      if (key == "source:" + feature.id) return feature;
    }
    return null;
  }
  public function sourceFeatures():Array<materia.project.SceneSourceMap.SceneSourceFeature> {
    final map = scene.sourceMap;
    if (map == null) return [];
    final feature = sourceFeature(selectionKey());
    if (feature != null) return [feature];
    final id = scene.selectedId.removePrefix(PROJECT);
    if (scene.selectedCadFaceIndex >= 0) {
      var matches = map.features.filter(candidate -> candidate.occurrence == id
        && candidate.faces.contains(scene.selectedCadFaceIndex));
      if (matches.length > 1) {
        final rootIds = materia.project.SceneSourceMap.SceneSourceMaps.sources(map, id);
        matches = matches.filter(candidate -> !rootIds.contains(candidate.id));
      }
      if (matches.length > 0) return matches;
    }
    final ids = materia.project.SceneSourceMap.SceneSourceMaps.sources(map, id);
    return map.features.filter(candidate -> ids.contains(candidate.id));
  }
  public function objectPath(key:String):Array<String> {
    syncProvider();
    final source = sourceFeature(key);
    if (source != null) return objectPath(PROJECT + source.occurrence).concat([key]);
    if (key == "scene") return ["scene"];
    final path = [key];
    var cursor = key;
    final pair = cursor.splitOnce(":feature:");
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
    final previous = selectionKey();
    final source = sourceFeature(key);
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
    final key = selectionKey();
    final map = scene.sourceMap;
    if (map != null && (sourceFeature(key) != null || scene.selectedCadFaceIndex >= 0)) {
      final result:Array<String> = [];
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
    final set = setMembers.get(key);
    if (set != null) return set.copy();
    if (!visibilityGroup(key)) return scene.object(key) == null ? [] : [key];
    final objectIds:Map<String, Bool> = [];
    for (item in scene.items()) objectIds.set(item.id, true);
    final visited:Map<String, Bool> = [];
    final result:Array<String> = [];
    function visit(id:String):Void {
      if (visited.exists(id)) return;
      visited.set(id, true);
      if (objectIds.exists(id)) result.push(id);
      final descendants = children.get(id);
      if (descendants != null) {
        for (child in descendants) visit(child);
      }
    }
    visit(key);
    return result;
  }
  public function visibilityGroup(key:String):Bool {
    syncProvider();
    final descendants = children.get(key);
    return key == "scene" || isGroup(key) || (descendants != null && descendants.length > 0);
  }
  /** Unfiltered hierarchy for secondary visibility controls; excludes CAD feature rows. */
  public function visibilityChildren(key:String):Array<String> {
    syncProvider();
    if (key == "scene") {
      return rootChildren();
    }
    final result = children.get(key);
    return result?.copy() ?? [];
  }
  public function visibilityLabel(key:String):String {
    if (key == "scene") return "All components";
    if (isGroup(key)) {
      final group = groups.get(key);
      return group?.label ?? key;
    }
    return displayLabel(key);
  }
  public function visibilityState(key:String):{shown:Bool, mixed:Bool, own:Bool} {
    var members = visibilityMembers(key), count = 0;
    for (id in members) {
      if (scene.isVisible(id)) count++;
    }
    final item = scene.object(key);
    return {
      shown: count > 0,
      mixed: count > 0 && count < members.length,
      own: visibilityGroup(key) ? !SceneVisibility.groupHidden(scene, key, members) : item != null && item.visible
    };
  }
  public function toggleVisibility(key:String):Bool {
    if (canChangeVisibility != null && !canChangeVisibility()) return false;
    final changed = SceneVisibility.toggle(scene, key, visibilityMembers(key), visibilityGroup(key));
    if (changed && onVisibilityChanged != null) onVisibilityChanged();
    return changed;
  }
  public function showAll():Bool {
    if (canChangeVisibility != null && !canChangeVisibility()) return false;
    final changed = SceneVisibility.showAll(scene);
    if (changed && onVisibilityChanged != null) onVisibilityChanged();
    return changed;
  }
  public function isolateSelected():Bool {
    if (canChangeVisibility != null && !canChangeVisibility()) return false;
    final key = selectionKey();
    final ancestors = ["scene", key];
    var cursor = key;
    while (parentOf.exists(cursor)) {
      cursor = parentOf.get(cursor);
      ancestors.push(cursor);
    }
    final changed = SceneVisibility.isolate(scene, visibilityMembers(key), ancestors, !visibilityGroup(key));
    if (changed && onVisibilityChanged != null) onVisibilityChanged();
    return changed;
  }
  static inline final PROJECT:String = "project:";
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
    final next = (value ?? "").trim().toLowerCase();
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
    final group = groups.get(key);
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
    final group = groups.get(key);
    if (group != null) return group.label;
    final source = sourceFeature(key);
    if (source != null) return source.label;
    final item = scene.object(key);
    if (item != null) return item.label;
    final pair = key.splitOnce(":feature:");
    if (pair != null) {
      final id = pair.before;
      final index = (switch Int.parse(pair.after.trim()) {
        case Ok(v): (v:Null<Int>);
        case Err(_): null;
      });
      if (index != null && index >= 0 && index < SceneModelingSurfaces.of(scene).featureCount(id))
        return "Feature " + (index + 1) + " · " + SceneModelingSurfaces.of(scene).featureName(id, index);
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
    final order:Array<String> = [];
    final shownNames:Map<String, String> = [];
    final parentKeys:Map<String, String> = [];
    final levelKeys:Map<String, String> = [];
    final sharing:Map<String, Int> = [];
    final onLevel:Map<String, Int> = [];
    final inParent:Map<String, Int> = [];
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
        for (index in 0...SceneModelingSurfaces.of(scene).featureCount(key)) {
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
      final parent = parentKeys.get(key) ?? "";
      final level = levelKeys.get(key) ?? "";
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
      var distinct = name;
      var attempt = 2;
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
    final source = sourceFeature(key);
    if (source != null) return source.label;
    final shortLabel = shortLabels.get(key);
    if (shortLabel != null) return shortLabel;
    final item = scene.object(key);
    return item?.label ?? key;
  }
  function matches(key:String):Bool {
    if (filter == "" || key == selectionKey()) return true;
    final source = sourceFeature(key);
    if (source != null) return source.label.toLowerCase().contains(filter);
    final group = children.get(key);
    if (isGroup(key)) {
      final info = groups.get(key);
      if (info != null && info.label.toLowerCase().contains(filter)) return true;
      if (group != null) {
        for (child in group) {
          if (matches(child)) return true;
        }
      }
      return false;
    }
    final item = scene.object(key);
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
      final map = scene.sourceMap;
      if (map != null) {
        for (mapped in map.features) {
          if (PROJECT + mapped.occurrence == key
            && mapped.label.toLowerCase().contains(filter)) {
            return true;
          }
        }
      }
      for (index in 0...SceneModelingSurfaces.of(scene).featureCount(key)) {
        if (SceneModelingSurfaces.of(scene).featureName(key,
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
    final cached = childCache.get(parentKey);
    if (cached != null) return cached;
    final result:Array<String> = [];
    if (parentKey == "scene") {
      for (key in rootChildren()) {
        if (matches(key)) result.push(key);
      }
    } else {
      final members = children.get(parentKey);
      if (members != null) {
        for (child in members) {
          if (matches(child)) result.push(child);
        }
      }
      final sourceMap = scene.sourceMap;
      if (sourceMap != null) {
        for (feature in sourceMap.features) {
          if (PROJECT + feature.occurrence == parentKey
            && matches("source:" + feature.id)) {
            result.push("source:" + feature.id);
          }
        }
      }
      if (!isGroup(parentKey)) {
        for (index in 0...SceneModelingSurfaces.of(scene).featureCount(parentKey)) {
          final key = parentKey + ":feature:" + index;
          if (filter == "" || key == selectionKey() || SceneModelingSurfaces.of(scene).featureName(parentKey,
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
    final active = provider;
    if (active == null) return;
    final snapshot = active.build([for (item in scene.items()) item.id], id -> {
      final item = scene.object(id);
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
  public function new(final scene:EditorScene, ?definition:AssemblyDefinition, ?provider:SceneHierarchyProvider) {
    this.provider = provider;
    scene.selectionObjects = selectedObjects;
    scene.sourceSelection = sourceFeatures;
    if (provider != null || definition == null) {
      if (provider != null) {
        rebuildFromProvider();
        if (groups.keys().hasNext()) {
          final visibilityGroups:Map<String, Array<String>> = ["scene" => visibilityMembers("scene")];
          for (key in groups.keys()) visibilityGroups.set(key, visibilityMembers(key));
          SceneVisibility.rebind(scene, visibilityGroups, null);
        }
      }
      return;
    }
    final authored = AssemblyHierarchy(definition, [for (item in scene.items()) item.id]);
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
      final id = PROJECT + occurrence.id;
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
    final available = [for (item in scene.items()) item.id => true];
    final selections = materia.assembly.AssemblySets.derive(authored.definition);
    if (selections.length > 0) {
      final root = setKey("all");
      final entries:Array<String> = [];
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
      final all:Array<String> = [];
      for (selection in selections) {
        final members = [for (id in selection.members) if (available.exists(PROJECT + id)) PROJECT + id];
        if (members.length == 0) continue;
        final key = setKey(selection.id);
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
    final visibilityGroups:Map<String, Array<String>> = ["scene" => visibilityMembers("scene")];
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
    final result:Array<String> = [];
    final seen:Map<String, Bool> = [];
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
    final root = setsRoot;
    if (root != null) {
      final entries = children.get(root);
      if (entries != null && entries.length > 0) result.push(root);
    }
    return result;
  }

  function revealedGroup():String {
    final group = partsOf.get(scene.selectedId);
    return group ?? "";
  }
  /** Top-level items are the tree's roots; an empty scene shows its Scene row. */
  function rootKeys():Array<String> {
    final top = visibleChildren("scene");
    return top.length > 0 ? top : ["scene"];
  }
  public function rootCount():Int return rootKeys().length;
  public function rootRange(start:Int, count:Int):Array<TreeRootMetadata>
    return [for (key in rootKeys().slice(Math.max(start, 0).toInt(), Math.max(start + count, 0).toInt()))
      TreeRootMetadata(key, visibleChildren(key).length > 0)];
  public function childCount(parentKey:String):Int {
    return visibleChildren(parentKey).length;
  }
  public function childKeyAt(parentKey:String, index:Int):String {
    final result = visibleChildren(parentKey);
    if (index < 0 || index >= result.length) throw "Scene tree child index is out of range";
    return result[index];
  }
  public function initiallyExpanded(key:String):Bool {
    syncProvider();
    if (filter != "") return true;
    if (key == "scene") return true;
    final group = groups.get(key);
    if (group != null) return group.defaultExpanded || revealedGroup() == key;
    if (scene.sourceMap != null && scene.items().length == 1 && childCount(key) > 0) return true;
    if (provider != null) return false;
    final item = scene.object(key);
    return item != null
      && (SceneModelingSurfaces.existing(scene)?.isModeledPart(item.id) == true || children.exists(item.id));
  }
  public function estimatedExtent():Float return 28.0;
  public function extentIsUniform():Bool return true;
  public function extentAt(key:String):Float return 28.0;
  function iconLabeledItem(key:String, label:String, icon:IconName, ?detail:String):View {
    final members = visibilityMembers(key);
    var shown = 0;
    for (id in members) {
      if (scene.isVisible(id)) shown++;
    }
    final item = scene.object(key);
    final own = visibilityGroup(key) ? !SceneVisibility.groupHidden(scene, key, members) : item == null || item.visible;
    final accessible = accessibleLabel(key);
    final base = rowName(key);
    final actionLabel:Null<String> = accessible != null && accessible != base && label.startsWith(base)
      ? accessible + label.removePrefix(base) : null;
    return SceneTreeRow(key, label, icon, {detail: detail,
      visible: shown > 0 || members.length == 0,
      ownVisible: own,
      mixed: shown > 0 && shown < members.length,
      toggle: members.length == 0 ? null : () -> {
        toggleVisibility(key);
      },
        isolate: isGroup(key) && members.length > 0 ? () -> {
      selectKey(key);
      isolateSelected();
    } : null,
      actionLabel: actionLabel});
  }
  public function buildItem(key:String):View {
    syncProvider();
    final source = sourceFeature(key);
    if (source != null) {
      final map = scene.sourceMap;
      final linked = map == null ? [] : materia.project.SceneSourceMap.SceneSourceMaps.tooling(map, source.id);
      return iconLabeledItem(key,
        source.label,
        IconName.Grid,
        linked.length == 0 ? "Source feature" : "Source feature · " + linked.length + " tooling occurrences");
    }
    final group = groups.get(key);
    final info = groupInfo(key);
    if (info != null && group != null) {
      return iconLabeledItem(key,
        info.label + " (" + info.count + ")",
        group.icon,
        info.kind + (info.path == "" ? "" : " · " + info.path) + " · " + info.count + " " + group.unitLabel);
    }
    final item = scene.object(key);
    if (item != null) {
      final joint = jointOf.get(key);
      final shown = displayLabel(key);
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
