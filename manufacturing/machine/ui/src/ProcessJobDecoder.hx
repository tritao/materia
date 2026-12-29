package materia.machine.ui;

import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import app.headless.ProjectArtifactLoader.ArtifactJobContext;
import materia.assembly.AssemblyDefinition;
import materia.material.MaterialLibrary;
import materia.process.foam.StockSource;
import materia.process.foam.WireCutJob;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.scene.SceneObjectData;
import materia.toolpath.foam.WireCuttingArtifact;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.machining.SceneArtifactProgram;
import materia.toolpath.motion.CncJob;
import materia.toolpath.motion.CncJob.CncJobStock;
import materia.toolpath.printing.PrintingArtifact;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;
import std.bytes.Bytes;

private typedef ArtifactIndexedMesh = {positions:Array<Float>, indices:Array<Int>};

private class DecodedProcessJobs {
  public var cnc:Null<CncJob> = null;
  public var wire:Null<WireCutJob> = null;
  public var printing:Null<SceneArtifactPrinting> = null;

  public function new() {}
}

/** Decodes manufacturing process jobs (machining, printing, wire-cutting) from loaded scene artifacts. */
class ProcessJobDecoder {
  public static inline final DECODER_ID = "materia.machine.process-jobs";

  /** Registers this decoder with `ProjectArtifactLoader`; safe to call repeatedly. */
  public static function register():Void
    ProjectArtifactLoader.registerJobDecoder(DECODER_ID, decodeInto);

  static function jobsOf(generated:GeneratedAssemblyScene):Null<DecodedProcessJobs>
    return generated.processJobs.get(DECODER_ID) as? DecodedProcessJobs;

  /** Reads the decoded CNC machining job carried by `generated`, or null. */
  public static function cncJob(generated:GeneratedAssemblyScene):Null<CncJob>
    return jobsOf(generated)?.cnc;

  /** Replaces or clears the decoded CNC machining job carried by `generated`. */
  public static function setCncJob(generated:GeneratedAssemblyScene, job:Null<CncJob>):Void {
    final existing = jobsOf(generated);
    if (existing != null) {
      existing.cnc = job;
      return;
    }
    if (job == null) return;
    final created = DecodedProcessJobs();
    created.cnc = job;
    generated.processJobs.set(DECODER_ID, created);
  }

  /** Reads the decoded hot-wire cutting job carried by `generated`, or null. */
  public static function wireJob(generated:GeneratedAssemblyScene):Null<WireCutJob>
    return jobsOf(generated)?.wire;

  /** Reads the decoded 3D printing job carried by `generated`, or null. */
  public static function printJob(generated:GeneratedAssemblyScene):Null<SceneArtifactPrinting>
    return jobsOf(generated)?.printing;

  /** Decodes machining, printing, and wire-cutting extension records into `context.generated.processJobs`. */
  public static function decodeInto(context:ArtifactJobContext):Void {
    final cnc = machiningJob(context.artifact, context.records, context.scale, context.programReader,
      context.assemblyDefinition);
    final printing = PrintingArtifact.printing(context.artifact.extensions);
    final wire = wireCutJob(context.artifact, context.assemblyDefinition, context.scale);
    if (cnc == null && printing == null && wire == null) return;
    final jobs = DecodedProcessJobs();
    jobs.cnc = cnc;
    jobs.printing = printing;
    jobs.wire = wire;
    context.generated.processJobs.set(DECODER_ID, jobs);
  }

  /**
   * The machining job the generator made with its machine, ready to run: meshes in metres in the
   * stock part's frame and the tool table as tools. Parts the tool may enter (the stock, and those
   * the job sacrifices) do not collide: the stock simulation cuts and reports what touches them,
   * where physical contact would only stop the tool going in.
   */
  public static function machiningJob(artifact:SceneArtifactData,
      records:Array<SceneObjectData>,
      scale:Float,
      programReader:Null<(String) -> Bytes>,
      ?definition:AssemblyDefinition):Null<CncJob> {
    final machining = MachiningArtifact.machining(artifact.extensions);
    if (machining == null) return null;
    final stockSources:Array<CncJobStock> = [
      for (source in resolveStocks(artifact, definition ?? artifact.assemblyDefinition,
        machining.stocks, scale)) {
          occurrence: source.occurrence,
          minimum: source.minimum,
          maximum: source.maximum,
          center: source.center,
          density: source.density,
          mesh: source.mesh
        }
    ];
    final entered = machining.sacrificial == null ? [] : machining.sacrificial.copy();
    for (stock in machining.stocks) entered.push(stock);
    for (id in entered) {
      for (record in records) {
        if (record.id == "project:" + id) record.collisionEnabled = false;
      }
    }
    final target = machining.target;
    return {setupJoints: machining.setupJoints, kinematicPreview: machining.kinematicPreview,
      mission: machining.mission, source: SceneArtifactProgram.resolve(machining,
      programReader), axes: machining.axes, rotaryAxis: machining.rotaryAxis, spindle: machining.spindle,
      channelScope: machining.channelScope,
      workOffset: machining.workOffset, workOffsets: machining.workOffsets, stockSpacing: machining.stockSpacing,
      targets: machining.targets == null ? null : [for (entry in machining.targets) {
        final mesh = partMesh(artifact, entry.part, scale);
        final c = Math.cos(entry.angle);
        final s = Math.sin(entry.angle);
        final positions:Array<Float> = [];
        for (i in 0...(mesh.positions.length / 3).toInt()) {
          final x = mesh.positions[i * 3];
          final y = mesh.positions[i * 3 + 1];
          positions.push(c * x - s * y + entry.position[0]);
          positions.push(s * x + c * y + entry.position[1]);
          positions.push(mesh.positions[i * 3 + 2] + entry.position[2]);
        }
        {
          id: entry.id, stock: entry.stock, positions: positions, indices: mesh.indices
        };
      }], loop: machining.loop == true, tools: [for (tool in machining.tools) Tool.shaped(tool.number,
        tool.length,
        CutterProfile.decode(tool.profile))], stocks: machining.stocks.copy(),
        stockSources: stockSources, target: target == null ? null : partMesh(artifact, target, scale),
        toolPart: machining.toolPart, loadedTool: machining.loadedTool, controller: machining.controller,
        controllerId: machining.controllerId, powerUpOffsets: machining.powerUpOffsets,
        powerUpSideOffsets: machining.powerUpSideOffsets,
        loadPosition: machining.loadPosition?.copy()};
  }

  static function partMesh(artifact:SceneArtifactData, id:String, scale:Float):ArtifactIndexedMesh {
    final mesh = artifactMesh([for (part in artifact.parts) if (part.id == id) part][0]);
    return {positions: [for (value in mesh.positions) value * scale], indices: mesh.indices};
  }

  static function wireCutJob(artifact:SceneArtifactData,
      definition:Null<AssemblyDefinition>, scale:Float):Null<WireCutJob> {
    final job = WireCuttingArtifact.wireCutting(artifact.extensions);
    if (job == null) return null;
    final target = job.program.target;
    return {
      specification: job,
      stockSources: resolveStocks(artifact, definition, job.program.stocks, scale),
      target: target == null ? null : partMesh(artifact, target, scale)
    };
  }

  static function resolveStocks(artifact:SceneArtifactData, definition:Null<AssemblyDefinition>,
      ids:Array<String>, scale:Float):Array<StockSource> {
    final stockSources:Array<StockSource> = [];
    for (stock in ids) {
      final occurrences = definition == null ? [] : [for (item in definition.occurrences) if (item.id == stock) item];
      if (occurrences.length != 1) throw 'Process stock "$stock" must be one assembly occurrence';
      final component = [for (part in artifact.parts) if (part.id == occurrences[0].definition) part];
      if (component.length != 1) throw 'Process stock "$stock" has no unique geometry definition';
      final stockPart = component[0];
      final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
      final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
      for (vertex in 0...stockPart.vertexCount) {
        for (axis in 0...3) {
          final coordinate = stockPart.vertices.getDouble(vertex * 24 + axis * 8);
          low[axis] = Math.min(low[axis], coordinate);
          high[axis] = Math.max(high[axis], coordinate);
        }
      }
      final materialId = stockPart.materialId;
      final density = stockPart.materialDensity;
      final material = materialId ?? "neutral";
      stockSources.push({
        occurrence: stock,
        minimum: [for (value in low) value * scale],
        maximum: [for (value in high) value * scale],
        center: [for (axis in 0...3)(low[axis] + high[axis]) * 0.5 * scale],
        density: density ?? MaterialLibrary.require(material).physical.density,
        mesh: partMesh(artifact, stockPart.id, scale)
      });
    }
    return stockSources;
  }

  /** An artifact part's triangles, with vertices at the same place welded into one. */
  static function artifactMesh(part:SceneArtifactPart):ArtifactIndexedMesh {
    final corners:Array<Float> = [];
    for (index in 0...part.indexCount) {
      final vertex = part.indices.getInt32(index * 4);
      for (axis in 0...3) corners.push(part.vertices.getDouble(vertex * 24 + axis * 8));
    }
    return welded(corners, part.id);
  }

  /** Triangle corners (xyz each) as an indexed mesh: corners at the same place become one vertex. */
  static function welded(corners:Array<Float>, source:String):ArtifactIndexedMesh {
    final positions:Array<Float> = [];
    final indices:Array<Int> = [];
    final byCorner = Map<String, Int>();
    for (corner in 0...(corners.length / 3).toInt()) {
      final x = corners[corner * 3];
      final y = corners[corner * 3 + 1];
      final z = corners[corner * 3 + 2];
      if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) throw 'Mesh $source has a non-finite vertex';
      final key = '$x,$y,$z';
      var index = byCorner.get(key);
      if (index == null) {
        index = (positions.length / 3).toInt();
        byCorner.set(key, index);
        positions.push(x);
        positions.push(y);
        positions.push(z);
      }
      indices.push(index);
    }
    return {positions: positions, indices: indices};
  }
}
