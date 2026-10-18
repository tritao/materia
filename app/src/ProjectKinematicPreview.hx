package app;

import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyFrames;
import robotkit.runtime.KinematicGeometry;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.device.DeviceBinding;
import toolpathkit.motion.PrintingMotionBinding;
import toolpathkit.motion.ToolpathChannels;
import toolpathkit.path.Point3;

/** CAD poses from the project's normal certified print stream. Owns no device,
 * dynamics world, heater or contact observations. Other process kinds must have
 * an explicit timed-program adapter before they can be previewed this way. */
class ProjectKinematicPreview {
  public final cursor:KinematicPreview;
  public final geometry:KinematicGeometry;
  final parts:Array<{id:String,link:String,offset:materia.assembly.AssemblyRecord.AssemblyFrame}> = [];
  public function new(project:ProjectDocumentSession,scene:EditorScene,timestep:Float) {
    var definition=project.projectAssemblyDefinition,physical=project.projectPhysical,job=project.printJob;
    if (definition==null || physical==null || job==null)
      throw "Kinematic preview currently needs a generated print job";
    var machine=project.machineMotion;
    // Belt/contact metadata is not an independently executing program.
    var independentProgram=machine!=null && (machine.program!=null || machine.digitalProgram!=null || machine.pressBrake!=null);
    if (project.controllers.length>1 || (project.missions!=null && project.missions.length>0) || project.mobileBase!=null ||
        project.cncJob!=null || independentProgram || project.robotMotions.length>0)
      throw "Coordinated or mobile programs need their own explicit geometry preview adapter";
    var data=AssemblyRobot.modelData(scene,project,definition),converted=data.converted;
    if (converted.closureIds.length>0) throw "Geometry preview cannot solve assembly closures";
    converted.model.switches.resize(0);
    converted.model=DeviceBinding.bind(converted.model,robotkit.device.DeviceLayout.forActuators(converted.model),job.controller.stepTickHz).model;
    var runtime=RobotRuntimeCompiler.compile(converted.model,converted.profile);
    var model=DeviceBinding.planningModel(converted.model,job.controller.stepTickHz);
    var placement=new AssemblyState(definition,project.projectAssemblyState);
    var configured=new PrintingMotionBinding(job,{definition:definition,
      initialPositions:[for (id in job.axes) placement.joint(id)],metresPerUnit:physical.metresPerUnit,
      model:model,runtime:runtime,fixedTimestepSeconds:timestep,channels:new ToolpathChannels(""),
      steady:new robotkit.model.SteadyLoads()});
    configured.binding.compiler.planCheck=new motionkit.robot.PlanCheck(model,[for (joint in model.joints) joint.id]);
    var start=configured.initialPositions;
    var compiled=new PrintMotionDefinition(job,configured).compile(new Point3(start[0],start[1],start[2]));
    var initial=[for (_ in model.joints) 0.0];
    for (occurrence in definition.occurrences) {
      if (data.unowned.exists(occurrence.id)) continue;
      var placed=converted.partLinks.get(occurrence.id),center=project.assemblyPreviewCenter(occurrence.definition);
      if (placed==null || center==null) throw 'Preview has no CAD placement for ${occurrence.id}';
      parts.push({id:"project:"+occurrence.id,link:model.links[placed.link].id,
        offset:AssemblyFrames.compose(placed.offset,AssemblyFrames.translation(center[0]*physical.metresPerUnit,
          center[1]*physical.metresPerUnit,center[2]*physical.metresPerUnit))});
    }
    var query=new collisionkit.native.NativeCollisionWorld();
    try geometry=new KinematicGeometry(model,initial,query)
    catch (error:Dynamic) { query.dispose(); throw error; }
    try cursor=new KinematicPreview(configured.binding.compiler,compiled.program,initial,positions -> geometry.update(positions))
    catch (error:Dynamic) { geometry.dispose(); throw error; }
  }
  public function poses():Array<app.ApplicationSimulation.SimulationPoseVisual>
    return [for (part in parts) {
      var pose=AssemblyRobot.compose(geometry.linkPose(part.link),part.offset);
      {id:part.id,position:pose.position,rotation:pose.rotation};
    }];
  public function dispose():Void { cursor.dispose(); geometry.dispose(); }
}
