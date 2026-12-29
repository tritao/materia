import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionPair;
import materia.collision.native.NativeCollisionWorld;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.spatial.Transform3;
import std.json.JsonObject;

typedef WristPlugStudy = {
  var id:String;
  var description:String;
  var externalBodyStartZMm:Float;
  var preferredClockDeg:Float;
  var offsetsMm:Array<Float>;
  var clocksDeg:Array<Float>;
  var separationBoundMm:Float;
  var inspectMatingZone:Bool;
}

/** Supplier geometry inspection; candidate placement never qualifies an OEM mating frame. */
class WristPlugCandidate {
  static function vector(v:CadKit.Vec3):Array<Float> return [v.get_x(), v.get_y(), v.get_z()];
  public static function pose(shape:Shape, f:AssemblyFrame):Shape {
    final m = AssemblyFrames.toRotationMatrix(f);
    return Location(Plane(Vector(f.x,
      f.y, f.z), Vector(m[0], m[3], m[6]), Vector(m[2], m[5], m[8]))).apply(shape);
  }
  static function rendered(id:String, name:String, shape:Shape, color:Array<Float>):SceneArtifactPart {
    final m = shape.tessellate(0.1);
    return {
      id: id,
      name: name,
      red: color[0],
      green: color[1],
      blue: color[2],
      physicalMassKg: 0,
      physicalMassDeclared: true,
      vertexCount: m.vertexCount,
      indexCount: m.indexCount,
      vertices: m.vertices,
      normals: m.normals,
      indices: m.indices,
      edgeSegments: m.edgeSegments,
      edgeIds: m.edgeIds,
      faceRanges: [for (r in m.faceRanges) {
        faceIndex: r.faceIndex, firstIndex: r.firstIndex, indexCount: r.indexCount
      }]
    };
  }
  static function writeScene(file:String, parts:Array<SceneArtifactPart>):Void {
    final model = AssemblyModel("mm");
    for (p in parts) {
      model.add(p.id);
      model.ground(p.id);
    }
    final definition = model.definition("unqualified-wrist-plug-layout");
    for (d in definition.definitions) d.collisionHulls = [];
    std.fs.Files.write(file,
      SceneArtifact.encode({
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: parts,
        assemblyDefinition: definition,
        assemblyState: model.initialState("unqualified-wrist-plug-layout").record(),
        recipeDiagnostics: ["COMMERCIAL CANDIDATE ONLY: seating, key clocking, electrical mapping and cable suitability unqualified. No tool or flexible cable modeled."]
      })).unwrap();
  }
  static function collisionMesh(mesh:materia.cad.Mesh, scale:Float):CollisionGeometry {
    final vertices:Array<Float> = [];
    final indices:Array<Int> = [];
    for (i in 0...mesh.vertexCount * 3) vertices.push(mesh.vertices.getDouble(i * 8) * scale);
    for (i in 0...mesh.indexCount) indices.push(mesh.indices.getInt32(i * 4));
    return Mesh(vertices, indices);
  }
  static function cp(f:AssemblyFrame):Transform3 return Transform3(f.x, f.y, f.z, f.qx, f.qy, f.qz, f.qw);
  public static function layout(root:String, directory:String, plug:Shape, study:Null<WristPlugStudy> = null):Void {
    if (study == null) {
      study = {
        id: "binder-7734290000200050500",
        description: "Binder straight M12 candidate",
        externalBodyStartZMm: 15.8,
        preferredClockDeg: 0,
        offsetsMm: [-8.0, 0.0, 8.0],
        clocksDeg: [0.0, 90.0, 180.0, 270.0],
        separationBoundMm: 0,
        inspectMatingZone: true
      };
    }
    final config:WristPlugStudy = study;
    final robot = ReferenceRobot(root + "/fairino5_v6");
    final profile = robot.wristInterfaces[0];
    final binding = ReferenceWristInterfaces.requireObservedGeometry(profile, "rs485");
    final frame = binding.observedFrame;
    final nominal:AssemblyFrame = AssemblyFrame(frame.x * 1000, frame.y * 1000, frame.z * 1000, frame.qx, frame.qy,
      frame.qz, frame.qw);
    final file = root + "/" + binding.sourceStep;
    if (ReferenceWristInterfaces.digest(std.fs.Files.read(file).unwrap())
      != binding.sourceStepSha256) {
      throw "Changed robot STEP";
    }
    final step = Shape.importStep(file);
    final terminal = step.subshape(CadKit.ShapeKind.Solid, 36);
    final shift = Vector(820, -50, -102);
    final wrist = terminal.translate(shift.native());
    terminal.close();
    // Exclude the complete mating/coupling region; its overlap is not evidence of a housing clash.
    final envelope = plug.bounds();
    final low = envelope.get_min();
    final high = envelope.get_max();
    if (high.get_z() <= config.externalBodyStartZMm) throw "Exterior cutoff excludes the whole connector";
    final clip = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(low.get_x() - 1, high.get_x() + 1,
      low.get_y() - 1, high.get_y() + 1, config.externalBodyStartZMm, high.get_z() + 1));
    final body = plug.common(clip.shape);
    clip.close();
    final bodyBounds = body.bounds();
    if (body.subshapeCount(CadKit.ShapeKind.Solid) != 1) throw "Exterior region must remain one solid";
    // The axial cutoff must preserve the complete sideways elbow/strain-relief extent.
    final envelopeMesh = plug.tessellate(0.1);
    final bodyLow = bodyBounds.get_min();
    final bodyHigh = bodyBounds.get_max();
    for (i in 0...envelopeMesh.vertexCount) {
      final x = envelopeMesh.vertices.getDouble(i * 24);
      final y = envelopeMesh.vertices.getDouble(i * 24 + 8);
      final z = envelopeMesh.vertices.getDouble(i * 24 + 16);
      if (z < config.externalBodyStartZMm) continue;
      if (x < bodyLow.get_x() - 0.001
        || x > bodyHigh.get_x() + 0.001 || y < bodyLow.get_y() - 0.001 || y > bodyHigh.get_y() + 0.001
        || z > bodyHigh.get_z() + 0.001) {
        throw "Exterior clip truncated the connector envelope";
      }
    }
    if (std.process.Environment.arguments().contains("--exterior-check-only")) {
      std.fs.Files.writeText(directory + "/exterior-envelope-check.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
          candidate: config.id,
          cutoffZMm: config.externalBodyStartZMm,
          sourceLow: vector(low),
          sourceHigh: vector(high),
          exteriorLow: vector(bodyLow),
          exteriorHigh: vector(bodyHigh),
          allExteriorSourceVerticesContained: true
        }),
        "  ")).unwrap();
      body.close();
      wrist.close();
      step.close();
      println("Exterior envelope guard passed for " + config.id + "; sideways elbow and strain relief retained");
      return;
    }
    final cad:Array<JsonObject> = [];
    var nominalPlug:Null<Shape> = null;
    for (offset in config.offsetsMm) {
      final angle = config.preferredClockDeg * Math.PI / 180;
      final at = AssemblyFrames.compose(nominal,
        AssemblyFrame(0, 0, offset, 0, 0, Math.sin(angle / 2), Math.cos(angle / 2)));
      final exterior = pose(body, at);
      final complete = pose(plug, at);
      final checks:Array<JsonObject> = [];
      for (i in 0...step.subshapeCount(CadKit.ShapeKind.Solid)) {
        final original = step.subshape(CadKit.ShapeKind.Solid, i);
        final obstacle = original.translate(shift.native());
        original.close();
        final eb = exterior.bounds();
        final ob = obstacle.bounds();
        final el = eb.get_min();
        final eh = eb.get_max();
        final ol = ob.get_min();
        final oh = ob.get_max();
        final dx = Math.max(0, Math.max(el.get_x() - oh.get_x(), ol.get_x() - eh.get_x()));
        final dy = Math.max(0, Math.max(el.get_y() - oh.get_y(), ol.get_y() - eh.get_y()));
        final dz = Math.max(0, Math.max(el.get_z() - oh.get_z(), ol.get_z() - eh.get_z()));
        final bound = Math.sqrt(dx * dx + dy * dy + dz * dz);
        final exact = config.separationBoundMm <= 0 || bound < config.separationBoundMm;
        final gap = exact ? exterior.distance(obstacle) : bound;
        var volume = 0.0;
        if (exact && gap < 0.0001) {
          final shared = exterior.common(obstacle);
          if (shared.subshapeCount(CadKit.ShapeKind.Solid) > 0) volume = shared.volume();
          shared.close();
        }
        checks.push(StudyReport.row([
          "supplierSolid" => i,
          "externalBodyGapMm" => gap,
          "externalBodyOverlapMm3" => volume,
          "distanceKind" => exact ? "exact-BRep-distance" : "conservative-AABB-separation-lower-bound"
        ]));
        obstacle.close();
      }
      var wholeGap:Null<Float> = null;
      var wholeVolume:Null<Float> = null;
      if (config.inspectMatingZone) {
        wholeGap = complete.distance(wrist);
        final wholeCommon = complete.common(wrist);
        wholeVolume = wholeCommon.subshapeCount(CadKit.ShapeKind.Solid) > 0 ? wholeCommon.volume() : 0;
        wholeCommon.close();
      }
      cad.push(StudyReport.row([
        "assumedLeadingFaceOffsetMm" => offset,
        "clockDeg" => config.preferredClockDeg,
        "externalBodySourceZMinMm" => config.externalBodyStartZMm,
        "pairs" => checks,
        "entirePlugToWristGapMm" => wholeGap,
        "entirePlugToWristOverlapMm3" => wholeVolume,
        "note" => config.inspectMatingZone
          ? "Whole-plug overlap includes unqualified mating region; it is not a functional fit test."
          : "Mating zone intentionally unevaluated; seating/key interface is unqualified."
      ]));
      writeScene(directory + "/fr5-candidate-offset-" + offset.toInt() + ".mtrg",
        [
          rendered("fr5-wrist", "Supplier FR5 terminal wrist", wrist, [0.55, 0.57, 0.6]),
          rendered("binder-candidate",
            "UNQUALIFIED " + config.description + "; assumed offset " + offset + " mm",
            complete,
            [0.15, 0.5, 0.8])
        ]);
      if (offset == 0) {
        nominalPlug = complete.cloneShape();
        complete.exportStep(directory + "/candidate-nominal-wrist-local.step");
      }
      complete.close();
      exterior.close();
    }
    if (nominalPlug == null) throw "Missing nominal plug shape";
    final requiredNominalPlug:Shape = nominalPlug;
    final combined = Shape.compound([wrist, requiredNominalPlug]);
    combined.exportStep(directory + "/fr5-and-candidate-nominal.step");
    combined.close();
    requiredNominalPlug.close();
    final world = NativeCollisionWorld();
    final objects:Array<{id:String, body:Int, object:Int}> = [];
    for (part in robot.scene.parts) {
      final vertices:Array<Float> = [];
      final indices:Array<Int> = [];
      for (i in 0...part.vertexCount * 3) vertices.push(part.vertices.getDouble(i * 8));
      for (i in 0...part.indexCount) indices.push(part.indices.getInt32(i * 4));
      final rb = world.addBody(objects.length);
      objects.push({id: part.id, body: rb, object: world.add(rb, Transform3.identity(), Mesh(vertices, indices))});
    }
    final candidateBody = world.addBody(objects.length);
    final candidateObject = world.add(candidateBody,
      Transform3.identity(),
      collisionMesh(body.tessellate(0.1), 0.001));
    final definition = robot.scene.assemblyDefinition;
    if (definition == null) throw "Missing robot assembly definition";
    final state = AssemblyState(definition);
    final joints = [for (j in robot.manifest.joints) if (j.type != "fixed") j];
    final screens:Array<JsonObject> = [];
    for (probeIndex in 0...robot.manifest.probes.length) {
      final probe = robot.manifest.probes[probeIndex];
      for (i in 0...joints.length) state.setJoint(joints[i].id, probe.q[i]);
      for (object in objects) world.setBodyPose(object.body, cp(state.worldPose(object.id)));
      for (offset in config.offsetsMm) {
        for (clock in config.clocksDeg) {
          final angle = clock * Math.PI / 180;
          final local = AssemblyFrames.compose(frame,
            AssemblyFrame(0, 0, offset * 0.001, 0, 0, Math.sin(angle / 2), Math.cos(angle / 2)));
          world.setBodyPose(candidateBody,
            cp(AssemblyFrames.compose(robot.linkPose(state, binding.parentLink), local)));
          final pairs = [for (o in objects) CollisionPair(candidateObject, o.object, candidateBody, o.body)];
          final distances = world.pairDistances(pairs);
          final results:Array<JsonObject> = [];
          for (i in 0...distances.length) {
            final distance = distances[i].distance;
            if (!Math.isFinite(distance)) throw "Nonfinite mesh distance";
            results.push(StudyReport.row(["link" => objects[i].id, "surfaceDistanceMm" => distance * 1000]));
          }
          screens.push(StudyReport.row([
            "sourceProbe" => probeIndex,
            "q" => probe.q,
            "assumedLeadingFaceOffsetMm" => offset,
            "clockDeg" => clock,
            "pairs" => results
          ]));
        }
      }
    }
    world.dispose();
    body.close();
    wrist.close();
    step.close();
    std.fs.Files.writeText(directory + "/layout-report.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "Unqualified commercial candidate envelope study",
        candidate: config.id,
        preferredClockDeg: config.preferredClockDeg,
        sourceStepSha256: binding.sourceStepSha256,
        parentUrdfSha256: robot.manifest.urdfSha256,
        placement: "Plug CAD leading Z=0 plane referenced to observed socket insert; sensitivity offsets are assumptions, not measured seating depths. Clock zero follows wrist-up, not key clocking.",
        exactCadScope: "External geometry above the recorded normalized cutoff against all 37 static supplier solids. Separated boxes provide conservative distance lower bounds; nearby pairs use exact BRep distance/overlap. See distanceKind per pair.",
        separationBoundThresholdMm: config.separationBoundMm,
        matingZoneEvaluated: config.inspectMatingZone,
        cadCases: cad,
        meshScope: "External body triangle surfaces against imported ROS visual triangle surfaces over all prepared FK probes and four assumed clockings; positive surface distance does not rule out containment. No swept motion or flexible harness certificate.",
        meshCases: screens,
        flexibleCableModeled: false,
        toolModeled: false,
        matingFrameQualified: false
      }),
      "  ")).unwrap();
    println("Saved candidate/wrist scenes, static supplier-CAD separation checks and "
      + screens.length + " representative-pose mesh screens; mating remains unqualified");
  }
  public static function inspectFile(file:String,
      directory:String,
      name:String = "Binder five-pin M12-A straight plug candidate"):Shape {
    std.fs.Files.createDirectory(directory).unwrap();
    final source = Shape.importStep(file);
    final bounds = source.bounds();
    final cylinders:Array<JsonObject> = [];
    final planes:Array<JsonObject> = [];
    for (i in 0...source.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = source.subshape(CadKit.ShapeKind.Face, i);
      final fb = face.bounds();
      if (face.surfaceKind() == CadKit.SurfaceKind.Cylinder) {
        final axis = face.faceAxis();
        cylinders.push(StudyReport.row([
          "face" => i,
          "radius" => axis.get_radius(),
          "origin" => vector(axis.get_origin()),
          "direction" => vector(axis.get_direction()),
          "low" => vector(fb.get_min()),
          "high" => vector(fb.get_max())
        ]));
      }
      if (face.surfaceKind() == CadKit.SurfaceKind.Plane) {
        planes.push(StudyReport.row([
          "face" => i,
          "centre" => vector(face.center()),
          "normal" => vector(face.faceNormal()),
          "area" => face.faceArea(),
          "low" => vector(fb.get_min()),
          "high" => vector(fb.get_max())
        ]));
      }
      face.close();
    }
    final mesh = source.tessellate(0.1);
    std.fs.Files.write(directory + "/plug.vertices", mesh.vertices).unwrap();
    std.fs.Files.write(directory + "/plug.indices", mesh.indices).unwrap();
    final part:SceneArtifactPart = {
      id: "binder-candidate",
      name: name,
      red: 0.2,
      green: 0.45,
      blue: 0.7,
      physicalMassKg: 0,
      physicalMassDeclared: true,
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      vertices: mesh.vertices,
      normals: mesh.normals,
      indices: mesh.indices,
      edgeSegments: mesh.edgeSegments,
      edgeIds: mesh.edgeIds,
      faceRanges: [for (r in mesh.faceRanges) {
        faceIndex: r.faceIndex, firstIndex: r.firstIndex, indexCount: r.indexCount
      }]
    };
    final model = AssemblyModel("mm");
    model.add(part.id);
    model.ground(part.id);
    final definition = model.definition("binder-plug-candidate");
    for (d in definition.definitions) d.collisionHulls = [];
    std.fs.Files.write(directory + "/supplier-plug.mtrg",
      SceneArtifact.encode({
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: [part],
        assemblyDefinition: definition,
        assemblyState: model.initialState("binder-plug-candidate").record()
      })).unwrap();
    std.fs.Files.writeText(directory + "/supplier-geometry.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        sha256: ReferenceWristInterfaces.digest(std.fs.Files.read(file).unwrap()),
        low: vector(bounds.get_min()),
        high: vector(bounds.get_max()),
        solids: source.subshapeCount(CadKit.ShapeKind.Solid),
        faces: source.subshapeCount(CadKit.ShapeKind.Face),
        cylinders: cylinders,
        planes: planes
      }),
      "  ")).unwrap();
    return source;
  }
  public static function main():Void {
    final root = ReferenceAssetLocation.DIRECTORY;
    final file = root + "/cad/binder-m12-candidate/binder-7734290000200050500.step";
    final directory = root + "/wrist-plug-candidate";
    if (ReferenceWristInterfaces.digest(std.fs.Files.read(file).unwrap())
      != "a732683ed40958c19c86017b76da9bcf731ece1b4655a8ea8e82e2a6e9f377c1") {
      throw "Changed Binder STEP candidate";
    }
    final source = inspectFile(file, directory);
    if (source.subshapeCount(CadKit.ShapeKind.Solid) != 1
      || source.subshapeCount(CadKit.ShapeKind.Face) != 308) {
      throw "Changed Binder candidate topology";
    }
    layout(root, directory, source);
    source.close();
    println("Imported Binder candidate supplier STEP and saved exact surface observations");
  }
}
