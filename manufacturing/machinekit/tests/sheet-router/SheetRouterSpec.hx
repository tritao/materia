import machinekit.gantry.GantrySpec;
import machinekit.gantry.GantrySpec.GantryDrive;
import machinekit.gantry.GantrySpec.GantryMotor;
import machinekit.gantry.GantrySpec.GantryStructure;
import machinekit.motion.CableChain;
import machinekit.motion.LeadScrewThread;
import machinekit.motion.PlanetaryReducer;
import machinekit.motion.LeadScrewThread.LeadScrewThreadFamily;
import machinekit.motion.LeadScrewThread.LeadScrewHand;
import machinekit.component.ComponentValues;
import machinekit.structural.RectTube;
import materia.assembly.AssemblyDefinition.AssemblyVector;

/** Authored layout assumptions in mm. Work length excludes the rear tool-change zone. */
class SheetRouterSpec {
  public final workX:Float = 1600;
  public final travelZ:Float = 200;
  public final rackZone:Float = 300;
  public final longestTool:Float = 120;
  public final sheetThickness:Float = 40;
  /** 1610, 390 mm fixed/free shaft; rerun critical-speed and torque gates at 10 m/min. */
  public final rapidZMmPerMinute:Float = 10000;
  public function new(public final workY:Float = 2600) {
    if (!Math.isFinite(workY) || workY < 2600) throw "Sheet router work length must be at least 2600 mm";
  }
  public function gantry():GantrySpec {
    final rack:GantryDrive = HelicalRack(1.5, 20, 20, Math.acos(3 * Math.PI / 10));
    final screw:GantryDrive = Screw(LeadScrewThread(Ball, 16, 10, 1, RightHand, 13));
    return GantrySpec(workX,
      workY + rackZone,
      travelZ,
      {
        driveX: rack,
        driveY: rack,
        driveZ: screw,
        dualY: true,
        railProfile: "HGH20CA",
        motorFrame: 23,
        frameProfile: "HFS5-4040",
        beamProfile: "HFS5-4040",
        tableMounted: true,
        head: None,
        racking: 0.5,
        supplyVoltage: machinekit.power.DcVoltage(560),
        microsteps: 16,
        frontExtension: 300,
        sideExtension: 100,
        frameLift: 200,
        toolReach: 180,
        catalogueRackMount: true,
        railProfileY: "HGH25CA",
        yBlockSpacing: 280,
        railPadHeight: 12,
        beamFootThickness: 30,
        beamFootMaterial: "steel",
        beamFootWelded: true,
        frontGuides: {
          zGuideOffset: 60,
          xRailSpacing: 150,
          xBlockSpacing: 300,
          zRailSpacing: 180,
          zBlockSpacing: 200,
          carriageThickness: 40,
          movingThickness: 20,
          zRibDepth: 120,
          zRibWidth: 25,
          zRibWall: 6
        },
        motor: Servo("GENERIC-HV-SERVO-750W"),
        motorX: Servo("GENERIC-HV-SERVO-750W"),
        motorZ: BrakedServo("750"),
        reducer: PlanetaryReducer(ComponentValues().setNumber("backlash", 3)),
        reducerX: PlanetaryReducer(ComponentValues().setNumber("bore", 19).setNumber("ratio",
          7.5).setNumber("backlash",
          3)),
        preload: machinekit.transmission.PreloadedPinionMount(ComponentValues().setToken("layout",
          "radial-fork").setNumber("springForce",
          550).setNumber("springRate",
          4000).setNumber("stroke",
          0.5)),
        structure: Steel(RectTube(100, 100, 6), RectTube(100, 200, 6.3)),
        cableChain: CableChain(),
        cableChainOffsetY: AssemblyVector(-80.0, 0.0, 150.0),
        cableChainOffsetX: AssemblyVector(0.0, 200.0, 400.0)
      });
  }
}
