package materia.component.commands;

import materia.cad.Mesh;
import materia.cad.Shape;
import materia.cad.commands.CadExportHelpers;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.PlacementFrames;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.component.ComponentDescriptor.ComponentSourceKind;
import materia.component.extensions.ExtensionCapability;
import materia.assembly.AssemblyFrames;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import materia.image.ShadedMeshRenderer.ShadedRenderOptions;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.BlueprintBomDocument;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.project.drawing.AssemblyDrawingMerge;
import materia.project.drawing.AssemblyDrawingMerge.AssemblyOccurrenceAnchor;
import materia.project.drawing.AssemblyExplodePlanner;
import materia.project.drawing.AssemblyExplodePlanner.AssemblyExplodeOptions;
import materia.project.drawing.AssemblyExplodePlanner.ExplodeMode;
import materia.project.drawing.AssemblyExplodePlanner.ExplodeStep;
import materia.project.drawing.AssemblyExplodePlanner.ExplodeSubject;
import materia.project.drawing.AssemblyExplodePlanner.ExplosionTrailSegment;
import materia.project.drawing.AssemblyExplodePlanner.MateExplodeHint;
import materia.project.drawing.AssemblyDrawingMerge.AutoComposedDrawingSheet;
import materia.project.drawing.DrawingProjection.DrawingAnalyticalCircle;
import materia.project.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.project.drawing.HoleCalloutExtractor;
import materia.project.drawing.HoleCalloutExtractor.DrawingFeatureMetadata;
import std.collections.ReadonlyArray;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.text.StringBuilder;

/** Summary returned by an extension capability that exports an ADR-006 assembly as MuJoCo MJCF. */
typedef BlueprintMjcfExportSummary = {
  final byteSize:Int;
  final bodyCount:Int;
  final jointCount:Int;
}

/** Optional extension capability providing MuJoCo MJCF export without coupling core to `simkit`. */
interface BlueprintMjcfExportCapability extends ExtensionCapability {
  function exportMjcf(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledOf:(String) -> Null<CompiledBlueprint>, slug:String,
      outputPath:String):Result<BlueprintMjcfExportSummary, String>;
}

/** Shared evaluated 2D drawing geometry, analytical B-Rep circles, and parts-list snapshot for an ADR-006 assembly. */
typedef BlueprintDrawingArtifact = {
  final slug:String;
  final part:SceneArtifactPart;
  final analyticalCircles:Array<DrawingAnalyticalCircle>;
  final features:DrawingFeatureMetadata;
  final metresPerUnit:Float;
  final boundsCenter:Array<Float>;
  final title:String;
  final bomRows:Array<DrawingBomRow>;
  final explosionTrails:Array<ExplosionTrailSegment>;
  /** One anchor per parts-list row that has geometry, keyed by the row's part ID. */
  final occurrenceAnchors:Array<AssemblyOccurrenceAnchor>;
}

/** Exploded-view and balloon settings of an assembly drawing; the default is assembled, with balloons. */
typedef AssemblyDrawingExportOptions = {
  /** Radial or mate-axis separation, 0 to 1. */
  ?explode:Float,
  /** `radial`, `mate_axis` or `steps`; omitted picks `steps` when `explodeSteps` are given, else `radial`. */
  ?explodeMode:String,
  ?explodeSteps:Array<ExplodeStep>,
  ?autoBalloons:Bool
}

private typedef CachedDrawingPart = {
  final mesh:Mesh;
  final maxLocalEdgeId:Int;
  final circles:Array<DrawingAnalyticalCircle>;
  final features:DrawingFeatureMetadata;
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
    final out = StringBuilder();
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

  @:borrowed static function lookupCompiled(compiledOf:(String) -> Null<CompiledBlueprint>,
      id:String):Null<CompiledBlueprint> return compiledOf(id);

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

    final tessByHash = Map<String, Mesh>();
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
        final compiled = lookupCompiled(compiledOf, occ.id);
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

  /**
   * Tessellate every resolved occurrence in `assembly` into world-space `ShadedMeshItem`s
   * (applying optional explosion offsets and dashed 3D trail lines).
   */
  public static function buildShadedItems(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>,
      ?explodeConfig:AssemblyDrawingExportOptions):Result<Array<ShadedMeshItem>, String> {
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to render');
    }

    final tessByHash = Map<String, Mesh>();
    final paletteByComponent = Map<String, Int>();
    var nextPaletteIndex = 0;
    final items:Array<ShadedMeshItem> = [];
    final entries:Array<{occ:ResolvedOccurrence, mesh:Mesh, pose:BlueprintPose}> = [];
    final poses = Map<String, BlueprintPose>();
    final subjects:Array<ExplodeSubject> = [];
    try {
      for (occ in assembly.resolved) {
        final compiled = lookupCompiled(compiledOf, occ.id);
        if (compiled == null) {
          return Err('Occurrence #${occ.id} ("${occ.componentId}") has no compiled OCCT shape');
        }
        var localMesh = tessByHash.get(compiled.blueprintHash);
        if (localMesh == null) {
          localMesh = compiled.part.shape.tessellate(DEFAULT_DRAWING_LINEAR_DEFLECTION_MM,
            DEFAULT_DRAWING_ANGULAR_DEFLECTION_RAD);
          if (localMesh.vertexCount <= 0 || localMesh.indexCount < 3) {
            return Err('Occurrence #${occ.id} produced an empty tessellation');
          }
          tessByHash.set(compiled.blueprintHash, localMesh);
        }
        entries.push({occ: occ, mesh: localMesh, pose: occ.pose});
        poses.set(occ.id, occ.pose);
        subjects.push(poseSubject(occ, "", localMesh, occ.pose));
      }

      var offsets:Null<Array<Array<Float>>> = null;
      var trails:Array<ExplosionTrailSegment> = [];
      if (explodeConfig != null && ((explodeConfig.explode ?? 0.0) > 0.0
        || (explodeConfig.explodeSteps != null && explodeConfig.explodeSteps.length > 0))) {
        final resolvedExplode = try explodeOptions(assembly, explodeConfig, id -> poses.get(id));
        final plan = AssemblyExplodePlanner.plan(subjects, resolvedExplode);
        if (plan.unmatched.length > 0) {
          return Err('Explode steps name unknown occurrences: ${plan.unmatched.join(", ")}');
        }
        offsets = plan.offsets;
        trails = plan.trails;
      }

      var minX = Math.POSITIVE_INFINITY;
      var minY = Math.POSITIVE_INFINITY;
      var minZ = Math.POSITIVE_INFINITY;
      var maxX = Math.NEGATIVE_INFINITY;
      var maxY = Math.NEGATIVE_INFINITY;
      var maxZ = Math.NEGATIVE_INFINITY;

      for (i in 0...entries.length) {
        final entry = entries[i];
        final occ = entry.occ;
        final base = entry.pose;
        final offset = offsets != null ? offsets[i] : null;
        final ox = base.ox + (offset != null ? offset[0] : 0.0);
        final oy = base.oy + (offset != null ? offset[1] : 0.0);
        final oz = base.oz + (offset != null ? offset[2] : 0.0);
        final worldMesh = Mesh.mergeTransformed([{
          mesh: entry.mesh,
          ox: ox,
          oy: oy,
          oz: oz,
          xx: base.xx,
          xy: base.xy,
          xz: base.xz,
          yx: base.yx,
          yy: base.yy,
          yz: base.yz,
          zx: base.zx,
          zy: base.zy,
          zz: base.zz
        }]).mesh;
        for (v in 0...worldMesh.vertexCount) {
          final vx = worldMesh.vertices.getDouble(v * 24);
          final vy = worldMesh.vertices.getDouble(v * 24 + 8);
          final vz = worldMesh.vertices.getDouble(v * 24 + 16);
          if (vx < minX) minX = vx;
          if (vy < minY) minY = vy;
          if (vz < minZ) minZ = vz;
          if (vx > maxX) maxX = vx;
          if (vy > maxY) maxY = vy;
          if (vz > maxZ) maxZ = vz;
        }
        final existingIdx = paletteByComponent.get(occ.componentId);
        final colorIdx = if (existingIdx != null) {
          existingIdx;
        } else {
          final assigned = nextPaletteIndex;
          nextPaletteIndex++;
          paletteByComponent.set(occ.componentId, assigned);
          assigned;
        };
        final materialId = AssemblyMassEvaluator.authoredMaterial(occ.blueprint, occ.resolvedInputs);
        items.push(CadExportHelpers.meshToShadedItem(occ.label != "" ? occ.label : occ.id, worldMesh,
          materialId, colorIdx));
      }

      if (trails.length > 0 && Math.isFinite(minX)) {
        final dx = maxX - minX;
        final dy = maxY - minY;
        final dz = maxZ - minZ;
        final diag = Math.max(1.0, Math.sqrt(dx * dx + dy * dy + dz * dz));
        final trailItem = buildExplosionTrailItem(trails, Math.max(0.35, diag * 0.0014));
        if (trailItem != null) items.push(trailItem);
      }
      return Ok(items);
    } catch (error:Exception) {
      return Err('Shaded PNG tessellation failed: ${error.message}');
    }
  }

  public static function renderShadedPng(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>, outputPath:String,
      ?options:ShadedRenderOptions, ?backend:ShadedMeshRenderBackend,
      ?explodeConfig:AssemblyDrawingExportOptions):Result<{
        byteSize:Int,
        width:Int,
        height:Int,
        views:Array<String>,
        triangleCount:Int,
        bodyCount:Int
      }, String> {
    final items = try buildShadedItems(assembly, compiledOf, explodeConfig);
    _ = try ensureParentDirectory(outputPath);

    final rendered = try CadExportHelpers.renderShadedViewsPng(items, options, backend);
    if (Files.writeAtomic(outputPath, rendered.png) is Err(error)) {
      return Err('Could not write shaded PNG "$outputPath": ${error.describe()}');
    }
    return Ok({
      byteSize: rendered.png.length,
      width: rendered.width,
      height: rendered.height,
      views: rendered.views,
      triangleCount: rendered.triangleCount,
      bodyCount: rendered.bodyCount
    });
  }

  /** Build dashed 3D guide-line prisms connecting exploded occurrences back to their assembled origins. */
  static function buildExplosionTrailItem(trails:Array<ExplosionTrailSegment>,
      radius:Float):Null<ShadedMeshItem> {
    final segs:Array<{ax:Float, ay:Float, az:Float, bx:Float, by:Float, bz:Float}> = [];
    final dashLen = Math.max(4.0, radius * 10.0);
    final gapLen = dashLen * 0.65;
    final stride = dashLen + gapLen;
    for (t in trails) {
      final dx = t.toX - t.fromX;
      final dy = t.toY - t.fromY;
      final dz = t.toZ - t.fromZ;
      final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
      if (len < 1e-3) continue;
      final ux = dx / len;
      final uy = dy / len;
      final uz = dz / len;
      var s = 0.0;
      while (s < len) {
        final sEnd = Math.min(len, s + dashLen);
        if (sEnd - s > 0.2) {
          segs.push({
            ax: t.fromX + ux * s,
            ay: t.fromY + uy * s,
            az: t.fromZ + uz * s,
            bx: t.fromX + ux * sEnd,
            by: t.fromY + uy * sEnd,
            bz: t.fromZ + uz * sEnd
          });
        }
        s += stride;
      }
    }
    if (segs.length == 0) return null;
    final vertCount = segs.length * 8;
    final idxCount = segs.length * 24;
    final verts = std.bytes.Bytes.alloc(vertCount * 24);
    final norms = std.bytes.Bytes.alloc(vertCount * 24);
    final idxs = std.bytes.Bytes.alloc(idxCount * 4);
    var vCursor = 0;
    var iCursor = 0;
    for (seg in segs) {
      final dx = seg.bx - seg.ax;
      final dy = seg.by - seg.ay;
      final dz = seg.bz - seg.az;
      final len = Math.sqrt(dx * dx + dy * dy + dz * dz);
      final ux = dx / len;
      final uy = dy / len;
      final uz = dz / len;
      final rx = Math.abs(uz) < 0.9 ? 0.0 : 1.0;
      final ry = 0.0;
      final rz = Math.abs(uz) < 0.9 ? 1.0 : 0.0;
      var px = uy * rz - uz * ry;
      var py = uz * rx - ux * rz;
      var pz = ux * ry - uy * rx;
      final pLen = Math.sqrt(px * px + py * py + pz * pz);
      px /= pLen;
      py /= pLen;
      pz /= pLen;
      final qx = uy * pz - uz * py;
      final qy = uz * px - ux * pz;
      final qz = ux * py - uy * px;
      final dirs = [
        [px, py, pz],
        [qx, qy, qz],
        [-px, -py, -pz],
        [-qx, -qy, -qz]
      ];
      final base = vCursor;
      for (k in 0...4) {
        final nx = dirs[k][0];
        final ny = dirs[k][1];
        final nz = dirs[k][2];
        final offA = (base + k) * 24;
        verts.setDouble(offA, seg.ax + nx * radius);
        verts.setDouble(offA + 8, seg.ay + ny * radius);
        verts.setDouble(offA + 16, seg.az + nz * radius);
        norms.setDouble(offA, nx);
        norms.setDouble(offA + 8, ny);
        norms.setDouble(offA + 16, nz);
        final offB = (base + 4 + k) * 24;
        verts.setDouble(offB, seg.bx + nx * radius);
        verts.setDouble(offB + 8, seg.by + ny * radius);
        verts.setDouble(offB + 16, seg.bz + nz * radius);
        norms.setDouble(offB, nx);
        norms.setDouble(offB + 8, ny);
        norms.setDouble(offB + 16, nz);
      }
      vCursor += 8;
      for (k in 0...4) {
        final next = (k + 1) % 4;
        final a0 = base + k;
        final a1 = base + next;
        final b0 = base + 4 + k;
        final b1 = base + 4 + next;
        idxs.setInt32(iCursor * 4, a0);
        idxs.setInt32((iCursor + 1) * 4, b0);
        idxs.setInt32((iCursor + 2) * 4, b1);
        idxs.setInt32((iCursor + 3) * 4, a0);
        idxs.setInt32((iCursor + 4) * 4, b1);
        idxs.setInt32((iCursor + 5) * 4, a1);
        iCursor += 6;
      }
    }
    return {
      label: "explosion-trails",
      vertices: verts,
      normals: norms,
      indices: idxs,
      edgeSegments: null,
      vertexCount: vertCount,
      indexCount: idxCount,
      r: 0.22,
      g: 0.30,
      b: 0.42,
      metallic: 0.0,
      roughness: 0.9
    };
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
    final out = StringBuilder();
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
    final portsByBodyId = Map<String, Map<String, BlueprintPose>>();
    for (occ in assembly.resolved) {
      final compiled = lookupCompiled(compiledOf, occ.id);
      if (compiled == null) continue;
      final bodyPorts = Map<String, BlueprintPose>();
      for (portName => resolvedPort in compiled.ports) {
        bodyPorts.set(portName, resolvedPort.pose);
      }
      portsByBodyId.set(occ.id, bodyPorts);
    }
    // A face that cannot be found leaves its mate unsolved; `blueprint.edit` and `inspect` report it by name.
    _ = BlueprintCompiler.addMateFacePorts(assembly, portsByBodyId,
      id -> lookupCompiled(compiledOf, id)?.part?.shape);
    return portsByBodyId;
  }

  /** Build canonical `DrawingBomRow` rows from `assembly.billOfMaterials()` (falling back to occurrences). */
  public static function buildDrawingBomRows(assembly:EvaluatedAssembly,
      ?compiledOf:(String) -> Null<CompiledBlueprint>):Array<DrawingBomRow> {
    final occurrenceMass = Map<String, Float>();
    if (compiledOf != null) {
      for (occ in assembly.resolved) {
        final mass = occurrenceMassKg(occ, lookupCompiled(compiledOf, occ.id));
        if (mass != null) occurrenceMass.set(occ.id, mass);
      }
    }
    final rows:Array<DrawingBomRow> = [];
    final bomLines = assembly.billOfMaterials();
    // An occurrence counted on several rows has no mass of its own to give any one of them.
    final counted = Map<String, Bool>();
    for (line in bomLines) {
      for (source in line.sources) {
        if (counted.exists(source)) occurrenceMass.remove(source);
        counted.set(source, true);
      }
    }
    if (bomLines.length > 0) {
      for (i in 0...bomLines.length) {
        final line = bomLines[i];
        final qtyStr = AssemblyDrawingMerge.formatQuantity(line.quantity);
        final unitTrim = line.unit.trim();
        final qtyDisplay = (unitTrim != "" && unitTrim != "ea") ? '$qtyStr $unitTrim' : qtyStr;
        rows.push(DrawingBomRow('${i + 1}', line.partNumber,
          AssemblyDrawingMerge.truncateText(line.description, MAX_DRAWING_BOM_DESC_CHARS), qtyDisplay, "",
          unitMassText(line.sources, line.quantity, occurrenceMass)));
      }
      return rows;
    }

    final counts = Map<String, {partId:String, desc:String, qty:Int}>();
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
        rows.push(DrawingBomRow('${i + 1}', entry.partId,
          AssemblyDrawingMerge.truncateText(entry.desc, MAX_DRAWING_BOM_DESC_CHARS), '${entry.qty}', "",
          unitMassText([for (occ in assembly.resolved) if (occ.componentId == entry.partId) occ.id], entry.qty,
          occurrenceMass)));
      }
    }
    return rows;
  }

  /**
   * The mass of one occurrence in kg: what it states, else its exact solid volume at its material's density. A
   * sub-assembly mixes materials, so only its stated mass counts.
   */
  static function occurrenceMassKg(occ:ResolvedOccurrence, compiled:Null<CompiledBlueprint>):Null<Float> {
    final bp = occ.blueprint;
    final stated = AssemblyMassEvaluator.statedMassKg(bp, occ.resolvedInputs);
    if (stated != null) return stated;
    if (compiled == null || occ.sourceKind == ComponentSourceKind.Assembly) return null;
    try {
      final density = AssemblyMassEvaluator.densityKgM3(bp, occ.resolvedInputs, DEFAULT_DENSITY_KG_M3);
      final mass = compiled.part.shape.volume() * 1e-9 * density;
      return mass > 0.0 ? mass : null;
    } catch (_:Exception) {
      return null;
    }
  }

  /** Mass of one unit of a parts-list row, empty unless every source is an occurrence of known mass. */
  static function unitMassText(sources:ReadonlyArray<String>, quantity:Float,
      occurrenceMass:Map<String, Float>):String {
    var total = 0.0;
    for (source in sources) {
      final mass = occurrenceMass.get(source);
      if (mass == null) return "";
      total += mass;
    }
    return total > 0.0 && quantity > 0.0 ? AssemblyDrawingMerge.formatQuantity(total / quantity) : "";
  }

  /** The occurrences each row of `buildDrawingBomRows` counts, in row order. */
  static function bomRowSources(assembly:EvaluatedAssembly, rows:Array<DrawingBomRow>):Array<Array<String>> {
    final lines = assembly.billOfMaterials();
    if (lines.length > 0) return [for (line in lines) [for (source in line.sources) source]];
    return [for (row in rows) [for (occ in assembly.resolved) if (occ.componentId == row.partId) occ.id]];
  }

  /** One hint per mated occurrence: `from` carries `to`, unless only `to` is grounded. */
  static function mateExplodeHints(assembly:EvaluatedAssembly,
      poseOf:(String) -> Null<BlueprintPose>):Array<MateExplodeHint> {
    final parents = Map<String, {parent:String, port:String, mate:AssemblyMate}>();
    final order:Array<String> = [];
    for (mate in assembly.mates) {
      final from = mate.from.splitOnce(".");
      final to = mate.to.splitOnce(".");
      if (from == null || to == null) continue;
      var parent = from;
      var child = to;
      if (assembly.occurrence(to.before.trim())?.grounded == true
        && assembly.occurrence(from.before.trim())?.grounded != true) {
        parent = to;
        child = from;
      }
      final id = child.before.trim();
      if (parents.exists(id)) continue;
      parents.set(id, {parent: parent.before.trim(), port: parent.after.trim(), mate: mate});
      order.push(id);
    }

    final hints:Array<MateExplodeHint> = [];
    for (id in order) {
      final link = parents.get(id);
      if (link == null) continue;
      final parentPose = poseOf(link.parent);
      if (parentPose == null) continue;
      final port = assembly.resolvedPortPose(link.parent, link.port);
      final joint = port == null ? parentPose : parentPose.compose(port);
      final axis = joint.transformVector(link.mate.axisX, link.mate.axisY, link.mate.axisZ);
      var depth = 1;
      var above = link.parent;
      while (depth <= order.length) {
        final next = parents.get(above);
        if (next == null) break;
        above = next.parent;
        depth++;
      }
      hints.push(MateExplodeHint(id, link.parent, axis.x, axis.y, axis.z, depth));
    }
    return hints;
  }

  static function explodeOptions(assembly:EvaluatedAssembly, options:Null<AssemblyDrawingExportOptions>,
      poseOf:(String) -> Null<BlueprintPose>):Result<AssemblyExplodeOptions, String> {
    final steps = options?.explodeSteps ?? [];
    final factor = options?.explode ?? 0.0;
    if (!Math.isFinite(factor) || factor < 0.0 || factor > 1.0) return Err('Explode factor must be 0 to 1');
    final requested = options?.explodeMode;
    var mode = steps.length > 0 ? ExplodeMode.Steps : ExplodeMode.Radial;
    if (requested != null && requested != "") {
      final parsed = ExplodeMode.fromRaw(requested);
      if (parsed == null) return Err('Unknown explode mode "$requested" (radial, mate_axis or steps)');
      mode = parsed;
    }
    final mates = mode == ExplodeMode.MateAxis ? mateExplodeHints(assembly, poseOf) : [];
    return Ok(AssemblyExplodeOptions(mode, factor, steps, mates));
  }

  /** One planner subject from an occurrence's local mesh and its full pose, which may be mirrored. */
  static function poseSubject(occ:ResolvedOccurrence, itemNumber:String, mesh:Mesh,
      p:BlueprintPose):ExplodeSubject {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    for (v in 0...mesh.vertexCount) {
      final x = mesh.vertices.getDouble(v * 24);
      final y = mesh.vertices.getDouble(v * 24 + 8);
      final z = mesh.vertices.getDouble(v * 24 + 16);
      final wx = p.ox + p.xx * x + p.yx * y + p.zx * z;
      final wy = p.oy + p.xy * x + p.yy * y + p.zy * z;
      final wz = p.oz + p.xz * x + p.yz * y + p.zz * z;
      minX = Math.min(minX, wx);
      minY = Math.min(minY, wy);
      minZ = Math.min(minZ, wz);
      maxX = Math.max(maxX, wx);
      maxY = Math.max(maxY, wy);
      maxZ = Math.max(maxZ, wz);
    }
    // Explosion only translates, so the planner's frame carries the position alone.
    final frame = AssemblyFrames.withTranslation(AssemblyFrames.identity(), p.ox, p.oy, p.oz);
    return ExplodeSubject(occ.id, occ.componentId, itemNumber, frame, (minX + maxX) * 0.5, (minY + maxY) * 0.5,
      (minZ + maxZ) * 0.5, minX, minY, minZ, maxX, maxY, maxZ);
  }

  /**
   * Extract exact analytical circular B-Rep edges (`GeomAbs_Circle`) from `shape` with deterministic
   * `defer` cleanup of every temporary OCCT edge handle (zero native handle leaks).
   */
  public static function extractAnalyticalCircles(shape:Shape, edgeIdOffset:Int = 0,
      ?pose:BlueprintPose):Array<DrawingAnalyticalCircle> {
    final circles = CadExportHelpers.extractAnalyticalCircles(shape, edgeIdOffset);
    if (pose == null) return circles;
    return [for (circle in circles) transformAnalyticalCircle(circle, pose, 0)];
  }

  /**
   * Extract a single-source 2D mechanical drawing snapshot (hash-deduplicated OCCT tessellation,
   * exact world-space analytical B-Rep circles, world-space bounding center, and parts-list rows)
   * for `assembly`.
   */
  public static function extractDrawingSource(assembly:EvaluatedAssembly, slug:String,
      compiledOf:(String) -> Null<CompiledBlueprint>,
      ?poseOf:(ResolvedOccurrence) -> BlueprintPose,
      ?options:AssemblyDrawingExportOptions):Result<BlueprintDrawingArtifact, String> {
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to project');
    }
    final cachedByHash = Map<String, CachedDrawingPart>();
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
    final worldFeatureGroups:Array<DrawingFeatureMetadata> = [];
    var edgeIdBase = 0;
    try {
      final bomRows = buildDrawingBomRows(assembly, compiledOf);
      final rowSources = bomRowSources(assembly, bomRows);
      final itemNumbers = Map<String, String>();
      for (i in 0...bomRows.length) {
        for (source in rowSources[i]) itemNumbers.set(source, bomRows[i].item);
      }
      final parts:Array<{cached:CachedDrawingPart, pose:BlueprintPose}> = [];
      final poses = Map<String, BlueprintPose>();
      final subjects:Array<ExplodeSubject> = [];
      for (occ in assembly.resolved) {
        final compiled = lookupCompiled(compiledOf, occ.id);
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
          final localFeatures = extractOccurrenceFeatures(occ);
          cached = {mesh: mesh, maxLocalEdgeId: maxLocalEdgeId, circles: localCircles, features: localFeatures};
          cachedByHash.set(compiled.blueprintHash, cached);
        }
        final p = poseOf != null ? poseOf(occ) : occ.pose;
        parts.push({cached: cached, pose: p});
        poses.set(occ.id, p);
        subjects.push(poseSubject(occ, itemNumbers.get(occ.id) ?? "", cached.mesh, p));
      }
      final explode = try explodeOptions(assembly, options, id -> poses.get(id));
      final plan = AssemblyExplodePlanner.plan(subjects, explode);
      if (plan.unmatched.length > 0) {
        return Err('Explode steps name unknown occurrences: ${plan.unmatched.join(", ")}');
      }
      for (i in 0...parts.length) {
        final cached = parts[i].cached;
        final base = parts[i].pose;
        final offset = plan.offsets[i];
        final p = BlueprintPose(base.ox + offset[0], base.oy + offset[1], base.oz + offset[2], base.xx, base.xy,
          base.xz, base.yx, base.yy, base.yz, base.zx, base.zy, base.zz);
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
        if (HoleCalloutExtractor.hasFeatures(cached.features)) {
          worldFeatureGroups.push(HoleCalloutExtractor.transformMetadata(cached.features, {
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
          }));
        }
        if (cached.maxLocalEdgeId >= 0) edgeIdBase += cached.maxLocalEdgeId + 1;
      }
      if (items.length == 0) {
        return Err('Assembly "${assembly.name}" has no compiled occurrences to project');
      }
      final anchors:Array<AssemblyOccurrenceAnchor> = [];
      for (i in 0...bomRows.length) {
        final row = bomRows[i];
        final index = subjects.findIndex(subject -> rowSources[i].contains(subject.occurrenceId));
        if (index < 0) continue;
        final subject = subjects[index];
        final offset = plan.offsets[index];
        anchors.push(AssemblyOccurrenceAnchor(row.item, row.partId, subject.anchorX + offset[0],
          subject.anchorY + offset[1], subject.anchorZ + offset[2]));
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
        features: HoleCalloutExtractor.merge(worldFeatureGroups),
        metresPerUnit: 0.001,
        boundsCenter: center,
        title: assembly.name,
        bomRows: bomRows,
        explosionTrails: plan.trails,
        occurrenceAnchors: anchors
      });
    } catch (error:Exception) {
      return Err('Drawing tessellation failed: ${error.message}');
    }
  }

  /** Compose a multi-view 2D engineering drawing sheet with auto-fit A3/A2 fallback and BOM table. */
  public static function composeDrawingSheet(assembly:EvaluatedAssembly, slug:String,
      compiledOf:(String) -> Null<CompiledBlueprint>,
      ?poseOf:(ResolvedOccurrence) -> BlueprintPose,
      ?options:AssemblyDrawingExportOptions):Result<AutoComposedDrawingSheet, String> {
    final extracted = try extractDrawingSource(assembly, slug, compiledOf, poseOf, options);
    return AssemblyDrawingMerge.composeAutoSheet(extracted.part, extracted.metresPerUnit, extracted.boundsCenter,
      assembly.name, extracted.bomRows, {
        analyticalCircles: extracted.analyticalCircles,
        features: extracted.features,
        explosionTrails: extracted.explosionTrails,
        occurrenceAnchors: extracted.occurrenceAnchors,
        autoBalloons: options?.autoBalloons ?? true
      });
  }

  static function extractOccurrenceFeatures(occ:ResolvedOccurrence):DrawingFeatureMetadata {
    final bp = occ.blueprint;
    if (bp == null) return HoleCalloutExtractor.empty();
    final hxon = bp.hxonSource();
    return hxon != null ? HoleCalloutExtractor.extractFromHxonPart(hxon.source, hxon.params)
      : HoleCalloutExtractor.empty();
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
    final sx = c.sx ?? 0.0;
    final sy = c.sy ?? 0.0;
    final sz = c.sz ?? 0.0;
    final mx = c.mx ?? 0.0;
    final my = c.my ?? 0.0;
    final mz = c.mz ?? 0.0;
    final ex = c.ex ?? 0.0;
    final ey = c.ey ?? 0.0;
    final ez = c.ez ?? 0.0;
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
