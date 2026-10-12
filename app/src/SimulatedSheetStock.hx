package app;

import cadkit.sheetmetal.SheetDefinitionCodec;
import cadkit.sheetmetal.ManufacturedSheetState;
import machinekit.pressbrake.SimulatedSheet;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.SceneArtifactSheet;
import nativekit.sim.SimPose;
import nativekit.sim.SimSession;
import robotkit.spatial.Quat;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;

/** Authored stock keeps one scene identity and native root while its physical wall bodies change. */
class SimulatedSheetStock implements SessionMember {
  public final id:String;
  public final sheet:SimulatedSheet;
  final visualOffset:Transform3;
  final previewCentre:Vec3;
  final session:SimSession;
  final scene:EditorScene;
  var shown:Bool = false;
  var published:Array<{object:nativekit.sim.SimObject, pose:Transform3}> = [];
  final refreshDistance:Float;

  public function new(record:SceneArtifactSheet, object:SceneObjectData, project:ProjectDocumentSession,
      session:SimSession, scene:EditorScene) {
    this.session = session; this.scene = scene;
    refreshDistance = record.maximumErrorMm * 0.0001;
    id = "project:" + record.occurrence;
    var assembly = project.projectAssemblyDefinition, physical = project.projectPhysical;
    if (object.id != id || !object.dynamicBody || assembly == null || physical == null)
      throw "Physical sheet stock needs its dynamic project occurrence and material data";
    var occurrences = [for (item in AssemblyDefinitionFlattener.flatten(assembly).occurrences)
      if (item.id == record.occurrence) item];
    if (occurrences.length != 1) throw 'Physical sheet stock "$id" has no unique occurrence';
    var definition = occurrences[0].definition;
    var parts = [for (part in physical.parts) if (part.id == definition) part];
    var centre = project.assemblyPreviewCenter(definition);
    if (parts.length != 1 || centre == null) throw 'Physical sheet stock "$id" has no unique material or preview frame';
    var graph = SheetDefinitionCodec.restore(record.graph);
    var initial = new ManufacturedSheetState(graph.flat());
    for (angle in record.initialAngles) { var applied = initial.set(angle.bend, angle.angle); }
    var rotation = object.rotation == null ? [0.0, 0.0, 0.0, 1.0] : object.rotation;
    var visual = new Transform3(new Vec3(object.x, object.y, object.z),
      new Quat(rotation[0], rotation[1], rotation[2], rotation[3]));
    var scale = physical.metresPerUnit;
    previewCentre = new Vec3(centre[0] * scale, centre[1] * scale, centre[2] * scale);
    var placement = visual.compose(new Transform3(new Vec3(-centre[0] * scale,
      -centre[1] * scale, -centre[2] * scale), Quat.identity()));
    sheet = new SimulatedSheet(session, graph, initial, placement, parts[0].density, record.maximumErrorMm);
    if (Math.abs(sheet.mass - object.mass) > Math.max(1e-8, sheet.mass * 1e-6)) {
      sheet.dispose();
      throw 'Physical sheet stock "$id" mass disagrees with its authored graph and material';
    }
    visualOffset = transform(session.objectPose(sheet.root)).inverse().compose(visual);
  }

  /** Preserve the generated preview's origin instead of confusing it with the first wall's centre of mass. */
  public function visualPose(root:SimPose):{position:Array<Float>, rotation:Array<Float>} {
    var pose = transform(root).compose(visualOffset), p = pose.translation, q = pose.rotation;
    return {position: [p.x, p.y, p.z], rotation: [q.x, q.y, q.z, q.w]};
  }
  /** Actual stock geometry in its occurrence frame, using fresh physical child handles. */
  public function collisionPieces():Array<Array<Float>> {
    var frame = occurrenceFrame(), result:Array<Array<Float>> = [];
    for (part in sheet.physicalParts()) {
      var pose = frame.inverse().compose(transform(session.objectPose(part.object)));
      for (piece in part.geometry.pieces()) {
        var vertices:Array<Float> = [];
        for (point in piece.vertices()) {
          var actual = pose.transformPoint(new Vec3(point.x * 0.001, point.y * 0.001, point.z * 0.001));
          for (coordinate in [actual.x, actual.y, actual.z]) vertices.push(coordinate);
        }
        result.push(vertices);
      }
    }
    return result;
  }
  public function occurrencePose():{position:Array<Float>, rotation:Array<Float>} {
    var frame = occurrenceFrame(), p = frame.translation, q = frame.rotation;
    return {position: [p.x, p.y, p.z], rotation: [q.x, q.y, q.z, q.w]};
  }
  function occurrenceFrame():Transform3 return transform(session.objectPose(sheet.root)).compose(visualOffset)
    .compose(new Transform3(previewCentre.negate(), Quat.identity()));
  public function feed():Void {}
  public function beforeReset():Void {}
  public function reset():Void { sheet.reset(); if (shown) scene.clearRuntimeGeometry(id); shown = false; published = []; }
  /** Display the same physical patches used for contact, at their measured native poses. */
  public function present():Void {
    var root = transform(session.objectPose(sheet.root)).compose(visualOffset);
    var parts = sheet.physicalParts(), meshes = new Map<Int, nativekit.scene.GeometryData>();
    var next = published.copy();
    for (i in 0...parts.length) {
      var part = parts[i], pose = root.inverse().compose(transform(session.objectPose(part.object)));
      if (i < published.length && published[i].object == part.object &&
          published[i].pose.translation.sub(pose.translation).norm() <= refreshDistance &&
          published[i].pose.rotation.angularDistance(pose.rotation) <= 1e-8) continue;
      var mesh = new SheetPatchMesh();
      for (piece in part.geometry.pieces()) {
        var points = [for (point in piece.vertices()) pose.transformPoint(new Vec3(point.x * 0.001,
          point.y * 0.001, point.z * 0.001))];
        var count = Std.int(points.length / 2), centre = Vec3.zero();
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
      meshes.set(i, mesh.geometry());
      next[i] = {object: part.object, pose: pose};
    }
    if (meshes.iterator().hasNext()) {
      scene.setRuntimeGeometryParts(id, parts.length, meshes); shown = true; published = next;
    }
  }
  static function triangle(mesh:SheetPatchMesh, a:Vec3, b:Vec3, c:Vec3, centre:Vec3):Void {
    var normal = b.sub(a).cross(c.sub(a));
    if (normal.norm() <= 1e-18) return;
    if (normal.dot(a.sub(centre)) < 0) { var swap = b; b = c; c = swap; normal = normal.scale(-1); }
    mesh.triangle(a, b, c, normal.normalized());
  }
  public function dispose():Void { if (shown) scene.clearRuntimeGeometry(id); shown = false; sheet.dispose(); }
  static function transform(p:SimPose):Transform3 return new Transform3(
    new Vec3(p.x, p.y, p.z), new Quat(p.qx, p.qy, p.qz, p.qw));
}

private class SheetPatchMesh {
  final positions:Array<Float> = [];
  final normals:Array<Float> = [];
  final indices:Array<Int> = [];
  public function new() {}
  public function triangle(a:Vec3, b:Vec3, c:Vec3, normal:Vec3):Void {
    for (point in [a, b, c]) {
      indices.push(Std.int(positions.length / 3));
      for (coordinate in [point.x, point.y, point.z]) positions.push(coordinate);
      for (coordinate in [normal.x, normal.y, normal.z]) normals.push(coordinate);
    }
  }
  public function geometry():nativekit.scene.GeometryData {
    var count = Std.int(positions.length / 3), result = new nativekit.scene.GeometryData();
    var vertices = haxe.io.Bytes.alloc(positions.length * 4), directions = haxe.io.Bytes.alloc(normals.length * 4);
    var triangles = haxe.io.Bytes.alloc(indices.length * 4);
    var minimum = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var maximum = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (i in 0...positions.length) {
      vertices.setFloat(i * 4, positions[i]); directions.setFloat(i * 4, normals[i]);
      var axis = i % 3;
      minimum[axis] = Math.min(minimum[axis], positions[i]); maximum[axis] = Math.max(maximum[axis], positions[i]);
    }
    for (i in 0...indices.length) triangles.setInt32(i * 4, indices[i]);
    result.addStream(1, 2, vertices, count, 12); result.addStream(2, 2, directions, count, 12);
    result.setIndexBuffer(triangles, indices.length);
    result.setBounds(minimum[0], minimum[1], minimum[2], maximum[0], maximum[1], maximum[2]);
    return result;
  }
}
