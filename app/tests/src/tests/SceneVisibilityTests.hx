package tests;

import app.Present;
import app.persistence.SceneCodec;
import app.project.ProjectDocumentSession;
import app.scene.EditorScene;
import app.scene.EditorSceneTree;
import app.scene.HierarchyTreeView;
import app.scene.SceneVisibility;
import materia.cad.modeling.AssemblyModel;
import haxeon.ui.core.NodeId;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import materia.assembly.AssemblyFrames;
import materia.machine.artifacts.MachineArtifacts;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.SceneObjectData;

@:access(haxeon.ui.core.RenderNode)
@:access(haxeon.ui.core.UiContext) class SceneVisibilityTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function paintCommands(node:haxeon.ui.core.RenderNode):Int {
    final canvas = haxeon.ui.Canvas();
    node.paintContent(canvas);
    final list = haxeon.ui.DisplayList.create();
    canvas.update(list);
    final count = list.info().commandCount;
    list.dispose();
    return count;
  }
  static function item(scene:EditorScene, id:String):app.scene.EditorScene.EditorSceneObject {
    final result = scene.object(id);
    if (result == null) throw "Missing visibility test object";
    return result;
  }
  static function data():Array<SceneObjectData> return [for (id in [
    "base",
    "cover",
    "bracket",
    "slide",
    "tool",
    "other"
  ]) SceneObjectData {
    id = "project:" + id, label = id, type = "rectangle", x = 0.0, y = 0.0, z = 0.0, width = 1.0, height = 1.0,
    depth = 1.0, collisionEnabled = false, dynamicBody = false, mass = 1.0, red = 0.5, green = 0.5, blue = 0.5,
    visible = true
  }];
  static function definition():materia.assembly.AssemblyDefinition {
    final model = AssemblyModel("m");
    for (id in ["base", "cover", "bracket", "slide", "tool", "other"]) {
      model.add(id);
      model.connector(id, "mount", AssemblyFrames.identity());
    }
    model.mate("cover-fixed", "fixed", "base", "mount", "cover", "mount");
    model.mate("bracket-fixed", "fixed", "base", "mount", "bracket", "mount");
    model.mate("slide-moving", "prismatic", "base", "mount", "slide", "mount");
    model.mate("tool-fixed", "fixed", "slide", "mount", "tool", "mount");
    final result = model.definition("visibility-test");
    for (occurrence in result.occurrences) {
      occurrence.includePath = switch occurrence.id {
        case "base", "cover", "bracket":
          "machine";
        case "slide":
          "machine/slide";
        case "tool":
          "machine/slide/tooling";
        default:
          null;
      };
    }
    return result;
  }
  public static function main():Int {
    run();
    assemblyGrouping();
    ownershipSemantics();
    legacyVisibility();
    if (std.process.Environment.arguments().contains("--regressions")) {
      if (SceneAtomicityTests.main() != 0) return 1;
      SceneDocumentTests.run();
      if (ProjectDocumentTests.main() != 0) return 1;
      println("Visibility document and atomicity regressions passed");
    }
    return 0;
  }
  static function assemblyGrouping():Void {
    final scene = EditorScene(data());
    final authored = definition();
    for (occurrence in authored.occurrences) {
      occurrence.includePath = switch occurrence.id {
        case "base", "other":
          "tables/infeed/upper-frame";
        case "cover", "bracket":
          "tables/infeed/worktop";
        default:
          null;
      };
    }
    final tree = EditorSceneTree(scene, authored);
    final tables = tree.assemblyKey("tables");
    final infeed = tree.assemblyKey("tables/infeed");
    check(tree.childCount(tables) == 1 && tree.childKeyAt(tables, 0) == infeed,
      "authored assembly ownership nests root groups");
    check(tree.visibilityMembers(tables).length == 4, "assembly visibility follows ownership independent of joints");
    scene.select("project:bracket");
    check(tree.selectionPath().contains(tables)
      && tree.selectionPath().contains(tree.assemblyKey("tables/infeed/worktop")),
      "selection reveals assembly and connection ancestors");
    tree.toggleVisibility(tables);
    check(scene.isVisible("project:tool") && !scene.isVisible("project:other"),
      "assembly hide covers every descendant");
    tree.toggleVisibility(tables);
    check(scene.isVisible("project:tool"), "assembly visibility restores descendants");
    tree.setFilter("worktop");
    check(tree.childCount(infeed) == 1, "assembly labels participate in filtering");
    scene.dispose();
  }
  static function ownershipSemantics():Void {
    final authored = definition();
    final scene = EditorScene(data());
    final tree = EditorSceneTree(scene, authored);
    defer scene.dispose();
    final machine = tree.assemblyKey("machine");
    final path = tree.objectPath("project:tool");
    tree.toggleVisibility("project:base");
    check(!scene.isVisible("project:base") && scene.isVisible("project:cover") && scene.isVisible("project:tool"),
      "physical joint root remains a single part for visibility");
    scene.document.undo();
    tree.selectKey("project:base");
    check(tree.selectedObjects().length == 1, "physical joint root selects only its occurrence");
    tree.selectKey(machine);
    check(tree.selectedObjects().length == 5 && scene.selectedId == "scene",
      "assembly selection has members without a destructive part target");
    final info = tree.groupInfo(machine);
    check(info != null && info.count == 5 && info.shown == 5, "group inspector reports authored membership");
    authored.joints.truncate(0);
    final reparented = EditorSceneTree(scene, authored);
    check(reparented.objectPath("project:tool").join("|") == path.join("|"),
      "changing motion topology does not reparent authored occurrences");
    final exported = definition();
    for (occurrence in exported.occurrences) occurrence.includePath = null;
    materia.machine.assembly.AssemblyPreview.preserveOwnership(exported, authored);
    final restored = EditorSceneTree(scene, exported);
    check(restored.objectPath("project:tool").join("|") == path.join("|"),
      "custom scene exports retain authored ownership");
    for (occurrence in exported.occurrences) occurrence.includePath = null;
    final flat = EditorSceneTree(scene, exported);
    check(flat.objectPath("project:tool").length == 3,
      "older flat exports get a root assembly without guessed motion groups");
  }
  static function legacyVisibility():Void {
    for (saved in [
      {key: "project:base", hidden: ["base", "cover", "bracket", "slide", "tool"]},
      {key: "parts:base", hidden: ["cover", "bracket"]},
      {key: "parts:scene:machine", hidden: ["base", "cover", "bracket", "slide", "tool"]},
      {key: "parts:parts:base:machine", hidden: ["cover", "bracket"]}
    ]) {
      final records = data();
      records[0].hiddenBy = [saved.key];
      final scene = EditorScene(records);
      defer scene.dispose();
      final physics = scene.environmentRevision;
      final tree = EditorSceneTree(scene, definition());
      for (id in ["base", "cover", "bracket", "slide", "tool", "other"]) {
        check(scene.isVisible("project:" + id)
          == (!saved.hidden.contains(id)),
          "legacy mask resolves old membership: " + saved.key + " / " + id);
      }
      check(!scene.document.isDirty && scene.environmentRevision == physics,
        "migration leaves history and physics unchanged");
      tree.showAll();
      for (record in scene.items()) check(scene.isVisible(record.id), "show all recovers migrated visibility");
    }
    final records = data();
    records[0].hiddenBy = ["assembly:visibility-test:machine"];
    final scene = EditorScene(records);
    defer scene.dispose();
    final tree = EditorSceneTree(scene, definition());
    check(!scene.isVisible("project:tool") && scene.isVisible("project:other"),
      "canonical masks rebind to current ownership");
    tree.toggleVisibility(tree.assemblyKey("machine"));
    check(scene.isVisible("project:tool"), "canonical group remains independently showable after rebind");
  }
  static function functionalGroups():Void {
    final authored = definition();
    for (occurrence in authored.occurrences) {
      occurrence.groupPath = switch occurrence.id {
        case "base": "Bed";
        case "cover": "X axis/Protection";
        case "bracket": "X axis/Drive";
        case "slide": "X axis/Carriage";
        case "tool": "B spindle";
        default: "Electrical";
      };
      occurrence.selectionKinds = occurrence.id == "bracket" || occurrence.id == "other" ? ["Fasteners"] : [];
    }
    final scene = EditorScene(data());
    final tree = EditorSceneTree(scene, authored);
    defer scene.dispose();
    final axis = tree.assemblyKey("X axis");
    final fasteners = tree.setKey("kind:Fasteners");
    final moves = tree.setKey("moves:slide-moving");
    check(tree.visibilityMembers(axis).length == 3, "functional axis contains fixed and moving members");
    check(tree.visibilityMembers(fasteners).join(",") == "project:bracket,project:other",
      "derived set crosses functional ownership");
    check(tree.visibilityMembers(moves).join(",") == "project:slide,project:tool",
      "moves-with contains descendants in other groups");
    check(tree.itemName(moves) == "Moves: slide-moving", "a joint's set leads with a short prefix");
    check(tree.visibilityChildren(tree.setKey("all")).contains(fasteners), "Sets section lists derived sets");
    final setInfo = tree.groupInfo(fasteners);
    final axisInfo = tree.groupInfo(axis);
    check(setInfo != null && setInfo.kind == "Set" && setInfo.path == "Fasteners",
      "set inspector exposes a readable selection");
    check(axisInfo != null && axisInfo.kind == "Group", "functional folders are groups in the inspector");
    tree.toggleVisibility(axis);
    check(!scene.info("project:bracket").visible() && !scene.info("project:slide").visible(),
      "axis hide reaches viewport for both fixed and moving parts");
    check(scene.isVisible("project:tool"), "physical child keeps independent functional ownership");
    tree.toggleVisibility(fasteners);
    tree.toggleVisibility(axis);
    check(!scene.isVisible("project:bracket") && scene.isVisible("project:slide"),
      "overlapping group and set masks compose");
    tree.selectKey(moves);
    tree.isolateSelected();
    check(scene.isVisible("project:slide") && scene.isVisible("project:tool") && !scene.isVisible("project:base"),
      "set isolate follows full membership");
    final encoded = SceneCodec.encode(scene, null, null, BuiltinSceneValidators.all());
    final restored = EditorScene(SceneCodec.decode(encoded, BuiltinSceneValidators.all()));
    {
      defer restored.dispose();
      final reloaded = EditorSceneTree(restored, authored);
      check(!restored.isVisible("project:base") && restored.isVisible("project:tool"),
        "isolate persists after document roundtrip");
      check(!reloaded.visibilityState(fasteners).own, "set visibility persists after rebind");
      reloaded.showAll();
      reloaded.selectKey(axis);
      reloaded.isolateSelected();
      check(restored.isVisible("project:bracket") && restored.isVisible("project:slide")
        && !restored.isVisible("project:tool"), "functional isolate is independent of joint descendants");
      restored.document.undo();
      check(restored.isVisible("project:tool"), "isolate undo restores document visibility");
    }
    final independent = EditorScene(data());
    final otherTree = EditorSceneTree(independent, authored);
    check(independent.isVisible("project:bracket") && otherTree.visibilityState(fasteners).own,
      "group and set state belongs to its document");
    independent.dispose();
    function hiddenAncestorIsolation(ancestor:String, target:String, member:String):Void {
      tree.showAll();
      tree.toggleVisibility(ancestor);
      tree.selectKey(target);
      tree.isolateSelected();
      check(scene.isVisible(member), "isolate reveals the selected branch through its hidden ancestor");
      final saved = EditorScene(SceneCodec.decode(SceneCodec.encode(scene, null, null,
        BuiltinSceneValidators.all()), BuiltinSceneValidators.all()));
      defer saved.dispose();
      EditorSceneTree(saved, authored);
      check(saved.isVisible(member), "saved isolation keeps its revealed ancestor visible");
      for (item in scene.items()) {
        check(saved.isVisible(item.id) == scene.isVisible(item.id),
          "isolate rebind preserves " + item.id);
      }
    }
    hiddenAncestorIsolation(tree.assemblyKey(), axis, "project:slide");
    hiddenAncestorIsolation(tree.setKey("all"), fasteners, "project:bracket");
    tree.showAll();
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    final ui = haxeon.ui.core.UiContext(null, fonts);
    {
      defer {
        ui.dispose();
        fonts.dispose();
      }
      var rowBuilds = 0;
      final buildRow = () -> {
        rowBuilds++;
        return tree.buildItem(fasteners);
      };
      final rowFrame = haxeon.ui.LayoutFrame(420, 40);
      var root = ui.submit(tests.KeyedRoot("isolate-row", buildRow), rowFrame);
      var isolate = findNode(root,
        node -> node.semantics != null && node.semantics.label == "Isolate Fasteners (2)");
      if (isolate == null) throw "Missing set row isolate control";
      final actionBounds = isolate.globalBounds();
      check(actionBounds.width == 24 && actionBounds.height == 24, "isolate retains a 24px target");
      check(paintCommands(isolate) == 0, "idle isolate action has no background or glyph");
      ui.pointerMove(30, 12);
      root = ui.submit(tests.KeyedRoot("isolate-row", buildRow), rowFrame);
      isolate = findNode(root,
        node -> node.semantics != null && node.semantics.label == "Isolate Fasteners (2)");
      if (isolate == null) throw "Missing set row isolate control";
      check(paintCommands(isolate) > 0, "hovering the row reveals its isolate glyph");
      check(rowBuilds == 1, "hover updates the row without rebuilding its owner");
      check(isolate.globalBounds().x == actionBounds.x, "revealing isolate does not shift the row layout");
      ui.pointerLeave();
      root = ui.submit(tests.KeyedRoot("isolate-row", buildRow), rowFrame);
      isolate = findNode(root,
        node -> node.semantics != null && node.semantics.label == "Isolate Fasteners (2)");
      if (isolate == null) throw "Missing set row isolate control";
      check(paintCommands(isolate) == 0, "leaving the row hides its isolate glyph");
      ui.focusWidget(isolate.id);
      root = ui.submit(tests.KeyedRoot("isolate-row", buildRow), rowFrame);
      isolate = findNode(root,
        node -> node.semantics != null && node.semantics.label == "Isolate Fasteners (2)");
      if (isolate == null) throw "Missing set row isolate control";
      check(paintCommands(isolate) > 0, "keyboard focus reveals isolate without hover");
      ui.key(UiEventKind.KeyDown, UiKey.Enter);
      ui.key(UiEventKind.KeyUp, UiKey.Enter);
      check(scene.isVisible("project:bracket") && scene.isVisible("project:other")
        && !scene.isVisible("project:slide"), "rendered set row isolate activates once by keyboard");
      check(tree.selectionKey() == fasteners, "set row isolate selects the set without an editable object target");
    }
    final branch = tree.assemblyKey();
    println("Functional UI tree: "
      + [for (key in tree.visibilityChildren(branch)) tree.visibilityLabel(key)].join(" | "));
    println("Sets UI tree: "
      + [for (key in tree.visibilityChildren(tree.setKey("all"))) tree.visibilityLabel(key)].join(" | "));
  }
  public static function run():Void {
    functionalGroups();
    final scene = EditorScene(data());
    final tree = EditorSceneTree(scene, definition());
    {
      defer scene.dispose();
      final physics = scene.environmentRevision;
      check(tree.toggleVisibility("project:cover"), "hide a leaf");
      check(!item(scene, "project:cover").visible && !scene.info("project:cover").visible(),
        "own flag and renderer hide leaf");
      final history = scene.document.history.undoCount;
      tree.toggleVisibility(tree.assemblyKey("machine"));
      check(scene.document.history.undoCount == history + 1, "whole group is one undo operation");
      for (id in ["base", "cover", "bracket", "slide", "tool"]) {
        check(!scene.isVisible("project:" + id),
          "body hides its full subtree");
      }
      check(item(scene, "project:bracket").visible, "parent does not overwrite child flag");
      check(scene.isVisible("project:other"), "unrelated object remains visible");
      tree.toggleVisibility(tree.assemblyKey("machine"));
      check(scene.isVisible("project:bracket") && !scene.isVisible("project:cover"),
        "showing parent preserves child hide");
      tree.toggleVisibility(tree.assemblyKey("machine/slide/tooling"));
      tree.toggleVisibility(tree.assemblyKey("machine"));
      tree.toggleVisibility(tree.assemblyKey("machine"));
      check(!scene.isVisible("project:tool") && scene.isVisible("project:slide"),
        "nested group mask survives parent toggles");
      scene.select("project:other");
      tree.setFilter("cover");
      tree.toggleVisibility(tree.assemblyKey("machine"));
      check(!scene.isVisible("project:bracket"), "filter does not limit group visibility operation");
      check(tree.childCount(tree.assemblyKey("machine")) == 1, "hidden matching row stays in filtered tree");
      scene.document.undo();
      check(scene.isVisible("project:bracket"), "undo filtered group hide");
      tree.selectKey(tree.assemblyKey("machine"));
      tree.isolateSelected();
      check(!scene.isVisible("project:other") && scene.isVisible("project:base"), "isolate subtree");
      check(!scene.isVisible("project:cover") && !scene.isVisible("project:tool"),
        "isolate preserves hidden descendants");
      scene.document.undo();
      check(scene.isVisible("project:other"), "isolate undo restores unrelated objects");
      tree.selectKey(tree.assemblyKey("machine/slide/tooling"));
      check(tree.selectionKey() == tree.assemblyKey("machine/slide/tooling") && scene.selectedId == "scene",
        "group selection clears destructive object target");
      scene.select("project:other");
      check(tree.selectionKey() == "project:other", "viewport selection replaces group selection");
      tree.toggleVisibility(tree.assemblyKey("machine"));
      final encoded = SceneCodec.encode(scene);
      final restored = EditorScene(SceneCodec.decode(encoded));
      {
        defer restored.dispose();
        final restoredTree = EditorSceneTree(restored, definition());
        restoredTree.toggleVisibility(restoredTree.assemblyKey("machine"));
        check(restored.isVisible("project:bracket")
          && !restored.isVisible("project:cover") && !restored.isVisible("project:tool"),
          "scene roundtrip retains parent and child visibility separately");
        restoredTree.showAll();
        for (item in restored.items()) check(restored.isVisible(item.id), "show all clears own and inherited hiding");
        restored.document.undo();
        check(!restored.isVisible("project:tool"), "show all is undoable");
      }
      tree.canChangeVisibility = () -> false;
      check(!tree.toggleVisibility("project:other") && !tree.showAll() && !tree.isolateSelected(),
        "blocked document cannot change visibility");
      check(scene.environmentRevision == physics, "visibility leaves physics unchanged");
    }
    final ordinary = EditorScene();
    {
      defer ordinary.dispose();
      final plainTree = EditorSceneTree(ordinary);
      plainTree.toggleVisibility("box");
      check(ordinary.pick(-1.5, 0) != "box", "hidden object is not picked");
      ordinary.document.undo();
      check(ordinary.pick(-1.5, 0) == "box", "undo restores picking");
      plainTree.toggleVisibility("scene");
      check(item(ordinary, "box").visible && !ordinary.isVisible("box"), "scene mask leaves own flags intact");
      ordinary.setVisible("box", false);
      ordinary.setVisible("box", true);
      check(!ordinary.isVisible("box"), "inspector cannot bypass hidden parent");
      ordinary.createRectangle();
      check(!ordinary.isVisible(ordinary.selectedId), "new roots inherit the hidden Scene row");
      ordinary.document.undo();
      ordinary.document.redo();
      check(!ordinary.isVisible(ordinary.selectedId), "created object retains inherited hiding after redo");
    }
    final regenerated = data();
    regenerated[0].hiddenBy = ["project:base"];
    final generatedScene = EditorScene(regenerated);
    EditorSceneTree(generatedScene, definition());
    check(!generatedScene.isVisible("project:bracket"),
      "regeneration rebinds hidden parent to newly introduced descendants");
    generatedScene.dispose();
    generatedRoundtrip();
    uiControls();
    popupControls();
    scrollbarControls();
    var count = 0;
    final key = UiEvent(UiEventKind.KeyDown, NodeId(1), 0, 0, 0, 0, 0, UiKey.Space);
    HierarchyTreeView.handleKey(key, () -> count++);
    check(count == 1 && key.defaultPrevented && key.propagationStopped, "tree Space toggles and consumes event");
    final modified = UiEvent(UiEventKind.KeyDown, NodeId(1), 0, 0, 0, 0, 0, UiKey.Space,
      haxeon.ui.core.UiEvent.UiModifier.Shift);
    HierarchyTreeView.handleKey(modified, () -> count++);
    check(count == 1 && !modified.defaultPrevented, "modified Space is left alone");
    final repeat = UiEvent(UiEventKind.KeyRepeat, NodeId(1), 0, 0, 0, 0, 0, UiKey.Space);
    HierarchyTreeView.handleKey(repeat, () -> count++);
    check(count == 1, "key repeat cannot repeatedly toggle");
    println('Scene visibility: $assertions assertions passed');
  }
  static function findNode(root:haxeon.ui.core.RenderNode,
      predicate:(haxeon.ui.core.RenderNode) -> Bool):Null<haxeon.ui.core.RenderNode> {
    if (predicate(root)) return root;
    for (child in root.children) {
      final found = findNode(child, predicate);
      if (found != null) return found;
    }
    return null;
  }
  static function scrollbarControls():Void {
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    final records:Array<SceneObjectData> = [for (i in 0...40) SceneObjectData {
      id = "row-" + i,
      label = "Object " + i + " with a long scene label", type = "rectangle", x = 0.0, y = 0.0, z = 0.0, width = 1.0,
      height = 1.0,
      depth = 1.0, collisionEnabled = false, dynamicBody = false, mass = 1.0, red = 0.5, green = 0.5, blue = 0.5,
      visible = true
    }];
    final scene = EditorScene(records);
    final model = EditorSceneTree(scene);
    final ui = haxeon.ui.core.UiContext(null,
      fonts);
    ui.buildContext.environment.scrollbarVisibility = haxeon.ui.style.StyleEnvironment.ScrollbarVisibility.Always;
    final controller = model.scrollController;
    final style = haxeon.ui.LayoutStyle {width = haxeon.ui.LayoutAxis.grow(), height = haxeon.ui.LayoutAxis.grow()};
    final tree = haxeon.ui.widgets.collections.TreeView(model,
      style,
      controller,
      180,
      null,
      ["scene"],
      key -> model.selectKey(key));
    defer {
      ui.dispose();
      scene.dispose();
      fonts.dispose();
    }
    for (width in [180, 260, 400]) {
      final frame = haxeon.ui.LayoutFrame(width, 180);
      frame.deltaSeconds = 0.25;
      var root = ui.submit(tree, frame);
      ui.scroll(width / 2, 80, 0, 28);
      root = ui.submit(tree, frame);
      var thumb = findNode(root,
        node -> node.semantics != null && node.semantics.label == "Vertical scroll position");
      if (thumb == null || thumb.parent == null) throw "Missing hierarchy scrollbar";
      final track = thumb.parent;
      final trackBounds = track.globalBounds();
      final eye = findNode(root, node -> {
        final semantics = node.semantics;
        if (semantics == null || semantics.label == null || !semantics.label.startsWith("Hide Object ")) return false;
        final bounds = node.globalBounds();
        return bounds.y > 5 && bounds.y + bounds.height < 175;
      });
      if (eye == null) throw "Missing visible hierarchy eye";
      final bounds = eye.globalBounds();
      check(track.style.zIndex > 0, "scrollbar overlay paints above ordinary tree rows");
      final scrollbarPath = ui.events.hitTestPath(trackBounds.x + trackBounds.width / 2,
        bounds.y + bounds.height / 2);
      check(scrollbarPath.contains(track), "scrollbar owns pointer input in its overlay strip");
      check(bounds.x + bounds.width <= trackBounds.x, "visibility eye does not extend beneath the scrollbar: eye "
        + bounds.x + "+" + bounds.width + ", track at " + trackBounds.x);
      final eyePath = ui.events.hitTestPath(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2);
      check(eyePath[eyePath.length - 1] == eye,
        "eye centre remains independently clickable beside scrollbar");
      var history = scene.document.history.undoCount;
      ui.pointerDown(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 0);
      ui.pointerUp(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 0);
      check(scene.document.history.undoCount == history + 1, "eye click toggles visibility rather than scrolling");
      scene.document.undo();
      // Dismiss the eye's tooltip before starting a separate scrollbar gesture.
      ui.pointerMove(-20, -20);
      root = ui.submit(tree, frame);
      thumb = findNode(root, node -> node.semantics != null && node.semantics.label == "Vertical scroll position");
      if (thumb == null) throw "Missing rebuilt hierarchy scrollbar";
      final before = controller.offsetY;
      final thumbBounds = thumb.globalBounds();
      final x = thumbBounds.x + thumbBounds.width / 2;
      final y = thumbBounds.y + thumbBounds.height / 2;
      history = scene.document.history.undoCount;
      ui.pointerMove(x, y);
      root = ui.submit(tree, frame);
      final hitPath = ui.events.hitTestPath(x, y);
      check(hitPath[hitPath.length - 1].id.equals(thumb.id), "scrollbar thumb receives its own drag press");
      ui.pointerDown(x, y, 0);
      ui.pointerMove(x, y + 25);
      ui.pointerUp(x, y + 25, 0);
      check(controller.offsetY > before, "scrollbar drag moves the hierarchy");
      check(scene.document.history.undoCount == history, "scrollbar drag does not toggle visibility");
    }
  }
  static function popupControls():Void {
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    final ui = haxeon.ui.core.UiContext(null, fonts);
    final scene = EditorScene(data());
    final tree = EditorSceneTree(scene,
      definition());
    var dismissed = false;
    final physics = scene.environmentRevision;
    scene.select("project:other");
    tree.setFilter("other");
    final frame = haxeon.ui.LayoutFrame(480, 480);
    function view():haxeon.ui.core.View return app.chrome.VisibilityPanel.popup(tree,
      450, 450, 480, 480, true, () -> {
        dismissed = true;
      });
    defer {
      ui.dispose();
      scene.dispose();
      fonts.dispose();
    }
    var root = ui.submit(view(), frame);
    final cover = findNode(root, node -> node.semantics != null && node.semantics.label == "cover");
    check(cover != null, "popup has unfiltered hierarchy despite scene tree search");
    final b = Present.of(cover).globalBounds();
    check(b.x >= 0 && b.x + b.width <= 480 && b.y >= 0 && b.y + b.height <= 480, "popup clamps to the window");
    ui.pointerDown(b.x + 25, b.y + b.height / 2, 0);
    ui.pointerUp(b.x + 25, b.y + b.height / 2, 0);
    check(!scene.isVisible("project:cover") && !dismissed, "checkbox hides immediately without dismissing popup");
    check(scene.selectedId == "project:other", "checkbox does not change viewport selection");
    root = ui.submit(view(), frame);
    final mixed = findNode(root, node -> node.semantics != null && node.semantics.value == "mixed");
    check(mixed != null, "partially hidden parent has a mixed checkbox");
    tree.toggleVisibility(tree.assemblyKey("machine"));
    tree.toggleVisibility(tree.assemblyKey("machine"));
    check(!scene.isVisible("project:cover") && scene.isVisible("project:bracket"),
      "tree and popup share inherited child visibility");
    scene.document.undo();
    scene.document.undo();
    scene.document.undo();
    check(scene.isVisible("project:cover"), "popup visibility edits undo through the shared document");
    check(scene.environmentRevision == physics, "popup leaves physics unchanged");
    root = ui.submit(view(), frame);
    ui.pointerDown(2, 2, 0);
    ui.pointerUp(2, 2, 0);
    check(dismissed, "outside click dismisses popup");
  }
  static function uiControls():Void {
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(TestPaths.font());
    final ui = haxeon.ui.core.UiContext(null, fonts);
    final scene = EditorScene(data());
    final model = EditorSceneTree(scene, definition());
    scene.select("project:other");
    final style = haxeon.ui.LayoutStyle {
      width = haxeon.ui.LayoutAxis.fixed(400),
      height = haxeon.ui.LayoutAxis.fixed(400)
    };
    final treeStyle = haxeon.ui.LayoutStyle {
      width = haxeon.ui.LayoutAxis.grow(),
      height = haxeon.ui.LayoutAxis.grow()
    };
    final tree = haxeon.ui.widgets.collections.TreeView(model,
      treeStyle,
      null,
      350,
      "project:other",
      [
        "scene",
        model.assemblyKey(),
        model.assemblyKey("machine"),
        model.assemblyKey("machine/slide"),
        model.assemblyKey("machine/slide/tooling")
      ],
      key -> model.selectKey(key));
    final view = haxeon.ui.widgets.layout.Column([haxeon.ui.widgets.Keyed("search",
      haxeon.ui.widgets.controls.SearchField("", _ -> {})), haxeon.ui.widgets.Keyed("tree",
      // As the hierarchy does: Space toggles the scene's selection, which a row click moves.
      HierarchyTreeView(tree, () -> {
        final key = model.selectionKey();
        if (key != "scene") model.toggleVisibility(key);
      }))], style);
    final frame = haxeon.ui.LayoutFrame(400, 400);
    defer {
      ui.dispose();
      scene.dispose();
      fonts.dispose();
    }
    var root = ui.submit(view, frame);
    final eye = findNode(root, node -> node.semantics != null && node.semantics.label == "Hide cover (Space)");
    if (eye == null) throw "Missing visibility eye";
    var bounds = eye.globalBounds();
    check(bounds.width >= 20 && bounds.height >= 20, "eye has a usable independent hit target");
    ui.pointerDown(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 0);
    ui.pointerUp(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 0);
    check(!scene.isVisible("project:cover") && scene.selectedId == "project:other",
      "eye click toggles without selecting or expanding row");
    root = ui.submit(view, frame);
    ui.key(UiEventKind.KeyDown, UiKey.Space);
    ui.key(UiEventKind.KeyUp, UiKey.Space);
    check(scene.isVisible("project:cover"), "focused eye Space toggles exactly once");
    ui.key(UiEventKind.KeyDown, UiKey.Space, haxeon.ui.core.UiEvent.UiModifier.Shift);
    ui.key(UiEventKind.KeyUp, UiKey.Space, haxeon.ui.core.UiEvent.UiModifier.Shift);
    check(scene.isVisible("project:cover") && scene.selectedId == "project:other",
      "modified Space on an eye does not activate it or its row");
    root = ui.submit(view, frame);
    final row = findNode(root,
      node -> node.semantics != null
      && node.semantics.role == haxeon.ui.semantics.Semantics.AccessibilityRole.TreeItem
      && node.semantics.label == "cover");
    if (row == null) throw "Missing cover row";
    bounds = row.globalBounds();
    ui.pointerDown(bounds.x + 80, bounds.y + bounds.height / 2, 0);
    ui.pointerUp(bounds.x + 80, bounds.y + bounds.height / 2, 0);
    check(scene.selectedId == "project:cover", "row click selects the object");
    ui.key(UiEventKind.KeyDown, UiKey.Space);
    ui.key(UiEventKind.KeyUp, UiKey.Space);
    check(!scene.isVisible("project:cover"), "Space on a tree row changes visibility");
    root = ui.submit(view, frame);
    final field = findNode(root,
      node -> node.semantics != null
      && node.semantics.role == haxeon.ui.semantics.Semantics.AccessibilityRole.TextField);
    if (field == null) throw "Missing hierarchy search field";
    ui.focusWidget(field.id);
    final undoCount = scene.document.history.undoCount;
    ui.key(UiEventKind.KeyDown, UiKey.Space);
    ui.key(UiEventKind.KeyUp, UiKey.Space);
    check(scene.document.history.undoCount == undoCount, "Space in search never toggles tree visibility");
  }
  static function generatedRoundtrip():Void {
    final folder = "build/visibility-tests-" + std.random.Random.fromEntropy().int(1000000);
    std.fs.Files.createDirectory(folder).unwrap();
    final artifact = folder + "/source.mtrg";
    final file = folder + "/saved.materia.json";
    final assembly = materia.machine.assembly.MachineAssembly();
    for (id in ["base", "cover", "bracket", "slide", "tool", "other"]) {
      assembly.addComponent(id,
        materia.machine.milling.MillPanel(100, 100, 100));
    }
    assembly.addMate("cover-fixed", "fixed", "base", "mount", "cover", "mount");
    assembly.addMate("bracket-fixed", "fixed", "base", "mount", "bracket", "mount");
    assembly.addMate("slide-moving", "prismatic", "base", "mount", "slide", "mount");
    assembly.addMate("tool-fixed", "fixed", "slide", "mount", "tool", "mount");
    std.fs.Files.write(artifact,
      materia.project.SceneArtifact.encode(materia.machine.assembly.AssemblyPreview.scene(assembly, "visibility-test")))
      .unwrap();
    final session = ProjectDocumentSession();
    final reopened = ProjectDocumentSession();
    function cleanup():Void {
      session.dispose();
      reopened.dispose();
      if (std.fs.Files.metadata(file).isOk()) std.fs.Files.delete(file).unwrap();
      if (std.fs.Files.metadata(artifact).isOk()) std.fs.Files.delete(artifact).unwrap();
      std.fs.Files.delete(folder).unwrap();
    }
    defer cleanup();
    session.openGeneratedProject(MachineArtifacts.sourceLoader().load(artifact, SkipExtensions), artifact);
    final tree = EditorSceneTree(session.scene, session.projectAssemblyDefinition);
    tree.toggleVisibility("project:cover");
    tree.toggleVisibility(tree.assemblyKey());
    session.save(file);
    reopened.open(file);
    check(!reopened.scene.isVisible("project:bracket"), "generated project restores inherited mask");
    final reopenedTree = EditorSceneTree(reopened.scene, reopened.projectAssemblyDefinition);
    reopenedTree.toggleVisibility(reopenedTree.assemblyKey());
    check(reopened.scene.isVisible("project:bracket") && !reopened.scene.isVisible("project:cover"),
      "generated save/open preserves independently hidden children");
    final root = std.json.Json.parse(std.fs.Files.readText(file).unwrap()).unwrap().asObject();
    final project = root?.object("project");
    check(project != null, "generated project stays source owned");
    var found = false;
    final overrides = project?.array("overrides");
    if (overrides != null) {
      for (edit in overrides) {
        final obj = edit.asObject();
        if (obj != null && obj.string("property") == "hiddenBy") found = true;
      }
    }
    check(found, "generated project persists inherited visibility overrides");
    // The regular scene codec also validates every generated mask's type and duplicate ids.
    final malformed = std.json.Json.parse(SceneCodec.encode(session.scene, null, null,
      BuiltinSceneValidators.all())).unwrap().asObject();
    final objects = malformed?.array("objects");
    final firstObj = objects == null || objects.length == 0 ? null : objects[0].asObject();
    if (malformed == null || objects == null || firstObj == null) throw "expected encoded scene objects";
    final firstFields = [for (f in firstObj) if (f.name != "hiddenBy") f];
    firstFields.push(std.json.JsonField("hiddenBy",
      std.json.JsonValue.List([std.json.JsonValue.Text("same"), std.json.JsonValue.Text("same")])));
    final nextObjects = objects.copy();
    nextObjects[0] = std.json.JsonValue.Object(std.json.JsonObject.of(firstFields));
    final rootFields = [for (f in malformed)
      f.name == "objects" ? std.json.JsonField("objects", std.json.JsonValue.List(nextObjects)) : f];
    var rejected = false;
    try SceneCodec.decode(std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of(rootFields))),
      BuiltinSceneValidators.all())
    catch (_:Exception) rejected = true;
    check(rejected, "duplicate persisted visibility masks rejected");
  }
}
