package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyDefinition.AssemblyEncoder;
import materia.assembly.AssemblyDefinition.AssemblyJointCoupling;
import materia.assembly.AssemblyDefinition.AssemblySensor;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssemblyDescription.BeltPathRecord;
import materia.machine.assembly.MachineAssemblyDescription.CounterbalanceRecord;
import materia.machine.assembly.MachineAssemblyDescription.CylinderRecord;
import materia.machine.assembly.MachineAssemblyDescription.EncoderRecord;
import materia.machine.assembly.MachineAssemblyDescription.MotorRecord;
import materia.machine.assembly.MachineAssemblyDescription.SwitchSourceRecord;
import materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord;
import materia.machine.fluid.CylinderPhaseSpeeds;
import materia.machine.motion.transmission.BeltPoseContext;
import materia.machine.motion.transmission.TransmissionRelation;

typedef MotorCompilation = {
  var actuators:Array<AssemblyActuator>;
  var encoders:Array<AssemblyEncoder>;
  var sensors:Array<AssemblySensor>;
}

/**
 * One level's drives and their feedback: transmissions that set coupling ratios from their parts,
 * belt paths, motors, pneumatic cylinders, encoders and switch, at-speed and presence sensors.
 * Resolving them works on the flattened assembly, since a motor's supply or a belt's pulleys may sit
 * in another level.
 */
class DriveSystem {
  public final transmissions:Array<TransmissionRecord> = [];
  public final beltPaths:Array<BeltPathRecord> = [];
  public final motors:Array<MotorRecord> = [];
  public final encoders:Array<EncoderRecord> = [];
  public final cylinders:Array<CylinderRecord> = [];
  public final counterbalances:Array<CounterbalanceRecord> = [];
  public final sensors:Array<AssemblySensor> = [];
  public final switchSources:Array<SwitchSourceRecord> = [];
  public final switches:Array<materia.assembly.AssemblyDefinition.AssemblySwitch> = [];

  public function new() {}

  public function transmission(coupling:String):Null<TransmissionRecord> {
    for (entry in transmissions) {
      if (entry.coupling == coupling) return entry;
    }
    return null;
  }

  public static function resolveSwitch(flat:FlatAssembly,
      contact:materia.assembly.AssemblyDefinition.AssemblySwitch,
      state:AssemblyState):materia.assembly.AssemblyDefinition.AssemblySwitch
    return DriveFeedback.resolveSwitch(flat, contact, state);

  public static function copySwitch(contact:materia.assembly.AssemblyDefinition.AssemblySwitch,
      map:(String) -> String):materia.assembly.AssemblyDefinition.AssemblySwitch
    return DriveFeedback.copySwitch(contact, map);

  public static function derive(flat:FlatAssembly):Void DriveTransmission.derive(flat);

  public static function apply(flat:FlatAssembly, transmission:TransmissionRecord,
      ?context:BeltPoseContext):Bool
    return DriveTransmission.apply(flat, transmission, context);

  public static function resolve(flat:FlatAssembly, record:TransmissionRecord, ?leader:String,
      strict:Bool = true, ?follower:String, ?context:BeltPoseContext):TransmissionRelation
    return DriveTransmission.resolve(flat, record, leader, strict, follower, context);

  public static function write(couplings:Null<Array<AssemblyJointCoupling>>,
      joints:Array<KinematicJoint>, transmission:TransmissionRecord, relation:TransmissionRelation):Bool
    return DriveTransmission.write(couplings, joints, transmission, relation);

  public static function motorDriver(flat:FlatAssembly, record:MotorRecord):materia.machine.motion.MotorDriver
    return DriveMotors.motorDriver(flat, record);

  public static function driverVoltage(flat:FlatAssembly, id:String,
      driver:materia.machine.motion.MotorDriver, complete:Bool):Null<materia.machine.control.power.DcVoltage>
    return DriveMotors.driverVoltage(flat, id, driver, complete);

  public static function resolveMotor(flat:FlatAssembly, record:MotorRecord,
      complete:Bool):AssemblyActuator
    return DriveMotors.resolveMotor(flat, record, complete);

  public static function checkMotor(flat:FlatAssembly, record:MotorRecord):Void
    DriveMotors.checkMotor(flat, record);

  public static function checkEncoder(flat:FlatAssembly, record:EncoderRecord):Void
    DriveMotors.checkEncoder(flat, record);

  public static function checkElectricalSources(flat:FlatAssembly):Void
    DriveMotors.checkElectricalSources(flat);

  public static function compileMotors(flat:FlatAssembly):MotorCompilation
    return DriveMotors.compileMotors(flat);

  public static function checkCylinder(flat:FlatAssembly, record:CylinderRecord,
      phases:Null<CylinderPhaseSpeeds>):Void
    DriveFluids.checkCylinder(flat, record, phases);

  public static function airPressure(flat:FlatAssembly, instanceId:String, portName:String):Float
    return DriveFluids.airPressure(flat, instanceId, portName);

  public static function fluidPressure(flat:FlatAssembly, instanceId:String, portName:String):Float
    return DriveFluids.fluidPressure(flat, instanceId, portName);

  public static function fluidSource(flat:FlatAssembly, instanceId:String,
      portName:String):{
        supply:String,
        pressure:Float
      } return DriveFluids.fluidSource(flat, instanceId, portName);

  public static function checkSensor(flat:FlatAssembly, record:AssemblySensor):Void
    DriveFeedback.checkSensor(flat, record);

  public static function checkSwitchSource(flat:FlatAssembly, record:SwitchSourceRecord):Void
    DriveFeedback.checkSwitchSource(flat, record);

  public static function copySwitchSource(record:SwitchSourceRecord, map:(String) -> String):SwitchSourceRecord
    return DriveFeedback.copySwitchSource(record, map);

  public static function copyCounterbalance(record:CounterbalanceRecord,
      map:(String) -> String):CounterbalanceRecord
    return DriveFeedback.copyCounterbalance(record, map);

  public static function checkCounterbalance(flat:FlatAssembly, record:CounterbalanceRecord):Void
    DriveFluids.checkCounterbalance(flat, record);

  public static function compileCounterbalances(flat:FlatAssembly):Map<String, Float>
    return DriveFluids.compileCounterbalances(flat);

  public static function copyCylinder(record:CylinderRecord, map:(String) -> String):CylinderRecord
    return DriveFeedback.copyCylinder(record, map);

  public static function copySensor(sensor:AssemblySensor, map:(String) -> String):AssemblySensor
    return DriveFeedback.copySensor(sensor, map);

  public static function copyTransmission(transmission:TransmissionRecord,
      map:(String) -> String):TransmissionRecord
    return DriveFeedback.copyTransmission(transmission, map);

  public static function copyMotor(motor:MotorRecord, map:(String) -> String):MotorRecord
    return DriveFeedback.copyMotor(motor, map);

  public static function copyEncoder(encoder:EncoderRecord, map:(String) -> String):EncoderRecord
    return DriveFeedback.copyEncoder(encoder, map);

  public static function copyBeltPath(path:BeltPathRecord, map:(String) -> String):BeltPathRecord
    return DriveFeedback.copyBeltPath(path, map);
}
