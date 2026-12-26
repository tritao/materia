package app;

import cadkit.Mesh;
import cadkit.Shape;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.PlacementFrames;
import componentkit.Blueprint.BlueprintPose;
import machinekit.assembly.BlueprintBom;
import nativekit.sim.MotionType;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import simkit.assembly.AssemblyArticulationCompiler;
import simkit.assembly.AssemblyPoseMath;
import simkit.assembly.AssemblySimModel;
import simkit.assembly.AssemblySimModel.AssemblyBodySpec;
import simkit.assembly.AssemblySimModel.AssemblyJointKind;
import simkit.assembly.AssemblySimModel.AssemblyJointSpec;
import simkit.assembly.AssemblySimModel.AssemblyProxyBox;
import spatialkit.Transform3;
import std.bytes.Bytes;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.text.StringBuilder;
import std.units.Length;

/** Supported production export targets for ADR-006 `.assembly.hxon` documents. */
enum BlueprintExportKind {
  Step;
  Stl;
  BomJson;
  BomCsv;
  Mjcf;
  Bundle;
}

/** Structured result metadata returned by a single production export operation. */
typedef BlueprintExportSummary = {
  final format:String;
  final outputPath:String;
  final assemblyName:String;
  final occurrenceCount:Int;
  final byteSize:Int;
  final triangleCount:Int;
  final bomLineCount:Int;
  final bodyCount:Int;
  final jointCount:Int;
}

/** Structured result metadata returned by `BlueprintAssemblyExporter.exportBundle`. */
typedef BlueprintBundleExportSummary = {
  final outputDir:String;
  final slug:String;
  final assemblyName:String;
  final step:BlueprintExportSummary;
  final stl:BlueprintExportSummary;
  final bomJson:BlueprintExportSummary;
  final bomCsv:BlueprintExportSummary;
  final mjcf:BlueprintExportSummary;
}

/**
 * Production exporter for ADR-006 `.assembly.hxon` documents driven by `BlueprintAssemblySession`.
 *
 * Exports world-space OCCT B-Rep compounds (`STEP`), binary triangle meshes (`STL`), deterministic
 * schema-v1 Bills of Materials (`BOM JSON` + RFC-4180 `BOM CSV`), and MuJoCo `MJCF` simulation
 * models compiled through Layer 3 `simkit-assembly` with real OCCT-measured collision bounds and
 * resolved port frames. Guarantees zero native OCCT shape/mesh/operation handle leaks.
 */
class BlueprintAssemblyExporter {
  static inline final DEFAULT_STL_LINEAR_DEFLECTION_MM:Float = 0.1;
  static inline final DEFAULT_STL_ANGULAR_DEFLECTION_RAD:Float = 0.5;
  static inline final DEFAULT_DENSITY_KG_M3:Float = 2700.0;
  static inline final MIN_PROXY_THICKNESS_MM:Float = 1.0;
  static inline final DEFAULT_SOURCE_COMMIT:String = "workspace";
  static inline final DEFAULT_GENERATED_AT:String = "1970-01-01T00:00:00Z";

  /** Filesystem-safe lowercase slug derived from the open assembly name (or filename). */
  public static function slugFor(session:BlueprintAssemblySession):String {
    final raw = session.assembly?.name ?? "";
    final out = new StringBuilder();
    var lastDash = true;
    var index = raw.startIndex();
    final end = raw.endIndex();
    while (index.isBefore(end)) {
      final cp = raw.codePointAt(index);
      index = raw.indexAfter(index);
      final isUpper = cp >= 65 && cp <= 90;
      final isLower = cp >= 97 && cp <= 122;
      final isDigit = cp >= 48 && cp <= 57;
      if (isUpper) {
        out.appendChar(cp + 32);
        lastDash = false;
      } else if (isLower || isDigit) {
        out.appendChar(cp);
        lastDash = false;
      } else if (!lastDash) {
        out.appendChar(45);
        lastDash = true;
      }
    }
    var slug = out.toString();
    while (slug.endsWith("-")) slug = slug.removeSuffix("-");
    return slug == "" ? "blueprint-assembly" : slug;
  }

  /** Suggested export filename (`<slug><suffix>`) for file dialogs. */
  public static function suggestedFileName(session:BlueprintAssemblySession, suffix:String):String {
    return slugFor(session) + suffix;
  }

  /** Default sibling export directory (`<assemblyDir>/exports`) when the assembly has an on-disk path. */
  public static function defaultExportDir(session:BlueprintAssemblySession):Null<String> {
    final filePath = session.path;
    if (filePath == null || filePath.trim() == "") return null;
    final parent = Path.of(filePath).parent();
    return parent == null ? null : parent.join("exports").toString();
  }

  /**
   * Export the open assembly as an exact world-space OCCT B-Rep compound STEP file (`ISO-10303-21`).
   * Cancels any transient Manifold fast preview first so exact OCCT geometry is exported with 0 handle leaks.
   */
  public static function exportStep(session:BlueprintAssemblySession,
      outputPath:String):Result<BlueprintExportSummary, String> {
    final assembly = try prepareForExactExport(session, outputPath);
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to export');
    }
    _ = try ensureParentDirectory(outputPath);

    final placedShapes:Array<Shape> = [];
    var compound:Null<Shape> = null;
    defer {
      if (compound != null) compound.close();
      for (shape in placedShapes) shape.close();
    }

    try {
      for (occ in assembly.resolved) {
        final compiled = session.compiled(occ.id);
        if (compiled == null) {
          return Err('Occurrence #${occ.id} ("${occ.componentId}") has no compiled OCCT shape');
        }
        final frame = BlueprintCompiler.poseToFrame(occ.pose);
        final placed = PlacementFrames.fromAssemblyFrame(frame).location.apply(compiled.part.shape);
        placedShapes.push(placed);
      }
      compound = Shape.compound(placedShapes);
      if (compound.tryExportStep(outputPath) is Err(error)) {
        return Err('STEP export to "$outputPath" failed: ${error.toString()}');
      }
    } catch (error:Exception) {
      return Err('STEP export to "$outputPath" failed: ${error.message}');
    }

    final byteSize = fileSizeBytes(outputPath);
    if (byteSize <= 0) return Err('STEP export wrote an empty file at "$outputPath"');
    return Ok({
      format: "step",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: byteSize,
      triangleCount: 0,
      bomLineCount: 0,
      bodyCount: 0,
      jointCount: 0
    });
  }

  /**
   * Export the open assembly as a world-space binary STL triangle mesh (`84 + 50 * triangles` bytes).
   * Tessellates each occurrence's exact OCCT solid and transforms vertices into world coordinates with 0 leaks.
   */
  public static function exportStl(session:BlueprintAssemblySession, outputPath:String,
      ?linearDeflection:Float):Result<BlueprintExportSummary, String> {
    final assembly = try prepareForExactExport(session, outputPath);
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to export');
    }
    final deflection = linearDeflection ?? DEFAULT_STL_LINEAR_DEFLECTION_MM;
    if (!Math.isFinite(deflection) || deflection <= 0.0) {
      return Err('STL linear deflection must be finite and positive (got $deflection)');
    }
    _ = try ensureParentDirectory(outputPath);

    final meshes:Array<{occ:ResolvedOccurrence, mesh:Mesh}> = [];
    var totalTriangles = 0;
    try {
      for (occ in assembly.resolved) {
        final compiled = session.compiled(occ.id);
        if (compiled == null) {
          return Err('Occurrence #${occ.id} ("${occ.componentId}") has no compiled OCCT shape');
        }
        final mesh = compiled.part.shape.tessellate(deflection, DEFAULT_STL_ANGULAR_DEFLECTION_RAD);
        if (mesh.vertexCount <= 0 || mesh.vertices.length != mesh.vertexCount * 24 || mesh.indexCount < 3
          || mesh.indexCount % 3 != 0) {
          return Err('Occurrence #${occ.id} produced an invalid tessellation');
        }
        totalTriangles += (mesh.indexCount / 3).toInt();
        meshes.push({occ: occ, mesh: mesh});
      }
    } catch (error:Exception) {
      return Err('STL tessellation failed: ${error.message}');
    }

    if (totalTriangles <= 0) {
      return Err('Assembly "${assembly.name}" produced 0 STL triangles');
    }

    final totalBytes = 84 + totalTriangles * 50;
    final out = Bytes.alloc(totalBytes);
    // Header must never start with "solid" so downstream binary STL readers never mistake it for ASCII STL.
    final headerText = 'Materia Binary STL: ${assembly.name}';
    final headerBytes = Bytes.ofString(headerText);
    final headerLen = headerBytes.length < 80 ? headerBytes.length : 80;
    for (i in 0...headerLen) out.set(i, headerBytes.get(i));
    out.setInt32(80, totalTriangles);

    var cursor = 84;
    for (entry in meshes) {
      final pose = entry.occ.pose;
      final mesh = entry.mesh;
      final verts = mesh.vertices;
      final indices = mesh.indices;
      final triCount = (mesh.indexCount / 3).toInt();
      for (t in 0...triCount) {
        final idxOff = t * 12;
        final i0 = indices.getInt32(idxOff);
        final i1 = indices.getInt32(idxOff + 4);
        final i2 = indices.getInt32(idxOff + 8);
        if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= mesh.vertexCount || i1 >= mesh.vertexCount
          || i2 >= mesh.vertexCount) {
          return Err('STL mesh index out of range on occurrence #${entry.occ.id}');
        }

        final o0 = i0 * 24;
        final l0x = verts.getDouble(o0), l0y = verts.getDouble(o0 + 8), l0z = verts.getDouble(o0 + 16);
        final v0x = pose.ox + pose.xx * l0x + pose.yx * l0y + pose.zx * l0z;
        final v0y = pose.oy + pose.xy * l0x + pose.yy * l0y + pose.zy * l0z;
        final v0z = pose.oz + pose.xz * l0x + pose.yz * l0y + pose.zz * l0z;

        final o1 = i1 * 24;
        final l1x = verts.getDouble(o1), l1y = verts.getDouble(o1 + 8), l1z = verts.getDouble(o1 + 16);
        final v1x = pose.ox + pose.xx * l1x + pose.yx * l1y + pose.zx * l1z;
        final v1y = pose.oy + pose.xy * l1x + pose.yy * l1y + pose.zy * l1z;
        final v1z = pose.oz + pose.xz * l1x + pose.yz * l1y + pose.zz * l1z;

        final o2 = i2 * 24;
        final l2x = verts.getDouble(o2), l2y = verts.getDouble(o2 + 8), l2z = verts.getDouble(o2 + 16);
        final v2x = pose.ox + pose.xx * l2x + pose.yx * l2y + pose.zx * l2z;
        final v2y = pose.oy + pose.xy * l2x + pose.yy * l2y + pose.zy * l2z;
        final v2z = pose.oz + pose.xz * l2x + pose.yz * l2y + pose.zz * l2z;

        final e1x = v1x - v0x, e1y = v1y - v0y, e1z = v1z - v0z;
        final e2x = v2x - v0x, e2y = v2y - v0y, e2z = v2z - v0z;
        var nx = e1y * e2z - e1z * e2y;
        var ny = e1z * e2x - e1x * e2z;
        var nz = e1x * e2y - e1y * e2x;
        final nLen = Math.sqrt(nx * nx + ny * ny + nz * nz);
        if (Math.isFinite(nLen) && nLen > 1e-12) {
          nx /= nLen;
          ny /= nLen;
          nz /= nLen;
        } else {
          nx = 0.0;
          ny = 0.0;
          nz = 0.0;
        }

        out.setFloat(cursor, nx);
        out.setFloat(cursor + 4, ny);
        out.setFloat(cursor + 8, nz);
        out.setFloat(cursor + 12, v0x);
        out.setFloat(cursor + 16, v0y);
        out.setFloat(cursor + 20, v0z);
        out.setFloat(cursor + 24, v1x);
        out.setFloat(cursor + 28, v1y);
        out.setFloat(cursor + 32, v1z);
        out.setFloat(cursor + 36, v2x);
        out.setFloat(cursor + 40, v2y);
        out.setFloat(cursor + 44, v2z);
        // Attribute byte count (uint16 = 0) already zeroed by Bytes.alloc.
        cursor += 50;
      }
    }

    if (Files.write(outputPath, out) is Err(error)) {
      return Err('Could not write STL "$outputPath": ${error.describe()}');
    }

    return Ok({
      format: "stl",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: out.length,
      triangleCount: totalTriangles,
      bomLineCount: 0,
      bodyCount: 0,
      jointCount: 0
    });
  }

  /**
   * Export deterministic schema-v1 `BomDocument` JSON (`schema: "machinekit.bom"`, `version: 1`)
   * using `machinekit.assembly.BlueprintBom.fromEvaluated`.
   */
  public static function exportBomJson(session:BlueprintAssemblySession, outputPath:String,
      sourceCommit:String = DEFAULT_SOURCE_COMMIT,
      generatedAt:String = DEFAULT_GENERATED_AT):Result<BlueprintExportSummary, String> {
    final assembly = try prepareForExactExport(session, outputPath);
    _ = try ensureParentDirectory(outputPath);

    var jsonText:String;
    var lineCount = 0;
    try {
      final doc = BlueprintBom.fromEvaluated(slugFor(session), assembly, sourceCommit, generatedAt);
      lineCount = doc.procurement.length;
      jsonText = Json.print(DocumentCodec.toJsonValue(doc), "  ") + "\n";
    } catch (error:Exception) {
      return Err('BOM JSON export failed: ${error.message}');
    }

    if (Files.writeText(outputPath, jsonText) is Err(error)) {
      return Err('Could not write BOM JSON "$outputPath": ${error.describe()}');
    }

    return Ok({
      format: "bom-json",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: jsonText.byteLength(),
      triangleCount: 0,
      bomLineCount: lineCount,
      bodyCount: 0,
      jointCount: 0
    });
  }

  /**
   * Export clean RFC-4180 BOM CSV with columns:
   * `sku,description,quantity,unit,component,version,occurrences,category,manufacturer`.
   */
  public static function exportBomCsv(session:BlueprintAssemblySession,
      outputPath:String):Result<BlueprintExportSummary, String> {
    final assembly = try prepareForExactExport(session, outputPath);
    _ = try ensureParentDirectory(outputPath);

    final lines = assembly.billOfMaterials();
    final out = new StringBuilder();
    out.append("sku,description,quantity,unit,component,version,occurrences,category,manufacturer\n");
    for (line in lines) {
      var componentId = "";
      var componentVersion = "";
      for (src in line.sources) {
        final occ = assembly.occurrence(src);
        if (occ != null) {
          componentId = occ.componentId;
          componentVersion = occ.version;
          break;
        }
      }
      final row = [
        csvCell(line.partNumber),
        csvCell(line.description),
        csvCell(formatQuantity(line.quantity)),
        csvCell(line.unit),
        csvCell(componentId),
        csvCell(componentVersion),
        csvCell(line.sources.join(";")),
        csvCell(line.category),
        csvCell(line.manufacturer ?? "")
      ];
      out.append(row.join(","));
      out.append("\n");
    }

    final csvText = out.toString();
    if (Files.writeText(outputPath, csvText) is Err(error)) {
      return Err('Could not write BOM CSV "$outputPath": ${error.describe()}');
    }

    return Ok({
      format: "bom-csv",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: csvText.byteLength(),
      triangleCount: 0,
      bomLineCount: lines.length,
      bodyCount: 0,
      jointCount: 0
    });
  }

  /**
   * Compile the open session into a Layer 3 `simkit.assembly.AssemblySimModel` using the exact same
   * OCCT-measured `compiledBoundsByOccId` + `resolvedPortPoses` pipeline as `BlueprintSimulationBridge`.
   */
  public static function compileSimModel(session:BlueprintAssemblySession):Result<AssemblySimModel, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    if (session.fastPreviewActive) session.cancelParameterPreview();
    final assembly = session.assembly;
    if (assembly == null) return Err("No open blueprint assembly");
    final prepared = try collectOcctSimInputs(session, assembly);
    return AssemblyArticulationCompiler.compile(assembly, session.registry, {
      expandSubAssemblies: false,
      defaultDensityKgM3: DEFAULT_DENSITY_KG_M3,
      minMassKg: 1e-3,
      maxMassKg: 1e6,
      resolvedPortPoses: prepared.resolvedPortPoses
    }, prepared.compiledBoundsByOccId);
  }

  /**
   * Render a compiled `AssemblySimModel` as a standalone MuJoCo MJCF 3.x XML document
   * (nested `<worldbody>`, `<inertial>`, `<geom type="box">`, `<joint type="hinge|slide">`,
   * port `<site>` frames, and `<actuator>` position servos).
   */
  public static function renderMjcfXml(model:AssemblySimModel, ?modelSlug:String,
      ?portsByBodyId:Map<String, Map<String, BlueprintPose>>):String {
    final name = (modelSlug != null && modelSlug.trim() != "") ? modelSlug.trim() : sanitizeXmlName(model.assemblyName);

    final bodyById = new Map<String, AssemblyBodySpec>();
    final childrenByParent = new Map<String, Array<AssemblyBodySpec>>();
    final roots:Array<AssemblyBodySpec> = [];
    for (body in model.bodies) {
      bodyById.set(body.id, body);
      final parentId = body.parentId;
      if (parentId == null) {
        roots.push(body);
      } else {
        var kids = childrenByParent.get(parentId);
        if (kids == null) {
          kids = [];
          childrenByParent.set(parentId, kids);
        }
        kids.push(body);
      }
    }

    final incomingJointByChild = new Map<String, AssemblyJointSpec>();
    for (joint in model.joints) incomingJointByChild.set(joint.childBodyId, joint);

    final out = new StringBuilder();
    out.append('<?xml version="1.0" encoding="utf-8"?>\n');
    out.append('<mujoco model="${escapeXml(name)}">\n');
    out.append('  <compiler angle="radian" autolimits="true"/>\n');
    out.append('  <option timestep="0.005" gravity="0 0 -9.81"/>\n');
    out.append('  <worldbody>\n');

    function emitBody(body:AssemblyBodySpec, parentPose:Null<Transform3>, depth:Int):Void {
      final indent = repeatSpaces(depth * 2);
      final innerIndent = repeatSpaces((depth + 1) * 2);
      final localPose = parentPose == null
        ? body.restWorldPose
        : parentPose.inverse().compose(body.restWorldPose);

      out.append(indent);
      out.append('<body name="${escapeXml(body.id)}" pos="${fmtVec3(localPose.x, localPose.y, localPose.z)}" ');
      out.append('quat="${fmtQuat(localPose.qw, localPose.qx, localPose.qy, localPose.qz)}">\n');

      final incoming = incomingJointByChild.get(body.id);
      if (incoming != null && incoming.kind != AssemblyJointKind.Fixed) {
        final jType = incoming.kind == AssemblyJointKind.Prismatic ? "slide" : "hinge";
        // In MuJoCo, <joint> pos & axis are expressed in the child body's local frame (frameB).
        final rawAxis = incoming.frameB.transformVector(incoming.axisLocal[0], incoming.axisLocal[1],
          incoming.axisLocal[2]);
        final axisLen = Math.sqrt(rawAxis.x * rawAxis.x + rawAxis.y * rawAxis.y + rawAxis.z * rawAxis.z);
        final ax = axisLen > 1e-12 ? rawAxis.x / axisLen : 0.0;
        final ay = axisLen > 1e-12 ? rawAxis.y / axisLen : 0.0;
        final az = axisLen > 1e-12 ? rawAxis.z / axisLen : 1.0;

        out.append(innerIndent);
        out.append('<joint name="${escapeXml(incoming.id)}" type="$jType" ');
        out.append('pos="${fmtVec3(incoming.frameB.x, incoming.frameB.y, incoming.frameB.z)}" ');
        out.append('axis="${fmtVec3(ax, ay, az)}" ');
        if (incoming.limited) {
          out.append('limited="true" range="${fmtNum(incoming.lowerLimitSi)} ${fmtNum(incoming.upperLimitSi)}"');
        } else {
          out.append('limited="false"');
        }
        if (incoming.dampingSi > 0.0) out.append(' damping="${fmtNum(incoming.dampingSi)}"');
        if (incoming.armatureSi > 0.0) out.append(' armature="${fmtNum(incoming.armatureSi)}"');
        out.append('/>\n');
      }

      if (body.motionType == MotionType.Dynamic && body.massKg > 0.0) {
        final com = body.centerOfMassM;
        final inert = body.inertiaTensorKgM2;
        final ixx = inert.length >= 9 ? inert[0] : 1e-4;
        final ixy = inert.length >= 9 ? inert[1] : 0.0;
        final ixz = inert.length >= 9 ? inert[2] : 0.0;
        final iyy = inert.length >= 9 ? inert[4] : 1e-4;
        final iyz = inert.length >= 9 ? inert[5] : 0.0;
        final izz = inert.length >= 9 ? inert[8] : 1e-4;
        out.append(innerIndent);
        out.append('<inertial pos="${fmtVec3(com[0], com[1], com[2])}" mass="${fmtNum(body.massKg)}" ');
        if (Math.abs(ixy) < 1e-12 && Math.abs(ixz) < 1e-12 && Math.abs(iyz) < 1e-12) {
          out.append('diaginertia="${fmtVec3(ixx, iyy, izz)}"/>\n');
        } else {
          out.append('fullinertia="${fmtNum(ixx)} ${fmtNum(iyy)} ${fmtNum(izz)} '
            + '${fmtNum(ixy)} ${fmtNum(ixz)} ${fmtNum(iyz)}"/>\n');
        }
      }

      final proxy = body.proxyBox;
      if (proxy != null) {
        out.append(innerIndent);
        out.append('<geom name="geom_${escapeXml(body.id)}" type="box" ');
        out.append('pos="${fmtVec3(proxy.centerX, proxy.centerY, proxy.centerZ)}" ');
        out.append('size="${fmtVec3(proxy.halfX, proxy.halfY, proxy.halfZ)}" ');
        out.append('contype="2" conaffinity="1"/>\n');
      }

      final bodyPorts = portsByBodyId?.get(body.id);
      if (bodyPorts != null) {
        final portNames = [for (pName in bodyPorts.keys()) pName];
        portNames.sort((a, b) -> std.Comparison.compare(a, b));
        for (pName in portNames) {
          final pose = bodyPorts.get(pName);
          if (pose == null) continue;
          final t = AssemblyPoseMath.blueprintPoseToTransform3(pose);
          out.append(innerIndent);
          out.append('<site name="${escapeXml(body.id + "_" + pName)}" ');
          out.append('pos="${fmtVec3(t.x, t.y, t.z)}" ');
          out.append('quat="${fmtQuat(t.qw, t.qx, t.qy, t.qz)}"/>\n');
        }
      }

      final kids = childrenByParent.get(body.id);
      if (kids != null) {
        for (kid in kids) emitBody(kid, body.restWorldPose, depth + 1);
      }

      out.append(indent);
      out.append('</body>\n');
    }

    for (root in roots) emitBody(root, null, 2);

    out.append('  </worldbody>\n');

    if (model.actuatedJoints.length > 0) {
      out.append('  <actuator>\n');
      for (joint in model.actuatedJoints) {
        out.append('    <position name="act_${escapeXml(joint.id)}" joint="${escapeXml(joint.id)}" kp="100"');
        if (joint.limited) {
          out.append(' ctrllimited="true" ctrlrange="${fmtNum(joint.lowerLimitSi)} ${fmtNum(joint.upperLimitSi)}"');
        }
        if (joint.maxForceSi > 0.0) {
          out.append(' forcelimited="true" forcerange="${fmtNum(-joint.maxForceSi)} ${fmtNum(joint.maxForceSi)}"');
        }
        out.append('/>\n');
      }
      out.append('  </actuator>\n');
    }

    out.append('</mujoco>\n');
    return out.toString();
  }

  /**
   * Export the open assembly as a MuJoCo MJCF `.xml` model using the exact `simkit-assembly`
   * articulation pipeline with OCCT-measured collision bounds and resolved port frames.
   */
  public static function exportMjcf(session:BlueprintAssemblySession,
      outputPath:String):Result<BlueprintExportSummary, String> {
    final assembly = try prepareForExactExport(session, outputPath);
    _ = try ensureParentDirectory(outputPath);

    final prepared = try collectOcctSimInputs(session, assembly);
    final simModel = try AssemblyArticulationCompiler.compile(assembly, session.registry, {
      expandSubAssemblies: false,
      defaultDensityKgM3: DEFAULT_DENSITY_KG_M3,
      minMassKg: 1e-3,
      maxMassKg: 1e6,
      resolvedPortPoses: prepared.resolvedPortPoses
    }, prepared.compiledBoundsByOccId);

    final xml = renderMjcfXml(simModel, slugFor(session), prepared.portsByBodyId);
    if (Files.writeText(outputPath, xml) is Err(error)) {
      return Err('Could not write MuJoCo MJCF "$outputPath": ${error.describe()}');
    }

    return Ok({
      format: "mjcf",
      outputPath: outputPath,
      assemblyName: assembly.name,
      occurrenceCount: assembly.resolved.length,
      byteSize: xml.byteLength(),
      triangleCount: 0,
      bomLineCount: 0,
      bodyCount: simModel.bodies.length,
      jointCount: simModel.joints.length
    });
  }

  /**
   * Export all 5 production artifacts (`<slug>.step`, `<slug>.stl`, `<slug>.bom.json`,
   * `<slug>.bom.csv`, and `<slug>.mjcf.xml`) into `outputDir` in one call.
   */
  public static function exportBundle(session:BlueprintAssemblySession, outputDir:String,
      ?linearDeflection:Float):Result<BlueprintBundleExportSummary, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    if (outputDir.trim() == "") return Err("Export directory must not be empty");
    if (session.fastPreviewActive) session.cancelParameterPreview();
    _ = try ensureDirectory(outputDir);

    final dir = Path.of(outputDir);
    final slug = slugFor(session);
    final assemblyName = session.assembly?.name ?? slug;
    final step = try exportStep(session, dir.join(slug + ".step").toString());
    final stl = try exportStl(session, dir.join(slug + ".stl").toString(), linearDeflection);
    final bomJson = try exportBomJson(session, dir.join(slug + ".bom.json").toString());
    final bomCsv = try exportBomCsv(session, dir.join(slug + ".bom.csv").toString());
    final mjcf = try exportMjcf(session, dir.join(slug + ".mjcf.xml").toString());
    return Ok({
      outputDir: outputDir,
      slug: slug,
      assemblyName: assemblyName,
      step: step,
      stl: stl,
      bomJson: bomJson,
      bomCsv: bomCsv,
      mjcf: mjcf
    });
  }

  static function prepareForExactExport(session:BlueprintAssemblySession,
      outputPath:String):Result<EvaluatedAssembly, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    if (outputPath.trim() == "") return Err("Export output path must not be empty");
    if (session.fastPreviewActive) session.cancelParameterPreview();
    final assembly = session.assembly;
    return assembly == null ? Err("No open blueprint assembly") : Ok(assembly);
  }

  static function collectOcctSimInputs(session:BlueprintAssemblySession, assembly:EvaluatedAssembly):Result<{
    compiledBoundsByOccId:Map<String, AssemblyProxyBox>,
    resolvedPortPoses:Map<String, BlueprintPose>,
    portsByBodyId:Map<String, Map<String, BlueprintPose>>
  }, String> {
    final compiledBoundsByOccId = new Map<String, AssemblyProxyBox>();
    final resolvedPortPoses = new Map<String, BlueprintPose>();
    final portsByBodyId = new Map<String, Map<String, BlueprintPose>>();

    for (occ in assembly.resolved) {
      final compiled:Null<CompiledBlueprint> = session.compiled(occ.id);
      if (compiled == null) continue;
      final bounds = compiled.part.shape.bounds();
      final low = bounds.get_min(), high = bounds.get_max();
      final cx = (low.get_x() + high.get_x()) * 0.5;
      final cy = (low.get_y() + high.get_y()) * 0.5;
      final cz = (low.get_z() + high.get_z()) * 0.5;
      final dx = Math.max(MIN_PROXY_THICKNESS_MM, high.get_x() - low.get_x());
      final dy = Math.max(MIN_PROXY_THICKNESS_MM, high.get_y() - low.get_y());
      final dz = Math.max(MIN_PROXY_THICKNESS_MM, high.get_z() - low.get_z());
      compiledBoundsByOccId.set(occ.id, new AssemblyProxyBox(Length.mm(cx).toM(), Length.mm(cy).toM(),
        Length.mm(cz).toM(), Length.mm(dx * 0.5).toM(), Length.mm(dy * 0.5).toM(), Length.mm(dz * 0.5).toM()));

      final bodyPorts = new Map<String, BlueprintPose>();
      for (portName => resolvedPort in compiled.ports) {
        resolvedPortPoses.set('${occ.id}.$portName', resolvedPort.pose);
        bodyPorts.set(portName, resolvedPort.pose);
      }
      portsByBodyId.set(occ.id, bodyPorts);
    }

    return Ok({
      compiledBoundsByOccId: compiledBoundsByOccId,
      resolvedPortPoses: resolvedPortPoses,
      portsByBodyId: portsByBodyId
    });
  }

  static function ensureParentDirectory(filePath:String):Result<Void, String> {
    final parent = Path.of(filePath).parent();
    if (parent == null) return Ok();
    final dirPath = parent.toString();
    if (dirPath == "" || dirPath == ".") return Ok();
    return ensureDirectory(dirPath);
  }

  static function ensureDirectory(dirPath:String):Result<Void, String> {
    if (Files.metadata(dirPath).isOk()) return Ok();
    final parent = Path.of(dirPath).parent();
    if (parent != null) {
      final parentStr = parent.toString();
      if (parentStr != "" && parentStr != dirPath && !Files.metadata(parentStr).isOk()) {
        _ = try ensureDirectory(parentStr);
      }
    }
    return switch Files.createDirectory(dirPath) {
      case Ok(_): Ok();
      case Err(error):
        Files.metadata(dirPath).isOk() ? Ok() : Err('Could not create directory "$dirPath": ${error.describe()}');
    };
  }

  static function fileSizeBytes(filePath:String):Int {
    return switch Files.metadata(filePath) {
      case Ok(meta): meta.size.toInt();
      case Err(_): 0;
    };
  }

  static function csvCell(raw:String):String {
    final needsQuote = raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r");
    if (!needsQuote) return raw;
    return '"' + raw.replace('"', '""') + '"';
  }

  static function formatQuantity(n:Float):String {
    if (!Math.isFinite(n)) return "0";
    final rounded = Math.round(n);
    if (Math.abs(n - rounded) < 1e-6) return '$rounded';
    return BlueprintQuantityInput.formatNumber(n);
  }

  static function fmtNum(n:Float):String {
    if (!Math.isFinite(n) || Math.abs(n) < 1e-12) return "0";
    final rounded = Math.round(n * 1e6) / 1e6;
    if (Math.abs(rounded) < 1e-12) return "0";
    return '$rounded';
  }

  static function fmtVec3(x:Float, y:Float, z:Float):String return '${fmtNum(x)} ${fmtNum(y)} ${fmtNum(z)}';

  static function fmtQuat(w:Float, x:Float, y:Float, z:Float):String
    return '${fmtNum(w)} ${fmtNum(x)} ${fmtNum(y)} ${fmtNum(z)}';

  static function escapeXml(raw:String):String {
    return raw.replace("&", "&amp;")
      .replace("<", "&lt;")
      .replace(">", "&gt;")
      .replace('"', "&quot;")
      .replace("'", "&apos;");
  }

  static function sanitizeXmlName(raw:String):String {
    final trimmed = raw.trim();
    return trimmed == "" ? "blueprint-assembly" : trimmed;
  }

  static function repeatSpaces(count:Int):String {
    final sb = new StringBuilder();
    for (_ in 0...count) sb.appendChar(32);
    return sb.toString();
  }
}
