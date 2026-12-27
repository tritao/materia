package tests;

import cadbridge.AssemblyPhysicalPartView;
import cadbridge.AssemblySimulationBridge;
import cadbridge.BeltResonanceCalibration;
import machinekit.assembly.AssemblyPreview;
import machinekit.testing.CoreXyPrinterFixture;
import materia.project.SceneArtifact;
import processkit.testing.ResonanceFixture;
import robotkit.model.DriveLoads;

class BeltResonanceTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    run();
  }
  public static function run():Void {
    check(machinekit.motion.ServoMotor.basisFromToken("measured") == materialkit.ValueBasis.Measured,
      "shared engineering basis retains measured token support");
    var assembly = new CoreXyPrinterFixture();
    var scene = AssemblyPreview.scene(assembly, "printer");
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Printer preview lost its assembly";
    var robot = AssemblySimulationBridge.toRobotModel(definition,
      AssemblyPhysicalPartView.fromSceneArtifact(scene),
      scene.assemblyState).model;
    var pose:Map<String, Float> = ["x" => -0.04, "y" => 0.03];
    function position(id:String):Float {
      var value = pose.get(id);
      if (value == null) throw "Missing calibration pose";
      return value;
    }
    var before = DriveLoads.atPosition(robot, position, null, ["x"])[0];
    var frequency = Math.sqrt(before.stiffness / before.mass) / (2 * Math.PI) * 1.12;
    var measurement = ResonanceFixture.measurement(frequency, 0.085);
    var partial = false;
    try new BeltResonanceCalibration(assembly, robot, ["beltA"], measurement, pose) catch (_:Exception) partial = true;
    check(partial, "one CoreXY belt cannot be inferred from the common carriage mode");
    var proposal = new BeltResonanceCalibration(assembly, robot, ["beltA", "beltB"], measurement, pose);
    check(Math.abs(proposal.rigidityFactor - 1.12 * 1.12) < 1e-5,
      "EA follows frequency squared at the measured physical pose");
    check(robot.couplings[0].calibration == null, "fitting leaves the live model unchanged");
    var exposed = proposal.values, exposedBelt = exposed.get("beltA");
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
    var fresh = proposal.values.get("beltA");
    if (fresh == null) throw "Missing belt proposal";
    check(fresh.rigidityPerWidth > 100, "proposal access cannot mutate its frozen update");
    var invalid = proposal.values, invalidBelt = invalid.get("beltB");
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
    var sourceBefore = std.wire.JsonWire.encode(assembly.describe()), invalidRefused = false;
    try assembly.calibrateBelts(invalid) catch (_:Exception) invalidRefused = true;
    check(invalidRefused && std.wire.JsonWire.encode(assembly.describe()) == sourceBefore,
      "invalid group data leaves every source transmission unchanged");
    var overlay = proposal.encode();
    var savedOverlay:materia.assembly.BeltCalibration.BeltCalibrationSet =
      switch std.wire.JsonWire.decode<materia.assembly.BeltCalibration.BeltCalibrationSet>(overlay) {
        case Ok(value): value;
        case Err(error): throw new std.wire.WireFailure(error);
      };
    check(savedOverlay.assemblyHash == materia.project.CanonicalJson.digestText(sourceBefore)
      && savedOverlay.modelHash
      == materia.project.CanonicalJson.digestText(robotkit.model.RobotModelCodec.encode(robot).toString()),
      "saved belt calibration hashes assembly and model through CanonicalJson");
    var replay = new CoreXyPrinterFixture();
    BeltResonanceCalibration.applySaved(replay, robot, overlay);
    check(replay.describe().machine.transmissions.count(t -> t.calibration != null) == 4,
      "portable overlay updates source-generated printers after reload");
    var wrong = robotkit.model.RobotModelCodec.decode(robotkit.model.RobotModelCodec.encode(robot));
    wrong.links[1].mass = wrong.links[1].mass + 0.1;
    var mismatch = false;
    try BeltResonanceCalibration.applySaved(new CoreXyPrinterFixture(), wrong,
      overlay) catch (_:Exception) mismatch = true;
    check(mismatch, "saved measurement refuses a changed physical mass/model");
    proposal.apply();
    var calibratedScene = AssemblyPreview.scene(assembly, "printer");
    var measured = calibratedScene.assemblyDefinition;
    if (measured == null) throw "Calibrated printer lost its assembly";
    var measuredCouplings = measured.couplings;
    if (measuredCouplings == null) throw "Calibrated printer lost its couplings";
    var laws = [for (c in measuredCouplings) if (c.calibration != null) c];
    check(laws.length == 4, "both CoreXY belts update both axes together");
    for (c in laws) {
      var calibration = c.calibration;
      if (calibration == null) throw "Missing measured calibration";
      check(calibration.dampingRatio == measurement.dampingRatio && c.stiffnessLaw != null,
        "measured damping retains geometry law");
      var assumptions = c.assumptions;
      if (assumptions != null) {
        for (a in assumptions) {
          check(a.quantity != "stiffness" && a.quantity != "dampingRatio",
            "measured quantities are no longer assumptions");
        }
      }
    }
    var wire =
      materia.assembly.AssemblyDefinitionCodec.decode(materia.assembly.AssemblyDefinitionCodec.encode(measured));
    var wireCouplings = wire.couplings;
    check(wireCouplings != null && wireCouplings.count(c -> c.calibration != null) == 4,
      "calibration evidence survives assembly wire round trip");
    var saved = assembly.describe();
    check(saved.machine.transmissions.count(t -> t.calibration != null) == 4,
      "source description retains measured properties for rebuilding");
    var physical = AssemblyPhysicalPartView.fromSceneArtifact(calibratedScene);
    var actual = AssemblySimulationBridge.toRobotModel(wire, physical, calibratedScene.assemblyState).model;
    var copied = robotkit.model.RobotModelCodec.decode(robotkit.model.RobotModelCodec.encode(actual));
    check(copied.couplings.count(c -> c.calibration != null) == 4,
      "RobotKit serialization preserves measurement provenance");
    var after = DriveLoads.atPosition(actual, position, null, ["x"])[0];
    check(Math.abs(Math.sqrt(after.stiffness / after.mass) / (2 * Math.PI) / measurement.frequencyHz - 1) < 1e-7,
      "rebuilt assembly matches its measured mode");
    var parent = new machinekit.assembly.MachineAssembly();
    parent.include("printer", assembly);
    var nested = parent.definition();
    var nestedCouplings = nested.couplings;
    if (nestedCouplings == null) throw "Nested printer lost its couplings";
    var nestedLaws = [for (c in nestedCouplings) if (c.calibration != null) c];
    check(nestedLaws.length == 4, "nested printer keeps all measured motion relations");
    for (c in nestedLaws) {
      var evidence = c.calibration;
      if (evidence == null) throw "Missing nested evidence";
      check(evidence.axis == "printer/x" && evidence.pose[0].joint == "printer/x",
        "measurement coordinates follow subassembly scope");
    }
    var beforeOverride = std.wire.JsonWire.encode(assembly.describe()), rejected = false;
    try assembly.setTransmissionOverrides(laws[0].id, State(1000)) catch (_:Exception) rejected = true;
    check(rejected && std.wire.JsonWire.encode(assembly.describe()) == beforeOverride,
      "competing stated stiffness is refused without partially changing the measured source");
    var stale = false;
    try proposal.apply() catch (_:Exception) stale = true;
    check(stale, "a proposal cannot be applied twice or after a source edit");
    assembly.clearBeltCalibration("beltA");
    assembly.clearBeltCalibration("beltB");
    var clearedScene = AssemblyPreview.scene(assembly, "printer");
    var clearedDefinition = clearedScene.assemblyDefinition;
    if (clearedDefinition == null) throw "Cleared printer lost its assembly";
    var cleared = AssemblySimulationBridge.toRobotModel(clearedDefinition,
      AssemblyPhysicalPartView.fromSceneArtifact(clearedScene),
      clearedScene.assemblyState).model;
    var restored = DriveLoads.atPosition(cleared, position, null, ["x"])[0];
    check(!cleared.couplings.any(c -> c.calibration != null)
      && Math.abs(restored.stiffness / before.stiffness - 1) < 1e-10,
      "clearing calibration restores authored properties without stale measured metadata");
    println('CoreXY measured calibration passed: ${proposal.beforeFrequency} -> ${proposal.afterFrequency} Hz, EA x${proposal.rigidityFactor}');
  }
}
