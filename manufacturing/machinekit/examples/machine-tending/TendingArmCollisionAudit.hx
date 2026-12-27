import TendingElectricRecords;
import cadkit.Shape;
import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import collisionkit.native.NativeCollisionWorld;
import machinekit.component.CollisionHullFacet;
import machinekit.robotics.CobotArm;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.Transform3;

/** Independent fine-mesh coverage and exact-solid audit at the previously flagged self-clearance. */
class TendingArmCollisionAudit {
  static function placed(shape:Shape, f:AssemblyFrame):Shape {
    var m = AssemblyFrames.toRotationMatrix(f);
    return new Location(new Plane(new Vector(f.x,
      f.y, f.z), new Vector(m[0], m[3], m[6]), new Vector(m[2], m[5], m[8]))).apply(shape);
  }
  static function adapterAudit(source:CobotArm):Void {
    var directory = DhGripperPreview.directory()
      + "/../machine-tending/build/electric-expert-access-setback-50-trays-case-infeedTray-1-2-b";
    var current = std.process.Environment.arguments().contains("--current-adapter");
    var sourceFile = !current && std.fs.Files.metadata(directory + "/report-before-extended-seeds.json").isOk()
      ? directory + "/report-before-extended-seeds.json" : directory + "/report.json";
    var bytes = std.fs.Files.read(sourceFile).unwrap(),
      report = TendingRecordReader.parse(bytes.toString(), "Access report");
    var solved:Null<TendingAccessRow> = null;
    for (row in TendingElectricReports.accessRows(report)) {
      if (solved == null
        && (row.ikStatus == "endpoint solved; conservative clearance flag"
        || row.ikStatus == "sampled route solved and clear")) {
        solved = row;
      }
    }
    if (solved == null) throw "No solved adapter posture";
    var q = solved.q;
    var model = new AssemblyModel("mm");
    source.addTo(model, "");
    var state = model.initialState("adapter-audit");
    for (j in 0...6) state.setJoint("j" + (j + 1), q[j]);
    var placement = report.frame("armPlacement"),
      wrist = AssemblyFrames.compose(placement, state.worldPose("toolFlange"));
    var tool = materia.project.SceneArtifact.decode(std.fs.Files.read(DhGripperPreview.directory()
      + "/build/expert/dual-expert-tool.mtrg").unwrap());
    var toolDef = tool.assemblyDefinition;
    if (toolDef == null) throw "Missing tool assembly definition";
    var ts = new AssemblyState(toolDef, tool.assemblyState);
    var raw = Shape.importStep(DhGripperPreview.directory() + "/build/dual/adapter.step");
    var adapter = placed(raw, AssemblyFrames.compose(wrist, ts.worldPose("adapter")));
    raw.close();
    var checks:Array<{arm:String, exactGapMm:Float, overlapMm3:Float}> = [];
    for (entry in source.components()) {
      if (entry.id == "joint4" || entry.id == "link4") {
        var part = entry.component.geometry(),
          shape = placed(part.shape,
            AssemblyFrames.compose(placement, state.worldPose(entry.id)));
        part.close();
        var gap = adapter.distance(shape), overlap = 0.0;
        if (gap < 0.001) {
          var common = adapter.common(shape);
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
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        sourceReportSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(bytes.toString())).toHex(),
        checks: checks
      }),
      "  ")).unwrap();
  }
  static function tableAudit(source:CobotArm):Void {
    var directory = DhGripperPreview.directory() + "/../machine-tending/build/electric-expert-vise-setback-50";
    var witnessFile = directory + "/table-collision-witness.json";
    var bytes = std.fs.Files.read(witnessFile).unwrap(),
      report = TendingRecordReader.parse(bytes.toString(), "Table collision witness");
    var layout = TendingReachLayout.decode(TendingReachCertificate.JSON).result;
    var tables = new TendingCellTable(layout.tableWidth, layout.tableDepth, layout.tableTop, layout.tableOffset);
    var armComponent = [for (e in source.components()) if (e.id == "link2") e.component][0];
    var armPart = armComponent.geometry();
    var top = [for (e in tables.components()) if (e.id == "right-table/worktop/top") e.component][0].geometry();
    var checks:Array<{
      station:String,
      side:String,
      failedEdge:Null<Int>,
      proxyGapMm:Float,
      exactGapMm:Float,
      overlapMm3:Float,
      armPose:TendingFrameRecord,
      tablePose:TendingFrameRecord
    }> = [],
      rows = report.records("checks");
    if (rows.length != 2) throw "Table regression needs both captured flagged poses";
    for (row in rows) {
      var station = row.text("station"), armPose = row.frame("armPose"), tablePose = row.frame("tablePose");
      var a = placed(armPart.shape, armPose), b = placed(top.shape, tablePose);
      var gap = a.distance(b), overlap = 0.0;
      var world = new NativeCollisionWorld(), armBody = world.addBody(0), tableBody = world.addBody(1);
      world.setBodyPose(armBody,
        new Transform3(armPose.x, armPose.y, armPose.z, armPose.qx, armPose.qy, armPose.qz, armPose.qw));
      world.setBodyPose(tableBody,
        new Transform3(tablePose.x, tablePose.y, tablePose.z, tablePose.qx, tablePose.qy, tablePose.qz,
        tablePose.qw));
      var facet = CollisionHullFacet.of(armComponent);
      if (facet == null) throw "Missing collision hull facet for arm link2";
      for (hull in facet.hulls) world.add(armBody, Transform3.identity(), Convex(hull));
      var mesh = top.shape.tessellate(0.01);
      world.add(tableBody,
        Transform3.identity(),
        Convex(spatialkit.ConvexHullVertices.enclosingFromMesh(mesh.vertices, mesh.vertexCount, 0.001,
        0.001).vertices));
      var proxy = Math.POSITIVE_INFINITY;
      for (distance in world.distances(1000)) proxy = Math.min(proxy, distance.distance);
      world.dispose();
      if (proxy > gap + 0.01) throw "Arm/table proxy understates exact geometry";
      if (proxy < 5) throw "Aligned arm hull regressed to a table clearance flag";
      if (gap < 0.001) {
        var common = a.common(b);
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
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        witnessFile: witnessFile,
        witnessSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(bytes.toString())).toHex(),
        scope: "Exact CAD at failed continuous-edge endpoint; not a swept-edge certificate",
        checks: checks
      }),
      "  ")).unwrap();
  }
  public static function main():Void {
    var directory = DhGripperPreview.directory() + "/../machine-tending/build/electric-expert-vise";
    var report = TendingRecordReader.parse(std.fs.Files.readText(directory + "/report.json").unwrap(), "Access report");
    var prior =
      TendingRecordReader.parse(std.fs.Files.readText(directory + "/planner-before-arm-refinement.json").unwrap(),
      "Planner report");
    var source = new CobotArm(Reach1300), model = new AssemblyModel("mm");
    source.addTo(model, "");
    var state = model.initialState("refined-arm-audit"), placement = report.frame("armPlacement");
    if (std.process.Environment.arguments().contains("--adapter-only")) {
      adapterAudit(source);
      return;
    }
    var locals:Map<String, Shape> = [],
      hulls:Map<String, Array<Array<Float>>> = [],
      coverage:Array<{
        part:String,
        pieces:Int,
        vertices:Int,
        coveredTriangles:Int,
        deflectionMm:Float
      }> = [];
    var directions:Array<Array<Float>> = [];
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
        var part = entry.component.geometry(), shape = part.shape.cloneShape();
        part.close();
        locals.set(entry.id, shape);
        var facet = CollisionHullFacet.of(entry.component), mesh = shape.tessellate(0.01);
        if (entry.id != "link5"
          && (facet == null || facet.hulls.length < 2)) {
          throw "Long arm needs routed collision pieces";
        }
        var pieces = facet?.hulls ?? [spatialkit.ConvexHullVertices.enclosingFromMesh(mesh.vertices,
          mesh.vertexCount,
          0.001,
          0.05).vertices];
        hulls.set(entry.id, pieces);
        if (entry.id != "link5") {
          var link = cast(entry.component, machinekit.robotics.CobotArmLink);
          var axes = directions.slice(0, 26);
          for (d in axes) {
            var v = AssemblyFrames.transformVector(link.serviceFrame, d[0], d[1], d[2]);
            directions.push([v.x, v.y, v.z]);
          }
        }
        var supports:Array<Array<Float>> = [];
        for (hull in pieces) {
          var planes:Array<Float> = [];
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
        var membership:Array<Int> = [];
        for (i in 0...mesh.vertexCount) {
          var x = mesh.vertices.getDouble(i * 24),
            y = mesh.vertices.getDouble(i * 24 + 8),
            z = mesh.vertices.getDouble(i * 24 + 16),
            mask = 0;
          for (h in 0...supports.length) {
            var inside = true;
            for (j in 0...directions.length) {
              var d = directions[j];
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
          var a = mesh.indices.getInt32(i * 12),
            b = mesh.indices.getInt32(i * 12 + 4),
            c = mesh.indices.getInt32(i * 12 + 8);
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
    var checks:Array<{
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
        var station = row.text("station"), values = row.samples("routeQ")[row.integer("failedApproachEdge") + 1];
        for (j in 0...6) state.setJoint("j" + (j + 1), values[j]);
        var world = new NativeCollisionWorld(), a = world.addBody(0), b = world.addBody(1);
        var first = AssemblyFrames.compose(placement, state.worldPose("link3")),
          second = AssemblyFrames.compose(placement,
            state.worldPose("link5"));
        for (pair in [{id: "link3", body: a, pose: first}, {id: "link5", body: b, pose: second}]) {
          world.setBodyPose(pair.body,
            new Transform3(pair.pose.x,
            pair.pose.y,
            pair.pose.z,
            pair.pose.qx,
            pair.pose.qy,
            pair.pose.qz,
            pair.pose.qw));
          var idHulls = hulls.get(pair.id);
          if (idHulls == null) throw 'Missing collision hulls for ${pair.id}';
          for (hull in idHulls) world.add(pair.body, Transform3.identity(), Convex(hull));
        }
        var gap = Math.POSITIVE_INFINITY;
        for (distance in world.distances(1000)) gap = Math.min(gap, distance.distance);
        var link3 = locals.get("link3"), link5 = locals.get("link5");
        if (link3 == null || link5 == null) throw "Missing link3/link5 local shapes";
        var x = placed(link3, first),
          y = placed(link5, second),
          exact = x.distance(y),
          overlap = 0.0;
        if (exact < 0.001) {
          var shared = x.common(y);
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
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({coverage: coverage, checks: checks}),
      "  ")).unwrap();
  }
}
