package tests;

import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cadbridge.BeltResonanceCalibration;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.testing.CoreXyPrinterFixture;
import materia.process.testing.ResonanceFixture;
import materia.project.SceneArtifact;
import materia.robot.model.DriveLoads;

class BeltResonanceTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    run();
  }
  public static function run():Void {
    check(materia.machine.motion.ServoMotor.basisFromToken("measured") == materia.material.ValueBasis.Measured,
      "shared engineering basis retains measured token support");
    final assembly = CoreXyPrinterFixture();
    final scene = AssemblyPreview.scene(assembly, "printer");
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Printer preview lost its assembly";
    final robot = AssemblySimulationBridge.toRobotModel(definition,
      AssemblyPhysicalPartView.fromSceneArtifact(scene),
      scene.assemblyState).model;
    final pose:Map<String, Float> = ["x" => -0.04, "y" => 0.03];
    function position(id:String):Float {
      final value = pose.get(id);
      if (value == null) throw "Missing calibration pose";
      return value;
    }
    final before = DriveLoads.atPosition(robot, position, null, ["x"])[0];
    final frequency = Math.sqrt(before.stiffness / before.mass) / (2 * Math.PI) * 1.12;
    final measurement = ResonanceFixture.measurement(frequency, 0.085);
    var partial = false;
    try BeltResonanceCalibration(assembly, robot, ["beltA"], measurement, pose) catch (_:Exception) partial = true;
    check(partial, "one CoreXY belt cannot be inferred from the common carriage mode");
    final proposal = BeltResonanceCalibration(assembly, robot, ["beltA", "beltB"], measurement, pose);
    check(Math.abs(proposal.rigidityFactor - 1.12 * 1.12) < 1e-5,
      "EA follows frequency squared at the measured physical pose");
    check(robot.couplings[0].calibration == null, "fitting leaves the live model unchanged");
    final exposed = proposal.values;
    final exposedBelt = exposed.get("beltA");
    if (exposedBelt == null) throw "Missing belt proposal";
    exposed.set("beltA", {
      rigidityPerWidth: 1,
      dampingRatio: exposedBelt.dampingRatio,
      axis: exposedBelt.axis,
      pose: exposedBelt.pose,
      frequencyHz: exposedBelt.frequencyHz,
      massKg: exposedBelt.massKg,
      spectrumSource: exposedBelt.spectrumSource,
      decaySource: exposedBelt.decaySource,
      fitError: exposedBelt.fitError,
      method: exposedBelt.method,
      decayStart: exposedBelt.decayStart,
      decayEnd: exposedBelt.decayEnd
    });
    final fresh = proposal.values.get("beltA");
    if (fresh == null) throw "Missing belt proposal";
    check(fresh.rigidityPerWidth > 100, "proposal access cannot mutate its frozen update");
    final invalid = proposal.values;
    final invalidBelt = invalid.get("beltB");
    if (invalidBelt == null) throw "Missing belt proposal";
    invalid.set("beltB", {
      rigidityPerWidth: invalidBelt.rigidityPerWidth,
      dampingRatio: 0.6,
      axis: invalidBelt.axis,
      pose: invalidBelt.pose,
      frequencyHz: invalidBelt.frequencyHz,
      massKg: invalidBelt.massKg,
      spectrumSource: invalidBelt.spectrumSource,
      decaySource: invalidBelt.decaySource,
      fitError: invalidBelt.fitError,
      method: invalidBelt.method,
      decayStart: invalidBelt.decayStart,
      decayEnd: invalidBelt.decayEnd
    });
    final sourceBefore = std.wire.JsonWire.encode(assembly.describe());
    var invalidRefused = false;
    try assembly.calibrateBelts(invalid) catch (_:Exception) invalidRefused = true;
    check(invalidRefused && std.wire.JsonWire.encode(assembly.describe()) == sourceBefore,
      "invalid group data leaves every source transmission unchanged");
    final overlay = proposal.encode();
    final savedOverlay:materia.assembly.BeltCalibration.BeltCalibrationSet =
      switch std.wire.JsonWire.decode<materia.assembly.BeltCalibration.BeltCalibrationSet>(overlay) {
        case Ok(value): value;
        case Err(error): throw std.wire.WireFailure(error);
      };
    check(savedOverlay.assemblyHash == materia.project.CanonicalJson.digestText(sourceBefore)
      && savedOverlay.modelHash
      == materia.project.CanonicalJson.digestText(materia.robot.model.RobotModelCodec.encode(robot).toString()),
      "saved belt calibration hashes assembly and model through CanonicalJson");
    final replay = CoreXyPrinterFixture();
    BeltResonanceCalibration.applySaved(replay, robot, overlay);
    check(replay.describe().machine.transmissions.count(t -> t.calibration != null) == 4,
      "portable overlay updates source-generated printers after reload");
    final wrong = materia.robot.model.RobotModelCodec.decode(materia.robot.model.RobotModelCodec.encode(robot));
    wrong.links[1].mass = wrong.links[1].mass + 0.1;
    var mismatch = false;
    try BeltResonanceCalibration.applySaved(CoreXyPrinterFixture(), wrong,
      overlay) catch (_:Exception) mismatch = true;
    check(mismatch, "saved measurement refuses a changed physical mass/model");
    proposal.apply();
    final calibratedScene = AssemblyPreview.scene(assembly, "printer");
    final measured = calibratedScene.assemblyDefinition;
    if (measured == null) throw "Calibrated printer lost its assembly";
    final measuredCouplings = measured.couplings;
    if (measuredCouplings == null) throw "Calibrated printer lost its couplings";
    final laws = [for (c in measuredCouplings) if (c.calibration != null) c];
    check(laws.length == 4, "both CoreXY belts update both axes together");
    for (c in laws) {
      final calibration = c.calibration;
      if (calibration == null) throw "Missing measured calibration";
      check(calibration.dampingRatio == measurement.dampingRatio && c.stiffnessLaw != null,
        "measured damping retains geometry law");
      final assumptions = c.assumptions;
      if (assumptions != null) {
        for (a in assumptions) {
          check(a.quantity != "stiffness" && a.quantity != "dampingRatio",
            "measured quantities are no longer assumptions");
        }
      }
    }
    final wire =
      materia.assembly.AssemblyDefinitionCodec.decode(materia.assembly.AssemblyDefinitionCodec.encode(measured));
    final wireCouplings = wire.couplings;
    check(wireCouplings != null && wireCouplings.count(c -> c.calibration != null) == 4,
      "calibration evidence survives assembly wire round trip");
    final saved = assembly.describe();
    check(saved.machine.transmissions.count(t -> t.calibration != null) == 4,
      "source description retains measured properties for rebuilding");
    final physical = AssemblyPhysicalPartView.fromSceneArtifact(calibratedScene);
    final actual = AssemblySimulationBridge.toRobotModel(wire, physical, calibratedScene.assemblyState).model;
    final copied = materia.robot.model.RobotModelCodec.decode(materia.robot.model.RobotModelCodec.encode(actual));
    check(copied.couplings.count(c -> c.calibration != null) == 4,
      "RobotKit serialization preserves measurement provenance");
    final after = DriveLoads.atPosition(actual, position, null, ["x"])[0];
    check(Math.abs(Math.sqrt(after.stiffness / after.mass) / (2 * Math.PI) / measurement.frequencyHz - 1) < 1e-7,
      "rebuilt assembly matches its measured mode");
    final parent = materia.machine.assembly.MachineAssembly();
    parent.include("printer", assembly);
    final nested = parent.definition();
    final nestedCouplings = nested.couplings;
    if (nestedCouplings == null) throw "Nested printer lost its couplings";
    final nestedLaws = [for (c in nestedCouplings) if (c.calibration != null) c];
    check(nestedLaws.length == 4, "nested printer keeps all measured motion relations");
    for (c in nestedLaws) {
      final evidence = c.calibration;
      if (evidence == null) throw "Missing nested evidence";
      check(evidence.axis == "printer/x" && evidence.pose[0].joint == "printer/x",
        "measurement coordinates follow subassembly scope");
    }
    final beforeOverride = std.wire.JsonWire.encode(assembly.describe());
    var rejected = false;
    try assembly.setTransmissionOverrides(laws[0].id, State(1000)) catch (_:Exception) rejected = true;
    check(rejected && std.wire.JsonWire.encode(assembly.describe()) == beforeOverride,
      "competing stated stiffness is refused without partially changing the measured source");
    var stale = false;
    try proposal.apply() catch (_:Exception) stale = true;
    check(stale, "a proposal cannot be applied twice or after a source edit");
    assembly.clearBeltCalibration("beltA");
    assembly.clearBeltCalibration("beltB");
    final clearedScene = AssemblyPreview.scene(assembly, "printer");
    final clearedDefinition = clearedScene.assemblyDefinition;
    if (clearedDefinition == null) throw "Cleared printer lost its assembly";
    final cleared = AssemblySimulationBridge.toRobotModel(clearedDefinition,
      AssemblyPhysicalPartView.fromSceneArtifact(clearedScene),
      clearedScene.assemblyState).model;
    final restored = DriveLoads.atPosition(cleared, position, null, ["x"])[0];
    check(!cleared.couplings.any(c -> c.calibration != null)
      && Math.abs(restored.stiffness / before.stiffness - 1) < 1e-10,
      "clearing calibration restores authored properties without stale measured metadata");
    println('CoreXY measured calibration passed: ${proposal.beforeFrequency} -> ${proposal.afterFrequency} Hz, EA x${proposal.rigidityFactor}');
  }
}
