package app.editor.viewport;

import app.ui.EditorScene;
import haxeon.ui.editing.EditHistory.EditOperation;

typedef VisibilityState = {
  final id:String;
  final visible:Bool;
  final hiddenBy:Array<String>;
}

/** Authored object visibility and inherited tree masks are independent. Changes publish atomically. */
class SceneVisibility {
  public static function masks(value:Null<Array<String>>):Array<String> return value?.copy() ?? [];
  public static function shown(visible:Bool,
      hiddenBy:Null<Array<String>>):Bool return visible && (hiddenBy == null || hiddenBy.length == 0);
  public static function same(a:Null<Array<String>>, b:Null<Array<String>>):Bool {
    final first = masks(a);
    final second = masks(b);
    if (first.length != second.length) return false;
    for (i in 0...first.length) {
      if (!second.contains(first[i])) return false;
    }
    return true;
  }
  public static function snapshot(scene:EditorScene):Array<VisibilityState> return [for (item in scene.items()) {
    id: item.id, visible: item.visible, hiddenBy: masks(item.hiddenBy)
  }];

  public static function groupHidden(scene:EditorScene, key:String, members:Array<String>):Bool {
    for (id in members) {
      final item = scene.object(id);
      if (item != null && item.hiddenBy.contains(key)) return true;
    }
    return false;
  }
  /** Regenerated hierarchy membership is derived. Rebind saved group masks to its current subtree. */
  public static function rebind(scene:EditorScene,
      groups:Map<String, Array<String>>,
      ?legacyGroups:Map<String, Array<String>>):Void {
    final active:Map<String, Bool> = [];
    for (item in scene.items()) {
      for (key in item.hiddenBy) {
        if (groups.exists(key)) active.set(key, true);
      }
    }
    // Old body and Parts keys do not identify authored assemblies. Preserve their
    // effective hiding as local part flags instead of guessing a new owning group.
    final legacyHidden:Map<String, Bool> = [];
    if (legacyGroups != null) {
      for (item in scene.items()) {
        for (key in item.hiddenBy) {
          if (groups.exists(key) || key == "isolate:scene") continue;
          final members = legacyGroups.get(key);
          if (members == null) legacyHidden.set(item.id, true);
          else for (id in members) legacyHidden.set(id, true);
        }
      }
    }
    final states:Array<VisibilityState> = [];
    var changed = false;
    for (item in scene.items()) {
      final masks:Array<String> = [];
      if (item.hiddenBy.contains("isolate:scene")) masks.push("isolate:scene");
      for (key in active.keys()) {
        final members = groups.get(key);
        if (members != null && members.contains(item.id)) masks.push(key);
      }
      final visible = item.visible && !legacyHidden.exists(item.id);
      if (visible != item.visible || !same(item.hiddenBy, masks)) changed = true;
      states.push({id: item.id, visible: visible, hiddenBy: masks});
    }
    if (changed) apply(scene, states);
  }
  public static function toggle(scene:EditorScene, key:String, members:Array<String>, group:Bool):Bool {
    if (members.length == 0) return false;
    var after = snapshot(scene);
    final hide = !groupHidden(scene, key, members);
    for (state in after) {
      if (members.contains(state.id)) {
        if (group) {
          state.hiddenBy.remove(key);
          if (hide) state.hiddenBy.push(key);
        }
      }
    }
    if (!group) {
      after = [for (state in after) {
        id: state.id, visible: members.contains(state.id) ? !state.visible : state.visible, hiddenBy: state.hiddenBy
      }];
    }
    return edit(scene, if (group && hide) "Hide group" else if (group) "Show group" else "Toggle object visibility",
      after);
  }
  public static function showAll(scene:EditorScene):Bool return edit(scene, "Show all", [for (item in scene.items()) {
    id: item.id, visible: true, hiddenBy: []
  }]);

  public static function isolate(scene:EditorScene,
      members:Array<String>,
      ?revealGroups:Array<String>,
      forceSelected:Bool = true):Bool {
    if (members.length == 0) return false;
    final after:Array<VisibilityState> = [];
    for (item in scene.items()) {
      final selected = members.contains(item.id);
      final groups = masks(item.hiddenBy);
      groups.remove("isolate:scene");
      // Reveal ancestors for their full membership so a saved state's rebind retains the same visibility.
      if (revealGroups != null) {
        for (key in revealGroups) groups.remove(key);
      }
      if (!selected) groups.push("isolate:scene");
      after.push({id: item.id, visible: selected && forceSelected ? true : item.visible, hiddenBy: groups});
    }
    return edit(scene, "Isolate selected", after);
  }
  static function edit(scene:EditorScene, label:String, after:Array<VisibilityState>):Bool {
    if (scene.part != null) return false;
    final before = snapshot(scene);
    var changed = false;
    for (i in 0...before.length) {
      if (before[i].visible != after[i].visible || !same(before[i].hiddenBy,
        after[i].hiddenBy)) {
        changed = true;
      }
    }
    if (!changed) return false;
    if (scene.viewOnly) {
      apply(scene, after);
      return true;
    }
    var bytes = 128;
    for (states in [before, after]) {
      for (state in states) {
        bytes += 64 + state.id.byteLength();
        for (key in state.hiddenBy) bytes += 16 + key.byteLength();
      }
    }
    return scene.document.apply(EditOperation(label,
      () -> apply(scene, after),
      () -> apply(scene, before),
      null,
      null,
      null,
      bytes));
  }
  static function apply(scene:EditorScene, states:Array<VisibilityState>):Void {
    final transaction = scene.scene.beginTransaction();
    var changes:nativekit.scene.ChangeSet;
    try {
      for (state in states) {
        if (scene.object(state.id) != null) {
          transaction.setVisibility(scene.runtimeFor(state.id).node,
            shown(state.visible, state.hiddenBy));
        }
      }
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    for (state in states) {
      final item = scene.object(state.id);
      if (item != null) {
        item.visible = state.visible;
        item.hiddenBy = masks(state.hiddenBy);
      }
    }
    scene.publish(null, false, changes);
  }
}
