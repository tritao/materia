package materia.toolpath.motion;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.session.AssemblyRobot;
import materia.process.session.SessionBuildContext;
import materia.process.session.SimulationAssemblyParts;
import materia.process.session.SimulationAssemblyParts.SimulationAssemblyPart;
import materia.robot.simulation.Simulation;
import materia.spatial.Transform3;
import materia.toolpath.motion.CncJob.CncJobStock;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.Tool;

typedef CncCompletedStock = {
  occurrence:String,
  removedVolume:Float,
  rawVolume:Float,
  finishedMass:Float,
  targetMass:Float,
  massError:Float,
  leftover:Float,
  gouge:Float,
  rapidContacts:Int,
  collisions:Int
};

/**
 * Manages simulated CNC stock sources, active cutting volume tracking,
 * background preview meshing, and finished-mass persistence.
 */
class CncStockController {
  /** Stock geometry goes to the scene at most this often, in simulated seconds. */
  static inline final STOCK_REFRESH = 0.1;
  /** Ray spacing of the simulated stock, in metres. */
  internal static inline final STOCK_SPACING = 0.0005;

  final sources:Map<String, {part:SimulationAssemblyPart, source:CncJobStock}> = Map();
  final allStocks:Array<MachiningStock> = [];
  internal final completed:Array<CncCompletedStock> = [];
  internal var showStock:Bool = true;
  var stockObject:Null<String> = null;
  var activeOccurrence:Null<String> = null;
  var activeRawVolume:Float = 0.0;
  internal var active:Null<MachiningStock> = null;
  internal var shown:Null<MachiningStock> = null;
  var shownAt = Math.NEGATIVE_INFINITY;
  internal var cuttingSeconds:Float = 0.0;
  internal var meshingSeconds:Float = 0.0;
  var commandedKind:MoveKind = MoveKind.Rapid;
  var commandedOp = -1;
  var commandedProvenance = Provenance(0, 0, 0);

  internal function new() {}

  internal function registerSources(job:CncJob,
      assemblyParts:SimulationAssemblyParts,
      interfaceManaged:Bool):Void {
    if (job.stocks == null || job.stockSources == null || job.stockSources.length
      != job.stocks.length) {
      throw "CNC job stock occurrences and generated stock geometry do not match";
    }
    for (source in job.stockSources) {
      if (!job.stocks.contains(source.occurrence) || sources.exists(source.occurrence))
        throw 'CNC stock geometry has an unexpected occurrence "${source.occurrence}"';
      final part = assemblyParts.get("project:" + source.occurrence);
      if (interfaceManaged
        && !part.freeObject) {
        throw 'Robot-tended CNC stock "${source.occurrence}" must be a free dynamic part';
      }
      sources.set(source.occurrence, {part: part, source: source});
    }
  }

  /** Selects the unique free blank inside the same oriented volume sampled by the vise sensor. */
  internal function stockAtPresenceInput(job:CncJob,
      robot:AssemblyRobot,
      simulation:Simulation,
      machineRobotIndex:Int,
      presenceSensorId:String):String {
    var sensor:Null<materia.robot.runtime.RobotRuntimeSensorBlueprint> = null;
    for (candidate in robot.blueprint.sensors) {
      if (candidate.id == presenceSensorId) sensor = candidate;
    }
    if (sensor == null || sensor.kind != "presence_input"
      || sensor.link < 0) {
      throw 'CNC part-presence input "$presenceSensorId" has no live sensor mount';
    }
    final range = sensor.maxRange;
    if (!Math.isFinite(range)
      || range <= 0.0) {
      throw 'CNC part-presence input "$presenceSensorId" has no positive sensing range';
    }
    final mount = AssemblyRobot.compose(simulation.linkPose(machineRobotIndex, sensor.link),
      AssemblyFrame(sensor.position.get(0), sensor.position.get(1), sensor.position.get(2), sensor.rotation.get(0),
      sensor.rotation.get(1), sensor.rotation.get(2), sensor.rotation.get(3)));
    final direction = AssemblyRobot.rotate(mount.rotation, [0.0, 0.0, 1.0]);
    final center = [for (axis in 0...3) mount.position[axis] + direction[axis] * range * 0.5];
    final volume = Transform3(center[0],
      center[1],
      center[2],
      mount.rotation[0],
      mount.rotation[1],
      mount.rotation[2],
      mount.rotation[3]);
    final halfExtents = [range, range, range * 0.5];
    var selected:Null<String> = null;
    for (occurrence in job.stocks) {
      final candidate = sources.get(occurrence);
      if (candidate == null) throw 'CNC stock "$occurrence" has no simulated body';
      if (candidate.part.overlapsVolume(volume, halfExtents)) {
        if (selected
          != null) {
          throw 'More than one CNC blank overlaps the vise part-presence volume: "$selected" and "$occurrence"';
        }
        selected = occurrence;
      }
    }
    if (selected == null) throw 'No CNC blank overlaps the vise part-presence volume "$presenceSensorId"';
    return selected;
  }

  /** Keep target identities in the job; compare the union for this blank without extra full-sheet grids. */
  static function targetForStock(job:CncJob,
      occurrence:String):Null<{positions:Array<Float>, indices:Array<Int>}> {
    if (job.targets == null) return job.target;
    final positions:Array<Float> = [], indices:Array<Int> = [];
    for (target in job.targets) {
      if (target.stock == occurrence) {
        final base = (positions.length / 3).toInt();
        for (value in target.positions) positions.push(value);
        for (index in target.indices) indices.push(base + index);
      }
    }
    return indices.length == 0 ? null : {positions: positions, indices: indices};
  }

  internal function activate(job:CncJob,
      occurrence:String,
      loadedTool:Int,
      toolsByNumber:Map<Int, Tool>,
      spindlePart:SimulationAssemblyPart):Void {
    if (active != null) throw 'CNC stock "$activeOccurrence" is still active at the next cycle start';
    final selected = sources.get(occurrence);
    if (selected == null) throw 'CNC job selected undeclared stock "$occurrence"';
    final source = selected.source;
    final cut = MachiningStock(source.minimum,
      source.maximum,
      source.center,
      job.stockSpacing ?? STOCK_SPACING,
      selected.part,
      spindlePart, {
        targetMesh: targetForStock(job, occurrence),
        stockMesh: source.mesh
      });
    if (loadedTool >= 0) cut.load(toolsByNumber.get(loadedTool));
    shown = cut;
    active = cut;
    activeOccurrence = occurrence;
    stockObject = "project:" + occurrence;
    shownAt = Math.NEGATIVE_INFINITY;
    activeRawVolume = cut.stock.volume();
    allStocks.push(cut);
    commandedKind = MoveKind.Rapid;
    commandedOp = -1;
    commandedProvenance = Provenance(0, 0, 0);
  }

  internal function follow(at:{op:Int, distance:Float},
      provenance:Null<Provenance>,
      hasContinuation:Bool,
      kindBySource:Map<Provenance, MoveKind>):Void {
    final cutting = active;
    if (cutting == null) return;
    final clock = std.time.Clock.unixTime();
    // Restart approaches are authored MoveL feeds, with no original G-code
    // provenance. Preserve that cutting mode while feeding back into the cut.
    final kind = if (hasContinuation && at.op < 0) MoveKind.Cut else if (provenance == null) null
      else kindBySource.get(provenance);
    final now = kind ?? MoveKind.Rapid;
    final nowProvenance = provenance ?? Provenance(0, 0, 0);
    if ((commandedKind == MoveKind.Rapid || commandedKind == MoveKind.Link || commandedKind == MoveKind.Retract)
      && now != MoveKind.Rapid && now != MoveKind.Link && now != MoveKind.Retract) {
      cutting.follow(now,
        at.op,
        nowProvenance);
    }
    else {
      cutting.follow(commandedKind, commandedOp, commandedProvenance);
    }
    commandedKind = now;
    commandedOp = at.op;
    commandedProvenance = nowProvenance;
    cuttingSeconds += std.time.Clock.unixTime() - clock;
  }

  /** Persists the finished contour and the matching inertial mass on the blank occurrence. */
  internal function finish(project:SessionBuildContext):Void {
    final cut = active;
    final occurrence = activeOccurrence;
    if (cut == null || occurrence == null) return;
    final selected = sources.get(occurrence);
    if (selected == null) throw 'Finished CNC stock "$occurrence" lost its physical definition';
    final geometry = cut.geometry();
    project.runtimeGeometry().setRuntimeGeometry("project:" + occurrence, geometry);
    final finishedMass = cut.stock.volume() * selected.source.density;
    selected.part.setMass(finishedMass);
    final targetMass = cut.target == null ? 0.0 : cut.target.volume() * selected.source.density;
    final massError = targetMass <= 0.0 ? 0.0 : Math.abs(finishedMass - targetMass) / targetMass;
    final deviation = cut.target == null ? {
      leftover: 0.0, gouge: 0.0
    } : cut.deviation();
    completed.push({
      occurrence: occurrence,
      removedVolume: cut.removed,
      rawVolume: activeRawVolume,
      finishedMass: finishedMass,
      targetMass: targetMass,
      massError: massError,
      leftover: deviation.leftover,
      gouge: deviation.gouge,
      rapidContacts: cut.rapidContacts,
      collisions: cut.collisions
    });
    active = null;
    activeOccurrence = null;
    activeRawVolume = 0.0;
  }

  internal function present(project:SessionBuildContext, simulationTime:Float):Void {
    final cut = shown;
    final id = stockObject;
    if (cut == null || id == null || !showStock) return;
    final clock = std.time.Clock.unixTime();
    final chunks = cut.takePreview();
    if (chunks != null) project.runtimeGeometry().setRuntimeGeometryParts(id, cut.previewChunks(), chunks);
    if (cut.hasChanged() && (simulationTime - shownAt >= STOCK_REFRESH || simulationTime < shownAt)
      && cut.refreshPreview()) {
      shownAt = simulationTime;
    }
    meshingSeconds += std.time.Clock.unixTime() - clock;
  }

  internal function reset(project:SessionBuildContext, stockOccurrences:Array<String>):Void {
    for (cut in allStocks) cut.dispose();
    allStocks.splice(0, allStocks.length);
    for (occurrence in stockOccurrences) project.runtimeGeometry().clearRuntimeGeometry("project:" + occurrence);
    shown = null;
    active = null;
    activeOccurrence = null;
    activeRawVolume = 0.0;
    stockObject = null;
    shownAt = Math.NEGATIVE_INFINITY;
    completed.splice(0, completed.length);
  }

  internal function dispose(project:SessionBuildContext,
      stockOccurrences:Array<String>,
      releases:Null<Array<() -> Void>>):Void {
    for (cut in allStocks) {
      if (releases == null) cut.dispose();
      else releases.push(() -> cut.dispose());
    }
    allStocks.splice(0, allStocks.length);
    shown = null;
    active = null;
    activeOccurrence = null;
    for (occurrence in stockOccurrences) project.runtimeGeometry().clearRuntimeGeometry("project:" + occurrence);
  }
}
