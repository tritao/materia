package materia.sim.runtime;

import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.process.WeldingArtifact;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import RobotKitRuntime;
import materia.cadbridge.AssemblySimulationBridge;
import materia.sim.blueprint.BlueprintSimulationBridge;
import materia.machine.process.SimulationContactSurfaces;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.material.MaterialLibrary;
import materia.process.session.AssemblyRobot;
import materia.process.session.AssemblyRobot.AssemblyPart;
import materia.process.session.MissionPlayer;
import materia.project.scene.ProjectSceneId;
import materia.project.scene.SceneObjectData;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.CollisionApproximation;
import materia.robot.model.CollisionShape.ShapeContact;
import materia.robot.model.RobotModel;
import materia.robot.model.Transmission;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationClosure;
import materia.toolpath.motion.PrintProgramPlayer;
import materia.toolpath.motion.WireCutConfiguration;

/**
 * Builds the project's assembly as one simulated robot: a link per rigid body, with its parts' mass,
 * collision hulls and closures taken from the project's physical data and the scene's part objects.
 */
class AssemblyRobotBuilder {
  /**
   * The simulated link to a controller that plays an axis program. Its plans hold segments as short as the program's
   * 1 ms period, which the endpoint refuses to refill at a UART's usual 921600 baud.
   */
  static inline final PROGRAM_LINK_BAUD = 2000000;

  /** The program of `control` (or of the one implicit controller), or null when it runs none. */
  static function programOf(session:SimulationProjectHost,
      control:Null<SceneArtifactCellController>):Null<materia.project.SceneArtifact.SceneArtifactMission> {
    final missions = session.missions;
    if (missions == null) return null;
    for (program in missions) {
      if (control == null || program.controllerId == control.id) return program;
    }
    return null;
  }

  /**
   * The occurrences that are not part of the assembly robot: parts flagged dynamic (a workpiece),
   * and a mobile robot's surroundings, which simulate as objects of their own, moving or held where
   * they stand; the assembly robot has no link for them.
   */
  static function unownedOccurrences(session:SimulationProjectHost,
      assembly:AssemblyDefinition,
      free:Map<String, Bool>):Map<String, Bool> {
    final result = Map<String, Bool>();
    for (id in free.keys()) result.set(id, true);
    final mobile = session.mobileBase;
    if (mobile != null && mobile.robot != null) {
      final prefix = mobile.robot + "/";
      for (occurrence in AssemblyDefinitionFlattener.flattenView(assembly).occurrences) {
        if (!occurrence.id.startsWith(prefix)) {
          result.set(occurrence.id,
            true);
        }
      }
    }
    return result;
  }

  /** Resolve the scene record for an assembly occurrence (`project:<id>` or `blueprint:<id>`). */
  static function sceneRecord(sceneParts:Map<String, SceneObjectData>, occurrenceId:String):Null<SceneObjectData>
    return sceneParts.get(ProjectSceneId.of(occurrenceId))
      ?? sceneParts.get(BlueprintSimulationBridge.objectId(occurrenceId));

  /** Resolve the scene ID for an assembly occurrence present in `sceneParts`. */
  static function sceneIdFor(sceneParts:Map<String, SceneObjectData>, occurrenceId:String):String
    return sceneParts.exists(BlueprintSimulationBridge.objectId(occurrenceId))
      ? BlueprintSimulationBridge.objectId(occurrenceId) : ProjectSceneId.of(occurrenceId);

  /** The occurrences flagged dynamic, which simulate as free objects. */
  public static function freeOccurrences(scene:SimulationSceneHost, assembly:AssemblyDefinition):Map<String, Bool> {
    final sceneParts = Map<String, SceneObjectData>();
    for (record in scene.records()) sceneParts.set(record.id, record);
    final free = Map<String, Bool>();
    for (occurrence in AssemblyDefinitionFlattener.flattenView(assembly).occurrences) {
      final record = sceneRecord(sceneParts, occurrence.id);
      if (record != null && record.dynamicBody) free.set(occurrence.id, true);
    }
    return free;
  }

  /**
   * The link pairs the simulation leaves out, from the same collision description the planner and the
   * editor use (COLLISION.md CL3b): adjacent and rigidly joined links, and links whose hulls overlap in
   * the robot's starting configuration (its joints start at zero, the loaded state). SimKit's own rule
   * (bounding spheres overlapping at rest) would leave out more and check fewer real contacts.
   */
  static function simulationExcludes(model:RobotModel, shapes:Array<RobotRuntimeLinkShape>):Array<Int> {
    final description = materia.collision.CollisionDescription();
    final options = materia.robot.collision.RobotCollision.RobotCollisionOptions("robot");
    final saved = [for (link in model.links) link.collisionShapes];
    for (link in model.links) link.collisionShapes = [];
    for (source in shapes) model.links[source.link].collisionShapes.push(source.shape);
    var robot:materia.robot.collision.RobotCollision.RobotCollisionBodies;
    try {
      robot = materia.robot.collision.RobotCollision.describe(description, model, options);
    } catch (error:Exception) {
      for (i in 0...model.links.length) model.links[i].collisionShapes = saved[i];
      throw error;
    }
    for (i in 0...model.links.length) model.links[i].collisionShapes = saved[i];
    final world = materia.collision.native.NativeCollisionWorld();
    defer world.dispose();
    final build = description.build(world);
    return materia.robot.collision.RobotCollision.simulationExcludes(description, build, robot);
  }

  /** Canonical connector-to-link frame construction, shared by simulation and
   * model-only kinematic checks. It constructs no runtime or physics world. */
  public static function mountModelFrame(converted:materia.cadbridge.AssemblySimulationBridge.AssemblySimulationModel,
      assembly:AssemblyDefinition,
      scale:Float,
      name:String,
      at:SceneArtifactPlace):materia.robot.model.Frame {
    final carrier = converted.partLinks.get(at.occurrence);
    if (carrier == null) throw '"$name" is not mounted on a part of the robot';
    final connector = AssemblyRobot.connectorFrame(assembly, at);
    final placed = AssemblyFrames.compose(carrier.offset,
      AssemblyFrame(connector.x * scale, connector.y * scale, connector.z * scale, connector.qx, connector.qy,
      connector.qz, connector.qw));
    final frame = converted.model.addFrame(materia.robot.model.Frame(name, converted.model.links[carrier.link]));
    frame.position = [placed.x, placed.y, placed.z];
    frame.rotation = [placed.qx, placed.qy, placed.qz, placed.qw];
    return frame;
  }

  /** Canonical data conversion shared by physical execution and geometry preview. */
  public static function modelData(scene:SimulationSceneHost,
      session:SimulationProjectHost,
      assembly:AssemblyDefinition,
      ?control:SceneArtifactCellController,
      ?floating:materia.cadbridge.AssemblySimulationBridge.AssemblySimulationSubtree,
      ?savedState:materia.assembly.AssemblyDefinition.AssemblyStateRecord):{
        converted:materia.cadbridge.AssemblySimulationBridge.AssemblySimulationModel,
        warnings:Array<String>,
        unowned:Map<String, Bool>,
        sceneParts:Map<String, SceneObjectData>,
        ownedJoints:Null<Array<String>>
      } {
    final ownerProgram = programOf(session, control);
    final warnings:Array<String> = [];
    final physical = session.projectPhysical;
    if (physical == null) throw "Assembly physical properties are unavailable";
    final free = freeOccurrences(scene, assembly);
    // Process stock must retain its own body: baking it into the machine's
    // fixed root would leave the original full-solid collider after a cut.
    // Its authored motion remains the environment object's reset description.
    final cuttingJob = session.wireCutJob();
    if (cuttingJob != null) {
      for (source in cuttingJob.stockSources) free.set(source.occurrence, true);
    }
    final unowned = floating == null ? unownedOccurrences(session, assembly, free) : free;
    final sceneParts = Map<String, SceneObjectData>();
    for (record in scene.records()) sceneParts.set(record.id, record);
    final physicalParts = Map<String, materia.assembly.AssemblyPhysical.AssemblyPhysicalPart>();
    for (part in physical.parts) physicalParts.set(part.id, part);
    for (part in physical.parts) {
      if (part.collisionWarning
        != null) {
        warnings.push(part.id + ": " + part.collisionWarning);
      }
    }
    // A part the user gave another material keeps its volume and takes that material's density.
    final masses = Map<String, Float>();
    for (occurrence in assembly.occurrences) {
      if (unowned.exists(occurrence.id)) continue;
      final record = sceneRecord(sceneParts, occurrence.id);
      final part = physicalParts.get(occurrence.definition);
      if (record == null || part == null) throw 'Assembly occurrence "${occurrence.id}" is missing its generated part';
      if (record.collisionEnabled && (part.collisionHull == null || part.collisionHull.length
        < 12)) {
        throw 'Assembly part "${occurrence.definition}" has no convex collision hull';
      }
      final baseMass = part.volume * part.density * Math.pow(physical.metresPerUnit, 3);
      var chosenMass = record.mass;
      if (part.physicalMassDeclared != true && record.materialId != null
        && record.materialId != part.materialId && Math.abs(record.mass - baseMass) <= 1e-9 * Math.max(1.0,
        baseMass)) {
        final density = MaterialLibrary.requireIn(record.materialId, session.customMaterials).physical.density;
        chosenMass = part.volume * density * Math.pow(physical.metresPerUnit, 3);
      }
      if (!Math.isFinite(chosenMass)
        || chosenMass < 0) {
        throw 'Assembly occurrence "${occurrence.id}" has an invalid mass';
      }
      masses.set(occurrence.id, chosenMass);
    }
    var ownedJoints = control == null || floating != null ? null : control.joints;
    if (ownedJoints != null) {
      final movable = [for (joint in AssemblyDefinitionFlattener.flattenView(assembly).joints) if ('${joint.role}'
        == "tree" && '${joint.type}' != "fixed") joint.id];
      if (ownerProgram != null && ownerProgram.toolChanger != null)
        ownedJoints = [for (joint in ownedJoints) if (movable.contains(joint)) joint];
      if (movable.length == ownedJoints.length) ownedJoints = null;
    }
    final converted = AssemblySimulationBridge.toRobotModel(assembly,
      physical,
      floating != null ? floating.state : savedState ?? session.projectAssemblyState, {
        freeOccurrences: [for (id in free.keys()) id],
        massOf: id -> masses.get(id),
        mobileBase: control == null && floating == null ? session.mobileBase : null,
        ownedJoints: ownedJoints,
        ownedSensors: control == null || ownedJoints == null ? null : control.sensors,
        floatingBase: floating != null
      });
    return {
      converted: converted,
      warnings: warnings,
      unowned: unowned,
      sceneParts: sceneParts,
      ownedJoints: ownedJoints
    };
  }

  public static function add(candidate:Simulation,
    scene:SimulationSceneHost,
    session:SimulationProjectHost,
    assembly:AssemblyDefinition,
    options:{final supportsClosures:Bool;
  final revision:Int;
  final robotIndex:Int;
  ?channels:Array<ProcessChannelDeclaration>,
    ?virtualWelder:Bool,
    ?control:SceneArtifactCellController,
    ?restContactGroup:Int64,
    ?virtualNutrunner:Bool,
    ?floating:materia.cadbridge.AssemblySimulationBridge.AssemblySimulationSubtree,
    ?savedState:materia.assembly.AssemblyDefinition.AssemblyStateRecord}):AssemblyRobot {
    final supportsClosures = options.supportsClosures;
    final revision = options.revision;
    final robotIndex = options.robotIndex;
    final channels = options.channels;
    final virtualWelder = options.virtualWelder ?? false;
    final control = options.control;
    final restContactGroup = options.restContactGroup;
    final virtualNutrunner = options.virtualNutrunner ?? false;
    final floating = options.floating;
    final savedState = options.savedState;
    final ownerProgram = programOf(session, control);
    final program = floating == null ? ownerProgram : null;
    final localToolsOnly = control != null || floating != null
      || (ownerProgram != null && ownerProgram.toolChanger != null);
    final data = modelData(scene, session, assembly, control, floating, savedState);
    final converted = data.converted;
    final warnings = data.warnings;
    final unowned = data.unowned;
    final sceneParts = data.sceneParts;
    final ownedJoints = data.ownedJoints;
    final physical = session.projectPhysical;
    if (physical == null) throw "Assembly physical properties are unavailable";
    final parts:Array<AssemblyPart> = [];
    // Link collision geometry is installed with generated-part hulls in the
    // collision phase; the runtime's generic 10 cm robot box is not a part shape.
    converted.model.collisionApproximation = CollisionApproximation.None;
    // Each part collides through its own hull on its body's link, unless the user turned it off.
    // A wheeled base rolls by its drive plant, which stands for its wheels' contact with the floor: their
    // hulls would only chatter against the floor and kick the wheel joints the odometry reads.
    final rolling = Map<Int, Bool>();
    if (converted.profile.mobileBase != null) {
      if (converted.profile.mobileBase.drive is Differential(left, right, _, _))
        {
        for (joint in converted.model.joints) {
          if (joint.id == left
            || joint.id == right) {
            rolling.set(converted.model.links.indexOf(joint.child),
              true);
          }
        }
      }
    }
    final contacts = Map<String, materia.project.SceneContactSurface>();
    final motion = session.machineMotion;
    if (motion != null && motion.contacts != null) {
      for (contact in motion.contacts) {
        contacts.set(contact.occurrence,
          contact.surface);
      }
    }
    final simulationShapes:Array<RobotRuntimeLinkShape> = [];
    // CAD physical-part hulls retain their exact convex geometry. Each takes its material's friction; parts
    // that declare a contact (a fixture block, a gauge finger) or are grip pads keep their own response.
    final fingerPadSurfaces = Map<String, materia.robot.model.CollisionShape.ContactSurface>();
    for (tool in session.robotTools) {
      if (tool.kind == "gripper") {
        final gripper = tool.gripper;
        if (gripper == null) throw 'Gripper tool "${tool.contact.occurrence}" has no physical pad description';
        final surface = SimulationContactSurfaces.gripperFinger(gripper.fingerPadFrictionCoefficient,
          gripper.fingerPadTorsionalFrictionMm / 1000);
        for (member in gripper.padMembers) fingerPadSurfaces.set(member, surface);
      }
    }
    final hobbingStock = motion?.hobbing?.stock;
    for (hull in AssemblySimulationBridge.shapes(converted.model)) {
      // RingStock owns removal for this workpiece. Its uncut convex envelope
      // would otherwise resist the cutter as an indestructible solid. Keep mass/inertia.
      if (hobbingStock != null && hull.shape.name == hobbingStock) continue;
      final record = sceneRecord(sceneParts, hull.shape.name);
      if (record != null && record.collisionEnabled && !rolling.exists(hull.link)) {
        final simulationShape = hull.shape;
        final surface = contacts.get(hull.shape.name);
        final friction = SimulationContactSurfaces.materialFriction(record.materialId, session.customMaterials);
        if (surface != null) {
          simulationShape.surface = SimulationContactSurfaces.declared(surface, friction);
          simulationShape.contact = surface.filter;
        } else {
          final padSurface = fingerPadSurfaces.get(hull.shape.name);
          simulationShape.surface = padSurface ?? SimulationContactSurfaces.robotPart(friction);
        }
        simulationShapes.push(hull);
      }
    }
    if (converted.closureIds.length > 0
      && !supportsClosures) {
      throw "Assembly closures require MuJoCo equality constraints: "
        + converted.closureIds.join(", ");
    }
    final closures:Array<SimulationClosure> = [];
    for (closure in converted.closures) {
      final type = switch (closure.type) {
        case materia.assembly.AssemblyDefinition.AssemblyJointType.Fixed:
          RobotKitRuntimeConstants.RK_RUNTIME_JOINT_FIXED;
        case materia.assembly.AssemblyDefinition.AssemblyJointType.Revolute,
          materia.assembly.AssemblyDefinition.AssemblyJointType.Continuous:
          RobotKitRuntimeConstants.RK_RUNTIME_JOINT_REVOLUTE;
        case materia.assembly.AssemblyDefinition.AssemblyJointType.Prismatic:
          RobotKitRuntimeConstants.RK_RUNTIME_JOINT_PRISMATIC;
        case materia.assembly.AssemblyDefinition.AssemblyJointType.Spherical:
          RobotKitRuntimeConstants.RK_RUNTIME_JOINT_SPHERICAL;
        case materia.assembly.AssemblyDefinition.AssemblyJointType.Cylindrical:
          RobotKitRuntimeConstants.RK_RUNTIME_JOINT_CYLINDRICAL;
        case materia.assembly.AssemblyDefinition.AssemblyJointType.Planar:
          RobotKitRuntimeConstants.RK_RUNTIME_JOINT_PLANAR;
        default:
          throw 'Unknown assembly closure "${closure.id}" type';
      }
      var parent = -1;
      var child = -1;
      for (index in 0...converted.model.links.length) {
        if (converted.model.links[index].id == closure.parent) parent = index;
        if (converted.model.links[index].id == closure.child) child = index;
      }
      if (parent < 0 || child < 0) throw 'Assembly closure "${closure.id}" references an unknown link';
      closures.push(SimulationClosure(parent, child, type, closure.anchorParent, closure.axisParent));
    }
    // Each tool reports on its sensor (a suction tool's vacuum, a torch's weld circuit), mounted at the tool's
    // contact on the link that carries it.
    for (tool in session.robotTools) {
      if (localToolsOnly && converted.partLinks.get(tool.contact.occurrence) == null) continue;
      final sensorId = tool.sensor;
      if (sensorId == null) continue;
      final carrier = converted.partLinks.get(tool.contact.occurrence);
      if (carrier == null) throw 'Robot tool "${tool.contact.occurrence}" is not part of the robot';
      if (tool.kind == "gripper") {
        final jointSwitches = [for (sensor in converted.model.sensors) if (sensor.id == sensorId) sensor];
        if (jointSwitches.length != 1 || jointSwitches[0].kind
          != "joint_switch") {
          throw 'Gripper sensor "$sensorId" must be a joint switch in the robot assembly';
        }
      } else {
        final kind = if (tool.kind == "screwdriver") materia.robot.tool.ScrewdriverContract.SENSOR_KIND
          else if (tool.kind == "torch") materia.process.tool.WeldSensor.KIND else "tool_vacuum_kpa";
        final sensor = converted.model.addSensor(materia.robot.model.Sensor(sensorId, kind, 0.0, sensorId));
        final mount = converted.model.addFrame(materia.robot.model.Frame(sensorId + " mount",
          converted.model.links[carrier.link]));
        mount.position = [carrier.offset.x, carrier.offset.y, carrier.offset.z];
        sensor.frame = mount;
      }
    }
    // A print job's heaters report on sensors of their own, mounted on the parts that carry the thermistors. In a cell
    // of several controllers, the job runs on the one whose robot drives the extruder.
    var printJob = floating == null ? session.printJob() : null;
    if (printJob != null && control != null
      && [for (joint in converted.model.joints) if (joint.id == printJob.extruder) joint].length == 0) {
      printJob = null;
    }
    if (printJob != null) {
      for (heater in printJob.heaters) {
        final carrier = converted.partLinks.get(heater.mount);
        if (carrier
          == null) {
          throw 'Heater "${heater.name}" is mounted on "${heater.mount}", which is not part of the printer';
        }
        final sensor = converted.model.addSensor(materia.robot.model.Sensor(heater.sensor,
          materia.robot.tool.HeaterSensor.KIND,
          0.0,
          heater.sensor));
        final mount = converted.model.addFrame(materia.robot.model.Frame(heater.sensor + " mount",
          converted.model.links[carrier.link]));
        mount.position = [carrier.offset.x, carrier.offset.y, carrier.offset.z];
        sensor.frame = mount;
      }
    }
    final loadedWire = floating == null ? session.wireCutJob() : null;
    var wireJob = loadedWire?.specification;
    if (wireJob != null && control != null && wireJob.program.controllerId != control.id) wireJob = null;
    final wireConfig = wireJob == null ? null : WireCutConfiguration(wireJob);
    if (wireConfig != null && wireJob != null) {
      final carrier = converted.partLinks.get(wireJob.supply.mount);
      final setup = wireConfig.newHeaterSetup();
      if (carrier == null) throw "Wire supply is not in its controller's assembly";
      final sensor = converted.model.addSensor(materia.robot.model.Sensor(setup.sensorId,
        materia.robot.tool.HeaterSensor.KIND, 0.0, setup.sensorId));
      final mount = converted.model.addFrame(materia.robot.model.Frame(setup.sensorId + " mount",
        converted.model.links[carrier.link]));
      mount.position = [carrier.offset.x, carrier.offset.y, carrier.offset.z];
      sensor.frame = mount;
    }
    // A frame on a link at a connector of the part riding it, in the link's frame and metres.
    final scale = physical.metresPerUnit;
    function mountFrame(name:String, at:SceneArtifactPlace):materia.robot.model.Frame
      return mountModelFrame(converted, assembly, scale, name, at);
    // Each tool's contact is a frame of the robot, where its arm's programs put the tool.
    final toolFrames = Map<String, materia.robot.model.Frame>();
    for (tool in session.robotTools) {
      if (!localToolsOnly
        || converted.partLinks.get(tool.contact.occurrence) != null) {
        toolFrames.set(tool.contact.occurrence,
          mountFrame(tool.contact.occurrence + " contact", tool.contact));
      }
    }
    // Each scanner, camera and laser senses from its mount connector. A depth camera is two co-registered imagers, its
    // colour and depth streams, each a camera sensor of the robot. Rendered laser profiles are hosted by SensorKit.
    final sensorFrames = Map<String, materia.robot.model.Frame>();
    for (declared in session.robotSensors) {
      if (localToolsOnly && converted.partLinks.get(declared.mount.occurrence) == null) continue;
      final lidar = declared.lidar;
      final camera = declared.camera;
      final frame = mountFrame(declared.id + " mount", declared.mount);
      sensorFrames.set(declared.id, frame);
      if (declared.kind == "laser") continue;
      if (lidar != null) {
        final sensor = converted.model.addSensor(materia.robot.model.Sensor(declared.id,
          declared.kind,
          declared.updateRate ?? 0.0,
          declared.id));
        sensor.rayCount = lidar.rayCount;
        sensor.maxRange = lidar.maxRange;
        sensor.frame = frame;
      }
      if (camera != null) {
        for (stream in [SimulatedCameras.COLOR, SimulatedCameras.DEPTH]) {
          final id = declared.id + "/" + stream;
          final sensor = converted.model.addSensor(materia.robot.model.Sensor(id,
            "camera",
            declared.updateRate ?? 0.0,
            id));
          sensor.camera = materia.robot.model.Sensor.CameraIntrinsics(camera.width,
            camera.height,
            camera.fx,
            camera.fy,
            camera.cx,
            camera.cy);
          sensor.frame = frame;
        }
      }
      if (lidar == null && camera == null) {
        final sensor = converted.model.addSensor(materia.robot.model.Sensor(declared.id,
          declared.kind,
          declared.updateRate ?? 0.0,
          declared.id));
        sensor.frame = frame;
      }
    }
    if (control != null && floating == null) {
      for (wire in session.signals) {
        if (wire.to.controller
          == control.id) {
          converted.model.addSensor(materia.robot.model.Sensor(wire.name,
            wire.analog ? "analog_input" : "digital_input",
            0.0,
            wire.name));
        }
      }
    }
    if (floating == null && ownerProgram != null && ownerProgram.toolChanger != null) {
      final changer = ownerProgram.toolChanger;
      // The simulated coupling supplies these discrete inputs from its physical graph.
      // Reserve local authored input IDs too, so a generic presence adapter cannot publish them.
      for (name in [changer.lockedInput].concat(changer.identityInputs)) {
        for (sensor in converted.model.sensors.copy()) {
          if (sensor.id == name) converted.model.sensors.remove(sensor);
        }
        converted.model.addSensor(materia.robot.model.Sensor(name, "digital_input", 0.0, name));
      }
    }
    final missionFrames = Map<String, materia.robot.model.Frame>();
    if (program != null) {
      function missionFrame(at:SceneArtifactPlace):Void {
        final name = AssemblyRobot.missionFrameName(at);
        if (!missionFrames.exists(name)) missionFrames.set(name, mountFrame(name, at));
      }
      for (step in program.steps) {
        if (step.kind == "moveJoints" || step.kind == "moveVia" || step.kind == "bend") {
          final at = step.at;
          if (at == null) throw 'Mission step "${step.kind}" has no mounted arm frame';
          missionFrame(at);
        }
        // Regrip transfers use the selected tool's primary TCP even when no separate moveVia step names it.
        final regrip = SheetBendingArtifact.regrip(step);
        final bend = SheetBendingArtifact.bend(step);
        if ((regrip != null && regrip.approach != null) || (bend != null && bend.clampApproach != null)) {
          for (tool in session.robotTools) {
            if ((step.tool == null || tool.channel == step.tool)
              && toolFrames.exists(tool.contact.occurrence)) {
              missionFrame(tool.contact);
            }
          }
        }
      }
    }
    final machine = floating == null ? session.machineMotion : null;
    var device:Null<materia.robot.runtime.VirtualDeviceOptions> = null;
    var virtualBinding:Null<materia.robot.device.DeviceBinding> = null;
    var extruder:Null<materia.robot.simulation.VirtualHeaters.HeaterExtruder> = null;
    var robotModel = converted.model;
    if (virtualWelder || virtualNutrunner) device = materia.robot.simulation.VirtualServoOptions.fromModel(robotModel);
    else if (printJob != null) {
      // The printer's heaters run on the device. Its board has no switch inputs for a CoreXY (a switch joint driven by
      // two motors), so the machine is referenced where its initial pose has it, and its home switches are not wired.
      robotModel.switches.truncate(0);
      final binding = materia.robot.device.DeviceBinding.bind(robotModel,
        materia.robot.device.DeviceLayout.forActuators(robotModel),
        printJob.controller.stepTickHz);
      robotModel = binding.model;
      virtualBinding = binding;
      device = materia.robot.runtime.VirtualDeviceOptions();
      device.actuators = binding.virtualActuators();
      device.baud = PrintProgramPlayer.LINK_BAUD;
      extruder = PrintProgramPlayer.extruderOnDevice(binding, printJob.extruder);
    } else if (wireJob != null) {
      final controllerSpec = wireJob.program.controller;
      if (controllerSpec == null) throw "Wire job needs its controller step rate";
      final binding = materia.robot.device.DeviceBinding.bind(robotModel,
        materia.robot.device.DeviceLayout.withSwitchInputs(robotModel),
        controllerSpec.stepTickHz);
      robotModel = binding.model;
      virtualBinding = binding;
      device = materia.robot.runtime.VirtualDeviceOptions();
      device.actuators = binding.virtualActuators();
      device.inputs = binding.virtualInputs();
      device.baud = PROGRAM_LINK_BAUD;
    } else if (machine != null && machine.virtualDevice == true) {
      // Each home or limit switch is read by the board beside its motor, as on the machine.
      final binding = materia.robot.device.DeviceBinding.bind(robotModel,
        materia.robot.device.DeviceLayout.withSwitchInputs(robotModel),
        40000);
      robotModel = binding.model;
      virtualBinding = binding;
      device = materia.robot.runtime.VirtualDeviceOptions();
      device.actuators = binding.virtualActuators();
      device.inputs = binding.virtualInputs();
      device.baud = PROGRAM_LINK_BAUD;
    }
    if (wireJob != null || (machine != null
      && (machine.program != null || machine.pressBrake != null))) {
      robotModel.materializeLimits(true);
    }
    if (virtualWelder || virtualNutrunner) {
      // The device's braking bound is the same arm-program policy, rather than an invented motor acceleration.
      for (joint in robotModel.joints) {
        final acceleration = joint.limits.maxAcceleration;
        joint.limits.maxAcceleration = acceleration == null ? MissionPlayer.ARM_ACCELERATION : Math.min(acceleration,
          MissionPlayer.ARM_ACCELERATION);
      }
    }
    final hobbing = machine?.hobbing;
    if (hobbing != null) {
      for (actuator in robotModel.actuators) {
        switch actuator.transmission {
          case SimpleTransmission(id, _, _) if (id == hobbing.axes[5]):
            final drive = actuator.drive?.servo();
            if (drive == null) throw "Hobbing table needs a servo drive";
            // Measured-master velocity feedforward requires a physical servo target;
            // a position-only computed-torque target has a steady moving-reference lag.
            if (actuator.servoStiffness <= 0) actuator.servoStiffness = drive.defaultStiffness();
            if (actuator.servoDamping
              <= 0) {
              actuator.servoDamping =
                materia.robot.model.ActuatorDrive.ServoDrive.defaultDamping(actuator.servoStiffness);
            }
            actuator.assumptions.push({
              quantity: "servo gains",
              label: "assumed drive-default table stiffness and 10 ms damping time"
            });
          case _:
        }
      }
    }
    final blueprint = RobotRuntimeCompiler.compile(robotModel, converted.profile, revision);
    // Published CNC clocks use the 1 ms owner cadence. The ordinary TOPP-RA
    // printer uses the simulation owner cadence (10 ms), including serial prefill.
    // Hobbing retains its explicitly configured table controller cadence below.
    if (hobbing == null && printJob == null
      && machine != null && machine.program != null) {
      blueprint.ownerPeriodNs = std.Int64.ofInt(1000000);
    }
    blueprint.linkCollisionShapes.truncate(0);
    for (source in simulationShapes) blueprint.linkCollisionShapes.push(source);
    // Process declarations own their value types and stop policies before remaining cabinet outputs
    // receive a default declaration.
    if (channels != null) {
      for (channel in channels) blueprint.addChannel(channel);
    }
    if (hobbing != null) {
      if (control != null) throw "Hobbing currently needs a single assembly controller";
      final index = [for (i in 0...robotModel.joints.length) if (robotModel.joints[i].id == hobbing.axes[5]) i];
      if (index.length != 1) throw "Hobbing table joint is missing";
      blueprint.addChannel(materia.robot.execution.GearEvents.declaration(index[0]));
      blueprint.ownerPeriodNs = std.Int64.ofInt(Math.round(1e9 / hobbing.controllerHz));
    }
    final guardPolicy = machine?.enclosureGuard;
    if (guardPolicy != null) {
      final door = [for (i in 0...robotModel.joints.length) if (robotModel.joints[i].id
        == guardPolicy.doorJoint) i];
      if (door.length != 1) throw "Enclosure door actuator joint is missing";
      blueprint.processModelJoints.push(door[0]);
    }
    // Each robot tool brings its own channels with the stop policy it needs (RobotKit's `ToolChannels`): a suction tool
    // keeps holding through a commanded stop, as when its base arrives somewhere carrying a part; a torch's arc and wire
    // go off on any stop. A declaration made above that disagrees with the tool is refused.
    for (tool in session.robotTools) {
      if (localToolsOnly && converted.partLinks.get(tool.contact.occurrence) == null) continue;
      final driver = ScrewdrivingArtifact.screwdriver(tool);
      if (driver != null) {
        for (name in [driver.feedJoint, driver.spindleJoint]) {
          var index = -1;
          for (i in 0...robotModel.joints.length) {
            if (robotModel.joints[i].id == name) index = i;
          }
          if (index < 0) throw 'Screwdriver process joint "$name" is absent';
          blueprint.processModelJoints.push(index);
        }
        blueprint.addTool(materia.robot.tool.ScrewdriverChannels(tool.channel,
          driver.directionChannel,
          driver.programChannel,
          driver.vacuumChannel));
        continue;
      }
      final welder = WeldingArtifact.torch(tool);
      blueprint.addTool(if (welder != null) materia.process.tool.WeldChannels(tool.channel,
        welder.wireSpeedChannel,
        welder.voltageChannel) else if (tool.kind == "gripper") materia.robot.tool.GripperChannels(tool.channel)
        else materia.robot.tool.SuctionChannels(tool.channel));
    }
    var heaterSetups:Array<materia.robot.simulation.VirtualHeaters.HeaterSetup> = [];
    if (printJob != null && device != null) {
      if (extruder == null) throw "Print job extruder is missing";
      heaterSetups = PrintProgramPlayer.heaterSetups(printJob, extruder);
      for (heater in printJob.heaters) blueprint.addTool(materia.robot.tool.HeaterChannels(heater.target, heater.fan));
      materia.robot.simulation.VirtualHeaters.configure(device, blueprint, heaterSetups);
    }
    if (wireConfig != null && device != null) {
      heaterSetups = [wireConfig.newHeaterSetup()];
      blueprint.addTool(wireConfig.heaterChannels);
      materia.robot.simulation.VirtualHeaters.configure(device, blueprint, heaterSetups);
    }
    if (control != null && floating == null) {
      for (name in control.channels) {
        var found = false;
        for (entry in blueprint.channels) {
          if (entry.id == name) found = true;
        }
        if (!found) {
          blueprint.addChannel(ProcessChannelDeclaration(name,
            control.analogChannels.contains(name)
            ? ProcessEventValue.Analog(0) : ProcessEventValue.Digital(ownerProgram
            != null && ownerProgram.toolChanger != null && ownerProgram.toolChanger.lockOutput == name)));
        }
      }
    }
    if (floating == null && ownerProgram != null && ownerProgram.toolChanger != null) {
      final name = ownerProgram.toolChanger.lockOutput;
      if ([for (entry in blueprint.channels) if (entry.id == name) entry].length == 0)
        blueprint.addChannel(ProcessChannelDeclaration(name, ProcessEventValue.Digital(true)));
    }
    if (virtualWelder && (!localToolsOnly || [for (tool in session.robotTools) if (WeldingArtifact.torch(tool) != null
      && converted.partLinks.exists(tool.contact.occurrence)) tool].length > 0)) {
      final torches = [for (tool in session.robotTools) if (WeldingArtifact.torch(tool) != null
        && (!localToolsOnly || converted.partLinks.exists(tool.contact.occurrence))) tool];
      if (torches.length != 1 || device == null) throw "A virtual welding device needs exactly one torch";
      final torch = torches[0];
      final welding = WeldingArtifact.torch(torch);
      if (welding == null) throw "Virtual welding profile is missing";
      materia.process.simulation.VirtualWelderSupply.configure(device,
        blueprint,
        {arc: torch.channel, wireSpeed: welding.wireSpeedChannel, voltage: welding.voltageChannel},
        welding.efficiency);
    }
    if (virtualNutrunner
      && (!localToolsOnly || [for (tool in session.robotTools) if (ScrewdrivingArtifact.screwdriver(tool) != null
      && converted.partLinks.exists(tool.contact.occurrence)) tool].length > 0)) {
      if (virtualWelder) throw "One virtual controller cannot have welding and nutrunner profiles together";
      final drivers = [for (tool in session.robotTools) if (ScrewdrivingArtifact.screwdriver(tool) != null
        && (!localToolsOnly || converted.partLinks.exists(tool.contact.occurrence))) tool];
      if (drivers.length != 1 || device == null) throw "A virtual nutrunner needs exactly one screwdriver";
      final tool = drivers[0];
      final driver = ScrewdrivingArtifact.screwdriver(tool);
      if (driver == null) throw "Virtual nutrunner capability is missing";
      // Process-owned axes are measured in the physical load, not emulated arm servo commands.
      device.actuators = [for (actuator in device.actuators)
        if (!blueprint.processModelJoints.contains(actuator.jointIndex)) actuator];
      materia.process.screwdriving.simulation.VirtualNutrunnerSupply.configure(device,
        blueprint,
        {
          start: tool.channel,
          direction: driver.directionChannel,
          program: driver.programChannel,
          vacuum: driver.vacuumChannel
        },
        materia.process.screwdriving.ScrewdriverFrames.MAXIMUM_SILENCE);
    }
    // A mobile robot stands at its origin on the floor; its root link is framed there.
    final origin = floating != null ? null : session.mobileBase?.origin;
    final position = if (floating != null) [
      floating.rootPose.x * physical.metresPerUnit,
      floating.rootPose.y * physical.metresPerUnit,
      floating.rootPose.z * physical.metresPerUnit
    ] else if (origin == null) [
      0.0,
      0.0,
      0.0
    ] else [
      origin.x,
      origin.y,
      0.0
    ];
    final rotation = if (floating != null) [
      floating.rootPose.qx,
      floating.rootPose.qy,
      floating.rootPose.qz,
      floating.rootPose.qw
    ] else if (origin == null) [
      0.0,
      0.0,
      0.0,
      1.0
    ] else [
      0.0,
      0.0,
      Math.sin(origin.yaw / 2),
      Math.cos(origin.yaw / 2)
    ];
    // Like a machine whose servos are on, its joints hold their designed pose until something commands
    // them, such as an arm while its base drives.
    final runtime = candidate.addRobotAtPose(blueprint,
      position,
      rotation,
      {
        virtualDevice: device,
        closures: closures,
        holdAtRest: true,
        linkExcludes: simulationExcludes(robotModel, simulationShapes),
        restContactGroup: restContactGroup
      });
    if (virtualBinding != null && virtualBinding.inputs.length > 0) {
      final switches = materia.robot.device.DeviceSwitchSensorAdapter(blueprint, runtime, virtualBinding);
      runtime.installSensorPoller(snapshot -> switches.poll(snapshot));
    }
    var offsetJob = session.cncJob();
    if (floating != null || (offsetJob != null && control != null && offsetJob.controllerId != control.id))
      offsetJob = null;
    var authored:Null<Array<materia.project.SceneArtifact.SceneArtifactPowerUpOffset>> = offsetJob != null
      ? offsetJob.powerUpOffsets : ownerProgram?.powerUpOffsets;
    var sideOffsets:Null<Array<materia.project.SceneArtifact.SceneArtifactPowerUpSideOffset>> = offsetJob
      != null ? offsetJob.powerUpSideOffsets : ownerProgram?.powerUpSideOffsets;
    if (ownerProgram != null && ownerProgram.toolChanger != null) {
      final joints = [for (joint in robotModel.joints) joint.id];
      if (authored != null) authored = [for (entry in authored) if (joints.contains(entry.joint)) entry];
      if (sideOffsets != null) {
        sideOffsets = [
          for (entry in sideOffsets) if ([for (contact in blueprint.switches) if (contact.id == entry.homeSwitch)
            contact].length == 1) entry
        ];
      }
    }
    if ((authored != null && authored.length > 0) || (sideOffsets != null && sideOffsets.length > 0)) {
      final named = Map<String, Float>();
      if (authored != null) {
        for (entry in authored) {
          if (entry == null || named.exists(entry.joint)) throw "Duplicate or null scene power-up offset";
          named.set(entry.joint, entry.offset);
        }
      }
      final base = materia.robot.runtime.PowerUpOffsets.resolve(blueprint, named);
      if (sideOffsets != null && sideOffsets.length > 0) {
        final sides = Map<String, Float>();
        for (entry in sideOffsets) {
          if (entry == null || sides.exists(entry.homeSwitch)) throw "Duplicate or null scene side offset";
          sides.set(entry.homeSwitch, entry.offset);
        }
        final placement = materia.robot.runtime.PowerUpSideOffsets.resolve(blueprint, base, sides);
        candidate.setPowerUpSides(robotIndex, placement.offsets, placement.drives);
      } else {
        candidate.setPowerUpOffsets(robotIndex, base);
      }
    }
    final robot = SimulatedRobot(AssemblyRobot.idFor(assembly,
      control == null || session.controllers.length == 1 ? null : control.id),
      runtime,
      robotModel.name,
      [for (link in robotModel.links) link.id],
      [for (joint in robotModel.joints) joint.id]);
    // A wheeled assembly's chassis rolls by the wheel rates the robot applies each tick, whoever commands them.
    var mobile:Null<MobileBase> = null;
    if (converted.profile.mobileBase != null) {
      mobile = MobileBase.fromBlueprint(robot, blueprint);
      final odometry = mobile.driveModel.createOdometry();
      if (odometry == null) throw "Only differential-drive assemblies can drive in the simulation";
      candidate.setDifferentialDrive(robotIndex,
        odometry.leftWheelJoint,
        odometry.rightWheelJoint,
        odometry.wheelRadius,
        odometry.trackWidth,
        odometry.leftDirection,
        odometry.rightDirection);
    }
    for (occurrence in assembly.occurrences) {
      if (unowned.exists(occurrence.id)) continue;
      final placed = converted.partLinks.get(occurrence.id);
      if (control != null && placed == null) continue;
      final center = session.assemblyPreviewCenter(occurrence.definition);
      if (center == null) throw 'Assembly part "${occurrence.definition}" has no preview center';
      if (placed == null) {
        throw 'Assembly occurrence "${occurrence.id}" has no simulated link '
          + '(controller=${control == null ? "all" : control.id}, controllers=${session.controllers.length}, '
          + 'robot=${robotModel.name}, owned joints=${ownedJoints == null ? "all" : ownedJoints.join(",")})';
      }
      parts.push({
        id: sceneIdFor(sceneParts, occurrence.id),
        robotIndex: robotIndex,
        linkIndex: placed.link,
        offset: placed.offset,
        center: [for (coordinate in center) coordinate * physical.metresPerUnit]
      });
    }
    final heaters = printJob == null && wireConfig == null ? null : materia.robot.simulation.VirtualHeaters(candidate,
      runtime,
      robotIndex,
      heaterSetups);
    return AssemblyRobot(robot,
      runtime,
      robotModel,
      blueprint,
      {
        parts: parts,
        shapes: AssemblySimulationBridge.shapes(robotModel),
        warnings: warnings,
        mobile: mobile,
        toolFrames: toolFrames,
        missionFrames: missionFrames,
        heaters: heaters,
        sensorFrames: sensorFrames,
        jointPlacements: converted.jointPlacements
      });
  }
}
