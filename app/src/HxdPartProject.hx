package app;

import cadkit.parametric.features.ConstrainedSketchFeature;
import haxeon.ui.editing.EditorDocument;
import nativekit.scene.GeometryData;
import std.expression.Value;
import cadkit.parametric.HxdSketchMove;

/** Source snapshots belong to the desktop undo stack. A projection owns only the live CAD resources. */
class HxdPartProject implements std.Observable {
  public final scene:EditorScene;
  public var current(default, null):HxdDocumentSession;
  public var revision(default, null):Int = 0;
  public var activeSketch(default, null):Null<PartSketch>;
  final edits:ProjectEditCoordinator;
  var dimensions:Null<HxdDimensionDraft>;
  public var editingDimensions(get, never):Bool;
  function get_editingDimensions():Bool return dimensions != null;
  public var dimensionMessage(default, null):String = "";

  function new(owner:EditorDocument, current:HxdDocumentSession, scene:EditorScene, activeSketch:Null<PartSketch>) {
    this.edits = new ProjectEditCoordinator(owner);
    this.current = current;
    this.scene = scene;
    this.activeSketch = activeSketch;
    scene.part = this;
  }

  static function loadPart(source:String):HxdDocumentSession {
    return switch HxdDocumentSession.openPart(source) {
      case Ok(session): session;
      case Err(reason): throw new Exception(reason);
    };
  }

  public static function open(source:String, owner:EditorDocument):HxdPartProject {
    final session = loadPart(source);
    try {
      final preview = project(session, 0);
      final scene = new EditorScene([preview.item], owner, null, preview.meshes);
      return new HxdPartProject(owner, session, scene, preview.activeSketch);
    } catch (failure:Exception) {
      session.dispose();
      throw failure;
    }
  }

  static function solvedFeature(session:HxdDocumentSession, id:String):Null<ConstrainedSketchFeature> {
    final feature = session.partDocument?.featureByBlockId(id);
    if (!(feature is ConstrainedSketchFeature) || !feature.active) return null;
    final sketch:ConstrainedSketchFeature = cast feature;
    return sketch.solvedSketch() == null ? null : sketch;
  }

  public function sketches():Array<app.HxdDocumentSession.HxdSceneNode>
    return current.sceneTree().filter(node -> node.kind == "constrained" && solvedFeature(current, node.id) != null);

  public function selectSketch(id:String):Bool {
    final part = current.partDocument;
    final feature = solvedFeature(current, id);
    if (feature == null || part == null) return false;
    if (activeSketch?.id == id) return true;
    if (editingDimensions) return false;
    dimensionMessage = "";
    final next = new PartSketch(id, feature, part.part.length_unit, revision);
    activeSketch?.close();
    activeSketch = next;
    return true;
  }

  static function project(session:HxdDocumentSession, revision:Int, ?preferred:String) {
    final part = session.partDocument ?? throw new Exception("Missing part projection");
    final root = session.sceneTree()[0];
    final id = "part:" + root.id;
    final key = id + ":" + revision;
    final shape = part.result();
    final scale = part.document.metresPerUnit;
    final bounds = shape.bounds(), low = bounds.get_min(), high = bounds.get_max();
    final center = [(low.get_x()+high.get_x())/2, (low.get_y()+high.get_y())/2, (low.get_z()+high.get_z())/2];
    final size = CadSceneGeometry.dimensionsOf(shape, scale);
    final meshes = new Map<String, GeometryData>();
    meshes.set(key, CadSceneGeometry.fromMesh(shape.tessellate(0.00008 / scale, 0.4), shape, center, scale));
    final item:SceneObjectData = {
      id:id, label:root.label, type:"cad-preview", meshSnapshot:key,
      x:center[0]*scale, y:center[1]*scale, z:center[2]*scale,
      width:size.width, height:size.height, depth:size.depth,
      red:0.54, green:0.62, blue:0.71, visible:true, mass:0.0, dynamicBody:false, collisionEnabled:false
    };
    var activeSketch:Null<PartSketch> = null;
    for (node in session.sceneTree()) {
      if (node.kind != "constrained" || (preferred != null && preferred != node.id)) continue;
      final feature = solvedFeature(session, node.id);
      if (feature == null) continue;
      activeSketch = new PartSketch(node.id, feature, part.part.length_unit, revision);
      break;
    }
    if (preferred != null && activeSketch == null) throw new Exception("The active sketch is no longer solved");
    return {item:item, meshes:meshes, activeSketch:activeSketch};
  }

  public function beginDimension(id:String):Bool {
    final view = activeSketch;
    if (view == null || view.tool != "select" || view.revision != revision) return false;
    final node = current.sceneNode(id);
    if (node == null || node.parentId != view.id || (node.kind != "distance" && node.kind != "radius")) return false;
    if (current.inspectorRow(id, "length")?.isEditableLiteral != true) {
      dimensionMessage = "Edit the driving expression instead";
      return false;
    }
    dimensionMessage = "";
    if (dimensions == null) {
      final binding = view.dimensionDraft(this);
      final space = view.space;
      scene.sketchController.open(binding.draft, () -> space);
      dimensions = binding;
    }
    return scene.sketchController.beginDimensionEdit(id);
  }

  public function cancelDimensions():Void {
    if (dimensions == null) return;
    scene.sketchController.close();
    dimensions = null;
    dimensionMessage = "";
  }

  public function applyDimensions():Result<Bool, String> {
    final binding = dimensions;
    if (binding == null) return Err("No dimension draft");
    final result = switch binding.source(this) {
      case Ok(after): publish("Edit sketch dimensions", after);
      case Err(reason): Err(reason);
    };
    switch result {
      case Ok(_): cancelDimensions();
      case Err(reason): dimensionMessage = reason;
    }
    return result;
  }

  public function editDimension(sketchId:String, id:String, text:String, expected:Int):Result<Bool, String> {
    if (expected != revision) return Err("The part changed while editing");
    final value = try current.sketchDimensionValue(sketchId, id, text, current.revision);
    return edit(id, "length", value, expected);
  }

  public function edit(id:String, field:String, value:Value, expected:Int):Result<Bool, String> {
    if (editingDimensions) return Err("Apply or cancel sketch edits first");
    if (expected != revision || current.isDisposed) return Err("The part changed while editing");
    final row = current.inspectorRow(id, field);
    if (row == null || !row.isEditableLiteral) return Err("Edit the driving expression instead");
    final part = current.partDocument;
    if (part == null) return Err("Missing part");
    final after = (try part.hxd.editField(id, field, value)).source;
    return publish("Edit part " + field, after);
  }

  public function insertProfile(view:PartSketch, original:cadkit.sketch.ConstrainedSketch,
      draft:cadkit.sketch.ConstrainedSketch):Result<Bool, String> {
    final part = current.partDocument;
    if (editingDimensions || part == null || activeSketch != view) return Err("The sketch changed while drawing");
    final after = try cadkit.parametric.HxdProfileInsert.source(part, view.id, original, draft);
    return publish("Add sketch profile", after);
  }

  public function deleteProfile(view:PartSketch, plan:cadkit.parametric.HxdProfileDelete):Result<Bool, String> {
    if (editingDimensions || view != activeSketch || view.removal != plan || current.source != plan.before)
      return Err("The sketch changed while deleting");
    return publish("Delete sketch geometry", plan.after);
  }

  public function moveSketch(view:PartSketch, move:HxdSketchMove):Result<Bool, String> {
    final part = current.partDocument;
    if (editingDimensions || part == null || activeSketch != view || view.movement != move) return Err("The sketch changed while moving");
    final after = try move.source(part);
    return publish("Move sketch geometry", after, move);
  }

  function publish(label:String, after:String, ?preview:HxdSketchMove):Result<Bool, String> {
    final before = current.source;
    if (before == after) return Ok(false);
    try {
      final accepted = edits.apply(label, () -> {
        install(after, preview);
        preview = null; // Undo history retains source snapshots only.
      }, () -> install(before),
        (before.length + after.length) * 2);
      return accepted ? Ok(true) : Err("Part edit exceeds the undo history budget");
    } catch (failure:Exception) {
      return Err(failure.message);
    }
  }

  function install(source:String, ?move:HxdSketchMove):Void {
    final next = loadPart(source);
    try {
      if (move != null) {
        final view = activeSketch ?? throw new Exception("Missing active sketch");
        final actual = solvedFeature(next, view.id)?.solvedSketch();
        if (actual == null || !move.matches(actual)) throw new Exception("The saved sketch would differ from the preview");
      }
      final preview = project(next, revision + 1, activeSketch?.id);
      scene.replacePartGeometry(preview.item, preview.meshes);
      activeSketch?.close();
      activeSketch = preview.activeSketch;
    } catch (failure:Exception) {
      next.dispose();
      throw failure;
    }
    final previous = current;
    current = next;
    revision++;
    previous.dispose();
  }

  public function close():Void {
    cancelDimensions();
    activeSketch?.close();
    current.dispose();
  }
}
