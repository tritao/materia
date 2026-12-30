import TendingElectricRecords;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionPair;
import materia.collision.native.NativeCollisionWorld;
import materia.machine.robotics.CobotArm;
import materia.project.SceneArtifact;
import materia.spatial.Transform3;

/** Independent backend calibration and exact-CAD audit of one reported cable/arm clash. */
class TendingElectricCollisionAudit {
  static function place(shape:Shape, f:AssemblyFrame):Shape {
    final m = AssemblyFrames.toRotationMatrix(f);
    return Location(Plane(Vector(f.x,
      f.y, f.z), Vector(m[0], m[3], m[6]), Vector(m[2], m[5], m[8]))).apply(shape);
  }
  static function calibration():Array<{
    translationMm:Float,
    meshDistanceMm:Float,
    solidDistanceMm:Float,
    cadDistanceMm:Float,
    cadOverlapMm3:Float
  }> {
    final cube = materia.machine.component.PartRecordings.evaluate(b -> b.block(10, 10, 10)),
      t = cube.shape.tessellate(0.05),
      vertices:Array<Float> = [],
      indices:Array<Int> = [];
    for (i in 0...t.vertexCount * 3) vertices.push(t.vertices.getDouble(i * 8));
    for (i in 0...t.indexCount) indices.push(t.indices.getInt32(i * 4));
    final points:Array<Float> = [];
    for (x in [-5.0, 5.0]) {
      for (y in [-5.0, 5.0]) {
        for (z in [0.0, 10.0]) {
          points.push(x);
          points.push(y);
          points.push(z);
        }
      }
    }
    final world = NativeCollisionWorld(), a = world.addBody(0), b = world.addBody(1);
    final ao = world.add(a, Transform3.identity(), Mesh(vertices, indices)),
      bo = world.add(b,
        Transform3.identity(),
        Convex(points));
    final solidBody = world.addBody(2), solidObject = world.add(solidBody, Transform3.identity(), Convex(points));
    final out = [];
    for (dx in [20.0, 10.4, 10.0, 8.0]) {
      world.setBodyPose(b, Transform3.fromTranslation(dx, 0, 0));
      final distance = world.pairDistances([CollisionPair(ao, bo, a, b)])[0].distance;
      final solidDistance = world.pairDistances([CollisionPair(solidObject, bo, solidBody, b)])[0].distance;
      final other = cube.shape.translate(Vector(dx,
        0, 0).native()),
        cad = cube.shape.distance(other),
        common = cube.shape.common(other);
      final volume = common.subshapeCount(CadKit.ShapeKind.Solid) > 0 ? common.volume() : 0;
      common.close();
      other.close();
      final expected = Math.max(0, dx - 10), expectedVolume = Math.max(0, 10 - dx) * 100;
      if (Math.abs(cad - expected) > 0.001
        || Math.abs(volume - expectedVolume) > 0.001) {
        throw "CAD calibration disagrees with analytic boxes";
      }
      if (dx >= 10 && Math.abs(distance - expected) > 0.002) throw "Mesh/convex distance calibration failed";
      if (dx < 10 && distance > 0.002) throw "Mesh/convex query missed intersecting surfaces";
      if (Math.abs(solidDistance - (dx - 10)) > 0.002) throw "Solid convex signed-distance calibration failed";
      out.push({
        translationMm: dx,
        meshDistanceMm: distance,
        solidDistanceMm: solidDistance,
        cadDistanceMm: cad,
        cadOverlapMm3: volume
      });
    }
    cube.close();
    world.dispose();
    return out;
  }
  public static function main():Void run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Void {
    final directory = DhGripperPreview.directory() + "/../machine-tending/build/electric-access";
    final calibrated = calibration();
    println("Mesh and solid-convex calibration passed; mesh zero is ambiguous, solid penetration is signed");
    final reportFile = args.length > 0 ? args[0] : directory + "/report.json";
    final reportText = std.fs.Files.readText(reportFile).unwrap();
    final report = TendingRecordReader.parse(reportText, "Access report");
    var solved:Null<TendingAccessRow> = null;
    var toolName = "";
    var armName = "";
    var reportedDistance = 0.0;
    for (row in TendingElectricReports.accessRows(report)) {
      if (solved != null) break;
      if (row.profile != "tending-top-entry" || row.q.length != 6) continue;
      for (hit in row.hits) {
        final tool = hit.first.startsWith("tool/") ? hit.first : hit.second;
        final arm = hit.first.startsWith("arm/") ? hit.first : hit.second;
        if (!tool.contains("electrical-cable") || !arm.startsWith("arm/link")) continue;
        solved = row;
        toolName = tool;
        armName = arm;
        reportedDistance = hit.distanceMm;
        break;
      }
    }
    if (solved == null) throw "No reported cable/link pair with a solved joint pose to audit";
    final chosen = solved;
    final source = CobotArm(Reach1300);
    final model = AssemblyModel("mm");
    source.addTo(model, "");
    final state = model.initialState("cable-cad-audit");
    for (i in 0...6) state.setJoint("j" + (i + 1), chosen.q[i]);
    final placement = report.frame("armPlacement");
    final wrist = AssemblyFrames.compose(placement,
      state.worldPose("toolFlange"));
    final tool = SceneArtifact.decode(std.fs.Files.read(DhGripperPreview.directory()
      + "/build/dual/dual-electric-tool.mtrg").unwrap());
    final toolDef = tool.assemblyDefinition;
    if (toolDef == null) throw "Missing tool assembly definition";
    final ts = AssemblyState(toolDef, tool.assemblyState);
    // Check the revised static service geometry against actual robot solids at this
    // solved pose. This is an independent CAD check, not a convex-hull verdict.
    final serviceChecks:Array<{tool:String, arm:String, distanceMm:Float, overlapMm3:Float}> = [];
    final serviceFiles = [
      "a-electrical-cable",
      "b-electrical-cable",
      "support-0-base",
      "support-1-base",
      "support-0-cap",
      "support-1-cap",
      "return-0-cap",
      "return-1-cap"
    ];
    final armSolids:Array<{id:String, shape:Shape}> = [];
    for (entry in source.components()) {
      if (!entry.id.startsWith("link") && !entry.id.startsWith("joint") && entry.id != "toolFlange") continue;
      final component = entry.component.geometry();
      armSolids.push({
        id: entry.id,
        shape: place(component.shape, AssemblyFrames.compose(placement, state.worldPose(entry.id)))
      });
      component.close();
    }
    for (id in serviceFiles) {
      final file = id.endsWith("electrical-cable")
        ? "/build/electrical-cable-local.step" : "/build/dual/" + id + ".step";
      final local = Shape.importStep(DhGripperPreview.directory() + file);
      final service = place(local, AssemblyFrames.compose(wrist, ts.worldPose(id)));
      local.close();
      for (entry in armSolids) {
        final armSolid = entry.shape;
        final gap = service.distance(armSolid);
        var volume = 0.0;
        if (gap < 0.01) {
          final shared = service.common(armSolid);
          if (shared.subshapeCount(CadKit.ShapeKind.Solid) > 0) volume = shared.volume();
          shared.close();
        }
        serviceChecks.push({tool: id, arm: entry.id, distanceMm: gap, overlapMm3: volume});
      }
      service.close();
    }
    for (entry in armSolids) entry.shape.close();
    std.fs.Files.writeText(directory + "/service-cad-audit.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        scope: "One solved robot pose; actual static service cable/support CAD. No flexible harness or motion clearance certification.",
        profile: chosen.profile,
        station: chosen.station,
        side: chosen.side,
        sourceReportSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(reportText)).toHex(),
        pairs: serviceChecks
      }),
      "  ")).unwrap();
    final cableLocal = Shape.importStep(DhGripperPreview.directory() + "/build/electrical-cable-local.step");
    final cableCheck = Part(cableLocal.cloneShape());
    if (!cableCheck.valid() || cableCheck.solidCount() != 1) throw "Cable CAD audit needs one valid solid";
    cableCheck.close();
    final cable = place(cableLocal, AssemblyFrames.compose(wrist, ts.worldPose(toolName.removePrefix("tool/"))));
    cableLocal.close();
    var linkPart:Null<Part> = null;
    for (entry in source.components()) {
      if (entry.id == armName.removePrefix("arm/")) linkPart = entry.component.geometry();
    }
    if (linkPart == null) throw "Reported arm part has no CAD geometry";
    final part:Part = linkPart;
    if (!part.valid() || part.solidCount() != 1) throw "Arm CAD audit needs one valid solid";
    final link = place(part.shape, AssemblyFrames.compose(placement, state.worldPose(armName.removePrefix("arm/"))));
    part.close();
    final exactDistance = cable.distance(link);
    final common = cable.common(link);
    final overlap = common.subshapeCount(CadKit.ShapeKind.Solid) > 0 ? common.volume() : 0;
    common.close();
    cable.exportStep(directory + "/audit-cable-world.step");
    link.exportStep(directory + "/audit-arm-link-world.step");
    cable.close();
    link.close();
    final conclusion = if (overlap > 1) "CAD confirms physical interference" else if (exactDistance < 0.01)
      "CAD confirms touch or very small interference; no cable clearance" else if (exactDistance < 5)
      "No solid overlap; CAD confirms less than 5 mm clearance" else "Conservative hull flag; actual CAD clears 5 mm";
    std.fs.Files.writeText(directory + "/collision-audit.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        calibration: calibrated,
        sourceReport: reportFile,
        sourceReportSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(reportText)).toHex(),
        profile: chosen.profile,
        station: chosen.station,
        side: chosen.side,
        tool: toolName,
        arm: armName,
        reportedMeshHullDistanceMm: reportedDistance,
        exactCadDistanceMm: exactDistance,
        exactCadOverlapMm3: overlap,
        conclusion: conclusion
      }),
      "  ")).unwrap();
    println('$conclusion: $toolName / $armName; CAD gap $exactDistance mm, overlap $overlap mm3; hull result $reportedDistance mm');
  }
}
