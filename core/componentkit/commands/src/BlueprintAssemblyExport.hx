package componentkit.commands;

import CadKit.CurveKind;
import CadKit.ShapeKind;
import cadkit.Mesh;
import cadkit.Shape;
import cadkit.commands.CadExportHelpers;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.PlacementFrames;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentRegistry;
import materia.project.SceneArtifact.SceneArtifactPart;
import projectkit.authoring.BlueprintBomDocument;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import projectkit.drawing.AssemblyDrawingMerge;
import projectkit.drawing.AssemblyDrawingMerge.AutoComposedDrawingSheet;
import projectkit.drawing.DrawingProjection.DrawingAnalyticalCircle;
import projectkit.drawing.DrawingSvgExporter.DrawingBomRow;
import simkit.assembly.AssemblyArticulationCompiler;
import simkit.assembly.AssemblyMjcf;
import simkit.assembly.AssemblySimModel;
import simkit.assembly.AssemblySimModel.AssemblyProxyBox;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.text.StringBuilder;
import std.units.Length;

/** OCCT-measured collision bounds and resolved port frames for Layer 3 articulation compilation. */
typedef BlueprintSimInputs = {
  final compiledBoundsByOccId:Map<String, AssemblyProxyBox>;
  final resolvedPortPoses:Map<String, BlueprintPose>;
  final portsByBodyId:Map<String, Map<String, BlueprintPose>>;
}

/** Shared evaluated 2D drawing geometry, analytical B-Rep circles, and parts-list snapshot for an ADR-006 assembly. */
typedef BlueprintDrawingArtifact = {
  final slug:String;
  final part:SceneArtifactPart;
  final analyticalCircles:Array<DrawingAnalyticalCircle>;
  final metresPerUnit:Float;
  final boundsCenter:Array<Float>;
  final title:String;
  final bomRows:Array<DrawingBomRow>;
}

private typedef CachedDrawingPart = {
  final mesh:Mesh;
  final maxLocalEdgeId:Int;
  final circles:Array<DrawingAnalyticalCircle>;
}

/**
 * Shared ADR-006 assembly artifact export pipeline used by both the desktop app
 * (`BlueprintAssemblyExporter` / `BlueprintSimulationBridge`) and headless CLI/MCP
 * (`BlueprintCommandHandler`).
 *
 * Guarantees deterministic native OCCT cleanup (`defer`) and zero handle leaks.
 */
class BlueprintAssemblyExport {
  public static inline final DEFAULT_STL_LINEAR_DEFLECTION_MM:Float = 0.1;
  public static inline final DEFAULT_STL_ANGULAR_DEFLECTION_RAD:Float = 0.5;
  public static inline final DEFAULT_DRAWING_LINEAR_DEFLECTION_MM:Float = 0.25;
  public static inline final DEFAULT_DRAWING_ANGULAR_DEFLECTION_RAD:Float = 0.5;
  public static inline final DEFAULT_DENSITY_KG_M3:Float = 2700.0;
  public static inline final MIN_PROXY_THICKNESS_MM:Float = 1.0;
  public static inline final MAX_DRAWING_BOM_DESC_CHARS:Int = 42;
  public static inline final DEFAULT_SOURCE_COMMIT:String = "workspace";
  public static inline final DEFAULT_GENERATED_AT:String = "1970-01-01T00:00:00Z";

  /** Filesystem-safe lowercase slug derived from an assembly name. */
  public static function slugForName(raw:String):String {
    final out = new StringBuilder();
    var lastDash = true;
    for (cp in raw.codePoints()) {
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

  /** RFC-4180 CSV field quoting. */
  public static function csvCell(raw:String):String {
    if (!raw.contains(",") && !raw.contains('"') && !raw.contains("\n") && !raw.contains("\r")) {
      return raw;
    }
    return '"' + raw.replace('"', '""') + '"';
  }

  /** Normalize BOM unit labels to schema-v1 canonical unit names. */
  public static function normalizeBomUnit(unit:String):String {
    return BlueprintBomDocument.normalizeUnit(unit).unwrapOr("piece");
  }

  /** Ensure parent directories exist for `filePath`. */
  public static function ensureParentDirectory(filePath:String):Result<Void, String> {
    final parent = Path.of(filePath).parent();
    if (parent == null) return Ok();
    final dirPath = parent.toString();
    if (dirPath == "" || dirPath == ".") return Ok();
    return ensureDirectory(dirPath);
  }

  /** Recursively ensure `dirPath` exists. */
  public static function ensureDirectory(dirPath:String):Result<Void, String> {
    if (Files.metadata(dirPath).isOk()) return Ok();
    final parent = Path.of(dirPath).parent();
    if (parent != null) {
      final parentStr = parent.toString();
      if (parentStr != "" && parentStr != dirPath && !Files.metadata(parentStr).isOk()) {
        _ = try ensureDirectory(parentStr);
      }
    }
    return switch Files.createDirectory(Path.of(dirPath)) {
      case Ok(_): Ok();
      case Err(error):
        Files.metadata(dirPath).isOk() ? Ok() : Err('Could not create directory "$dirPath": ${error.describe()}');
    };
  }

  /** Return file size in bytes, or `0` when missing. */
  public static function fileSizeBytes(filePath:String):Int {
    return switch Files.metadata(filePath) {
      case Ok(meta): meta.size.toInt();
      case Err(_): 0;
    };
  }

  /**
   * Assemble a temporary world-space OCCT compound across all resolved occurrences, run `action`,
   * and deterministically dispose every placed shape and compound handle.
   */
  public static function withWorldCompound<T>(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>,
      action:(Shape) -> Result<T, String>):Result<T, String> {
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to export');
    }
    final placedShapes:Array<Shape> = [];
    var compound:Null<Shape> = null;
    defer {
      compound?.close();
      for (shape in placedShapes) shape.close();
    }
    try {
      for (occ in assembly.resolved) {
        final compiled = compiledOf(occ.id);
        if (compiled == null) {
          return Err('Occurrence #${occ.id} ("${occ.componentId}") has no compiled OCCT shape');
        }
        final frame = BlueprintCompiler.poseToFrame(occ.pose);
        final placed = PlacementFrames.fromAssemblyFrame(frame).location.apply(compiled.part.shape);
        placedShapes.push(placed);
      }
      compound = Shape.compound(placedShapes);
    } catch (error:Exception) {
      return Err('Failed to assemble world-space OCCT compound: ${error.message}');
    }
    final built = compound;
    return built == null ? Err("Failed to assemble world-space OCCT compound") : action(built);
  }

  /** Export a world-space OCCT B-Rep compound STEP file and return its written byte size. */
  public static function exportStep(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>, outputPath:String):Result<Int, String> {
    _ = try ensureParentDirectory(outputPath);
    _ = try withWorldCompound(assembly, compiledOf, compound -> {
      try {
        if (compound.tryExportStep(outputPath) is Err(error)) {
          return Err('STEP export to "$outputPath" failed: ${error.toString()}');
        }
        return Ok(true);
      } catch (error:Exception) {
        return Err('STEP export to "$outputPath" failed: ${error.message}');
      }
    });
    final byteSize = fileSizeBytes(outputPath);
    if (byteSize <= 0) return Err('STEP export wrote an empty file at "$outputPath"');
    return Ok(byteSize);
  }

  /**
   * Export a world-space binary STL triangle mesh (`84 + 50 * triangles` bytes), deduplicating
   * tessellation across occurrences that share an identical blueprint content hash.
   */
  public static function exportStl(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>, outputPath:String,
      ?linearDeflection:Float):Result<{
        byteSize:Int,
        triangleCount:Int
      }, String> {
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to export');
    }
    final deflection = linearDeflection ?? DEFAULT_STL_LINEAR_DEFLECTION_MM;
    if (!Math.isFinite(deflection) || deflection <= 0.0) {
      return Err('STL linear deflection must be finite and positive (got $deflection)');
    }
    _ = try ensureParentDirectory(outputPath);

    final tessByHash = new Map<String, Mesh>();
    final meshItems:Array<{
      mesh:Mesh,
      ox:Float,
      oy:Float,
      oz:Float,
      xx:Float,
      xy:Float,
      xz:Float,
      yx:Float,
      yy:Float,
      yz:Float,
      zx:Float,
      zy:Float,
      zz:Float
    }> = [];
    var totalTriangles = 0;
    try {
      for (occ in assembly.resolved) {
        final compiled = compiledOf(occ.id);
        if (compiled == null) {
          return Err('Occurrence #${occ.id} ("${occ.componentId}") has no compiled OCCT shape');
        }
        var mesh = tessByHash.get(compiled.blueprintHash);
        if (mesh == null) {
          mesh = compiled.part.shape.tessellate(deflection, DEFAULT_STL_ANGULAR_DEFLECTION_RAD);
          if (mesh.vertexCount <= 0 || mesh.vertices.length != mesh.vertexCount * 24 || mesh.indexCount < 3
            || mesh.indexCount % 3 != 0) {
            return Err('Occurrence #${occ.id} produced an invalid tessellation');
          }
          tessByHash.set(compiled.blueprintHash, mesh);
        }
        final p = occ.pose;
        meshItems.push({
          mesh: mesh,
          ox: p.ox,
          oy: p.oy,
          oz: p.oz,
          xx: p.xx,
          xy: p.xy,
          xz: p.xz,
          yx: p.yx,
          yy: p.yy,
          yz: p.yz,
          zx: p.zx,
          zy: p.zy,
          zz: p.zz
        });
        totalTriangles += (mesh.indexCount / 3).toInt();
      }
    } catch (error:Exception) {
      return Err('STL tessellation failed: ${error.message}');
    }

    if (totalTriangles <= 0) {
      return Err('Assembly "${assembly.name}" produced 0 STL triangles');
    }

    // Header must never start with "solid" so downstream binary STL readers never mistake it for ASCII STL.
    final out = try {
      final merged = Mesh.mergeTransformed(meshItems);
      CadExportHelpers.writeBinaryStl(merged.mesh, 'Materia Binary STL: ${assembly.name}');
    } catch (error:Exception) {
      return Err('STL encoding failed: ${error.message}');
    };

    if (Files.writeAtomic(outputPath, out) is Err(error)) {
      return Err('Could not write STL "$outputPath": ${error.describe()}');
    }
    return Ok({byteSize: out.length, triangleCount: totalTriangles});
  }

  /** Export deterministic schema-v1 `machinekit.bom` JSON via shared `BlueprintBomDocument`. */
  public static function exportBomJson(assembly:EvaluatedAssembly, slug:String, outputPath:String,
      sourceCommit:String = DEFAULT_SOURCE_COMMIT,
      generatedAt:String = DEFAULT_GENERATED_AT):Result<{
        byteSize:Int,
        bomLineCount:Int
      }, String> {
    _ = try ensureParentDirectory(outputPath);
    final built = try BlueprintBomDocument.toJsonDocument(slug, assembly, sourceCommit, generatedAt);
    final jsonText = Json.print(built.doc, "  ") + "\n";
    if (Files.writeAtomicText(outputPath, jsonText) is Err(error)) {
      return Err('Could not write BOM JSON "$outputPath": ${error.describe()}');
    }
    return Ok({byteSize: jsonText.byteLength(), bomLineCount: built.procurementCount});
  }

  /**
   * Export clean RFC-4180 BOM CSV with columns:
   * `sku,description,quantity,unit,component,version,occurrences,category,manufacturer`.
   */
  public static function exportBomCsv(assembly:EvaluatedAssembly,
      outputPath:String):Result<{
        byteSize:Int,
        bomLineCount:Int
      }, String> {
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
      out.append([
        csvCell(line.partNumber),
        csvCell(line.description),
        csvCell(AssemblyDrawingMerge.formatQuantity(line.quantity)),
        csvCell(line.unit),
        csvCell(componentId),
        csvCell(componentVersion),
        csvCell(line.sources.join(";")),
        csvCell(line.category),
        csvCell(line.manufacturer ?? "")
      ].join(","));
      out.append("\n");
    }
    final csvText = out.toString();
    if (Files.writeAtomicText(outputPath, csvText) is Err(error)) {
      return Err('Could not write BOM CSV "$outputPath": ${error.describe()}');
    }
    return Ok({byteSize: csvText.byteLength(), bomLineCount: lines.length});
  }

  /** Collect resolved body port frames by occurrence ID. */
  public static function collectBodyPorts(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>):Map<String, Map<String, BlueprintPose>> {
    final portsByBodyId = new Map<String, Map<String, BlueprintPose>>();
    for (occ in assembly.resolved) {
      final compiled = compiledOf(occ.id);
      if (compiled == null) continue;
      final bodyPorts = new Map<String, BlueprintPose>();
      for (portName => resolvedPort in compiled.ports) {
        bodyPorts.set(portName, resolvedPort.pose);
      }
      portsByBodyId.set(occ.id, bodyPorts);
    }
    return portsByBodyId;
  }

  /** Measure OCCT collision proxy boxes (hash-deduplicated) and resolved port frames for articulation. */
  public static function collectOcctSimInputs(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>):BlueprintSimInputs {
    final proxyBoxByHash = new Map<String, AssemblyProxyBox>();
    final compiledBoundsByOccId = new Map<String, AssemblyProxyBox>();
    final resolvedPortPoses = new Map<String, BlueprintPose>();
    final portsByBodyId = new Map<String, Map<String, BlueprintPose>>();

    for (occ in assembly.resolved) {
      final compiled = compiledOf(occ.id);
      if (compiled == null) continue;
      var proxyBox = proxyBoxByHash.get(compiled.blueprintHash);
      if (proxyBox == null) {
        final bounds = compiled.part.shape.bounds();
        final low = bounds.get_min();
        final high = bounds.get_max();
        final cx = (low.get_x() + high.get_x()) * 0.5;
        final cy = (low.get_y() + high.get_y()) * 0.5;
        final cz = (low.get_z() + high.get_z()) * 0.5;
        final dx = Math.max(MIN_PROXY_THICKNESS_MM, high.get_x() - low.get_x());
        final dy = Math.max(MIN_PROXY_THICKNESS_MM, high.get_y() - low.get_y());
        final dz = Math.max(MIN_PROXY_THICKNESS_MM, high.get_z() - low.get_z());
        proxyBox = new AssemblyProxyBox(Length.mm(cx).toM(), Length.mm(cy).toM(), Length.mm(cz).toM(),
          Length.mm(dx * 0.5).toM(), Length.mm(dy * 0.5).toM(), Length.mm(dz * 0.5).toM());
        proxyBoxByHash.set(compiled.blueprintHash, proxyBox);
      }
      compiledBoundsByOccId.set(occ.id, proxyBox);

      final bodyPorts = new Map<String, BlueprintPose>();
      for (portName => resolvedPort in compiled.ports) {
        resolvedPortPoses.set('${occ.id}.$portName', resolvedPort.pose);
        bodyPorts.set(portName, resolvedPort.pose);
      }
      portsByBodyId.set(occ.id, bodyPorts);
    }

    return {
      compiledBoundsByOccId: compiledBoundsByOccId,
      resolvedPortPoses: resolvedPortPoses,
      portsByBodyId: portsByBodyId
    };
  }

  /** Compile rigid-body rest poses, masses, OCCT-measured proxy bounds, and kinematic joints via Layer 3 `simkit-assembly`. */
  public static function compileArticulation(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledBoundsByOccId:Map<String, AssemblyProxyBox>,
      resolvedPortPoses:Map<String, BlueprintPose>):Result<AssemblySimModel, String> {
    return AssemblyArticulationCompiler.compile(assembly, registry, {
      expandSubAssemblies: false,
      defaultDensityKgM3: DEFAULT_DENSITY_KG_M3,
      minMassKg: 1e-3,
      maxMassKg: 1e6,
      resolvedPortPoses: resolvedPortPoses
    }, compiledBoundsByOccId);
  }

  /** Export a MuJoCo MJCF `.xml` simulation model (reusing `precompiledSimModel` when supplied). */
  public static function exportMjcf(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledOf:(String) -> Null<CompiledBlueprint>, slug:String, outputPath:String,
      ?precompiledSimModel:AssemblySimModel):Result<{
        byteSize:Int,
        bodyCount:Int,
        jointCount:Int
      }, String> {
    _ = try ensureParentDirectory(outputPath);

    final resolved = if (precompiledSimModel != null) {
      {simModel: precompiledSimModel, portsByBodyId: collectBodyPorts(assembly, compiledOf)};
    } else {
      final prepared = collectOcctSimInputs(assembly, compiledOf);
      final compiledSim = try compileArticulation(assembly, registry, prepared.compiledBoundsByOccId,
        prepared.resolvedPortPoses);
      {simModel: compiledSim, portsByBodyId: prepared.portsByBodyId};
    };
    final simModel = resolved.simModel;
    final xml = try AssemblyMjcf.emit(simModel, {
      modelName: slug,
      portsByBodyId: resolved.portsByBodyId
    });
    _ = try AssemblyMjcf.validate(simModel, xml);

    if (Files.writeAtomicText(outputPath, xml) is Err(error)) {
      return Err('Could not write MuJoCo MJCF "$outputPath": ${error.describe()}');
    }
    return Ok({
      byteSize: xml.byteLength(),
      bodyCount: simModel.bodies.length,
      jointCount: simModel.joints.length
    });
  }

  /** Build canonical `DrawingBomRow` rows from `assembly.billOfMaterials()` (falling back to occurrences). */
  public static function buildDrawingBomRows(assembly:EvaluatedAssembly):Array<DrawingBomRow> {
    final rows:Array<DrawingBomRow> = [];
    final bomLines = assembly.billOfMaterials();
    if (bomLines.length > 0) {
      for (i in 0...bomLines.length) {
        final line = bomLines[i];
        final qtyStr = AssemblyDrawingMerge.formatQuantity(line.quantity);
        final unitTrim = line.unit.trim();
        final qtyDisplay = (unitTrim != "" && unitTrim != "ea") ? '$qtyStr $unitTrim' : qtyStr;
        rows.push(new DrawingBomRow('${i + 1}', line.partNumber,
          AssemblyDrawingMerge.truncateText(line.description, MAX_DRAWING_BOM_DESC_CHARS), qtyDisplay, ""));
      }
      return rows;
    }

    final counts = new Map<String, {partId:String, desc:String, qty:Int}>();
    final order:Array<String> = [];
    for (occ in assembly.resolved) {
      final existing = counts.get(occ.componentId);
      if (existing == null) {
        counts.set(occ.componentId, {partId: occ.componentId, desc: occ.label, qty: 1});
        order.push(occ.componentId);
      } else {
        counts.set(occ.componentId, {partId: existing.partId, desc: existing.desc, qty: existing.qty + 1});
      }
    }
    for (i in 0...order.length) {
      final entry = counts.get(order[i]);
      if (entry != null) {
        rows.push(new DrawingBomRow('${i + 1}', entry.partId,
          AssemblyDrawingMerge.truncateText(entry.desc, MAX_DRAWING_BOM_DESC_CHARS), '${entry.qty}', ""));
      }
    }
    return rows;
  }

  /**
   * Extract exact analytical circular B-Rep edges (`GeomAbs_Circle`) from `shape` with deterministic
   * `defer` cleanup of every temporary OCCT edge handle (zero native handle leaks).
   */
  public static function extractAnalyticalCircles(shape:Shape, edgeIdOffset:Int = 0,
      ?pose:BlueprintPose):Array<DrawingAnalyticalCircle> {
    final out:Array<DrawingAnalyticalCircle> = [];
    final edgeCount = try shape.subshapeCount(ShapeKind.Edge) catch (_:Exception) 0;
    for (edgeIndex in 0...edgeCount) {
      final edge:Null<Shape> = try shape.subshape(ShapeKind.Edge, edgeIndex) catch (_:Exception) null;
      if (edge == null) continue;
      defer edge.close();
      try {
        if (edge.curveKind() != CurveKind.Circle) continue;
        final axis = edge.edgeAxis();
        final radius = axis.get_radius();
        if (!Math.isFinite(radius) || radius <= 1e-4) continue;
        final orig = axis.get_origin();
        final dir = axis.get_direction();
        final nLen = Math.sqrt(dir.get_x() * dir.get_x() + dir.get_y() * dir.get_y() + dir.get_z() * dir.get_z());
        if (!Math.isFinite(nLen) || nLen <= 1e-9) continue;
        final lnx = dir.get_x() / nLen;
        final lny = dir.get_y() / nLen;
        final lnz = dir.get_z() / nLen;
        final len = edge.edgeLength();
        if (!Math.isFinite(len) || len <= 1e-4) continue;

        final fullByLength = len >= 2.0 * Math.PI * radius * 0.999;
        var isFull = fullByLength;
        var lsx = 0.0, lsy = 0.0, lsz = 0.0;
        var lmx = 0.0, lmy = 0.0, lmz = 0.0;
        var lex = 0.0, ley = 0.0, lez = 0.0;
        if (!isFull) {
          final p0 = edge.positionAt(0.0);
          final pm = edge.positionAt(0.5);
          final p1 = edge.positionAt(1.0);
          lsx = p0.get_x();
          lsy = p0.get_y();
          lsz = p0.get_z();
          lmx = pm.get_x();
          lmy = pm.get_y();
          lmz = pm.get_z();
          lex = p1.get_x();
          ley = p1.get_y();
          lez = p1.get_z();
          final dse = Math.sqrt((lex - lsx) * (lex - lsx) + (ley - lsy) * (ley - lsy) + (lez - lsz) * (lez - lsz));
          if (dse <= 1e-4 * radius && len > Math.PI * radius) isFull = true;
        }

        final circle:DrawingAnalyticalCircle = if (isFull) {
          {
            edgeId: edgeIndex + edgeIdOffset,
            cx: orig.get_x(),
            cy: orig.get_y(),
            cz: orig.get_z(),
            nx: lnx,
            ny: lny,
            nz: lnz,
            radius: radius,
            full: true
          };
        } else {
          {
            edgeId: edgeIndex + edgeIdOffset,
            cx: orig.get_x(),
            cy: orig.get_y(),
            cz: orig.get_z(),
            nx: lnx,
            ny: lny,
            nz: lnz,
            radius: radius,
            full: false,
            sx: lsx,
            sy: lsy,
            sz: lsz,
            mx: lmx,
            my: lmy,
            mz: lmz,
            ex: lex,
            ey: ley,
            ez: lez
          };
        };
        out.push(pose == null ? circle : transformAnalyticalCircle(circle, pose, 0));
      } catch (_:Exception) {
        // Gracefully skip degenerate/non-analytical edges; tessellated HLR still covers them.
      }
    }
    return out;
  }

  /**
   * Extract a single-source 2D mechanical drawing snapshot (hash-deduplicated OCCT tessellation,
   * exact world-space analytical B-Rep circles, world-space bounding center, and parts-list rows)
   * for `assembly`.
   */
  public static function extractDrawingSource(assembly:EvaluatedAssembly, slug:String,
      compiledOf:(String) -> Null<CompiledBlueprint>,
      ?poseOf:(ResolvedOccurrence) -> BlueprintPose):Result<BlueprintDrawingArtifact, String> {
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to project');
    }
    final cachedByHash = new Map<String, CachedDrawingPart>();
    final items:Array<{
      mesh:Mesh,
      ox:Float,
      oy:Float,
      oz:Float,
      xx:Float,
      xy:Float,
      xz:Float,
      yx:Float,
      yy:Float,
      yz:Float,
      zx:Float,
      zy:Float,
      zz:Float
    }> = [];
    final analyticalCircles:Array<DrawingAnalyticalCircle> = [];
    var edgeIdBase = 0;
    try {
      for (occ in assembly.resolved) {
        final compiled = compiledOf(occ.id);
        if (compiled == null) {
          return Err('Occurrence #${occ.id} ("${occ.componentId}") has no compiled OCCT shape');
        }
        var cached = cachedByHash.get(compiled.blueprintHash);
        if (cached == null) {
          final mesh = compiled.part.shape.tessellate(DEFAULT_DRAWING_LINEAR_DEFLECTION_MM,
            DEFAULT_DRAWING_ANGULAR_DEFLECTION_RAD);
          final idCount = (mesh.edgeIds.length / 4).toInt();
          var maxLocalEdgeId = -1;
          for (k in 0...idCount) {
            final localId = mesh.edgeIds.getInt32(k * 4);
            if (localId > maxLocalEdgeId) maxLocalEdgeId = localId;
          }
          final localCircles = extractAnalyticalCircles(compiled.part.shape);
          cached = {mesh: mesh, maxLocalEdgeId: maxLocalEdgeId, circles: localCircles};
          cachedByHash.set(compiled.blueprintHash, cached);
        }
        final p = poseOf != null ? poseOf(occ) : occ.pose;
        items.push({
          mesh: cached.mesh,
          ox: p.ox,
          oy: p.oy,
          oz: p.oz,
          xx: p.xx,
          xy: p.xy,
          xz: p.xz,
          yx: p.yx,
          yy: p.yy,
          yz: p.yz,
          zx: p.zx,
          zy: p.zy,
          zz: p.zz
        });
        for (c in cached.circles) {
          analyticalCircles.push(transformAnalyticalCircle(c, p, edgeIdBase));
        }
        if (cached.maxLocalEdgeId >= 0) edgeIdBase += cached.maxLocalEdgeId + 1;
      }
      if (items.length == 0) {
        return Err('Assembly "${assembly.name}" has no compiled occurrences to project');
      }
      final merged = Mesh.mergeTransformed(items);
      final lo = merged.bounds.get_min();
      final hi = merged.bounds.get_max();
      final center = [
        (lo.get_x() + hi.get_x()) * 0.5,
        (lo.get_y() + hi.get_y()) * 0.5,
        (lo.get_z() + hi.get_z()) * 0.5
      ];
      return Ok({
        slug: slug,
        part: CadExportHelpers.meshToSceneArtifactPart(slug, assembly.name, merged.mesh),
        analyticalCircles: analyticalCircles,
        metresPerUnit: 0.001,
        boundsCenter: center,
        title: assembly.name,
        bomRows: buildDrawingBomRows(assembly)
      });
    } catch (error:Exception) {
      return Err('Drawing tessellation failed: ${error.message}');
    }
  }

  /** Compose a multi-view 2D engineering drawing sheet with auto-fit A3/A2 fallback and BOM table. */
  public static function composeDrawingSheet(assembly:EvaluatedAssembly, slug:String,
      compiledOf:(String) -> Null<CompiledBlueprint>,
      ?poseOf:(ResolvedOccurrence) -> BlueprintPose):Result<AutoComposedDrawingSheet, String> {
    final extracted = try extractDrawingSource(assembly, slug, compiledOf, poseOf);
    return AssemblyDrawingMerge.composeAutoSheet(extracted.part, extracted.metresPerUnit, extracted.boundsCenter,
      assembly.name, extracted.bomRows, null, null, extracted.analyticalCircles);
  }

  static function transformAnalyticalCircle(c:DrawingAnalyticalCircle, p:BlueprintPose,
      edgeIdOffset:Int):DrawingAnalyticalCircle {
    final wcx = p.ox + p.xx * c.cx + p.yx * c.cy + p.zx * c.cz;
    final wcy = p.oy + p.xy * c.cx + p.yy * c.cy + p.zy * c.cz;
    final wcz = p.oz + p.xz * c.cx + p.yz * c.cy + p.zz * c.cz;
    final wnx = p.xx * c.nx + p.yx * c.ny + p.zx * c.nz;
    final wny = p.xy * c.nx + p.yy * c.ny + p.zy * c.nz;
    final wnz = p.xz * c.nx + p.yz * c.ny + p.zz * c.nz;
    if (c.full) {
      return {
        edgeId: c.edgeId + edgeIdOffset,
        cx: wcx,
        cy: wcy,
        cz: wcz,
        nx: wnx,
        ny: wny,
        nz: wnz,
        radius: c.radius,
        full: true
      };
    }
    final sx = c.sx ?? 0.0, sy = c.sy ?? 0.0, sz = c.sz ?? 0.0;
    final mx = c.mx ?? 0.0, my = c.my ?? 0.0, mz = c.mz ?? 0.0;
    final ex = c.ex ?? 0.0, ey = c.ey ?? 0.0, ez = c.ez ?? 0.0;
    return {
      edgeId: c.edgeId + edgeIdOffset,
      cx: wcx,
      cy: wcy,
      cz: wcz,
      nx: wnx,
      ny: wny,
      nz: wnz,
      radius: c.radius,
      full: false,
      sx: p.ox + p.xx * sx + p.yx * sy + p.zx * sz,
      sy: p.oy + p.xy * sx + p.yy * sy + p.zy * sz,
      sz: p.oz + p.xz * sx + p.yz * sy + p.zz * sz,
      mx: p.ox + p.xx * mx + p.yx * my + p.zx * mz,
      my: p.oy + p.xy * mx + p.yy * my + p.zy * mz,
      mz: p.oz + p.xz * mx + p.yz * my + p.zz * mz,
      ex: p.ox + p.xx * ex + p.yx * ey + p.zx * ez,
      ey: p.oy + p.xy * ex + p.yy * ey + p.zy * ez,
      ez: p.oz + p.xz * ex + p.yz * ey + p.zz * ez
    };
  }
}
