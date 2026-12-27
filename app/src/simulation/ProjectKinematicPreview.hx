package app.simulation;

import app.project.ProjectDocumentSession;
import app.ui.EditorScene;
import cadkit.modeling.AssemblyState;
import machinekit.process.KinematicPreview;
import materia.assembly.AssemblyFrames;
import processkit.session.AssemblyRobot;
import robotkit.device.DeviceBinding;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.KinematicGeometry;
import spatialkit.Vec3;
import std.Int64;
import std.Observable;
import toolpathkit.motion.KinematicDeposition;
import toolpathkit.motion.PrintMotionDefinition;
import toolpathkit.motion.PrintProgramGeometry;
import toolpathkit.motion.PrintingMotionBinding;
import toolpathkit.motion.PrintingStock;
import toolpathkit.motion.ToolpathChannels;

/** CAD poses from the project's normal certified print stream. Owns no device,
 * dynamics world, heater or contact observations. Other process kinds must have
 * an explicit timed-program adapter before they can be previewed this way. */
class ProjectKinematicPreview implements Observable implements std.Disposable {
  public final cursor:KinematicPreview;
  public final geometry:KinematicGeometry;
  public private(set) var stock:Null<PrintingStock> = null;
  public private(set) var stockTime:Float = 0.0;
  final scene:EditorScene;
  var stockObject:Null<String> = null;
  var newStock:Null<() -> PrintingStock> = null;
  var deposition:Null<KinematicDeposition> = null;
  var shownAt:Float = Math.NEGATIVE_INFINITY;
  var meshing:Bool = false;
  var materialShown:Bool = false;
  final parts:Array<{id:String, link:String, offset:materia.assembly.AssemblyRecord.AssemblyFrame}> = [];

  public function needsFrame():Bool {
    var material = stock;
    return cursor.playing || meshing || (material != null && material.hasChanged());
  }

  public function new(project:ProjectDocumentSession, scene:EditorScene, timestep:Float, ?stockSpacing:Float) {
    this.scene = scene;
    var spacing = stockSpacing ?? PrintProgramGeometry.STOCK_SPACING;
    if (!Math.isFinite(spacing) || spacing <= 0) throw "Preview stock spacing must be positive";
    var definition = project.projectAssemblyDefinition,
      physical = project.projectPhysical,
      job = project.printJob;
    if (definition == null || physical == null || job == null)
      throw "Kinematic preview currently needs a generated print job";
    var machine = project.machineMotion;
    // Belt/contact metadata is not an independently executing program.
    var independentProgram = machine != null
      && (machine.program != null || machine.digitalProgram != null || machine.pressBrake != null
      || machine.hobbing != null);
    if (project.controllers.length > 1 || (project.missions != null && project.missions.length > 0)
      || project.mobileBase != null || project.cncJob != null || project.sheets.length > 0 || independentProgram
      || project.robotMotions.length > 0) {
      throw "Coordinated, sheet, or non-print programs need their own explicit geometry preview adapter";
    }
    var data = AssemblyRobotBuilder.modelData(scene, project, definition), converted = data.converted;
    if (converted.closureIds.length > 0) throw "Geometry preview cannot solve assembly closures";
    converted.model.switches.truncate(0);
    var boundModel = DeviceBinding.bind(converted.model,
      robotkit.device.DeviceLayout.forActuators(converted.model),
      job.controller.stepTickHz).model;
    var runtime = RobotRuntimeCompiler.compile(boundModel, converted.profile);
    var model = DeviceBinding.planningModel(boundModel, job.controller.stepTickHz);
    var placement = new AssemblyState(definition, project.projectAssemblyState);
    var configured = new PrintingMotionBinding(job,
      {
        definition: definition,
        initialPositions: [for (id in job.axes) placement.joint(id)],
        metresPerUnit: physical.metresPerUnit,
        model: model,
        runtime: runtime,
        fixedTimestepSeconds: timestep,
        channels: new ToolpathChannels(""),
        steady: new robotkit.model.SteadyLoads()
      });
    configured.binding.compiler.planCheck = new motionkit.robot.PlanCheck(model,
      [for (joint in model.joints) joint.id]);
    var start = configured.initialPositions;
    var compiled = new PrintMotionDefinition(job, configured).compile(new Vec3(start[0], start[1], start[2]));
    var printGeometry = new PrintProgramGeometry(compiled.toolpath);
    final filamentDiameter = job.filamentDiameter;
    final meltLag = job.meltLag;
    final gearRadius = job.gearRadius;
    var shown = job.deposit;
    if (shown != null) {
      var occurrence = [for (item in definition.occurrences) if (item.id == shown) item];
      var center = occurrence.length == 1 ? project.assemblyPreviewCenter(occurrence[0].definition) : null;
      if (center == null) throw 'Preview print has no CAD center for $shown';
      var centerMetres = [for (coordinate in center) coordinate * physical.metresPerUnit];
      stockObject = project.assemblySceneId(shown);
      newStock = () -> printGeometry.createStock(centerMetres, filamentDiameter, meltLag, spacing);
    }
    var initial = [for (_ in model.joints) 0.0];
    for (occurrence in definition.occurrences) {
      if (data.unowned.exists(occurrence.id)) continue;
      var placed = converted.partLinks.get(occurrence.id),
        center = project.assemblyPreviewCenter(occurrence.definition);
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
    var query = new collisionkit.native.NativeCollisionWorld();
    var builtGeometry:KinematicGeometry;
    try builtGeometry = new KinematicGeometry(model, initial, query)
    catch (error:Exception) {
      query.dispose();
      throw error;
    }
    this.geometry = builtGeometry;
    function resetMaterial():Void {
      var old = stock;
      stock = null;
      deposition = null;
      stockTime = 0.0;
      shownAt = Math.NEGATIVE_INFINITY;
      meshing = false;
      var id = stockObject;
      materialShown = false;
      if (old != null) {
        if (id != null) scene.clearRuntimeGeometry(id);
        old.dispose();
      }
      var create = newStock;
      if (create != null) {
        var made = create();
        stock = made;
        deposition = new KinematicDeposition(made,
          configured.binding.solver,
          configured.printer.extruderIndex,
          gearRadius);
        if (old != null && id != null) {
          scene.setRuntimeGeometryParts(id, 0, new Map<Int, nativekit.scene.GeometryData>());
          materialShown = true;
        }
      }
    }
    function follow(sample:motionkit.robot.KinematicReplaySample):Void {
      var material = deposition;
      if (material == null) return;
      var provenance = sample.opIndex < 0 ? null : compiled.sourceMap.provenanceAt(sample.opIndex, sample.distance);
      if (provenance == null) provenance = new toolpathkit.path.Provenance(0, 0, 0);
      material.follow(sample, printGeometry.heightAt(provenance.line), provenance);
      stockTime = Int64.toFloat(sample.timeNs) * 1e-9;
    }
    var builtCursor:KinematicPreview;
    try builtCursor = new KinematicPreview(configured.binding.compiler,
      compiled.program,
      initial,
      positions -> builtGeometry.update(positions),
      follow,
      resetMaterial)
    catch (error:Exception) {
      var material = stock;
      material?.dispose();
      builtGeometry.dispose();
      throw error;
    }
    this.cursor = builtCursor;
  }

  public function poses():Array<app.simulation.ApplicationSimulation.SimulationPoseVisual> return [for (part in parts) {
    var pose = AssemblyRobot.compose(geometry.linkPose(part.link), part.offset);
    {
      id: part.id, position: pose.position, rotation: pose.rotation
    };
  }];

  /** Publishes only meshes from the current stock generation. Retired workers cannot paint a rewound preview. */
  public function present():Void {
    var material = stock, id = stockObject;
    if (material == null || id == null) return;
    if (!materialShown) {
      scene.setRuntimeGeometryParts(id, 0, new Map<Int, nativekit.scene.GeometryData>());
      materialShown = true;
    }
    var chunks = material.takePreview();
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
    var material = stock;
    stock = null;
    material?.dispose();
    var id = stockObject;
    if (id != null) scene.clearRuntimeGeometry(id);
  }
}
