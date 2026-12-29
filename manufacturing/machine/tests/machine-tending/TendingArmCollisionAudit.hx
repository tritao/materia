import TendingElectricRecords;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.collision.native.NativeCollisionWorld;
import materia.machine.component.CollisionHullFacet;
import materia.machine.robotics.CobotArm;
import materia.spatial.Transform3;

/** Independent fine-mesh coverage and exact-solid audit at the previously flagged self-clearance. */
class TendingArmCollisionAudit {
  static function placed(shape:Shape, f:AssemblyFrame):Shape {
    final m = AssemblyFrames.toRotationMatrix(f);
    return Location(Plane(Vector(f.x,
      f.y, f.z), Vector(m[0], m[3], m[6]), Vector(m[2], m[5], m[8]))).apply(shape);
  }
  static function adapterAudit(source:CobotArm):Void {
    final directory = DhGripperPreview.directory()
      + "/../machine-tending/build/electric-expert-access-setback-50-trays-case-infeedTray-1-2-b";
    final current = std.process.Environment.arguments().contains("--current-adapter");
    final sourceFile = !current && std.fs.Files.metadata(directory + "/report-before-extended-seeds.json").isOk()
      ? directory + "/report-before-extended-seeds.json" : directory + "/report.json";
    final bytes = std.fs.Files.read(sourceFile).unwrap();
    final report = TendingRecordReader.parse(bytes.toString(), "Access report");
    var solved:Null<TendingAccessRow> = null;
    for (row in TendingElectricReports.accessRows(report)) {
      if (solved == null
        && (row.ikStatus == "endpoint solved; conservative clearance flag"
        || row.ikStatus == "sampled route solved and clear")) {
        solved = row;
      }
    }
    if (solved == null) throw "No solved adapter posture";
    final q = solved.q;
    final model = AssemblyModel("mm");
    source.addTo(model, "");
    final state = model.initialState("adapter-audit");
    for (j in 0...6) state.setJoint("j" + (j + 1), q[j]);
    final placement = report.frame("armPlacement");
    final wrist = AssemblyFrames.compose(placement, state.worldPose("toolFlange"));
    final tool = materia.project.SceneArtifact.decode(std.fs.Files.read(DhGripperPreview.directory()
      + "/build/expert/dual-expert-tool.mtrg").unwrap());
    final toolDef = tool.assemblyDefinition;
    if (toolDef == null) throw "Missing tool assembly definition";
    final ts = AssemblyState(toolDef, tool.assemblyState);
    final raw = Shape.importStep(DhGripperPreview.directory() + "/build/dual/adapter.step");
    final adapter = placed(raw, AssemblyFrames.compose(wrist, ts.worldPose("adapter")));
    raw.close();
    final checks:Array<{arm:String, exactGapMm:Float, overlapMm3:Float}> = [];
    for (entry in source.components()) {
      if (entry.id == "joint4" || entry.id == "link4") {
        final part = entry.component.geometry();
        final shape = placed(part.shape,
          AssemblyFrames.compose(placement, state.worldPose(entry.id)));
        part.close();
        final gap = adapter.distance(shape);
        var overlap = 0.0;
        if (gap < 0.001) {
          final common = adapter.common(shape);
          if (common.subshapeCount(CadKit.ShapeKind.Solid) > 0) overlap = common.volume();
          common.close();
        }
        if (current && (gap < 5 || overlap > 0)) throw "Solved adapter posture violates exact CAD clearance";
        checks.push({arm: entry.id, exactGapMm: gap, overlapMm3: overlap});
        shape.close();
        println('adapter/${entry.id}: exact $gap mm; overlap $overlap mm3');
        _ = std.io.Stdio.stdout().flush();
      }
    }
    adapter.close();
    std.fs.Files.writeText(directory + (current ? "/adapter-current-cad-audit.json" : "/adapter-collision-audit.json"),
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        sourceReportSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(bytes.toString())).toHex(),
        checks: checks
      }),
      "  ")).unwrap();
  }
  static function tableAudit(source:CobotArm):Void {
    final directory = DhGripperPreview.directory() + "/../machine-tending/build/electric-expert-vise-setback-50";
    final witnessFile = directory + "/table-collision-witness.json";
    final bytes = std.fs.Files.read(witnessFile).unwrap();
    final report = TendingRecordReader.parse(bytes.toString(), "Table collision witness");
    final layout = TendingReachLayout.decode(TendingReachCertificate.JSON).result;
    final tables = TendingCellTable(layout.tableWidth, layout.tableDepth, layout.tableTop, layout.tableOffset);
    final armComponent = [for (e in source.components()) if (e.id == "link2") e.component][0];
    final armPart = armComponent.geometry();
    final top = [for (e in tables.components()) if (e.id == "right-table/worktop/top") e.component][0].geometry();
    final checks:Array<{
      station:String,
      side:String,
      failedEdge:Null<Int>,
      proxyGapMm:Float,
      exactGapMm:Float,
      overlapMm3:Float,
      armPose:TendingFrameRecord,
      tablePose:TendingFrameRecord
    }> = [];
    final rows = report.records("checks");
    if (rows.length != 2) throw "Table regression needs both captured flagged poses";
    for (row in rows) {
      final station = row.text("station");
      final armPose = row.frame("armPose");
      final tablePose = row.frame("tablePose");
      final a = placed(armPart.shape, armPose);
      final b = placed(top.shape, tablePose);
      final gap = a.distance(b);
      var overlap = 0.0;
      final world = NativeCollisionWorld();
      final armBody = world.addBody(0);
      final tableBody = world.addBody(1);
      world.setBodyPose(armBody,
        Transform3(armPose.x, armPose.y, armPose.z, armPose.qx, armPose.qy, armPose.qz, armPose.qw));
      world.setBodyPose(tableBody,
        Transform3(tablePose.x, tablePose.y, tablePose.z, tablePose.qx, tablePose.qy, tablePose.qz,
        tablePose.qw));
      final facet = CollisionHullFacet.of(armComponent);
      if (facet == null) throw "Missing collision hull facet for arm link2";
      for (hull in facet.hulls) world.add(armBody, Transform3.identity(), Convex(hull));
      final mesh = top.shape.tessellate(0.01);
      world.add(tableBody,
        Transform3.identity(),
        Convex(materia.spatial.ConvexHullVertices.enclosingFromMesh(mesh.vertices, mesh.vertexCount, 0.001,
        0.001).vertices));
      var proxy = Math.POSITIVE_INFINITY;
      for (distance in world.distances(1000)) proxy = Math.min(proxy, distance.distance);
      world.dispose();
      if (proxy > gap + 0.01) throw "Arm/table proxy understates exact geometry";
      if (proxy < 5) throw "Aligned arm hull regressed to a table clearance flag";
      if (gap < 0.001) {
        final common = a.common(b);
        if (common.subshapeCount(CadKit.ShapeKind.Solid) > 0) overlap = common.volume();
        common.close();
      }
      checks.push({
        station: station,
        side: "a",
        failedEdge: row.optionalInteger("failedEdge"),
        proxyGapMm: proxy,
        exactGapMm: gap,
        overlapMm3: overlap,
        armPose: AssemblyFrames.record(armPose),
        tablePose: AssemblyFrames.record(tablePose)
      });
      println('$station: exact link2/table gap $gap mm; overlap $overlap mm3');
      _ = std.io.Stdio.stdout().flush();
      a.close();
      b.close();
    }
    armPart.close();
    top.close();
    std.fs.Files.writeText(directory + "/table-collision-audit.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        witnessFile: witnessFile,
        witnessSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(bytes.toString())).toHex(),
        scope: "Exact CAD at failed continuous-edge endpoint; not a swept-edge certificate",
        checks: checks
      }),
      "  ")).unwrap();
  }
  public static function main():Void {
    final directory = DhGripperPreview.directory() + "/../machine-tending/build/electric-expert-vise";
    final report = TendingRecordReader.parse(std.fs.Files.readText(directory + "/report.json").unwrap(),
      "Access report");
    final prior =
      TendingRecordReader.parse(std.fs.Files.readText(directory + "/planner-before-arm-refinement.json").unwrap(),
      "Planner report");
    final source = CobotArm(Reach1300);
    final model = AssemblyModel("mm");
    source.addTo(model, "");
    final state = model.initialState("refined-arm-audit");
    final placement = report.frame("armPlacement");
    if (std.process.Environment.arguments().contains("--adapter-only")) {
      adapterAudit(source);
      return;
    }
    final locals:Map<String, Shape> = [];
    final hulls:Map<String, Array<Array<Float>>> = [];
    final coverage:Array<{
      part:String,
      pieces:Int,
      vertices:Int,
      coveredTriangles:Int,
      deflectionMm:Float
    }> = [];
    final directions:Array<Array<Float>> = [];
    for (x in [-1.0, 0.0,
      1.0]) {
      for (y in [-1.0, 0.0, 1.0]) {
        for (z in [-1.0, 0.0, 1.0]) {
          if (x != 0 || y != 0 || z != 0) {
            directions.push([
              x,
              y,
              z
            ]);
          }
        }
      }
    }
    for (entry in source.components()) {
      if (entry.id == "link2" || entry.id == "link3" || entry.id == "link5") {
        final part = entry.component.geometry();
        final shape = part.shape.cloneShape();
        part.close();
        locals.set(entry.id, shape);
        final facet = CollisionHullFacet.of(entry.component);
        final mesh = shape.tessellate(0.01);
        if (entry.id != "link5"
          && (facet == null || facet.hulls.length < 2)) {
          throw "Long arm needs routed collision pieces";
        }
        final pieces = facet?.hulls ?? [materia.spatial.ConvexHullVertices.enclosingFromMesh(mesh.vertices,
          mesh.vertexCount,
          0.001,
          0.05).vertices];
        hulls.set(entry.id, pieces);
        if (entry.id != "link5") {
          final link = cast(entry.component, materia.machine.robotics.CobotArmLink);
          final axes = directions.slice(0, 26);
          for (d in axes) {
            final v = AssemblyFrames.transformVector(link.serviceFrame, d[0], d[1], d[2]);
            directions.push([v.x, v.y, v.z]);
          }
        }
        final supports:Array<Array<Float>> = [];
        for (hull in pieces) {
          final planes:Array<Float> = [];
          for (d in directions) {
            var most = Math.NEGATIVE_INFINITY;
            for (i in 0...(hull.length / 3).toInt()) {
              most = Math.max(most,
                d[0] * hull[i * 3] + d[1] * hull[i * 3 + 1] + d[2] * hull[i * 3 + 2]);
            }
            planes.push(most);
          }
          supports.push(planes);
        }
        final membership:Array<Int> = [];
        for (i in 0...mesh.vertexCount) {
          final x = mesh.vertices.getDouble(i * 24);
          final y = mesh.vertices.getDouble(i * 24 + 8);
          final z = mesh.vertices.getDouble(i * 24 + 16);
          var mask = 0;
          for (h in 0...supports.length) {
            var inside = true;
            for (j in 0...directions.length) {
              final d = directions[j];
              if (x * d[0] + y * d[1] + z * d[2] > supports[h][j] + 0.000001) {
                inside = false;
                break;
              }
            }
            if (inside) mask |= 1 << h;
          }
          if (mask == 0) throw 'Collision proxy misses fine CAD vertex $i of ${entry.id}';
          membership.push(mask);
        }
        var common = 0;
        for (i in 0...(mesh.indexCount / 3).toInt()) {
          final a = mesh.indices.getInt32(i * 12);
          final b = mesh.indices.getInt32(i * 12 + 4);
          final c = mesh.indices.getInt32(i * 12 + 8);
          if ((membership[a] & membership[b] & membership[c]) != 0) common++;
        }
        if (common
          != (mesh.indexCount / 3).toInt()) {
          throw 'Collision pieces do not cover every fine CAD triangle of ${entry.id}';
        }
        coverage.push({
          part: entry.id,
          pieces: pieces.length,
          vertices: mesh.vertexCount,
          coveredTriangles: common,
          deflectionMm: 0.01
        });
        println('${entry.id}: ${pieces.length} pieces cover $common fine CAD triangles');
        _ = std.io.Stdio.stdout().flush();
      }
    }
    final checks:Array<{
      station:String,
      side:String,
      q:Array<Float>,
      oldProxyGapMm:Float,
      refinedProxyGapMm:Float,
      exactGapMm:Float,
      overlapMm3:Float
    }> = [];
    for (row in prior.records("results")) {
      if (row.text("side") == "b") {
        final station = row.text("station");
        final values = row.samples("routeQ")[row.integer("failedApproachEdge") + 1];
        for (j in 0...6) state.setJoint("j" + (j + 1), values[j]);
        final world = NativeCollisionWorld();
        final a = world.addBody(0);
        final b = world.addBody(1);
        final first = AssemblyFrames.compose(placement, state.worldPose("link3"));
        final second = AssemblyFrames.compose(placement,
          state.worldPose("link5"));
        for (pair in [{id: "link3", body: a, pose: first}, {id: "link5", body: b, pose: second}]) {
          world.setBodyPose(pair.body,
            Transform3(pair.pose.x,
            pair.pose.y,
            pair.pose.z,
            pair.pose.qx,
            pair.pose.qy,
            pair.pose.qz,
            pair.pose.qw));
          final idHulls = hulls.get(pair.id);
          if (idHulls == null) throw 'Missing collision hulls for ${pair.id}';
          for (hull in idHulls) world.add(pair.body, Transform3.identity(), Convex(hull));
        }
        var gap = Math.POSITIVE_INFINITY;
        for (distance in world.distances(1000)) gap = Math.min(gap, distance.distance);
        final link3 = locals.get("link3");
        final link5 = locals.get("link5");
        if (link3 == null || link5 == null) throw "Missing link3/link5 local shapes";
        final x = placed(link3, first);
        final y = placed(link5, second);
        final exact = x.distance(y);
        var overlap = 0.0;
        if (exact < 0.001) {
          final shared = x.common(y);
          if (shared.subshapeCount(CadKit.ShapeKind.Solid) > 0) overlap = shared.volume();
          shared.close();
        }
        x.close();
        y.close();
        world.dispose();
        if (gap > exact + 0.001) throw "Refined proxy is not conservative at flagged arm pose";
        checks.push({
          station: station,
          side: "b",
          q: values,
          oldProxyGapMm: 4.98353484484348,
          refinedProxyGapMm: gap,
          exactGapMm: exact,
          overlapMm3: overlap
        });
        println('$station: refined $gap mm, exact $exact mm, overlap $overlap mm3');
        _ = std.io.Stdio.stdout().flush();
      }
    }
    tableAudit(source);
    for (shape in locals) shape.close();
    std.fs.Files.writeText(directory + "/arm-collision-audit.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({coverage: coverage, checks: checks}),
      "  ")).unwrap();
  }
}
