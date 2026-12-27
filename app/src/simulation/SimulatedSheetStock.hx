package app.simulation;

import app.project.ProjectDocumentSession;
import app.ui.EditorScene;
import cadkit.sheetmetal.SheetDefinitionCodec;
import machinekit.process.pressbrake.SimulatedSheet;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.SceneArtifactSheet;
import nativekit.scene.GeometryData;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;
import processkit.session.FlatMesh;
import processkit.session.SessionMember;
import processkit.session.SimulationAssemblyParts.NativePartFixture;
import processkit.session.SimulationAssemblyParts.SimulationPartCarrier;
import projectkit.scene.SceneObjectData;
import robotkit.simulation.Simulation;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** Authored stock keeps one scene identity and native root while its physical wall bodies change. */
class SimulatedSheetStock implements SessionMember {
  public final id:String;
  public final sheet:SimulatedSheet;
  final visualOffset:Transform3;
  final previewCentre:Vec3;
  public final session:SimSession;
  final scene:EditorScene;
  var shown:Bool = false;
  var captured:Array<{object:SimObject, pose:Transform3}> = [];
  var capturedMeshes:Array<GeometryData> = [];
  var presentedMeshes:Array<GeometryData> = [];
  final refreshDistance:Float;

  public function new(record:SceneArtifactSheet,
      object:SceneObjectData,
      project:ProjectDocumentSession,
      session:SimSession,
      scene:EditorScene) {
    this.session = session;
    this.scene = scene;
    refreshDistance = record.maximumErrorMm * 0.0001;
    id = "project:" + record.occurrence;
    var assembly = project.projectAssemblyDefinition, physical = project.projectPhysical;
    if (object.id != id || !object.dynamicBody || assembly == null || physical == null)
      throw "Physical sheet stock needs its dynamic project occurrence and material data";
    var occurrences = [for (item in AssemblyDefinitionFlattener.flattenView(assembly).occurrences)
      if (item.id == record.occurrence) item];
    if (occurrences.length != 1) throw 'Physical sheet stock "$id" has no unique occurrence';
    var definition = occurrences[0].definition;
    var parts = [for (part in physical.parts) if (part.id == definition) part];
    var centre = project.assemblyPreviewCenter(definition);
    if (parts.length != 1 || centre == null) throw 'Physical sheet stock "$id" has no unique material or preview frame';
    var graph = SheetDefinitionCodec.restore(record.graph);
    var initial = graph.flat();
    for (angle in record.initialAngles) {
      _ = initial.set(angle.bend, angle.angle);
    }
    var rotation = object.rotation ?? [0.0, 0.0, 0.0, 1.0];
    var visual = Transform3.from(new Vec3(object.x, object.y, object.z),
      new Quat(rotation[0], rotation[1], rotation[2], rotation[3]));
    var scale = physical.metresPerUnit;
    previewCentre = new Vec3(centre[0] * scale, centre[1] * scale, centre[2] * scale);
    var placement = visual.compose(Transform3.from(new Vec3(-centre[0] * scale, -centre[1] * scale, -centre[2] * scale),
      Quat.identity()));
    sheet = new SimulatedSheet(session, graph, initial, placement, parts[0].density, record.maximumErrorMm);
    if (Math.abs(sheet.mass - object.mass) > Math.max(1e-8, sheet.mass * 1e-6)) {
      sheet.dispose();
      throw 'Physical sheet stock "$id" mass disagrees with its authored graph and material';
    }
    visualOffset = session.objectPose(sheet.root).inverse().compose(visual);
  }

  /** Preserve the generated preview's origin instead of confusing it with the first wall's centre of mass. */
  public function visualPose(root:Transform3):{position:Array<Float>, rotation:Array<Float>} {
    var pose = root.compose(visualOffset), p = pose.translation(), q = pose.rotation();
    return {position: [p.x, p.y, p.z], rotation: [q.x, q.y, q.z, q.w]};
  }

  /** Actual stock geometry in its occurrence frame, using fresh physical child handles. */
  public function collisionPieces():Array<Array<Float>> {
    var frame = occurrenceFrame(), result:Array<Array<Float>> = [];
    for (part in sheet.physicalParts()) {
      var pose = frame.inverse().compose(session.objectPose(part.object));
      for (piece in part.geometry.pieces()) {
        var vertices:Array<Float> = [];
        for (point in piece.vertices()) {
          var actual = pose.transformPoint(point.x * 0.001, point.y * 0.001, point.z * 0.001);
          for (coordinate in [actual.x, actual.y, actual.z]) vertices.push(coordinate);
        }
        result.push(vertices);
      }
    }
    return result;
  }

  public function occurrencePose():{position:Array<Float>, rotation:Array<Float>} {
    var frame = occurrenceFrame(), p = frame.translation(), q = frame.rotation();
    return {position: [p.x, p.y, p.z], rotation: [q.x, q.y, q.z, q.w]};
  }

  function occurrenceFrame():Transform3 return session.objectPose(sheet.root).compose(visualOffset)
    .compose(Transform3.from(previewCentre.negate(), Quat.identity()));

  public function feed():Void {}

  public function beforeReset():Void {}

  public function reset():Void {
    sheet.reset();
    if (shown) scene.clearRuntimeGeometry(id);
    shown = false;
    captured = [];
    capturedMeshes = [];
    presentedMeshes = [];
  }

  /** Read native poses only on the physics owner; the UI receives ordinary immutable mesh data. */
  public function capturePresentation():SheetStockPresentation {
    var root = session.objectPose(sheet.root).compose(visualOffset);
    var parts = sheet.physicalParts();
    var meshes:Array<GeometryData> = [];
    var next:Array<{object:SimObject, pose:Transform3}> = [];
    for (i in 0...parts.length) {
      var part = parts[i], pose = root.inverse().compose(session.objectPose(part.object));
      if (i < captured.length && i < capturedMeshes.length && captured[i].object == part.object
        && captured[i].pose.translation().sub(pose.translation()).norm() <= refreshDistance
        && captured[i].pose.rotation().angularDistance(pose.rotation()) <= 1e-8) {
        meshes.push(capturedMeshes[i]);
        next.push(captured[i]);
        continue;
      }
      var mesh = new FlatMesh();
      for (piece in part.geometry.pieces()) {
        var points = [for (point in piece.vertices()) pose.transformPoint(point.x * 0.001,
          point.y * 0.001, point.z * 0.001)];
        var count = Math.floor(points.length / 2), centre = Vec3.zero();
        for (point in points) centre = centre.add(point);
        centre = centre.scale(1.0 / points.length);
        for (j in 1...count - 1) {
          triangle(mesh, points[0], points[j], points[j + 1], centre);
          triangle(mesh, points[count], points[count + j], points[count + j + 1], centre);
        }
        for (j in 0...count) {
          var k = (j + 1) % count;
          triangle(mesh, points[j], points[k], points[count + k], centre);
          triangle(mesh, points[j], points[count + k], points[count + j], centre);
        }
      }
      meshes.push(mesh.geometry());
      next.push({object: part.object, pose: pose});
    }
    captured = next;
    capturedMeshes = meshes;
    return new SheetStockPresentation(id, meshes);
  }

  /** Upload on the UI owner. Full frames remain correct even when intermediate captures were skipped. */
  public function presentSnapshot(snapshot:SheetStockPresentation):Void {
    if (snapshot.id != id) throw "Sheet presentation belongs to another stock";
    var meshes = snapshot.meshes, changed = new Map<Int, GeometryData>();
    var replaceAll = !shown || presentedMeshes.length != meshes.length;
    for (i in 0...meshes.length) {
      if (replaceAll || presentedMeshes[i] != meshes[i]) changed.set(i, meshes[i]);
    }
    if (replaceAll || changed.iterator().hasNext()) {
      scene.setRuntimeGeometryParts(id, meshes.length, changed);
      shown = true;
      presentedMeshes = meshes.copy();
    }
  }

  /** Deterministic stepping owns physics and presentation on the same thread. */
  public function present():Void presentSnapshot(capturePresentation());

  /** A convex piece's face, facing away from the piece's centre. */
  static function triangle(mesh:FlatMesh, a:Vec3, b:Vec3, c:Vec3, centre:Vec3):Void {
    var normal = b.sub(a).cross(c.sub(a));
    if (normal.norm() <= 1e-18) return;
    if (normal.dot(a.sub(centre)) < 0) normal = normal.scale(-1);
    var unit = normal.normalized();
    mesh.triangle([a.x, a.y, a.z], [b.x, b.y, b.z], [c.x, c.y, c.z], [unit.x, unit.y, unit.z]);
  }

  public function dispose(?releases:Array<() -> Void>):Void {
    if (shown) scene.clearRuntimeGeometry(id);
    shown = false;
    sheet.dispose();
  }
}

/** Physical sheet stock carrier: its wall and bend bodies change on springback, so every query resolves them afresh. */
class SheetStockCarrier extends NativePartFixture implements SimulationPartCarrier {
  final stock:SimulatedSheetStock;

  public function new(simulation:Simulation, stock:SimulatedSheetStock) {
    super(simulation, null, stock.sheet.root);
    this.stock = stock;
  }

  public function pose():{position:Array<Float>, rotation:Array<Float>} return stock.occurrencePose();

  public function pieces():Array<Array<Float>> return stock.collisionPieces();

  public function overlapsVolume(pose:Transform3, halfExtents:Array<Float>):Bool {
    for (part in stock.sheet.physicalParts()) {
      if (part.object.overlapsVolume(pose, halfExtents)) return true;
    }
    return false;
  }

  public function free():Bool return true;

  public function setMass(mass:Float):Void throw "Authored sheet mass comes from its developed graph and material";

  public function excludeContactWith(robotIndex:Int, linkIndex:Int):Void {
    for (part in stock.sheet.physicalParts()) simulation.excludeContactPair(robotIndex, linkIndex, part.object);
  }
}
