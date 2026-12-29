import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.control.RobotController;
import materia.machine.fluid.pneumatic.VacuumGenerator;
import materia.machine.process.screwdriving.ScrewdrivingScene;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.machine.screwdriving.ArmScrewdrivingTool;
import materia.machine.screwdriving.ScrewPresenter;
import materia.machine.screwdriving.ScrewdriverBit;
import materia.machine.screwdriving.TighteningController;
import materia.machine.standard.SocketHeadCapScrew;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Shared CAD-derived screw packets for a controller, backplate or full cabinet.
 * Preparing packets does not execute placement or complete the cabinet recipe.
 */
class CabinetScrewdrivingCell extends MachineAssembly {
  public final product = CabinetProduct();
  public final work:MachineAssembly;
  public final screw = SocketHeadCapScrew.metric("M3", 12);
  public final driver:ArmScrewdrivingTool;
  public final arm:CobotArm;
  public final presenter:ScrewPresenter;

  public function new(sleeveRadius:Float = 4, bothScrews:Bool = false, changer:Bool = false,
      ?selectedModules:Array<String>, wholeCabinet:Bool = false) {
    super();
    if (wholeCabinet && (!bothScrews || !changer || selectedModules != null))
      throw "Whole cabinet needs the complete product and changer at process fidelity";
    final chosen = wholeCabinet ? product.modules : selectedModules;
    if (selectedModules != null && !bothScrews) throw "Backplate preparation needs both screws per module";
    final count = if (wholeCabinet) 20 else if (selectedModules == null)(if (bothScrews) 2 else 1)
      else selectedModules.length * 2;
    driver = ArmScrewdrivingTool(ScrewdriverBit.forSocketScrew(screw, 45, sleeveRadius, 0.03));
    if (changer && sleeveRadius != 4) throw "Cabinet changer reference needs its declared 4 mm sleeve";
    final tool:materia.machine.robotics.ArmTool = if (changer) CabinetToolSet("driver",
      (if (wholeCabinet) CabinetToolSet.cabinetTools() else if (selectedModules == null) null
      else CabinetToolSet.backplateTools())) else driver;
    arm = CobotArm(Reach850, tool);
    work = if (wholeCabinet) product.assembly() else if (selectedModules == null)
      product.controllerMountingAssembly(if (bothScrews) [
        1,
        2
      ] else [1]) else product.moduleMountingAssembly(selectedModules);
    presenter = makePresenter(screw);
    include("arm", arm, AssemblyFrames.translation(0, 0, 220));
    addComponent("robotController", RobotController(6, count, 0, 0), AssemblyFrames.translation(1000, 600, 0));
    for (i in 1...7) connectPorts('axis$i', "robotController", 'axis$i', 'arm/driver$i', "bus");
    addComponent("tightening", TighteningController([1]), AssemblyFrames.translation(1000, 800, 0));
    addComponent("vacuum", VacuumGenerator(60, null, materia.machine.screwdriving.ScrewdrivingInterfaces.vacuum()),
      AssemblyFrames.translation(1000, 1100, 0));
    final power = arm.port(changer ? "power" : "driverPower");
    final control = arm.port("driverControl");
    final air = arm.port(changer ? "vacuum" : "driverVacuum");
    connectPorts("tool-power", "tightening", "toolPower", "arm/" + power.instanceId, power.portName);
    connectPorts("tool-control", "tightening", "tool", "arm/" + control.instanceId, control.portName);
    connectPorts("tool-vacuum", "vacuum", "vacuum", "arm/" + air.instanceId, air.portName);
    exposePort("mains", "tightening", "mains");
    exposePort("control", "tightening", "control");
    exposePort("air", "vacuum", "air");
    if (changer) {
      for (service in ["lock", "air1", "air2", "signal", "vacuumEnable"]) {
        final port = arm.port(service);
        exposePort("changer/" + service, "arm/" + port.instanceId, port.portName);
      }
    }
    include("work", work, AssemblyFrames.translation(0, -500, CabinetPlacementCell.TABLE_Z - 12));
    addComponent("fixture", CabinetParts("fixture", "CUSTOM-PLACEMENT-FIXTURE", 360, 320, 20),
      AssemblyFrames.translation(0, -500, CabinetPlacementCell.TABLE_Z - 20));
    if (chosen == null) {
      mountPresenter("presenter", presenter, AssemblyFrames.translation(250, -450, CabinetPlacementCell.TABLE_Z),
        "input1");
      if (bothScrews) addPresenter("presenter2", -350, "input2");
    } else {
      final layout = CabinetBackplateLayout(product);
      final kit = MachineAssembly();
      var hasKit = false;
      for (id in chosen) {
        if (id != "controller") {
          final spec = [for (entry in product.moduleSpecs) if (entry.id == id) entry][0];
          final at = AssemblyFrames.translated(layout.presentation(id),
            0,
            0,
            -(PartTray.SEAT_Z + CabinetBackplateLayout.CONTACT_GAP_MM));
          kit.include(id,
            PartTray(1, 1, spec.width, spec.depth, spec.width + 28, spec.depth + 20, {seatConnector: "seat-" + id}),
            at);
          hasKit = true;
        }
      }
      if (hasKit) include("kit", kit);
      mountPresenter("presenter", presenter, layout.presenterOrigin(0, wholeCabinet ? 20 : 12), "input1");
      for (i in 1...count) {
        addPresenterAt(presenterId(i), layout.presenterOrigin(i, wholeCabinet ? 20 : 12),
          'input${i+1}');
      }
    }
  }
  static function presenterId(index:Int):String return index == 0 ? "presenter" : "presenter" + (index + 1);
  static function makePresenter(screw:SocketHeadCapScrew):ScrewPresenter {
    final result = ScrewPresenter(screw, false, false);
    result.addComponent("part-present", materia.machine.control.DigitalSensor("presence"));
    result.addMemberConnector("nest", "sensor-head", AssemblyFrames.axial(32, 0, screw.length + 5));
    result.addMate("presence-mount", "fixed", "nest", "sensor-head", "part-present", "mount");
    return result;
  }
  function mountPresenter(id:String, built:ScrewPresenter, pose:materia.assembly.AssemblyRecord.AssemblyFrame,
      input:String):ScrewPresenter {
    include(id, built, pose);
    connectPorts(id + "-presence", id + "/part-present", "signal", "robotController", input);
    return built;
  }
  function addPresenter(id:String, y:Float, input:String):ScrewPresenter
    return addPresenterAt(id, AssemblyFrames.translation(250, y, CabinetPlacementCell.TABLE_Z), input);
  function addPresenterAt(id:String, pose:materia.assembly.AssemblyRecord.AssemblyFrame, input:String):ScrewPresenter
    return mountPresenter(id, makePresenter(screw), pose, input);

  public static function scene(fullPhysical:Bool = false, changer:Bool = false, ?selectedModules:Array<String>,
      wholeCabinet:Bool = false, planning:Bool = false):SceneArtifact.SceneArtifactData {
    if (fullPhysical) throw "Physical-tightening Track B mode is not enabled on this planning branch";
    if (wholeCabinet && (!changer || selectedModules != null))
      throw "Whole cabinet needs the complete product and changer at process fidelity";
    final modules = wholeCabinet ? CabinetProduct().modules : selectedModules ?? ["controller"];
    final cell = CabinetScrewdrivingCell(4, !fullPhysical, changer, selectedModules, wholeCabinet);
    final order = [for (module in modules) for (i in fullPhysical ? [1] : [1, 2]) module + "-screw" + i];
    if (wholeCabinet) {
      for (part in ["plate", "cover"]) {
        for (i in 1...5) order.push(part + "-screw" + i);
      }
    }
    // Explicit reference qualification for this simulated process model. Actual
    // cabinet joint limits remain absent from the product assembly recipe.
    final policies:Map<String, materia.machine.screwdriving.FastenedAssembly.FasteningPolicy> = [];
    for (screw in order) {
      policies.set(screw, {
        minimumDiameters: null,
        angleWindow: {minimum: fullPhysical ? 0.0 : 0.2, maximum: 1.0},
        torqueTarget: {
          torqueNm: fullPhysical ? 0.012 : 2.15,
          source: if (fullPhysical) "simulation-reference:cabinet-controller/M3/physical" else if (wholeCabinet)
            "simulation-reference:cabinet-closure/M3" else if (selectedModules == null)
            "simulation-reference:cabinet-controller/M3" else "simulation-reference:cabinet-backplate/M3"
        }
      });
    }
    final found = materia.machine.screwdriving.Fastenings.find(cell.work, policies).require();
    final candidates = [for (connection in found) if (order.contains(connection.screw.member)) connection];
    candidates.sort((a, b) -> order.indexOf(a.screw.member) - order.indexOf(b.screw.member));
    if (candidates.length != order.length) throw "Cabinet sequence lost its named screw connections";
    final scene = AssemblyPreview.scene(cell, if (wholeCabinet) "cabinet-closure-prepared" else if (selectedModules
      == null) "cabinet-controller-screw" else "cabinet-backplate-prepared", 0, null, !planning,
      planning ? member -> member.startsWith("arm/link")
      ? materia.machine.component.ComponentDetail.Envelope : materia.machine.component.ComponentDetail.Preview : null);
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Controller screw cell lost its CAD assembly";
    final state = AssemblyState(definition);
    final ready = cell.arm.ready();
    for (i in 0...6) state.setJoint('arm/j${i+1}', ready[i]);
    var pickup = AssemblyFrames.compose(state.worldPose("presenter/screw"), cell.screw.driveFrame());
    final direction = AssemblyFrames.transformVector(pickup, 0, 0, 1);
    pickup = AssemblyFrames.translated(pickup, -direction.x * 40, -direction.y * 40, -direction.z * 40);
    final joints = [for (i in 1...7) 'arm/j$i'];
    final limits:Array<{lower:Float, upper:Float}> = [];
    for (id in joints) {
      final matches = [for (joint in definition.joints) if (joint.id == id) joint];
      if (matches.length != 1 || matches[0].limits == null || matches[0].limits.lower == null
        || matches[0].limits.upper == null) {
        throw 'Controller screw arm has no bounded joint $id';
      }
      limits.push({lower: matches[0].limits.lower, upper: matches[0].limits.upper});
    }
    final fitted = cell.arm.tool;
    if (fitted == null || fitted.primaryFrame == null) throw "Controller screw cell needs its declared tool frame";
    final contact = fitted.workingFrameReference(fitted.primaryFrame);
    final initial = materia.cadbridge.robot.ToolAxisReach.solveFrame(state,
      {
        joints: joints,
        limits: limits,
        occurrence: "arm/tool/" + contact.instanceId,
        connector: contact.connectorName
      },
      pickup,
      ready);
    if (initial == null) throw "Controller screw presenter has no initial full-frame arm pose";
    for (i in 0...6) state.setJoint('arm/j${i+1}', initial[i]);
    var stagedScene:SceneArtifact.SceneArtifactData = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: state.record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: materia.cadbridge.robot.RobotScene.robotTools(fitted, "arm/tool"),
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    };
    SceneArtifact.assignToolControllers(stagedScene);
    final jobs = [for (index in 0...candidates.length) {
      final connection = candidates[index];
      final nest = presenterId(index);
      ScrewdrivingScene.fromFastening(cell.work,
        connection,
        "work/",
        stagedScene,
        {
          presenter: nest + "/nest",
          presentedScrew: nest + "/screw",
          presentSensor: nest + "/part-present",
          slot: 1
        },
        {
          policy: {
            runDownSpeed: fullPhysical ? 8 : 20,
            finalSpeed: fullPhysical ? 0.1 : 1,
            runDownTorqueLimit: fullPhysical ? 0.003 : 0.2,
            finalTorqueLimit: fullPhysical ? 0.02 : 2.15 * 1.3,
            maximumRunDownAngle: 160,
            minimumStroke: 2,
            maximumStroke: 18
          },
          // Synthetic joint response: the 2.15 Nm catalog demonstration target is
          // reached 0.7 rad after snug, inside the declared reference window.
          // Neither the catalog maximum nor this stiffness qualifies a cabinet joint.
          simulation: {
            leadInMm: 0.5,
            maximumAxisAngle: 0.1,
            prevailingTorque: fullPhysical ? 0.0002 : 0.05,
            stiffnessNmPerRad: 3,
            stripTorque: fullPhysical ? 0.025 : 2.15 * 1.5
          }
        });
    }];
    stagedScene = ScrewdrivingScene.stage(stagedScene, [for (index in 0...jobs.length)
      {body: jobs[index].screw, template: presenterId(index) + "/screw", like: jobs[index].screw}]);
    // Cabinet planning uses the shared process owner after geometric engagement.
    // Planning pickup and entry use canonical attachment events; no parallel
    // physics session or helical/clamp-force dynamics belongs to that gate.
    final engagement:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagement = {
      mode: materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewEngagementMode.ProcessModel
    };
    return {
      extensions: stagedScene.extensions,
      lengthUnit: stagedScene.lengthUnit,
      metresPerUnit: stagedScene.metresPerUnit,
      parts: stagedScene.parts,
      assemblyDefinition: stagedScene.assemblyDefinition,
      assemblyState: stagedScene.assemblyState,
      presentation: stagedScene.presentation,
      recipeDocument: stagedScene.recipeDocument,
      recipeDiagnostics: stagedScene.recipeDiagnostics,
      machining: stagedScene.machining,
      mobileBase: stagedScene.mobileBase,
      missions: [{
        controllerId: "robotController",
        steps: [for (planned in jobs) {
          kind: "screw",
          extensions: [
            ScrewdrivingArtifact.screwExtension(materia.process
              .screwdriving.SceneScrewInvocation.ScrewInvocation.Single(planned))
          ]
        }],
        extensions: [ScrewdrivingArtifact.missionExtension({screwEngagement: engagement})]
      }],
      robotTools: stagedScene.robotTools,
      robotSensors: stagedScene.robotSensors,
      machineMotion: stagedScene.machineMotion,
      controllers: stagedScene.controllers,
      signals: stagedScene.signals,
      project: stagedScene.project,
      printing: stagedScene.printing
    };
  }
  public static function preview():Bytes return SceneArtifact.encode(scene());
}
