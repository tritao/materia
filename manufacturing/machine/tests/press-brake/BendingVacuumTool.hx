import PressBrake.PressBlock;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.fluid.pneumatic.SuctionCup;
import materia.machine.fluid.pneumatic.VacuumControlValve;
import materia.machine.fluid.pneumatic.VacuumGenerator;
import materia.machine.fluid.pneumatic.VacuumPressureSensor;
import materia.machine.fluid.pneumatic.VacuumSourceFacet;
import materia.machine.robotics.ArmTool;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorPlate;
import materia.machine.robotics.RobotFlange;
import materia.process.SceneArtifactSuction;
import materia.process.SceneArtifactSuction.SuctionModels;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** One inlet and four separately connected vacuum outlets, all on the same physical gallery. */
class BendingVacuumManifold extends MachineComponent {
  public function new() {
    super("BENDING-VACUUM-MANIFOLD-4", "Assumed four-cup vacuum distributor", "aluminium 6061", true);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "input", kind: Vacuum, role: Consumer, iface: PushIn(6), required: true});
    for (index in 1...5) {
      final port = "out" + index;
      addPort({name: port, kind: Vacuum, role: Supply, iface: PushIn(6), required: true});
      addBridge("input", port);
    }
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.boxBetween(-10, 10, -7, 7, 0, 20), "Manifold");
}

/** Offset four-cup tool for the reference parts; the contact footprint is independent of the flange adapter. */
class BendingVacuumTool implements ArmTool {
  /** Suction contact uses the cup axis (+Y); the stock grip uses its outward normal (+Z). */
  public static function gripFromTcp():Transform3
    return Transform3.from(Vec3(0, 0, HOLD_GAP_METRES),
      Quat.fromAxisAngle(Vec3(1, 0, 0), -Math.PI / 2));

  public static inline final CUP_DIAMETER:Float = 8;
  public static inline final CUP_HEIGHT:Float = 8;
  public static inline final PITCH_X:Float = 10;
  public static inline final PITCH_Y:Float = 10;
  public static inline final BAR_HEIGHT:Float = 5;
  public static inline final SUPPORT_THICKNESS:Float = 5;

  /** The sheet's assumed distance from the cups while held: the plans clear the stock by it, and the simulation holds it there. */
  public static inline final HOLD_GAP_METRES:Float = 0.001;

  /** Explicit simulation allowance for support settling and endpoint error, not a cup compression rating. */
  public static inline final PICKUP_CONTACT_ALLOWANCE_METRES:Float = 0.0001;

  /** Assumed offset keeps the flange toward the free wall edge, away from the tool line. */
  public static inline final FLANGE_OFFSET:Float = 200;

  public function new(public final flangeOffset:Float = FLANGE_OFFSET) {
    if (!Math.isFinite(flangeOffset) || flangeOffset < 0) throw "Vacuum flange offset must be finite nonnegative mm";
  }

  public function expose(arm:MachineAssembly):Void {
    arm.exposeConnector("toolContact", "tool/bar", "contact");
    arm.exposePort("compressedAir", "tool/ejector", "air");
    arm.exposePort("vacuumControl", "tool/valve", "control");
    arm.exposePort("vacuumPressure", "tool/pressureSensor", "pressureSignal");
  }

  public function build(flange:RobotFlange):EndEffector {
    final tool = EndEffector();
    tool.group("Vacuum tool");
    final plate = EndEffectorPlate(flange);
    tool.addComponent("plate", plate);
    tool.mount("plate", "robot");
    tool.addComponent("bar",
      PressBlock("BENDING-VACUUM-BAR", "Four-cup carrier", PITCH_X + CUP_DIAMETER, PITCH_Y + CUP_DIAMETER,
      BAR_HEIGHT));
    // Service bodies sit along the bridge axis, outside the flange adapter.
    // Quarter-turn grips put this axis along the bend, rather than swinging
    // a transverse service body down toward the bed as the wall folds.
    tool.addComponent("servicePlate",
      PressBlock("BENDING-VACUUM-SERVICE-PLATE", "Vacuum service plate", 180, plate.diameter, SUPPORT_THICKNESS));
    tool.addMate("service-plate-mount", "fixed", "plate", "tool", "servicePlate", "mount");
    tool.addComponent("bridge",
      PressBlock("BENDING-VACUUM-BRIDGE", "Offset vacuum bridge", flangeOffset + PITCH_X + CUP_DIAMETER, 20,
      SUPPORT_THICKNESS));
    tool.addMemberConnector("servicePlate", "bridgeSeat", AssemblyFrames.axial(flangeOffset / 2, 0, SUPPORT_THICKNESS));
    tool.addMate("bridge-mount", "fixed", "servicePlate", "bridgeSeat", "bridge", "mount");
    tool.addMemberConnector("bridge", "barSeat", AssemblyFrames.axial(flangeOffset / 2, 0, SUPPORT_THICKNESS));
    tool.addMate("bar-mount", "fixed", "bridge", "barSeat", "bar", "mount");
    tool.addMemberConnector("bar", "contact", AssemblyFrames.axial(0, 0, BAR_HEIGHT + CUP_HEIGHT));
    tool.workingFrame("contact", "bar", "contact", true);
    // Assumed ejector rating; no cup holding force or moment rating is inferred.
    tool.addComponent("ejector", VacuumGenerator(60));
    tool.addMemberConnector("servicePlate", "ejectorSeat", AssemblyFrames.alongY(-55, 0, 0, 0, 0, -1));
    tool.addMate("ejector-mount", "fixed", "servicePlate", "ejectorSeat", "ejector", "mount");
    tool.addComponent("manifold", BendingVacuumManifold());
    tool.addMemberConnector("servicePlate", "manifoldSeat", AssemblyFrames.alongY(55, 0, 0, 0, 0, -1));
    tool.addMate("manifold-mount", "fixed", "servicePlate", "manifoldSeat", "manifold", "mount");
    tool.addComponent("valve", VacuumControlValve(6));
    tool.addMemberConnector("servicePlate", "valveSeat", AssemblyFrames.alongY(80, 0, 0, 0, 0, -1));
    tool.addMate("valve-mount", "fixed", "servicePlate", "valveSeat", "valve", "mount");
    tool.connectPorts("ejector-valve", "ejector", "vacuum", "valve", "vacuumIn");
    tool.addComponent("pressureSensor", VacuumPressureSensor(6));
    tool.addMemberConnector("servicePlate", "pressureSeat", AssemblyFrames.alongY(-80, 0, 0, 0, 0, -1));
    tool.addMate("pressure-mount", "fixed", "servicePlate", "pressureSeat", "pressureSensor", "mount");
    tool.connectPorts("valve-pressure", "valve", "vacuumOut", "pressureSensor", "vacuumIn");
    tool.connectPorts("pressure-manifold", "pressureSensor", "vacuumOut", "manifold", "input");
    var index = 0;
    for (x in [-PITCH_X / 2, PITCH_X / 2]) {
      for (y in [-PITCH_Y / 2, PITCH_Y / 2]) {
        final id = "cup" + (++index);
        final seat = id + "Seat";
        tool.addComponent(id, SuctionCup(CUP_DIAMETER, CUP_HEIGHT));
        tool.addMemberConnector("bar", seat, AssemblyFrames.axial(x, y, BAR_HEIGHT));
        tool.addMate(id + "-mount", "fixed", "bar", seat, id, "mount");
        tool.connectPorts(id + "-vacuum", "manifold", "out" + index, id, "vacuum");
      }
    }
    tool.exposePort("compressedAir", "ejector", "air");
    tool.exposePort("vacuumControl", "valve", "control");
    tool.exposePort("vacuumPressure", "pressureSensor", "pressureSignal");
    return tool;
  }

  /** Explicit ideal zero-leak model of the installed source; the maximum is not guaranteed cup pressure. */
  public static function idealSimulation(tool:EndEffector):SceneArtifactSuction {
    final sources:Array<VacuumSourceFacet> = [];
    for (member in tool.components()) {
      final source = VacuumSourceFacet.of(member.component);
      if (source != null) sources.push(source);
    }
    if (sources.length != 1) throw "Bending vacuum model needs exactly one installed source";
    final rated = sources[0].ratedVacuumKpa;
    if (rated == null) throw "The installed bending ejector has no maximum vacuum value";
    final baseModel = SuctionModels.ideal(rated);
    // Reach the physical cup surface from the authored holding-gap datum.
    return {
      sealedVacuumKpa: baseModel.sealedVacuumKpa,
      graspThresholdKpa: baseModel.graspThresholdKpa,
      pickupPressDepthMetres: HOLD_GAP_METRES + PICKUP_CONTACT_ALLOWANCE_METRES,
      holdGapMetres: HOLD_GAP_METRES
    };
  }
}
