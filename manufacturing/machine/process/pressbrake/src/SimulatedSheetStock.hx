package materia.machine.process.pressbrake;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.cad.sheetmetal.SheetDefinitionCodec;
import materia.cad.sheetmetal.ir.SceneArtifactSheet;
import materia.process.session.FlatMesh;
import materia.process.session.SessionBuildContext;
import materia.process.session.SessionRuntimeGeometry;
import materia.process.session.SimulationAssemblyParts.NativePartFixture;
import materia.process.session.SimulationAssemblyParts.SimulationPartCarrier;
import materia.project.scene.SceneObjectData;
import materia.robot.simulation.Simulation;
import materia.scene.GeometryData;
import materia.sim.SimObject;
import materia.sim.SimSession;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Authored stock keeps one scene identity and native root while its physical wall bodies change. */
class SimulatedSheetStock implements materia.sim.runtime.SimulationDomainContributor.GeometryPresentation {
  public final id:String;
  public var geometryId:String {
    get return id;
  }
  public final sheet:SimulatedSheet;
  final visualOffset:Transform3;
  final previewCentre:Vec3;
  var shown:Bool = false;
  var captured:Array<{object:SimObject, pose:Transform3}> = [];
  var capturedMeshes:Array<GeometryData> = [];
  var presentedMeshes:Array<GeometryData> = [];
  final refreshDistance:Float;

  public function new(record:SceneArtifactSheet,
      object:SceneObjectData,
      project:SessionBuildContext,
      public final session:SimSession,
      final scene:SessionRuntimeGeometry) {
    refreshDistance = record.maximumErrorMm * 0.0001;
    id = "project:" + record.occurrence;
    final assembly = project.assemblyDefinition();
    final physical = project.physical();
    if (object.id != id || !object.dynamicBody || assembly == null || physical == null)
      throw "Physical sheet stock needs its dynamic project occurrence and material data";
    final occurrences = [for (item in AssemblyDefinitionFlattener.flattenView(assembly).occurrences)
      if (item.id == record.occurrence) item];
    if (occurrences.length != 1) throw 'Physical sheet stock "$id" has no unique occurrence';
    final definition = occurrences[0].definition;
    final parts = [for (part in physical.parts) if (part.id == definition) part];
    final centre = project.assemblyPreviewCenter(definition);
    if (parts.length != 1 || centre == null) throw 'Physical sheet stock "$id" has no unique material or preview frame';
    final graph = SheetDefinitionCodec.restore(record.graph);
    final initial = graph.flat();
    for (angle in record.initialAngles) {
      _ = initial.set(angle.bend, angle.angle);
    }
    final rotation = object.rotation ?? [0.0, 0.0, 0.0, 1.0];
    final visual = Transform3.from(Vec3(object.x, object.y, object.z),
      Quat(rotation[0], rotation[1], rotation[2], rotation[3]));
    final scale = physical.metresPerUnit;
    previewCentre = Vec3(centre[0] * scale, centre[1] * scale, centre[2] * scale);
    final placement = visual.compose(Transform3.from(Vec3(-centre[0] * scale, -centre[1] * scale, -centre[2] * scale),
      Quat.identity()));
    sheet = SimulatedSheet(session, graph, initial, placement, parts[0].density, record.maximumErrorMm);
    if (Math.abs(sheet.mass - object.mass) > Math.max(1e-8, sheet.mass * 1e-6)) {
      sheet.dispose();
      throw 'Physical sheet stock "$id" mass disagrees with its authored graph and material';
    }
    visualOffset = session.objectPose(sheet.root).inverse().compose(visual);
  }

  /** Preserve the generated preview's origin instead of confusing it with the first wall's centre of mass. */
  public function visualPose(root:Transform3):{position:Array<Float>, rotation:Array<Float>} {
    final pose = root.compose(visualOffset), p = pose.translation(), q = pose.rotation();
    return {position: [p.x, p.y, p.z], rotation: [q.x, q.y, q.z, q.w]};
  }

  /** Actual stock geometry in its occurrence frame, using fresh physical child handles. */
  public function collisionPieces():Array<Array<Float>> {
    final frame = occurrenceFrame();
    final result:Array<Array<Float>> = [];
    for (part in sheet.physicalParts()) {
      final pose = frame.inverse().compose(session.objectPose(part.object));
      for (piece in part.geometry.pieces()) {
        final vertices:Array<Float> = [];
        for (point in piece.vertices()) {
          final actual = pose.transformPoint(point.x * 0.001, point.y * 0.001, point.z * 0.001);
          for (coordinate in [actual.x, actual.y, actual.z]) vertices.push(coordinate);
        }
        result.push(vertices);
      }
    }
    return result;
  }

  public function occurrencePose():{position:Array<Float>, rotation:Array<Float>} {
    final frame = occurrenceFrame(), p = frame.translation(), q = frame.rotation();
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
    final root = session.objectPose(sheet.root).compose(visualOffset);
    final parts = sheet.physicalParts();
    final meshes:Array<GeometryData> = [];
    final next:Array<{object:SimObject, pose:Transform3}> = [];
    for (i in 0...parts.length) {
      final part = parts[i];
      final pose = root.inverse().compose(session.objectPose(part.object));
      if (i < captured.length && i < capturedMeshes.length && captured[i].object == part.object
        && captured[i].pose.translation().sub(pose.translation()).norm() <= refreshDistance
        && captured[i].pose.rotation().angularDistance(pose.rotation()) <= 1e-8) {
        meshes.push(capturedMeshes[i]);
        next.push(captured[i]);
        continue;
      }
      final mesh = FlatMesh();
      for (piece in part.geometry.pieces()) {
        final points = [for (point in piece.vertices()) pose.transformPoint(point.x * 0.001,
          point.y * 0.001, point.z * 0.001)];
        final count = Math.floor(points.length / 2);
        var centre = Vec3.zero();
        for (point in points) centre = centre.add(point);
        centre = centre.scale(1.0 / points.length);
        for (j in 1...count - 1) {
          triangle(mesh, points[0], points[j], points[j + 1], centre);
          triangle(mesh, points[count], points[count + j], points[count + j + 1], centre);
        }
        for (j in 0...count) {
          final k = (j + 1) % count;
          triangle(mesh, points[j], points[k], points[count + k], centre);
          triangle(mesh, points[j], points[count + k], points[count + j], centre);
        }
      }
      meshes.push(mesh.geometry());
      next.push({object: part.object, pose: pose});
    }
    captured = next;
    capturedMeshes = meshes;
    return SheetStockPresentation(id, meshes);
  }

  /** Upload on the UI owner. Full frames remain correct even when intermediate captures were skipped. */
  public function presentSnapshot(snapshot:SheetStockPresentation):Void {
    if (snapshot.id != id) throw "Sheet presentation belongs to another stock";
    final meshes = snapshot.meshes;
    final changed = Map<Int, GeometryData>();
    final replaceAll = !shown || presentedMeshes.length != meshes.length;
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
    final unit = normal.normalized();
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
  public function new(simulation:Simulation, final stock:SimulatedSheetStock) {
    super(simulation, null, stock.sheet.root);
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
