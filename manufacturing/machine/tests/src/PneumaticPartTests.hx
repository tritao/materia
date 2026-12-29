import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyModel;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.CollisionHullFacet;
import materia.machine.document.MachineAssemblyDocuments;
import materia.machine.fluid.pneumatic.AirSupply;
import materia.machine.fluid.pneumatic.PneumaticCylinder;
import materia.machine.fluid.pneumatic.RoutedHose;
import materia.machine.fluid.pneumatic.SolenoidValve;
import materia.machine.milling.MillPanel;

/** Cylinder areas, valve state and air-service reconstruction before runtime integration. */
class PneumaticPartTests {
  public static function run():Void {
    materia.machine.fluid.pneumatic.PneumaticComponents.registerDefault();
    final door = PneumaticCylinder("ISO6432", 25, 460, 300);
    final vise = PneumaticCylinder("ISO15552", 32, 6, 30);
    close(door.extendForce(600000), 294.524311274, "25 mm advance force");
    close(door.retractForce(600000), 247.40042147, "25 mm retract force");
    close(vise.extendForce(600000), 482.54863159, "32 mm clamp force");
    close(vise.retractForce(600000), 414.69023027, "32 mm retract force");
    close(door.extendForce(0), 0, "no pressure gives no force");
    close(door.extendForce(300000), door.extendForce(600000) / 2, "force follows gauge pressure");
    // Independent rounded theoretical-force tables, Festo DSNU / DSBC at 6 bar.
    for (family in ["ISO6432", "ISO15552"]) {
      final bores = family == "ISO6432" ? [8, 10, 12, 16, 20, 25] : [32, 40, 50, 63, 80, 100, 125];
      final advance = family == "ISO6432" ? [30, 47, 68, 121, 189, 295] : [483, 754, 1178, 1870, 3016, 4712, 7363];
      final retract = family == "ISO6432" ? [23, 40, 51, 104, 158, 247] : [415, 633, 990, 1682, 2721, 4418, 6881];
      for (i in 0...bores.length) {
        final cylinder = PneumaticCylinder(family, bores[i], 100, 300);
        if (Math.abs(cylinder.extendForce(600000) - advance[i]) > 0.6 || Math.abs(cylinder.retractForce(600000)
          - retract[i]) > 0.6) {
          throw '$family bore ${bores[i]} disagrees with reference force table';
        }
        final recipe = cylinder.componentType();
        if (recipe == null) throw "Cylinder recipe is missing";
        final rebuilt = recipe.create(cylinder.values()).cylinderSpec();
        if (rebuilt == null) throw "Cylinder recipe did not rebuild its typed pneumatic specification";
        close(rebuilt.retractForce(600000), cylinder.retractForce(600000), "reconstructed annular force");
      }
    }
    final valve = SolenoidValve(false, false);
    if (valve.routesToA(false,
      false, true) || !valve.routesToA(true, false, false)) {
      throw "Spring-return valve routing";
    }
    final latched = SolenoidValve(true, true);
    if (!latched.routesToA(false, false, true) || latched.routesToA(false, false, false) || !latched.routesToA(true,
      false,
      false) || latched.routesToA(false,
      true,
      true) || !latched.routesToA(true,
      true,
      true)) {
      throw "Double-solenoid valve latching";
    }
    final loadValve = SolenoidValve(true, true, true);
    final loadRecipe = loadValve.componentType();
    if (loadRecipe == null) throw "Load valve has no recipe";
    final rebuiltLoad = cast(loadRecipe.create(loadValve.values()), SolenoidValve);
    if (!rebuiltLoad.pilotChecks || rebuiltLoad.bodyDepth != 45 || valve.bodyDepth != 25)
      throw "The actual check block and its installed envelope must survive recipe reconstruction";
    switch rebuiltLoad.controlSpec() {
      case materia.machine.fluid.ValveControlSpec.PressureHeld(true, true):
      default:
        throw "A reconstructed load-check valve must preserve its typed circuit law";
    }
    final routedHose = RoutedHose("CHECK-HOSE",
      [materia.cad.modeling.Vector(), materia.cad.modeling.Vector(0, 100, 0), materia.cad.modeling.Vector(100, 100, 0)],
      6,
      4,
      0.03);
    final hoseCollision = CollisionHullFacet.of(routedHose);
    if (hoseCollision == null
      || hoseCollision.hulls.length != 2 || hoseCollision.hulls[0].length != 72 || hoseCollision.hulls[1].length
      != 72) {
      throw "Routed-hose collision geometry must retain one convex capsule per straight segment";
    }
    final assembly = MachineAssembly();
    assembly.addComponent("supply", AirSupply());
    assembly.addComponent("valve", valve);
    assembly.addComponent("manifold", materia.machine.fluid.FluidManifold(Pneumatic, 2));
    assembly.addComponent("cylinder", door);
    assembly.addComponent("rod", door.movingRod());
    final hose:materia.machine.component.BomItem = {
      partNumber: "REFERENCE-TUBE-6",
      description: "Assumed 6 mm pneumatic hose",
      quantity: 1,
      material: null
    };
    assembly.connectPorts("supplyHose", "supply", "air", "manifold", "input", hose);
    assembly.connectPorts("valveHose", "manifold", "out1", "valve", "P", hose);
    assembly.connectPorts("advanceHose", "valve", "A", "cylinder", "A", hose);
    assembly.connectPorts("retractHose", "valve", "B", "cylinder", "B", hose);
    final upstream = assembly.upstream("cylinder", "A");
    if (upstream.port.instanceId != "supply"
      || upstream.port.portName != "air") {
      throw "Cylinder pressure does not trace to supply";
    }
    close(assembly.fluidPressure("cylinder", "A"), 600000, "pressure traced through valve");
    close(assembly.fluidPressure("cylinder", "B"), 600000, "pressure traced through second hose");
    final lines = assembly.billOfMaterials().lines();
    var quantity = 0.0;
    for (line in lines) {
      if (line.partNumber == hose.partNumber) quantity += line.quantity;
    }
    close(quantity, 4, "connected hoses enter BOM");
    MachineAssemblyDescriptionTests.roundTrip(assembly, "pneumatic service", false);

    // A cylinder binds to a real guide coordinate. Its tip at home lies on the carriage's
    // guide connector and its axis follows the joint, so no actuator-only travel is invented.
    final bound = MachineAssembly();
    bound.addComponent("base", MillPanel(100, 100, 20));
    bound.addComponent("carriage", MillPanel(20, 20, 20));
    bound.addMemberConnector("base", "guide", AssemblyFrames.identity());
    bound.addMemberConnector("carriage", "guide", AssemblyFrames.identity());
    bound.addMateOnAxis("door-guide",
      "prismatic",
      "base",
      "guide",
      "carriage",
      "guide",
      {
        axis: AssemblyVector(0, 0, 1),
        value: 0,
        limits: {lower: 0, upper: 460, velocity: null, effort: null, overtravel: 0}
      });
    bound.addComponent("cylinder", door, AssemblyFrames.translation(0, 0, -door.bodyLength - door.stemLength));
    bound.addComponent("supply", AirSupply());
    bound.addComponent("manifold", materia.machine.fluid.FluidManifold(Pneumatic, 1));
    bound.addComponent("valve", valve);
    bound.connectPorts("source-line", "supply", "air", "manifold", "input");
    bound.connectPorts("valve-line", "manifold", "out1", "valve", "P");
    bound.connectPorts("A-line", "valve", "A", "cylinder", "A");
    bound.connectPorts("B-line", "valve", "B", "cylinder", "B");
    bound.addCylinder("door-drive", "door-guide", "cylinder", "valve");
    final model = AssemblyModel("mm");
    bound.addTo(model, "");
    final definition = model.definition("pneumatic-fixture");
    if (definition.schemaVersion != materia.assembly.AssemblyDefinitionCodec.VERSION || definition.actuators == null
      || definition.actuators.length != 1) {
      throw "Process actuator did not produce the process-format drive";
    }
    final drive = definition.actuators[0];
    final cyl = drive.cylinder;
    final normallyToA = cyl == null ? true : switch cyl.control {
      case Pneumatic(_, value, _): value;
      case _: throw "Expected pneumatic control";
    };
    if (drive.drive != "cylinder" || cyl == null || cyl.channelA != "valve/coilA"
      || cyl.channelB != null || normallyToA || cyl.extendSign
      != 1) {
      throw "Derived cylinder process binding has wrong valve channels or direction";
    }
    close(drive.maxEffort, door.extendForce(600000), "bound cylinder effort");
    close(drive.maxRate, 300, "bound cylinder speed");
    final millingRegistry = materia.machine.milling.MillingComponents.registry();
    materia.machine.fluid.pneumatic.PneumaticComponents.register(millingRegistry);
    MachineAssemblyDescriptionTests.roundTrip(bound, "bound cylinder", false, millingRegistry);
    bound.addSwitch("door-open", "door-guide", {lower: 450, upper: 460, velocity: null, effort: null});
    final document = Document();
    final root = MachineAssemblyDocuments.defineAssembly(document, bound);
    final reopened = materia.machine.document.MachineKitRecipes.decode(DocumentCodec.encode(document), millingRegistry);
    final restored = MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id), millingRegistry);
    final persisted = restored.describe().machine;
    if (persisted.cylinders == null
      || persisted.cylinders.length != 1 || persisted.sensors == null || persisted.sensors.length != 1
      || persisted.sensors[0].id != "door-open") {
      throw "Assembly document lost cylinder or switch bindings";
    }
    reopened.close();
    document.close();

    final crossed = MachineAssembly();
    crossed.addComponent("base", MillPanel(100, 100, 20));
    crossed.addComponent("carriage", MillPanel(20, 20, 20));
    crossed.addMemberConnector("base", "guide", AssemblyFrames.identity());
    crossed.addMemberConnector("carriage", "guide", AssemblyFrames.identity());
    crossed.addMateOnAxis("guide",
      "prismatic",
      "base",
      "guide",
      "carriage",
      "guide",
      {axis: AssemblyVector(0, 0, 1), value: 0, limits: {lower: 0, upper: 460, velocity: null, effort: null}});
    crossed.addComponent("cylinder", door, AssemblyFrames.translation(0, 0, -door.bodyLength - door.stemLength));
    crossed.addComponent("supply", AirSupply());
    crossed.addComponent("valve", SolenoidValve(true, false));
    crossed.connectPorts("source", "supply", "air", "valve", "P");
    crossed.connectPorts("extend", "valve", "B", "cylinder", "A");
    crossed.connectPorts("retract", "valve", "A", "cylinder", "B");
    crossed.addCylinder("drive", "guide", "cylinder", "valve");
    final crossedModel = AssemblyModel("mm");
    crossed.addTo(crossedModel, "");
    final crossedActuators = crossedModel.definition("crossed").actuators;
    if (crossedActuators == null) throw "Missing crossed actuators";
    final crossedDrive = crossedActuators[0].cylinder;
    final crossedNormallyToA = crossedDrive == null ? false : switch crossedDrive.control {
      case Pneumatic(_, value, _): value;
      case _: false;
    };
    if (crossedDrive == null || crossedDrive.channelA != "valve/coilB" || crossedDrive.channelB != "valve/coilA"
      || !crossedNormallyToA) {
      throw "Crossed double-solenoid hoses must swap the extension and retraction coils";
    }

    var failed = false;
    try PneumaticCylinder("ISO6432", 32, 100, 300) catch (_:Exception) failed = true;
    if (!failed) throw "Cylinder accepted bore outside its family";
    failed = false;
    try door.extendForce(-1) catch (_:Exception) failed = true;
    if (!failed) throw "Cylinder accepted negative pressure";
    trace('Pneumatic parts passed: door ${door.extendForce(600000)}/${door.retractForce(600000)} N, vise ${vise.extendForce(600000)} N');
  }
  static function close(actual:Float, expected:Float, label:String):Void {
    if (Math.abs(actual - expected) > 1e-6) throw '$label: $actual != $expected';
  }
}
