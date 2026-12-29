package materia.sim.runtime;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.machine.process.preview.KinematicPreview;
import materia.process.session.AssemblyRobot;
import materia.robot.device.DeviceBinding;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.KinematicGeometry;
import materia.sim.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.spatial.Vec3;
import materia.toolpath.motion.KinematicDeposition;
import materia.toolpath.motion.PrintMotionDefinition;
import materia.toolpath.motion.PrintProgramGeometry;
import materia.toolpath.motion.PrintingMotionBinding;
import materia.toolpath.motion.PrintingStock;
import materia.toolpath.motion.ToolpathChannels;
import std.Int64;
import std.Observable;

/** CAD poses from the project's normal certified print stream. Owns no device,
 * dynamics world, heater or contact observations. Other process kinds must have
 * an explicit timed-program adapter before they can be previewed this way. */
class ProjectKinematicPreview implements Observable implements std.Disposable {
  public final cursor:KinematicPreview;
  public final geometry:KinematicGeometry;
  public private(set) var stock:Null<PrintingStock> = null;
  public private(set) var stockTime:Float = 0.0;
  var stockObject:Null<String> = null;
  var newStock:Null<() -> PrintingStock> = null;
  var deposition:Null<KinematicDeposition> = null;
  var shownAt:Float = Math.NEGATIVE_INFINITY;
  var meshing:Bool = false;
  var materialShown:Bool = false;
  final parts:Array<{id:String, link:String, offset:materia.assembly.AssemblyRecord.AssemblyFrame}> = [];

  public function needsFrame():Bool {
    final material = stock;
    return cursor.playing || meshing || (material != null && material.hasChanged());
  }

  public function isPlaying():Bool return cursor.playing;

  public function statusText():String return cursor.status();

  public function geometryTime():Float return cursor.time;

  public function geometryRevision():Int return cursor.revision;

  public function cursorSummary():{
    playing:Bool,
    completed:Bool,
    failure:Null<String>,
    time:Float,
    furthest:Float,
    status:String
  } return {
    playing: cursor.playing,
    completed: cursor.completed,
    failure: cursor.failure,
    time: cursor.time,
    furthest: cursor.furthest,
    status: cursor.status()
  };

  public function new(project:SimulationProjectHost, final scene:SimulationSceneHost, timestep:Float,
      ?stockSpacing:Float) {
    final spacing = stockSpacing ?? PrintProgramGeometry.STOCK_SPACING;
    if (!Math.isFinite(spacing) || spacing <= 0) throw "Preview stock spacing must be positive";
    final definition = project.projectAssemblyDefinition;
    final physical = project.projectPhysical;
    final job = project.printJob();
    if (definition == null || physical == null || job == null)
      throw "Kinematic preview currently needs a generated print job";
    final machine = project.machineMotion;
    // Belt/contact metadata is not an independently executing program.
    final independentProgram = machine != null
      && (machine.program != null || machine.digitalProgram != null || machine.pressBrake != null
      || machine.hobbing != null);
    final missions = project.missions;
    if (project.controllers.length > 1 || (missions != null && missions.length > 0)
      || project.mobileBase != null || project.cncJob() != null
      || SheetBendingArtifact.sheets(project.artifactExtensions).length > 0
      || independentProgram
      || project.robotMotions.length > 0) {
      throw "Coordinated, sheet, or non-print programs need their own explicit geometry preview adapter";
    }
    final data = AssemblyRobotBuilder.modelData(scene, project, definition);
    final converted = data.converted;
    if (converted.closureIds.length > 0) throw "Geometry preview cannot solve assembly closures";
    converted.model.switches.truncate(0);
    final boundModel = DeviceBinding.bind(converted.model,
      materia.robot.device.DeviceLayout.forActuators(converted.model),
      job.controller.stepTickHz).model;
    final runtime = RobotRuntimeCompiler.compile(boundModel, converted.profile);
    final model = DeviceBinding.planningModel(boundModel, job.controller.stepTickHz);
    final placement = AssemblyState(definition, project.projectAssemblyState);
    final configured = PrintingMotionBinding(job,
      {
        definition: definition,
        initialPositions: [for (id in job.axes) placement.joint(id)],
        metresPerUnit: physical.metresPerUnit,
        model: model,
        runtime: runtime,
        fixedTimestepSeconds: timestep,
        channels: ToolpathChannels(""),
        steady: materia.robot.model.SteadyLoads()
      });
    configured.binding.compiler.planCheck = materia.motion.robot.PlanCheck(model,
      [for (joint in model.joints) joint.id]);
    final start = configured.initialPositions;
    final compiled = PrintMotionDefinition(job, configured).compile(Vec3(start[0], start[1], start[2]));
    final printGeometry = PrintProgramGeometry(compiled.toolpath);
    final filamentDiameter = job.filamentDiameter;
    final meltLag = job.meltLag;
    final gearRadius = job.gearRadius;
    final shown = job.deposit;
    if (shown != null) {
      final occurrence = [for (item in definition.occurrences) if (item.id == shown) item];
      final center = occurrence.length == 1 ? project.assemblyPreviewCenter(occurrence[0].definition) : null;
      if (center == null) throw 'Preview print has no CAD center for $shown';
      final centerMetres = [for (coordinate in center) coordinate * physical.metresPerUnit];
      stockObject = project.assemblySceneId(shown);
      newStock = () -> printGeometry.createStock(centerMetres, filamentDiameter, meltLag, spacing);
    }
    final initial = [for (_ in model.joints) 0.0];
    for (occurrence in definition.occurrences) {
      if (data.unowned.exists(occurrence.id)) continue;
      final placed = converted.partLinks.get(occurrence.id);
      final center = project.assemblyPreviewCenter(occurrence.definition);
      if (placed == null || center == null) throw 'Preview has no CAD placement for ${occurrence.id}';
      parts.push({
        id: project.assemblySceneId(occurrence.id),
        link: model.links[placed.link].id,
        offset: AssemblyFrames.compose(placed.offset,
          AssemblyFrames.translation(center[0] * physical.metresPerUnit,
          center[1] * physical.metresPerUnit,
          center[2] * physical.metresPerUnit))
      });
    }
    final query = materia.collision.native.NativeCollisionWorld();
    var builtGeometry:KinematicGeometry;
    try builtGeometry = KinematicGeometry(model, initial, query)
    catch (error:Exception) {
      query.dispose();
      throw error;
    }
    this.geometry = builtGeometry;
    function resetMaterial():Void {
      final old = stock;
      stock = null;
      deposition = null;
      stockTime = 0.0;
      shownAt = Math.NEGATIVE_INFINITY;
      meshing = false;
      final id = stockObject;
      materialShown = false;
      if (old != null) {
        if (id != null) scene.clearRuntimeGeometry(id);
        old.dispose();
      }
      final create = newStock;
      if (create != null) {
        final made = create();
        stock = made;
        deposition = KinematicDeposition(made,
          configured.binding.solver,
          configured.printer.extruderIndex,
          gearRadius);
        if (old != null && id != null) {
          scene.setRuntimeGeometryParts(id, 0, Map<Int, materia.scene.GeometryData>());
          materialShown = true;
        }
      }
    }
    function follow(sample:materia.motion.robot.KinematicReplaySample):Void {
      final material = deposition;
      if (material == null) return;
      var provenance = sample.opIndex < 0 ? null : compiled.sourceMap.provenanceAt(sample.opIndex, sample.distance);
      if (provenance == null) provenance = materia.toolpath.path.Provenance(0, 0, 0);
      material.follow(sample, printGeometry.heightAt(provenance.line), provenance);
      stockTime = Int64.toFloat(sample.timeNs) * 1e-9;
    }
    var builtCursor:KinematicPreview;
    try builtCursor = KinematicPreview(configured.binding.compiler,
      compiled.program,
      initial,
      positions -> builtGeometry.update(positions),
      follow,
      resetMaterial)
    catch (error:Exception) {
      final material = stock;
      material?.dispose();
      builtGeometry.dispose();
      throw error;
    }
    this.cursor = builtCursor;
  }

  public function poses():Array<SimulationPoseVisual> return [for (part in parts) {
    final pose = AssemblyRobot.compose(geometry.linkPose(part.link), part.offset);
    {
      id: part.id, position: pose.position, rotation: pose.rotation
    };
  }];

  /** Publishes only meshes from the current stock generation. Retired workers cannot paint a rewound preview. */
  public function present():Void {
    final material = stock;
    final id = stockObject;
    if (material == null || id == null) return;
    if (!materialShown) {
      scene.setRuntimeGeometryParts(id, 0, Map<Int, materia.scene.GeometryData>());
      materialShown = true;
    }
    final chunks = material.takePreview();
    if (chunks != null) {
      scene.setRuntimeGeometryParts(id, material.previewChunks(), chunks);
      meshing = false;
    }
    if (material.hasChanged() && (stockTime - shownAt >= 0.25 || !cursor.playing) && material.refreshPreview()) {
      shownAt = stockTime;
      meshing = true;
    }
  }

  public function dispose():Void {
    cursor.dispose();
    geometry.dispose();
    final material = stock;
    stock = null;
    material?.dispose();
    final id = stockObject;
    if (id != null) scene.clearRuntimeGeometry(id);
  }
}
