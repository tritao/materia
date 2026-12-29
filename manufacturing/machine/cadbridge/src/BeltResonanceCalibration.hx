package materia.cadbridge;

import materia.assembly.BeltCalibration;
import materia.assembly.BeltCalibration.BeltCalibrations;
import materia.assembly.BeltCalibration.ResonanceMeasurement;
import materia.machine.assembly.MachineAssembly;
import materia.machine.motion.transmission.TimingBelt;
import materia.project.CanonicalJson;
import materia.robot.model.DriveLoads;
import materia.robot.model.RobotModel;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Reviewable, stale-checked update. One measurement identifies one common rigidity correction for an explicit belt group;
 * it cannot identify the individual CoreXY belts. Mass/inertia and mode attribution remain model inputs. */
class BeltResonanceCalibration {
  public final beforeFrequency:Float;
  public final afterFrequency:Float;
  public final rigidityFactor:Float;
  public final fitted:RobotModel;
  public var values:Map<String, BeltCalibration> {
    get {
      final result = Map<String, BeltCalibration>();
      for (id => value in updates) result.set(id, BeltCalibrations.copy(value, joint -> joint));
      return result;
    }
  }
  final updates:Map<String, BeltCalibration>;
  final original:MachineAssembly;
  final originalModel:RobotModel;
  final fingerprint:String;
  final modelHash:String;

  static function identity(assembly:MachineAssembly):String
    return CanonicalJson.digestText(JsonWire.encode(assembly.describe()));

  static function modelIdentity(model:RobotModel):String
    return CanonicalJson.digestText(materia.robot.model.RobotModelCodec.encode(model).toString());

  public function new(assembly:MachineAssembly,
      model:RobotModel,
      belts:Array<String>,
      measurement:ResonanceMeasurement,
      pose:Map<String, Float>) {
    original = assembly;
    originalModel = model;
    fingerprint = identity(assembly);
    modelHash = modelIdentity(model);
    if (belts.length == 0 || model.elasticNetworks.length
      > 0) {
      throw "Calibration needs a nonempty scalar belt group without elastic networks";
    }
    final axis = [for (joint in model.joints) if (joint.id == measurement.axis) joint];
    if (axis.length != 1
      || axis[0].type != materia.robot.model.JointType.Prismatic) {
      throw "Calibration needs a linear model axis";
    }
    function position(id:String):Float {
      final value = pose.get(id);
      var found = false;
      if (value == null || !Math.isFinite(value)) throw 'Missing physical calibration coordinate "$id"';
      for (joint in model.joints) {
        if (joint.id == id) {
          found = true;
          if (value < joint.limits.lower || value > joint.limits.upper) throw 'Calibration pose exceeds "$id" travel';
        }
      }
      if (!found) throw 'Unknown calibration coordinate "$id"';
      return value;
    }
    position(measurement.axis);
    final selected = Map<String, String>();
    final parts = Map<String, TimingBelt>();
    for (belt in belts) {
      if (parts.exists(belt)) throw "Calibration belt group contains duplicates";
      for (member in assembly.components()) {
        if (member.id == belt && (member.component is TimingBelt)) {
          parts.set(belt,
            member.component);
        }
      }
      if (!parts.exists(belt)) throw 'Unknown local timing belt "$belt"';
      for (coupling in model.couplings) {
        final relation = assembly.transmissionFor(coupling.id);
        if (relation != null) {
          switch relation.source {
            case TimingBelt(id, _) if (id == belt):
              if (coupling.stiffnessLaw == null || relation.stiffness != null || relation.dampingRatio
                != null) {
                throw "Measured belt group cannot contain static or overridden stiffness/damping";
              }
              selected.set(coupling.id, belt);
            case _:
          }
        }
      }
    }
    // Every spring in this connected mechanism must scale together; otherwise f^2 is not proportional to the fitted EA.
    final connected = [measurement.axis];
    var changed = true;
    while (changed) {
      changed = false;
      for (c in model.couplings) {
        if (connected.contains(c.leader) || connected.contains(c.follower)) {
          for (id in [c.leader, c.follower]) {
            if (!connected.contains(id)) {
              connected.push(id);
              changed = true;
            }
          }
        }
      }
    }
    var count = 0;
    for (c in model.couplings) {
      if (c.stiffness > 0 && connected.contains(c.leader)) {
        if (!selected.exists(c.id))
          throw "A single resonance cannot identify a partial group of compliant transmissions";
        count++;
        final law = c.stiffnessLaw;
        if (law == null) throw "Measured belt has no position-dependent law";
        for (spring in law.springs) {
          for (coordinate in spring.coordinates) position(coordinate.joint);
        }
      }
    }
    if (count == 0) throw "Selected belts do not support the measured axis";
    for (id in selected.keys()) {
      final c = [for (c in model.couplings) if (c.id == id) c][0];
      if (!connected.contains(c.leader)) throw "Calibration group includes an unrelated mechanism";
    }
    final load = DriveLoads.atPosition(model, position, null, [measurement.axis])[0];
    if (!(load.stiffness > 0 && load.mass > 0)) throw "Measured axis has no modelled elastic mode";
    beforeFrequency = Math.sqrt(load.stiffness / load.mass) / (2 * Math.PI);
    rigidityFactor = Math.pow(measurement.frequencyHz / beforeFrequency, 2);
    updates = Map<String, BeltCalibration>();
    for (belt in belts) {
      final beltPart = parts.get(belt);
      if (beltPart == null) throw 'Unknown local timing belt "$belt"';
      var reference = beltPart.cordRigidityPerWidth();
      var found = false;
      for (id => value in selected) {
        if (value == belt) {
          final relation = assembly.transmissionFor(id);
          if (relation == null) throw "Measured coupling lost its transmission";
          final old = relation.calibration;
          final current = old?.rigidityPerWidth ?? beltPart.cordRigidityPerWidth();
          if (found && current != reference) throw "One physical belt has inconsistent previous calibration";
          reference = current;
          found = true;
        }
      }
      if (!found) throw 'Selected belt "$belt" has no elastic motion relation';
      final value:BeltCalibration = {
        rigidityPerWidth: reference * rigidityFactor,
        dampingRatio: measurement.dampingRatio,
        axis: measurement.axis,
        pose: [for (id in pose.keys()) {
          joint: id, value: position(id)
        }],
        frequencyHz: measurement.frequencyHz,
        massKg: load.mass,
        spectrumSource: measurement.spectrumSource,
        decaySource: measurement.decaySource,
        fitError: measurement.fitError,
        method: BeltCalibrations.METHOD,
        decayStart: measurement.decayStart,
        decayEnd: measurement.decayEnd
      };
      value.pose.sort((a, b) -> std.Comparison.compare(a.joint, b.joint));
      BeltCalibrations.validate(value);
      updates.set(belt, value);
    }
    fitted = materia.robot.model.RobotModelCodec.decode(materia.robot.model.RobotModelCodec.encode(model));
    for (c in fitted.couplings) {
      final beltId = selected.get(c.id);
      if (beltId == null) continue;
      final law = c.stiffnessLaw;
      if (law == null) throw "Measured belt has no position-dependent law";
      c.setStiffnessLaw(law.scaled(1.0 / rigidityFactor, _ -> 1.0, _ -> 0.0), fitted.joints);
      c.dampingRatio = measurement.dampingRatio;
      final update = updates.get(beltId);
      if (update == null) throw 'Missing calibration update for belt "$beltId"';
      c.calibration = BeltCalibrations.copy(update, id -> id);
      final removed = [for (a in c.assumptions) if (a.quantity == "stiffness" || a.quantity == "dampingRatio") a.label];
      c.assumptions = [for (a in c.assumptions) if (a.quantity != "stiffness" && a.quantity != "dampingRatio") a];
      c.assumed = [for (label in c.assumed) if (!removed.contains(label)) label];
    }
    final result = DriveLoads.atPosition(fitted, position, null, [measurement.axis])[0];
    afterFrequency = Math.sqrt(result.stiffness / result.mass) / (2 * Math.PI);
    if (Math.abs(afterFrequency / measurement.frequencyHz - 1)
      > 1e-8) {
      throw "Belt model does not satisfy the common-rigidity scaling assumption";
    }
  }

  /** Standalone overlay also works for source-defined printers with code-only, non-rebuildable CAD members. */
  public function encode():String {
    final ids = [for (id in updates.keys()) id];
    std.Comparison.sort(ids);
    final data:materia.assembly.BeltCalibration.BeltCalibrationSet = {
      schemaVersion: 1,
      assemblyHash: fingerprint,
      modelHash: modelHash,
      belts: [for (id in ids) {
        belt: id, calibration: BeltCalibrations.copy(updates.get(id), joint -> joint)
      }]
    };
    return JsonWire.encode(data);
  }

  /** Replay only against the assembly AND physical model used for the fit, including its mass assumptions. */
  public static function applySaved(assembly:MachineAssembly, model:RobotModel, text:String):Void {
    final data:materia.assembly.BeltCalibration.BeltCalibrationSet =
      switch JsonWire.decode<materia.assembly.BeltCalibration.BeltCalibrationSet>(text) {
        case Ok(value): value;
        case Err(error): throw WireFailure(error);
      };
    if (data.schemaVersion != 1
      || data.assemblyHash != identity(assembly)
      || data.modelHash != modelIdentity(model)) {
      throw "Saved calibration does not match this source assembly and physical model";
    }
    final updates = Map<String, BeltCalibration>();
    for (entry in data.belts) {
      if (updates.exists(entry.belt)) throw "Duplicate belt in saved calibration";
      BeltCalibrations.validate(entry.calibration);
      updates.set(entry.belt, BeltCalibrations.copy(entry.calibration, id -> id));
    }
    assembly.calibrateBelts(updates);
  }

  /** Explicit local model update, with no firmware writes. */
  public function apply():Void {
    if (identity(original) != fingerprint || modelIdentity(originalModel) != modelHash)
      throw "Assembly or physical model changed after resonance fitting; rebuild the calibration proposal";
    original.calibrateBelts(updates);
  }
}
