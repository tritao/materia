import haxe.Int64;
import cadbridge.AssemblySimulationBridge;
import cadbridge.AssemblySimulationBridge.AssemblyPhysicalData;
import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.SceneArtifact;
import materia.project.SceneScrewDefinition.SceneScrew;
import nativekit.sim.SimObject;
import nativekit.sim.SimPose;
import nativekit.sim.SimShape;
import nativekit.sim.MotionType;
import robotkit.runtime.SimulationHarness;
import robotkit.runtime.SimulationSpace;
import robotkit.runtime.SimulationObjectFixture;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;
import robotkit.spatial.Quat;
import processkit.simulation.SimulatedScrewdriver;
import processkit.screwdriving.ScrewScenePlan;
import processkit.screwdriving.ChannelScrewdriverOutputs;

private class CabinetThreadMember implements SimulationObjectFixture {
  final owner:CabinetDriverContact;
  final member:SimObject;
  var retainedRelative:Null<Transform3>;
  public var retained(get,never):Null<SimPose>;
  public function new(owner:CabinetDriverContact,member:SimObject) {
    this.owner=owner;this.member=member;
  }
  function world():Transform3 return CabinetDriverContact.transform(owner.h.space.session.objectPose(member));
  function get_retained():Null<SimPose> {
    var relative=retainedRelative;
    return relative==null ? null : ScrewScenePlan.pose(world().compose(relative));
  }
  public function threadedBody():NativeKitSim.nksim_body return member.nativeBody();
  public function retain(screw:SimObject,pose:SimPose):Void {
    var relative=world().inverse().compose(CabinetDriverContact.transform(pose));
    owner.h.space.session.holdObject(screw,member.nativeBody(),ScrewScenePlan.pose(relative));
    retainedRelative=relative;
  }
  public function retainRigid(screw:SimObject):Void {
    if (member.motion!=MotionType.Static) throw "Cabinet contact fixtures must be static";
    retain(screw,owner.h.space.session.objectPose(screw));
  }
  public function releaseRigid(screw:SimObject):Void {
    if (!carries(screw)) throw "Cabinet fixture does not carry this screw";
    owner.h.space.session.releaseObject(screw);retainedRelative=null;
  }
  public function carries(screw:SimObject):Bool return owner.h.space.session.objectCarrier(screw)==member.nativeBody();
}

/** One persistent local contact scene, retaining the actual two-joint driver,
 * screws, presenters and work solids. The full arm remains kinematic. There
 * are no helical/friction/clamp dynamics and no per-attempt files or resets.
 */
class CabinetDriverContact {
  public static inline final DT=0.01;
  public final h:SimulationHarness;
  public final driver:SimulatedScrewdriver;
  public final outputs:ChannelScrewdriverOutputs;
  public final state:AssemblyState;
  public final bodies:Map<String,SimObject> = [];
  public var armOwnsAxialMotion=true;
  final centers:Map<String,Array<Float>> = [];
  final poses:Map<String,Transform3> = [];
  final members:Map<String,CabinetThreadMember> = [];
  final root:String;
  final worldPose:String->Transform3;
  final scale:Float;
  final springRate:Float;
  final absentScrew:Null<String>;
  var ticks=0;
  var configured=false;

  public function new(scene:SceneArtifact.SceneArtifactData,state:AssemblyState,?absentScrew:String,?prepared:AssemblyPhysicalData,?ownedRoot:String,?observedPose:String->Transform3) {
    this.state=state;scale=scene.metresPerUnit;this.absentScrew=absentScrew;
    var definition=scene.assemblyDefinition;
    if (definition==null) throw "Driver contact needs its actual cabinet CAD";
    var tool=scene.robotTools[0],capacity=tool.screwdriver;
    var flat=AssemblyDefinitionFlattener.flatten(definition);
    var parents:Map<String,String> = [];
    for (joint in flat.joints) if (joint.role==materia.assembly.AssemblyDefinition.AssemblyJointRole.Tree) parents.set(joint.child,joint.parent);
    var roots=[for (member in tool.members) if (!parents.exists(member) || tool.members.indexOf(parents.get(member))<0) member];
    if (roots.length!=1) throw "Driver contact needs one declared mounted tool subtree";
    root=ownedRoot==null ? roots[0] : ownedRoot;
    if (tool.members.indexOf(root)<0) throw "Contact root must belong to the declared driver";
    worldPose=observedPose==null ? id -> metric(state.worldPose(id)) : observedPose;
    var physical=prepared==null ? CabinetPathPlanner.physicalData(scene) : prepared;
    var detached=AssemblySimulationBridge.subtree(definition,root,state.record());
    var converted=AssemblySimulationBridge.toRobotModel(detached.definition,physical,detached.state);
    var model=converted.model;
    if (capacity==null || tool.sensor==null || model.joints.length!=2) throw "Contact scene must retain the actual two-joint driver";
    springRate=capacity.springRate;
    var feed=-1,spindle=-1;
    for (i in 0...model.joints.length) {
      if (model.joints[i].id==capacity.feedJoint) feed=i;
      if (model.joints[i].id==capacity.spindleJoint) spindle=i;
    }
    if (feed<0 || spindle<0) throw "Contact driver lost its CAD process joints";
    var part=converted.partLinks.get(tool.contact.occurrence);
    if (part==null) throw "Contact driver lost its CAD TCP carrier";
    var occurrence=[for (o in flat.occurrences) if (o.id==tool.contact.occurrence) o][0];
    var component=[for (d in flat.definitions) if (d.id==occurrence.definition) d][0];
    var connector=[for (c in component.connectors) if (c.name==tool.contact.connector) c][0];
    var local=AssemblyFrames.compose(part.offset,{x:connector.frame.x*scale,y:connector.frame.y*scale,z:connector.frame.z*scale,
      qx:connector.frame.qx,qy:connector.frame.qy,qz:connector.frame.qz,qw:connector.frame.qw});
    var channels={start:tool.channel,direction:capacity.directionChannel,program:capacity.programChannel,vacuum:capacity.vacuumChannel};
    if ([for (sensor in model.sensors) if (sensor.id==tool.sensor) sensor].length==0)
      model.addSensor(new robotkit.model.Sensor(tool.sensor,"tool_screwdriver",0));
    var blueprint=RobotRuntimeCompiler.compile(model,converted.profile);
    blueprint.processModelJoints.push(feed);blueprint.processModelJoints.push(spindle);
    blueprint.addTool(new robotkit.tool.ScrewdriverChannels(channels.start,channels.direction,channels.program,channels.vacuum));
    h=new SimulationHarness(DT,10,SimulationSpace.MUJOCO);
    try {
      var world=worldPose(root);
      var runtime=h.simulation.addRobotAtPose(blueprint,world.translation.toArray(),world.rotation.toArray());
      var axis=new Quat(local.qx,local.qy,local.qz,local.qw).rotate(new Vec3(0,0,1));
      var joint=model.joints[spindle],parent=h.simulation.linkPose(0,model.links.indexOf(joint.parent));
      var spindleAxis=Quat.fromArray(parent.rotation).rotate(Quat.fromArray(joint.parentFrameRotation).rotate(Vec3.fromArray(joint.axis)));
      var carrier=h.simulation.linkPose(0,part.link);
      var alignment=spindleAxis.dot(Quat.fromArray(carrier.rotation).rotate(axis));
      driver=new SimulatedScrewdriver(h.simulation,runtime,0,part.link,feed,spindle,[local.x,local.y,local.z],axis.toArray(),
        channels,tool.sensor,capacity.strokeMm,capacity.maxSpeed,capacity.maxTorque,capacity.springRate,alignment,
        model.turningInertia(model.joints[spindle]),model.turningInertia(model.joints[feed]));
      outputs=new ChannelScrewdriverOutputs(runtime,channels);
      var screws:Array<String> = [];
      for (step in scene.missions[0].steps) {
        var job=materia.project.SceneScrewInvocation.job(step.screw,scene.missions[0].steps);
        if (job==null) throw "Driver contact needs its identified screw packets";
        screws.push(job.screw);
      }
      if (absentScrew!=null && screws.indexOf(absentScrew)<0) throw "Missing-screw scenario must name an actual supplied occurrence";
      // Build the prepared local contact topology once. Adding each fixture
      // independently otherwise recompiles the same native model repeatedly.
      h.simulation.stopForTopologyChange();h.space.session.beginTopologyUpdate();
      for (o in flat.occurrences) {
        var moving=screws.indexOf(o.id)>=0;
        if (moving && o.id==absentScrew) {
          var data=[for (p in physical.parts) if (p.id==o.definition) p][0];
          centers.set(o.id,[for (v in data.centerOfMass) v*scale]);
          continue;
        }
        if (!moving && o.id!="fixture" && !StringTools.startsWith(o.id,"work/") && !StringTools.startsWith(o.id,"presenter")) continue;
        var def=[for (d in flat.definitions) if (d.id==o.definition) d][0];
        var data=[for (p in physical.parts) if (p.id==o.definition) p][0];
        var center=data.centerOfMass;
        var hulls=[for (piece in AssemblySimulationBridge.collisionPieces(o.id,def,data))
          [for (i in 0...piece.length) (piece[i]-center[i%3])*scale]];
        var pose=worldPose(o.id).compose(new Transform3(new Vec3(center[0]*scale,center[1]*scale,center[2]*scale),Quat.identity()));
        var mass=data.physicalMassKg==null ? data.volume*data.density*scale*scale*scale : data.physicalMassKg;
        var inertial:Null<nativekit.sim.SimInertialProperties> = null;
        if (moving) {
          var inertia=cadbridge.AssemblyPartInertia.resolve(data,scale,mass,center);
          inertial=new nativekit.sim.SimInertialProperties(inertia.center,inertia.tensor);
        }
        var body=h.space.session.createObject(moving ? Dynamic : Static,SimShape.compoundConvex(hulls),ScrewScenePlan.pose(pose),moving ? mass : 0,
          null,null,inertial);
        bodies.set(o.id,body);centers.set(o.id,[for (v in center) v*scale]);poses.set(o.id,pose);
        if (!moving) members.set(o.id,new CabinetThreadMember(this,body));
      }
      h.space.session.endTopologyUpdate();
      h.simulation.addStepObserver(driver);
    } catch (error:Dynamic) {h.dispose();throw error;}
  }

  public function configure(job:SceneScrew):Void {
    var center=centers.get(job.screw),member=members.get(job.frame),screw=bodies.get(job.screw);
    if (center==null || member==null || (screw==null && job.screw!=absentScrew)) throw "Contact slot lost its actual screw or threaded member";
    if (configured) resumeAfterProcess();
    synchronizeFixtures();
    driver.configure(job.slot,{program:new processkit.screwdriving.TighteningProgram(job.program),
      joint:ScrewScenePlan.joint(job,springRate),screw:screw,hand:job.hand,processClocked:true,fixture:member,
      connection:{fastening:job.fastening,member:job.frame,face:job.threadFace},
      armOwnsAxialMotion:() -> armOwnsAxialMotion,
      work:() -> ScrewScenePlan.work(job,worldPose(job.frame),center)});
    outputs.selectProgram(job.slot);
    configured=true;
  }
  /** Map observed kinematic work into the persistent contact world at a
   * released process boundary. Existing static bodies move in place; native
   * screw carriers and offsets remain intact and follow on the next native tick.
   * This is the contact-fidelity boundary, not playback of the panel carry.
   */
  public function synchronizeFixtures():Void {
    if (driver.carried()!=null || (configured && (driver.model==null ||
        driver.model.reading.result!=robotkit.tool.ScrewdriverContract.OK)))
      throw "Contact fixture synchronization requires a released accepted process boundary";
    var targets:Array<{id:String,pose:Transform3}> = [];
    for (id in members.keys()) {
      var center=centers.get(id),previous=poses.get(id);
      if (center==null || previous==null) throw "Contact fixture lost its CAD origin mapping";
      var target=worldPose(id).compose(new Transform3(Vec3.fromArray(center),Quat.identity()));
      if (target.translation.sub(previous.translation).norm()>1e-12 || target.rotation.angularDistance(previous.rotation)>1e-7)
        targets.push({id:id,pose:target});
    }
    if (targets.length==0) return;
    h.simulation.stopForTopologyChange();
    for (target in targets) {
      var body=bodies.get(target.id);if (body==null) throw "Contact fixture lost its persistent body";
      body.teleport(ScrewScenePlan.pose(target.pose));poses.set(target.id,target.pose);
    }
  }
  /** Return from modeled withdrawal at rest. This is an explicit fidelity
   * mapping of the local tool coordinates, not a physical braking experiment.
   * The scene, object identities, retained bodies and native clock persist.
   */
  public function resumeAfterProcess():Void {
    if (driver.carried()!=null || driver.model==null || driver.model.reading.result!=robotkit.tool.ScrewdriverContract.OK)
      throw "Only an accepted, released process may return to the contact scene";
    h.simulation.stopForTopologyChange();h.simulation.setJointPositions(0,[0,0]);
    var world=worldPose(root);
    h.simulation.placeRobotBase(0,world.translation.toArray(),world.rotation.toArray());
  }
  /** Follow the kinematic arm's current root pose, preserving this native scene. */
  public function step(dt:Float=DT):Void {
    if (Math.abs(dt-DT)>1e-12) throw "Contact scene clock differs from its configured native tick";
    var pose=worldPose(root);
    h.simulation.driveRobotBase(0,pose.translation.toArray(),pose.rotation.toArray());
    driver.prepareCarriage();h.step(Int64.ofInt(ticks++)*Int64.ofInt(10000000));
  }
  /** Body-to-CAD-origin conversion at a fidelity boundary. */
  public function partPose(id:String):Transform3 {
    var body=bodies.get(id),center=centers.get(id);
    if (body==null || center==null) throw "Unknown contact body";
    return transform(h.space.session.objectPose(body)).compose(new Transform3(Vec3.fromArray(center).negate(),Quat.identity()));
  }
  public function committedPose(job:SceneScrew):Transform3 {
    var member=members.get(job.frame),center=centers.get(job.screw);
    if (member==null || center==null || member.retained==null) throw "No committed attachment for this screw";
    return transform(cast member.retained).compose(new Transform3(Vec3.fromArray(center).negate(),Quat.identity()));
  }
  public function present(job:SceneScrew):Bool {
    var body=bodies.get(job.screw),original=poses.get(job.screw);
    return body!=null && original!=null && transform(h.space.session.objectPose(body)).translation.sub(original.translation).norm()<0.01;
  }
  public function attached(job:SceneScrew):Bool {
    var member=members.get(job.frame),body=bodies.get(job.screw);
    return member!=null && body!=null && member.carries(body);
  }
  public function dispose():Void h.dispose();
  public function metric(frame:materia.assembly.AssemblyRecord.AssemblyFrame):Transform3
    return new Transform3(new Vec3(frame.x*scale,frame.y*scale,frame.z*scale),new Quat(frame.qx,frame.qy,frame.qz,frame.qw));
  public static function transform(p:SimPose):Transform3 return new Transform3(new Vec3(p.x,p.y,p.z),new Quat(p.qx,p.qy,p.qz,p.qw));
}
