package app;

import materia.machine.artifacts.MachineArtifacts;
import materia.machine.testing.ArmWeldingToolFixture;
import materia.machine.testing.RobotArmFixture.ArmBlock;
import materia.machine.testing.RobotArmFixture.ArmTable;
import materia.machine.testing.WeldingWorkpieceFixture;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyPreview;
import materia.cadbridge.robot.EndEffectorControls;
import materia.cadbridge.robot.RobotScene;
import materia.machine.welding.GasCylinder;
import materia.machine.welding.WeldMetal;
import materia.machine.welding.WeldingEquipment;
import materia.machine.welding.WeldingEquipment.WeldingEquipmentData;
import materia.machine.welding.WeldingMission;
import materia.machine.welding.WeldingPowerSource;
import materia.machine.welding.Weldment;
import materia.machine.welding.WireFeeder;
import materia.machine.welding.WorkClamp;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;

/** Self-contained 5-axis XYZ+CA gantry welder fixture built in-process for app/MuJoCo tests. */
class GantryWelderSceneFixture extends materia.machine.gantry.Gantry {
  /** Shared table height, mm. */
  public static inline final TABLE_TOP:Float = 800;
  /** The forward torch reach shifts the useful tool workspace ahead of the Y carriage travel. */
  public static inline final TABLE_CENTRE_Y:Float = 200;
  public static inline final WORK_Y:Float = 200;
  /** The workpiece's origin, the plate's centre, on the table. */
  public static inline final WORK_X:Float = 450;
  static inline final FIXTURE_SIZE:Float = 20;
  /** Assumed race-root diameter for this generic 16 mm, 10 mm-lead ball screw, mm. */
  static inline final SCREW_RACE_ROOT_DIAMETER:Float = 13;
  /** The work clamp's seat on the plate's top, in the plate's frame: a back corner, clear of the seams. */
  public static inline final CLAMP_X:Float = -60;
  public static inline final CLAMP_Y:Float = 62;

  public final tool:materia.machine.robotics.EndEffector;
  public final feeder = WireFeeder(150, 240, 180);
  public final source = WeldingPowerSource();
  public final cylinder = GasCylinder();
  public final clamp = WorkClamp();
  public final work:WeldingWorkpieceFixture;

  public function new(?workpiece:WeldingWorkpieceFixture) {
    final screw =
      materia.machine.gantry.GantrySpec.GantryDrive.Screw(materia.machine
      .motion.LeadScrewThread(materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily.Ball,
      16,
      10,
      1,
      materia.machine.motion.LeadScrewThread.LeadScrewHand.RightHand,
      SCREW_RACE_ROOT_DIAMETER));
    super(materia.machine.gantry.GantrySpec(1200,
      1000,
      600,
      {
        driveX: screw,
        driveY: screw,
        driveZ: screw,
        head: materia.machine.gantry.GantrySpec.GantryHead.CA,
        supplyVoltage: materia.machine.motion.ServoMotor.LOW_VOLTAGE_BUS,
        frontExtension: 200,
        sideExtension: 100,
        frameLift: 500,
        toolReach: 250
      }), "GWL");
    final head:materia.machine.gantry.RotaryHead = this.head ?? throw Exception("Missing head");
    tool = ArmWeldingToolFixture().build(head.flange);
    work = workpiece ?? WeldingWorkpieceFixture();
    group("Welding tool");
    include("tool", tool);
    final flange = connector("toolFlange");
    addMate("torch-mount", "fixed", flange.instanceId, flange.connectorName, "tool/plate", "robot");
    exposeConnector("toolTcp", "tool/torch", "tcp");
    function at(x:Float, y:Float, z:Float):AssemblyFrame return AssemblyFrames.translation(x, y, z);
    group("Welding services");
    addComponent("source", source, at(-800, 100, 0));
    addComponent("feeder", feeder, at(-700, 300, 0));
    addComponent("cylinder", cylinder, at(-800, 500, 0));

    group("Workholding");
    addComponent("table", ArmTable(900, 500, TABLE_TOP), at(600, TABLE_CENTRE_Y, 0));
    final seatY = WORK_Y - TABLE_CENTRE_Y;
    addMemberConnector("table", "weldmentSeat", AssemblyFrames.axial(WORK_X - 600, seatY, TABLE_TOP));
    final stop = WeldingWorkpieceFixture.PLATE_WIDTH / 2 + FIXTURE_SIZE / 2;
    addMemberConnector("table", "fixtureNearSeat", AssemblyFrames.axial(WORK_X - 600, seatY - stop, TABLE_TOP));
    addMemberConnector("table", "fixtureFarSeat", AssemblyFrames.axial(WORK_X - 600, seatY + stop, TABLE_TOP));
    final fixture =
      ArmBlock(WeldingWorkpieceFixture.PLATE_LENGTH, FIXTURE_SIZE, FIXTURE_SIZE, "steel", "Fixture", true);
    addComponent("fixtureNear", fixture);
    addComponent("fixtureFar", fixture);
    addMate("fixture-near-mate", "fixed", "table", "fixtureNearSeat", "fixtureNear", "base");
    addMate("fixture-far-mate", "fixed", "table", "fixtureFarSeat", "fixtureFar", "base");
    group("Weldment");
    include("work", work);
    addMate("work-mate", "fixed", "table", "weldmentSeat", "work/basePlate", "base");
    addMemberConnector("work/basePlate", "clampSeat",
      AssemblyFrames.axial(CLAMP_X, CLAMP_Y, WeldingWorkpieceFixture.PLATE_THICKNESS));
    addComponent("clamp", clamp);
    addMate("clamp-mate", "fixed", "work/basePlate", "clampSeat", "clamp", "contact");

    connectPorts("gas-hose", "cylinder", "gas", "source", "gas",
      materia.machine.welding.WeldingServiceStock.gasHose(3));
    connectPorts("weld-cable",
      "source",
      "weldPositive",
      "feeder",
      "power",
      materia.machine.welding.WeldingServiceStock.powerLead(false, 3, 35));
    connectPorts("feeder-gas", "source", "gasOut", "feeder", "gas",
      materia.machine.welding.WeldingServiceStock.gasHose(3));
    connectPorts("feeder-control",
      "source",
      "feederControl",
      "feeder",
      "control",
      materia.machine.welding.WeldingServiceStock.controlLead(3, 12));
    connectPorts("work-lead",
      "source",
      "weldNegative",
      "clamp",
      "lead",
      materia.machine.welding.WeldingServiceStock.powerLead(true, 3, 35));
    connectPorts("torch-power", "feeder", "torchPower", "tool/torch", "power");
    connectPorts("torch-gas", "feeder", "torchGas", "tool/torch", "gas");
    connectPorts("torch-wire", "feeder", "torchWire", "tool/torch", "wire");
    connectPorts("torch-control", "feeder", "torchControl", "tool/torch", "control");
    addBomItem(materia.machine.welding.WeldingServiceStock.torchPack("GANTRY", 3));
    exposePort("mains", "source", "mains");
    exposePort("control", "source", "control");
  }

  public function weldment():Weldment return work.weldment().prefixed("work/");

  public function equipment():WeldingEquipmentData return WeldingEquipment.of(this, [weldment()]);

  public static function load():MachineScene {
    final cell = GantryWelderSceneFixture();
    cell.check().throwIfErrors();
    final scene = AssemblyPreview.scene(cell, "gantry-welder");
    scene.robotTools = RobotScene.robotTools(cell.tool, "tool", cell.equipment());
    final weldment = cell.weldment();
    final state = AssemblyState(cell.definition());
    final found = weldment.findIn(cell, cell.solvedPoses(state));
    final arc = EndEffectorControls.derive(cell.tool, "tool").arcs[0];
    final tip = state.worldConnector("tool/" + arc.member, arc.tcpConnector);
    final work = AssemblyFrames.inverse(state.worldPose(weldment.reference));
    final at = AssemblyFrames.transformPoint(work, tip.x, tip.y, tip.z);
    final wire = AssemblyFrames.transformVector(AssemblyFrames.compose(work, tip), 0, 0, 1);
    final home:materia.machine.welding.WeldingMission.TorchPlace = {
      position: Vector(at.x, at.y, at.z),
      wire: Vector(wire.x, wire.y, wire.z)
    };
    final feeder = cell.feeder;
    final mission = WeldingMission.generate(weldment,
      found,
      {
        diameterMm: feeder.wireDiameterMm,
        depositionEfficiency: feeder.depositionEfficiency,
        maxSpeedMPerMin: feeder.maxSpeedMPerMin
      },
      WeldMetal.carrierOf(cell, weldment),
      scene.metresPerUnit,
      home);
    scene.missions = [{steps: mission.require()}];
    return MachineArtifacts.artifactLoader(SkipExtensions,
      PreparedSceneCaches.current()).load(SceneArtifact.encode(scene));
  }
}
