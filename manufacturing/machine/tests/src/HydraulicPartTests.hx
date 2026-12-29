import materia.assembly.AssemblyDefinition.AssemblyCylinderControl;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyModel;
import materia.machine.assembly.MachineAssembly;
import materia.machine.fluid.CylinderPhaseSpeeds;
import materia.machine.fluid.hydraulic.HydraulicCylinder;
import materia.machine.fluid.hydraulic.HydraulicSupply;
import materia.machine.fluid.hydraulic.HydraulicValve;
import materia.machine.milling.MillPanel;

/** Hydraulic service, guide alignment and actual hose routing rebuild the saved drive. */
class HydraulicPartTests {
  public static function main():Void run();
  public static function run():Void {
    final millingRegistry = materia.machine.milling.MillingComponents.registry();
    materia.machine.fluid.hydraulic.HydraulicComponents.register(millingRegistry);
    materia.machine.fluid.pneumatic.PneumaticComponents.register(millingRegistry);
    for (distributed in [false, true]) {
      for (reversed in [false, true]) {
        final assembly = fixture(reversed, 10000000, distributed);
        final drive = compiled(assembly);
        close(drive.pressurePa, 10000000, "regulated hydraulic service");
        close(drive.bore, 160, "installed cylinder bore");
        close(drive.rod, 100, "installed rod diameter");
        close(drive.stroke, 100, "installed guide travel");
        switch drive.control {
          case Hydraulic(approachSpeed, workingSpeed, returnSpeed, changePoint):
            close(approachSpeed, 80, "approach phase");
            close(workingSpeed, 8, "working phase");
            close(returnSpeed, 70, "return phase");
            close(changePoint, 68.5, "explicit speed-change travel");
          case _:
            throw "Expected hydraulic control";
        }
        if (drive.channelA != (reversed ? "valve/coilB" : "valve/coilA")
          || drive.channelB != (reversed ? "valve/coilA" : "valve/coilB")
          || drive.extendSign != 1) {
          throw "Hydraulic hose routing did not map full-bore and annular coils";
        }
        MachineAssemblyDescriptionTests.roundTrip(assembly,
          reversed ? "reversed hydraulic hoses" : "hydraulic service",
          false,
          millingRegistry);
        final rebuilt = MachineAssembly.decode(assembly.encode(), millingRegistry);
        close(hydraulic(compiled(rebuilt)).changePoint, 68.5, "phase profile reconstructed from current schema");
      }
    }
    close(compiled(fixture(false, 0)).pressurePa, 0, "unpressurized service remains explicit");
    final original = fixture(false, 10000000, true);
    final saved = original.describe();
    final records = saved.machine.cylinders;
    if (records == null || records.length != 1) throw "Saved hydraulic fixture lost its cylinder record";
    final phases = records[0].phases;
    if (phases == null) throw "Saved hydraulic fixture lost its authored flow setup";
    final rec = records[0];
    records[0] = {
      actuator: rec.actuator,
      joint: rec.joint,
      cylinder: rec.cylinder,
      valve: rec.valve,
      phases: {
        approach: phases.approach,
        working: 4,
        returning: phases.returning,
        changePoint: 60
      }
    };
    final edited = hydraulic(compiled(MachineAssembly.fromDescription(saved, millingRegistry)));
    close(edited.workingSpeed, 4, "edited flow setup rebuilt");
    close(edited.changePoint, 60, "edited change point rebuilt");
    close(hydraulic(compiled(original)).workingSpeed, 8, "description owns its copied flow setup");
    final outer = MachineAssembly();
    outer.include("press", original);
    final nested = compiled(outer);
    if (nested.channelA != "press/valve/coilA"
      || nested.channelB != "press/valve/coilB") {
      throw "Nested hydraulic bindings did not scope valve channels";
    }
    close(hydraulic(nested).changePoint, 68.5, "nested flow setup retained");
    MachineAssemblyDescriptionTests.roundTrip(outer, "nested hydraulic service", false, millingRegistry);
    final missingPhases = unbound(false, 10000000);
    refuses(() -> missingPhases.addCylinder("ram-drive", "ram", "cylinder", "valve"),
      "Hydraulic binding needs explicit phase speeds");
    final wrongStroke = unbound(false, 10000000);
    refuses(() -> wrongStroke.addCylinder("ram-drive",
      "ram",
      "cylinder",
      "valve",
      CylinderPhaseSpeeds(120, 80, 8, 70, 68.5)),
      "Hydraulic binding needs explicit phase speeds");
    final wrongValve = unbound(false, 10000000);
    wrongValve.addComponent("pneumatic-valve", materia.machine.fluid.pneumatic.SolenoidValve());
    refuses(() -> wrongValve.addCylinder("ram-drive",
      "ram",
      "cylinder",
      "pneumatic-valve",
      CylinderPhaseSpeeds(100, 80, 8, 70, 68.5)),
      "Hydraulic cylinder needs a closed-centre hydraulic valve");
    refuses(() -> {
      HydraulicSupply(-1);
    }, "Hydraulic supply pressure must be finite and nonnegative");
    final registry = materia.machine.component.MachineKitComponents.standard();
    for (kind in [materia.machine.component.PortKind.Pneumatic, materia.machine.component.PortKind.Hydraulic]) {
      final rod = materia.machine.fluid.FluidCylinderRod(kind, 10, 115);
      final restoredRod = registry.byId(materia.machine.fluid.FluidCylinderRod.recipeType().id).create(rod.values());
      if (restoredRod.values().token("kind") != '$kind') throw "Fluid rod recipe did not round-trip";
      final manifold = materia.machine.fluid.FluidManifold(kind, 2);
      final restored = registry.byId(materia.machine.fluid.FluidManifold.recipeType().id).create(manifold.values());
      if (restored.port("input").kind != kind || restored.port("out2").kind != kind)
        throw "Fluid manifold recipe changed its service";
    }
    refuses(() -> {
      materia.machine.fluid.FluidManifold(Signal, 2);
    }, "Cylinder components require Pneumatic or Hydraulic ports");
    refuses(() -> {
      materia.machine.fluid.FluidManifold(Hydraulic, 0);
    }, "Fluid manifold needs 1 to 64 outlets");
    refuses(() -> {
      materia.machine.fluid.FluidCylinderRod(Hydraulic, Math.NaN, 1);
    }, "Cylinder rod needs positive finite dimensions");
    final cylinder = HydraulicCylinder(160, 100, 100);
    close(cylinder.extendForce(10000000), 201061.92982974676, "full-bore pressure force");
    close(cylinder.retractForce(10000000), 122522.11349000193, "annular pressure force");
    final valve = HydraulicValve();
    checkValve(valve.valveSpec());
    trace("Hydraulic parts and bindings passed");
  }

  static function checkValve(capability:Null<materia.machine.fluid.ValveSpec>):Void {
    if (capability == null) throw "Hydraulic valve lost its typed capability";
    switch capability.controlSpec() {
      case ClosedCentre:
      case PressureEffort(_, _) | PressureHeld(_, _):
        throw "Hydraulic valve declares pneumatic latching";
    }
  }

  static function fixture(reversed:Bool, pressurePa:Float, distributed:Bool = false):MachineAssembly {
    final result = unbound(reversed, pressurePa, distributed);
    result.addCylinder("ram-drive", "ram", "cylinder", "valve", CylinderPhaseSpeeds(100, 80, 8, 70, 68.5));
    return result;
  }
  static function unbound(reversed:Bool, pressurePa:Float, distributed:Bool = false):MachineAssembly {
    final result = MachineAssembly();
    result.addComponent("base", MillPanel(100, 100, 20));
    result.addComponent("carriage", MillPanel(20, 20, 20));
    result.addMemberConnector("base", "guide", AssemblyFrames.identity());
    result.addMemberConnector("carriage", "guide", AssemblyFrames.identity());
    result.addMateOnAxis("ram",
      "prismatic",
      "base",
      "guide",
      "carriage",
      "guide",
      {
        axis: AssemblyVector(0, 0, 1),
        value: 0,
        limits: {lower: 0, upper: 100, velocity: null, effort: null, overtravel: 0}
      });
    final cylinder = HydraulicCylinder(160, 100, 100);
    result.addComponent("cylinder",
      cylinder,
      AssemblyFrames.translation(0, 0, -cylinder.bodyLength - cylinder.stemLength));
    result.addComponent("supply", HydraulicSupply(pressurePa));
    result.addComponent("valve", HydraulicValve());
    result.connectPorts("pressure", "supply", "P", "valve", "P");
    result.connectPorts("return", "valve", "T", "supply", "T");
    if (distributed) {
      for (chamber in ["A", "B"]) {
        final id = 'distribution$chamber';
        result.addComponent(id, materia.machine.fluid.FluidManifold(Hydraulic, 2));
        final outlet = if (reversed)(if (chamber == "A") "B" else "A") else chamber;
        result.connectPorts('$id-feed', "valve", outlet, id, "input");
        result.connectPorts('$id-cylinder', id, "out1", "cylinder", chamber);
      }
    } else {
      result.connectPorts("full-bore", "valve", reversed ? "B" : "A", "cylinder", "A");
      result.connectPorts("annular", "valve", reversed ? "A" : "B", "cylinder", "B");
    }
    return result;
  }
  static function hydraulic(drive:AssemblyCylinderDrive):{
    approachSpeed:Float,
    workingSpeed:Float,
    returnSpeed:Float,
    changePoint:Float
  } {
    return switch drive.control {
      case Hydraulic(approachSpeed, workingSpeed, returnSpeed, changePoint):
        {approachSpeed: approachSpeed, workingSpeed: workingSpeed, returnSpeed: returnSpeed, changePoint: changePoint};
      case _:
        throw "Expected hydraulic control";
    };
  }
  static function compiled(assembly:MachineAssembly):AssemblyCylinderDrive {
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final definition = model.definition("hydraulic-fixture");
    if (definition.actuators == null
      || definition.actuators.length != 1) {
      throw "Hydraulic fixture lost its cylinder binding";
    }
    final actuator = definition.actuators[0];
    final drive = actuator.cylinder;
    if (actuator.drive != "cylinder"
      || drive == null) {
      throw "Cylinder binding did not compile a typed hydraulic drive";
    }
    close(actuator.maxEffort, drive.pressurePa * 0.020106192982974676, "derived installed full-bore effort");
    close(actuator.maxRate, 80, "maximum phase rate");
    return drive;
  }
  static function refuses(action:() -> Void, reason:String):Void {
    var failure:Null<String> = null;
    try action() catch (error:Exception) failure = '$error';
    if (failure == null || !failure.contains(reason)) throw 'Expected refusal "$reason", got "$failure"';
  }
  static function close(actual:Float, expected:Float, message:String):Void {
    if (!Math.isFinite(actual) || Math.abs(actual - expected) > 1e-6) throw '$message: expected $expected, got $actual';
  }
}
