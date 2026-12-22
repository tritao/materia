package app;

import cadkit.parametric.features.ConstrainedSketchFeature;
import haxeon.ui.editing.EditorDocument;
import nativekit.scene.GeometryData;
import std.expression.Value;

/** Source snapshots belong to the desktop undo stack. A projection owns only the live CAD resources. */
class HxdPartProject implements std.Observable {
  public final scene:EditorScene;
  public var current(default, null):HxdDocumentSession;
  public var revision(default, null):Int = 0;
  public var dimensions(default, null):Null<PartDimensions>;
  final edits:ProjectEditCoordinator;

  function new(owner:EditorDocument, current:HxdDocumentSession, scene:EditorScene, dimensions:Null<PartDimensions>) {
    this.edits = new ProjectEditCoordinator(owner);
    this.current = current;
    this.scene = scene;
    this.dimensions = dimensions;
    scene.part = this;
  }

  public static function open(source:String, owner:EditorDocument):HxdPartProject {
    final session = HxdDocumentSession.openPart(source).unwrap();
    try {
      final preview = project(session, 0);
      final scene = new EditorScene([preview.item], owner, null, preview.meshes);
      return new HxdPartProject(owner, session, scene, preview.dimensions);
    } catch (failure:Exception) {
      session.dispose();
      throw failure;
    }
  }

  static function project(session:HxdDocumentSession, revision:Int) {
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
    var dimensions:Null<PartDimensions> = null;
    for (node in session.sceneTree()) {
      if (node.kind != "constrained") continue;
      final feature = part.featureByBlockId(node.id);
      if (!(feature is ConstrainedSketchFeature) || !feature.active) continue;
      final sketch:ConstrainedSketchFeature = cast feature;
      if (sketch.solvedSketch() == null) continue;
      dimensions = new PartDimensions(node.id, sketch, part.part.length_unit, revision);
      break;
    }
    return {item:item, meshes:meshes, dimensions:dimensions};
  }

  public function editDimension(sketchId:String, id:String, text:String, expected:Int):Result<Bool, String> {
    if (expected != revision) return Err("The part changed while editing");
    final value = try current.sketchDimensionValue(sketchId, id, text, current.revision);
    return edit(id, "length", value, expected);
  }

  public function edit(id:String, field:String, value:Value, expected:Int):Result<Bool, String> {
    if (expected != revision || current.isDisposed) return Err("The part changed while editing");
    final row = current.inspectorRow(id, field);
    if (row == null || !row.isEditableLiteral) return Err("Edit the driving expression instead");
    final part = current.partDocument;
    if (part == null) return Err("Missing part");
    final before = current.source;
    final after = (try part.hxd.editField(id, field, value)).source;
    if (before == after) return Ok(false);
    try {
      final accepted = edits.apply("Edit part " + field, () -> install(after), () -> install(before),
        (before.length + after.length) * 2);
      return accepted ? Ok(true) : Err("Part edit exceeds the undo history budget");
    } catch (failure:Exception) {
      return Err(failure.message);
    }
  }

  function install(source:String):Void {
    final next = HxdDocumentSession.openPart(source).unwrap();
    try {
      final preview = project(next, revision + 1);
      scene.replacePartGeometry(preview.item, preview.meshes);
      dimensions = preview.dimensions;
    } catch (failure:Exception) {
      next.dispose();
      throw failure;
    }
    final previous = current;
    current = next;
    revision++;
    previous.dispose();
  }

  public function close():Void current.dispose();
}
