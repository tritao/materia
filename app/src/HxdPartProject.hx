package app;

import cadkit.parametric.features.ConstrainedSketchFeature;
import haxeon.ui.editing.EditorDocument;
import nativekit.scene.GeometryData;
import std.expression.Value;
import cadkit.parametric.HxdSketchPatch;

/** Source snapshots belong to the desktop undo stack. A projection owns only the live CAD resources. */
class HxdPartProject implements std.Observable {
  public final scene:EditorScene;
  public var current(default, null):HxdDocumentSession;
  public var revision(default, null):Int = 0;
  public var activeSketch(default, null):Null<PartSketch>;
  final edits:ProjectEditCoordinator;
  var binding:Null<HxdSketchDraft>;
  public var editingSketch(get, never):Bool;
  function get_editingSketch():Bool return binding != null;
  var feedback:String = "";
  var feedbackRevision:Int = -1;
  public var sketchMessage(get, never):String;
  function get_sketchMessage():String return feedbackRevision == scene.sketchRevision() ? feedback : "";

  function report(message:String):Void {
    feedbackRevision = scene.sketchRevision();
    feedback = message;
  }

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
    if (editingSketch) return false;
    report("");
    final next = new PartSketch(id, feature, part.part.length_unit, revision);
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

  public function beginSketch():Bool {
    final view = activeSketch;
    if (view == null || view.revision != revision) return false;
    if (binding != null) return true;
    final next = new HxdSketchDraft(this, view);
    final space = view.space;
    scene.sketchController.open(next.draft, () -> space);
    binding = next;
    report("");
    return true;
  }

  public function beginDimension(id:String):Bool {
    final view = activeSketch;
    if (view == null) return false;
    final node = current.sceneNode(id);
    if (node != null) {
      final field = cadkit.parametric.HxdSketch.dimensionField(node.kind);
      if (node.parentId != view.id || field == null) return false;
      if (current.isReferenceDimension(id)) {
        report("Reference dimensions are measured");
        return false;
      }
      if (current.inspectorRow(id, field)?.isEditableLiteral != true) {
        report("Edit the driving expression instead");
        return false;
      }
    } else if (binding == null) return false;
    report("");
    return beginSketch() && scene.sketchController.beginDimensionEdit(id);
  }

  public function cancelSketch():Void {
    if (binding == null) return;
    scene.sketchController.close();
    binding = null;
    report("");
  }

  public function applySketch():Result<Bool, String> {
    final pending = binding;
    if (pending == null) return Err("No sketch draft");
    final result = switch pending.patch(this) {
      case Ok(patch): publish("Edit sketch", patch.source, patch);
      case Err(reason): Err(reason);
    };
    switch result {
      case Ok(_): cancelSketch();
      case Err(reason): report(reason);
    }
    return result;
  }

  public function editDimension(sketchId:String, id:String, text:String, expected:Int):Result<Bool, String> {
    if (expected != revision) return Err("The part changed while editing");
    final value = try current.sketchDimensionEdit(sketchId, id, text, current.revision);
    return edit(id, value.field, value.value, expected);
  }

  public function edit(id:String, field:String, value:Value, expected:Int):Result<Bool, String> {
    if (editingSketch) return Err("Apply or cancel sketch edits first");
    if (expected != revision || current.isDisposed) return Err("The part changed while editing");
    if (current.isReferenceDimension(id)) return Err("Reference dimensions are measured");
    final row = current.inspectorRow(id, field);
    if (row == null || !row.isEditableLiteral) return Err("Edit the driving expression instead");
    final part = current.partDocument;
    if (part == null) return Err("Missing part");
    final after = (try part.hxd.editField(id, field, value)).source;
    return publish("Edit part " + field, after);
  }

  function publish(label:String, after:String, ?preview:HxdSketchPatch):Result<Bool, String> {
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

  function install(source:String, ?patch:HxdSketchPatch):Void {
    final next = loadPart(source);
    try {
      if (patch != null) {
        final view = activeSketch ?? throw new Exception("Missing active sketch");
        final actual = solvedFeature(next, view.id)?.solvedSketch();
        if (actual == null || !patch.matches(actual)) throw new Exception("The saved sketch would differ from the preview");
      }
      final preview = project(next, revision + 1, activeSketch?.id);
      scene.replacePartGeometry(preview.item, preview.meshes);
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
    cancelSketch();
    current.dispose();
  }
}
