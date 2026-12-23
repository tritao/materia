package tests;

import app.ApplicationSimulation;
import app.GeneratedAssemblyScene;
import app.Present;
import app.ProjectDocumentSession;
import cadkit.modeling.AssemblyModel;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.hardware.CylinderDriveSpec.CylinderControlSpec;
import processkit.screwdriving.ChannelScrewdriverOutputs;
import processkit.screwdriving.TighteningProgram;
import processkit.session.SimulatedToolsSessionProvider;
import robotkit.tool.ScrewdriverContract;
import robotkit.world.RobotWorld;
import spatialkit.Transform3;
import std.Int64;

/** Real process adapters on separately mounted CAD runtimes, through normal application startup. */
@:access(app.ApplicationSimulation)
@:access(robotkit.simulation.Simulation)
class ToolProcessRuntimeTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  public static function run(backend:Int):Void {
    for (mounted in ["gripper", "driver"]) mountedProcess(backend, mounted);
  }

  static function scene(mounted:String):GeneratedAssemblyScene {
    var cad = new AssemblyModel("m");
    var ids = ["arm", "gripper", "gripper/left", "gripper/right", "driver", "driver/feed", "driver/bit"];
    for (id in ids) {
      cad.add(id);
      cad.connector(id, "mount", AssemblyFrames.identity());
      cad.connector(id, "tcp", AssemblyFrames.identity());
    }
    cad.connector("arm", "flange", AssemblyFrames.translation(0.5, 0, 0));
    cad.connector("arm", "gripper-dock", AssemblyFrames.translation(-0.4, 0, 0));
    cad.connector("arm", "driver-dock", AssemblyFrames.translation(-0.8, 0, 0));
    cad.connector("driver/bit", "tip", AssemblyFrames.translation(0, 0, 0.103));
    for (id in ["gripper", "driver"])
      cad.mate(id + "-seat", "fixed", "arm", id == mounted ? "flange" : id + "-dock", id, "mount");
    cad.mateOnAxis("left",
      "prismatic",
      "gripper",
      "mount",
      "gripper/left",
      "mount",
      new AssemblyVector(1, 0, 0),
      0,
      {lower: 0, upper: 0.02, velocity: 0.1, effort: 400, overtravel: 0.001});
    cad.mateOnAxis("right",
      "prismatic",
      "gripper",
      "mount",
      "gripper/right",
      "mount",
      new AssemblyVector(1, 0, 0),
      0,
      {lower: -0.02, upper: 0, velocity: 0.1, effort: 400, overtravel: 0.001});
    cad.couple("mirrored-jaws", "left", "right", -1);
    cad.actuateDrive({
      id: "jaw-cylinder",
      joint: "left",
      drive: "cylinder",
      maxEffort: 400,
      maxRate: 0.1,
      cylinder: {
        bore: 0.025,
        rod: 0.01,
        stroke: 0.02,
        pressurePa: 600000,
        channelA: "extend",
        channelB: "retract",
        extendSign: 1,
        control: CylinderControlSpec.Pneumatic(0.1, false, null),
        supply: "air"
      }
    });
    cad.addSensor({
      id: "gripped",
      kind: "joint_switch",
      joint: "left",
      windowLower: 0.005,
      windowUpper: 0.015,
      hysteresis: 0.0001
    });
    cad.addSensor({
      id: "closed",
      kind: "joint_switch",
      joint: "left",
      windowLower: 0.0195,
      windowUpper: 0.021,
      hysteresis: 0.0001
    });
    cad.mateOnAxis("feed",
      "prismatic",
      "driver",
      "mount",
      "driver/feed",
      "mount",
      new AssemblyVector(0, 0, 1),
      0,
      {lower: -0.02, upper: 0, velocity: 0.1, effort: 40, overtravel: 0.0011});
    cad.mateOnAxis("spindle",
      "continuous",
      "driver/feed",
      "mount",
      "driver/bit",
      "mount",
      new AssemblyVector(0, 0, 1),
      0,
      {lower: -1000, upper: 1000, velocity: 60, effort: 20});
    cad.addEncoder({id: "stroke", joint: "feed", kind: "absolute", counts: 1000});
    var definition = cad.definition("mounted-tool-processes");
    var centers = new Map<String, Array<Float>>();
    for (id in ids) centers.set(id, [0.0, 0.0, 0.0]);
    return {
      objects: [for (id in ids) {
        id: "project:" + id,
        label: id,
        type: "rectangle",
        x: 0.0,
        y: 0.0,
        z: 0.0,
        width: 0.01,
        height: 0.01,
        depth: 0.01,
        collisionEnabled: false,
        dynamicBody: false,
        mass: 0.1,
        red: 0.5,
        green: 0.5,
        blue: 0.5,
        visible: true
      }],
      geometryBySnapshot: new Map(),
      assemblyDefinition: definition,
      assemblyState: new cadkit.modeling.AssemblyState(definition).record(),
      localCentersByDefinition: centers,
      metresPerUnit: 1.0,
      recipeDocument: null,
      physical: {
        metresPerUnit: 1.0,
        parts: [for (id in ids) {
          id: id,
          materialId: "machined-steel",
          volume: 0.0001,
          density: 1000.0,
          centerOfMass: [0.0, 0.0, 0.0],
          inertia: [1e-8, 0.0, 0.0, 0.0, 1e-8, 0.0, 0.0, 0.0, 1e-8]
        }]
      },
      robotTools: [
        {
          kind: "gripper",
          members: ["gripper", "gripper/left", "gripper/right"],
          contact: {occurrence: "gripper", connector: "tcp"},
          channel: "close",
          sensor: "gripped",
          gripper: {
            padMembers: ["gripper/left", "gripper/right"],
            envelopeMembers: ["gripper", "gripper/left", "gripper/right"],
            minimumPartWidthMm: 1,
            nominalPartWidthMm: 10,
            maximumPartWidthMm: 20,
            fingerLengthMm: 20,
            fingerPadFrictionCoefficient: 0.5,
            fingerPadTorsionalFrictionMm: 5.0
          }
        },
        {
          kind: "screwdriver",
          members: ["driver", "driver/feed", "driver/bit"],
          contact: {occurrence: "driver/bit", connector: "tip"},
          channel: "start",
          sensor: "driver-feedback",
          screwdriver: {
            bit: {kind: "hex", size: "4"},
            bitMember: "driver/bit",
            directionChannel: "reverse",
            programChannel: "program",
            vacuumChannel: "vacuum",
            feedJoint: "feed",
            spindleJoint: "spindle",
            strokeEncoder: "stroke",
            maxTorque: 20,
            maxSpeed: 60,
            strokeMm: 20,
            springRate: 2
          }
        }
      ],
      missions: [{
        steps: [{kind: "changeTool", targetToolId: mounted == "gripper" ? "driver" : "gripper"}],
        toolChanger: {
          master: {occurrence: "arm", connector: "flange"},
          lockOutput: "lock",
          lockedInput: "locked",
          identityInputs: ["identity-0", "identity-1"],
          initialToolId: mounted,
          maximumObservationAgeSeconds: 0.1,
          tools: [
            {
              id: "gripper",
              channel: "close",
              occurrence: "gripper",
              connector: "mount",
              identityCode: 1,
              dock: {occurrence: "arm", connector: "gripper-dock"}
            },
            {
              id: "driver",
              channel: "start",
              occurrence: "driver",
              connector: "mount",
              identityCode: 2,
              dock: {occurrence: "arm", connector: "driver-dock"}
            }
          ]
        }
      }]
    };
  }

  static function mountedProcess(backend:Int, mounted:String):Void {
    var document = new ProjectDocumentSession(null, false);
    var application = new ApplicationSimulation(new RobotWorld(), backend);
    try {
      document.openGeneratedProject(scene(mounted), Present.of(null));
      check(application.rebuild(document.sensors, document.scene, document),
        'Mounted $mounted startup on backend $backend: ${application.error}');
      var physical = application.simulation,
        space = application.space,
        tools = SimulatedToolsSessionProvider.tools(application);
      if (physical == null || space == null || tools == null) throw "Missing tool process simulation";
      var gripper = tools.grippers[0], driver = tools.screwdrivers[0];
      check(gripper.runtime != driver.runtime && physical.robots[0] != gripper.runtime
        && physical.robots[0] != driver.runtime, "arm, gripper and screwdriver have distinct physical runtimes");
      for (runtime in [gripper.runtime, driver.runtime]) {
        var index = physical.robots.indexOf(runtime), measured = physical.observeRobotMount(index);
        check(measured.mounted && measured.parentRobotIndex == 0 && measured.stepIndex == Int64.ofInt(0),
          "startup mounts are visible in the actual physics snapshot");
      }
      if (mounted == "gripper") {
        gripper.runtime.writeDigitalOutput("close", true);
        for (_ in 0...200) space.session.step();
        var left = gripper.runtime.snapshot().q.get(0), right = gripper.runtime.snapshot().q.get(1);
        check(left > 0.019 && right < -0.019 && Math.abs(left + right) < 0.0001,
          'Mounted gripper closes its physically coupled jaws ($backend: $left, $right)');
        check(switch gripper.runtime.channelValue("extend") {
          case Digital(on): !on;
          case _: false;
        }, "mounted gripper deenergizes its valve pulse after latching");
        gripper.runtime.writeDigitalOutput("close", false);
        for (_ in 0...200) space.session.step();
        check(Math.abs(gripper.runtime.snapshot().q.get(0)) < 0.001,
          "mounted gripper reopens through its own cylinder and valve runtime");
      } else {
        // Nest support and screw are beyond the tool bodies, as in the process regression.
        var support = space.session.createObject(nativekit.sim.MotionType.Static,
          nativekit.sim.SimShape.box(0.005, 0.005, 0.005),
          new Transform3(0.5, 0, 0.0959),
          0);
        var screw = space.session.createObject(nativekit.sim.MotionType.Dynamic,
          nativekit.sim.SimShape.box(0.0001, 0.0001, 0.0001),
          new Transform3(0.5, 0, 0.101),
          0.01);
        var head = new Transform3(0.5, 0, 0.1), body = new Transform3(0.5, 0, 0.101);
        driver.configure(1, {
          program: new TighteningProgram({
            runDownSpeed: 20,
            finalSpeed: 2,
            targetTorque: 9.9,
            minimumAngle: 0.4,
            maximumAngle: 0.6,
            runDownTorqueLimit: 1,
            finalTorqueLimit: 12,
            maximumRunDownAngle: 30,
            minimumStroke: 0.5,
            maximumStroke: 15
          }),
          joint: {
            leadMm: 1,
            runDownMm: 2,
            leadInMm: 0.5,
            maximumAxisAngle: 0.1,
            springRate: 2,
            prevailingTorque: 0.2,
            stiffnessNmPerRad: 19.4,
            stripTorque: 20
          },
          screw: screw,
          hand: 1,
          work: () -> ({
            head: head,
            screwPose: body,
            engagementPoint: [0.5, 0.0, 0.1],
            hole: [0.5, 0.0, 0.1],
            direction: [0.0, 0.0, 1.0],
            damagedLeadIn: false
          })
        });
        var outputs = new ChannelScrewdriverOutputs(driver.runtime,
          {start: "start", direction: "reverse", program: "program", vacuum: "vacuum"});
        outputs.selectProgram(1);
        for (_ in 0...100) space.session.step();
        outputs.vacuum(true);
        space.session.step();
        check(driver.carried() == screw, "independently mounted screwdriver picks up its real screw");
        outputs.start(true);
        for (_ in 0...5000) if (driver.reading().result == 0) space.session.step();
        check(driver.reading().result == ScrewdriverContract.OK
          && Math.abs(driver.reading().torqueNm - 9.9) < 1e-9,
          'independently mounted screwdriver completes tightening ($backend: result=${driver.reading().result}, torque=${driver.reading().torqueNm})');
        outputs.start(false);
        // Keep support alive for the full tightening sequence.
        check(support != null, "screw nest support remained present");
      }
      println('Mounted $mounted process passed on backend $backend');
      application.dispose();
      document.dispose();
    } catch (error:Exception) {
      application.dispose();
      document.dispose();
      throw error;
    }
  }
}
