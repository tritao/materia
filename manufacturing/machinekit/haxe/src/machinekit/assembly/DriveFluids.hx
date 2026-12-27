package machinekit.assembly;

import machinekit.assembly.MachineAssemblyDescription.CounterbalanceRecord;
import machinekit.assembly.MachineAssemblyDescription.CylinderRecord;
import machinekit.fluid.CylinderControlSpec;
import machinekit.fluid.CylinderPhaseSpeeds;
import machinekit.fluid.ValveControlSpec;
import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Pneumatic/hydraulic cylinder, fluid supply, and counterbalance resolution for `DriveSystem`. */
@:allow(machinekit.assembly.DriveSystem)
@:allow(machinekit.assembly.DriveMotors)
class DriveFluids {
  /** Check a cylinder binding: typed cylinder and valve parts on a prismatic tree joint with no other drive. */
  public static function checkCylinder(flat:FlatAssembly,
      record:CylinderRecord, phases:Null<CylinderPhaseSpeeds>):Void {
    var cylinder = flat.member(record.cylinder).cylinderSpec();
    var valve = flat.member(record.valve).valveSpec();
    if (cylinder == null || valve == null) throw "Cylinder binding needs cylinder and valve parts";
    switch cylinder.controlSpec() {
      case CylinderControlSpec.PressureEffort(_):
        if (record.phases != null) throw "Pneumatic binding does not accept hydraulic phase speeds";
        if (valve.controlSpec().match(ValveControlSpec.ClosedCentre)) {
          throw "Pneumatic cylinder needs a pneumatic directional valve";
        }
      case CylinderControlSpec.FlowLimited:
        if (phases == null
          || record.phases == null || Math.abs(phases.stroke - cylinder.strokeMm()) > 1e-6 || cylinderPhases(record,
          cylinder.strokeMm()) == null) {
          throw "Hydraulic binding needs explicit phase speeds for its cylinder stroke";
        }
        switch valve.controlSpec() {
          case ValveControlSpec.PressureEffort(_, _) | ValveControlSpec.PressureHeld(_, _):
            throw "Hydraulic cylinder needs a closed-centre hydraulic valve";
          case ValveControlSpec.ClosedCentre:
        }
    }
    for (candidate in flat.cylinders) {
      if (candidate.actuator == record.actuator
        || candidate.joint == record.joint) {
        throw "Duplicate cylinder actuator or joint";
      }
    }
    for (motor in flat.motors) {
      if (motor.actuator == record.actuator
        || motor.joint == record.joint) {
        throw "Joint already has a motor";
      }
    }
    for (encoder in flat.encoders) {
      if (encoder.encoder
        == record.actuator) {
        throw 'Duplicate assembly actuator "${record.actuator}"';
      }
    }
    var found = false;
    for (joint in flat.definition.joints) {
      if (joint.id == record.joint
        && joint.type == AssemblyJointType.Prismatic && joint.role == AssemblyJointRole.Tree) {
        found = true;
      }
    }
    if (!found) throw 'Cylinder "${record.actuator}" needs a prismatic tree joint';
  }

  /** A fluid cylinder drive: pressure, direction and control law come from its installed parts. */
  static function compileCylinder(flat:FlatAssembly, record:CylinderRecord):AssemblyActuator {
    var cylinder = flat.member(record.cylinder).cylinderSpec();
    var valve = flat.member(record.valve).valveSpec();
    if (cylinder == null || valve == null) throw "Cylinder binding lost its typed cylinder or valve part";
    var source = fluidSource(flat, record.valve, "P"), pressure = source.pressure;
    var valvePart = flat.member(record.valve);
    function toValvePort(portName:String):machinekit.assembly.MachineAssembly.PortRef {
      var trace = ServiceNetwork.trace(flat,
        ServiceNetwork.portRef(record.cylinder, portName),
        (component, port) -> component == valvePart && (port.name == "A" || port.name == "B"));
      if (!trace.supplied || trace.external || trace.port.instanceId != record.valve || (trace.port.portName != "A"
        && trace.port.portName != "B")) {
        throw "Cylinder hoses must connect to the bound valve's A/B outlets";
      }
      return trace.port;
    }
    var a = toValvePort("A"), b = toValvePort("B");
    if (a.instanceId != record.valve
      || b.instanceId != record.valve || a.portName == b.portName || (a.portName != "A" && a.portName != "B")
      || (b.portName != "A" && b.portName != "B")) {
      throw "Cylinder hoses must connect to the bound valve's A/B outlets";
    }
    var state = new cadkit.modeling.AssemblyState(materia.assembly.AssemblyDefinitionCodec
      .decode(materia.assembly.AssemblyDefinitionCodec.encode(flat.definition)));
    var extension = state.worldConnector(record.cylinder, "extension");
    var direction = AssemblyFrames.transformVector(extension, 0, 1, 0);
    var slider:Null<AssemblyFrame> = null;
    var axis = {x: 0.0, y: 0.0, z: 0.0};
    for (joint in flat.definition.joints) {
      if (joint.id == record.joint) {
        slider = state.worldConnector(joint.child, joint.childConnector);
        axis = AssemblyFrames.transformVector(state.worldConnector(joint.parent, joint.parentConnector),
          joint.axis.x,
          joint.axis.y,
          joint.axis.z);
        if (joint.limits.lower == null || joint.limits.upper == null || Math.abs(joint.limits.upper - joint.limits.lower
          - cylinder.strokeMm()) > 1e-6) {
          throw "Cylinder stroke must match the guide's geometric travel";
        }
      }
    }
    var dot = direction.x * axis.x + direction.y * axis.y + direction.z * axis.z;
    if (Math.abs(dot) < 0.999999) throw "Cylinder extension must align with its guide axis";
    if (slider == null || Math.sqrt(Math.pow(extension.x - slider.x,
      2) + Math.pow(extension.y - slider.y, 2) + Math.pow(extension.z - slider.z,
      2)) > 1e-5) {
      throw "Cylinder extension tip must meet the guided member at its default pose";
    }
    var reversed = a.portName == "B";
    var extendSign = dot > 0 ? 1.0 : -1.0;
    return switch cylinder.controlSpec() {
      case CylinderControlSpec.PressureEffort(speed):
        switch valve.controlSpec() {
          case ValveControlSpec.ClosedCentre:
            throw "Pneumatic cylinder needs a pneumatic directional valve";
          case ValveControlSpec.PressureEffort(doubleSolenoid, normallyToA)
            | ValveControlSpec.PressureHeld(doubleSolenoid, normallyToA):
            {id: record.actuator,
              joint: record.joint,
              maxEffort: cylinder.extendForce(pressure),
              maxRate: speed,
              drive: "cylinder",
              assumed: ["cylinder envelope", "flow-limited cylinder speed",
              "installed pneumatic fittings"].concat(switch valve.controlSpec() {
                case PressureHeld(_, _): [
                  "3:1 cross-pilot area ratio",
                  "ideal load checks: zero leakage, fixed-volume pressure approximation"
                ];
                default: [];
              }),
                cylinder: {bore: cylinder.boreMm(),
                rod: cylinder.rodMm(),
                stroke: cylinder.strokeMm(),
                pressurePa: pressure,
                channelA: record.valve + (doubleSolenoid && reversed ? "/coilB" : "/coilA"),
                channelB: doubleSolenoid ? record.valve + (reversed ? "/coilA" : "/coilB") : null,
                extendSign: extendSign,
                control: materia.assembly.AssemblyDefinition.AssemblyCylinderControl.Pneumatic(speed,
                reversed ? !normallyToA : normallyToA,
                switch valve.controlSpec() {
              case PressureHeld(_, _): true;
              default: null;
            }),
              supply: source.supply}};
        }
      case CylinderControlSpec.FlowLimited:
        switch valve.controlSpec() {
          case ValveControlSpec.PressureEffort(_, _) | ValveControlSpec.PressureHeld(_, _):
            throw "Hydraulic cylinder needs a closed-centre hydraulic valve";
          case ValveControlSpec.ClosedCentre:
            for (joint in flat.definition.joints) {
              if (joint.id == record.joint) {
                var home = extendSign > 0 ? joint.limits.lower : joint.limits.upper;
                if (home == null || Math.abs(joint.defaultValue - home)
                  > 1e-6) {
                  throw "Hydraulic cylinder tip must meet its guide at the retracted limit";
                }
              }
            }
            var phases = cylinderPhases(record, cylinder.strokeMm());
            if (phases == null) throw "Hydraulic cylinder binding lost its explicit phase profile";
            {
              id: record.actuator,
              joint: record.joint,
              maxEffort: cylinder.extendForce(pressure),
              maxRate: phases.maximumSpeed(),
              drive: "cylinder",
              assumed: [
                "cylinder envelope",
                "hydraulic phase speeds",
                "installed hydraulic fittings"
              ],
              cylinder: {
                bore: cylinder.boreMm(),
                rod: cylinder.rodMm(),
                stroke: cylinder.strokeMm(),
                pressurePa: pressure,
                channelA: record.valve + (reversed ? "/coilB" : "/coilA"),
                channelB: record.valve + (reversed ? "/coilA" : "/coilB"),
                extendSign: extendSign,
                control: materia.assembly.AssemblyDefinition.AssemblyCylinderControl.Hydraulic(phases.approach,
                  phases.working,
                  phases.returning,
                  phases.changePoint),
                supply: source.supply
              }
            };
        }
    };
  }

  /** Gauge pressure at a pneumatic consumer. */
  public static function airPressure(flat:FlatAssembly, instanceId:String,
      portName:String):Float return fluidPressure(flat,
    instanceId,
    portName);

  /** Gauge pressure at a fluid consumer, traced through its current service wiring to a modelled supply. */
  public static function fluidPressure(flat:FlatAssembly, instanceId:String, portName:String):Float
    return fluidSource(flat, instanceId, portName).pressure;

  /** The supply occurrence that feeds a fluid consumer, and its gauge pressure there. */
  public static function fluidSource(flat:FlatAssembly, instanceId:String,
      portName:String):{
        supply:String,
        pressure:Float
      } {
    var consumer = ServiceNetwork.portRef(instanceId, portName);
    var input = ServiceNetwork.requirePort(flat, consumer);
    if ((input.kind != Pneumatic
      && input.kind != Hydraulic) || input.role != Consumer) {
      throw '"$instanceId/$portName" is not a fluid consumer';
    }
    var checked = new Diagnostics();
    ServiceNetwork.check(flat, checked, false);
    checked.throwIfErrors();
    var source = ServiceNetwork.trace(flat, consumer);
    if (!source.supplied) throw ServiceNetwork.unsuppliedMessage(source.chain);
    if (source.external) throw 'Fluid pressure at "$instanceId/$portName" needs a modelled supply';
    var part = flat.member(source.port.instanceId);
    var supply = part.pressureSource();
    if (supply
      == null) {
      throw 'Fluid source "${source.port.instanceId}/${source.port.portName}" does not state pressure';
    }
    var pressure = supply.outputPressure(source.port.portName);
    if (!(pressure >= 0) || !Math.isFinite(pressure)) throw "Fluid pressure must be finite and nonnegative";
    // A regulator's outlet holds its setting only from a supply at least that high.
    var inlet = supply.regulatedFrom(source.port.portName);
    if (inlet != null) {
      var upstream = fluidPressure(flat, source.port.instanceId, inlet);
      if (upstream < pressure)
        throw 'Regulator "${source.port.instanceId}" is set to $pressure Pa but its supply gives $upstream Pa';
    }
    return {supply: source.port.instanceId, pressure: pressure};
  }

  static function cylinderPhases(record:CylinderRecord, stroke:Float):Null<CylinderPhaseSpeeds> {
    var saved = record.phases;
    return saved == null ? null : new CylinderPhaseSpeeds(stroke,
      saved.approach,
      saved.working,
      saved.returning,
      saved.changePoint);
  }

  /** Check a counterbalance binding: a counterbalance part pulling along a sliding tree joint's axis. */
  public static function checkCounterbalance(flat:FlatAssembly, record:CounterbalanceRecord):Void {
    var part = flat.member(record.cylinder).counterbalanceSpec();
    if (part == null) throw 'Counterbalance "${record.id}" needs a counterbalance part, not "${record.cylinder}"';
    for (entry in flat.counterbalances) {
      if (entry.id == record.id || entry.cylinder == record.cylinder)
        throw 'Duplicate counterbalance "${record.id}" or cylinder "${record.cylinder}"';
    }
    counterbalanceSign(flat, record);
  }

  /** +1 when the counterbalance pulls its joint's coordinate up, -1 when down; it must pull along the joint's axis. */
  static function counterbalanceSign(flat:FlatAssembly, record:CounterbalanceRecord):Float {
    var part = flat.member(record.cylinder).counterbalanceSpec();
    if (part == null) throw 'Counterbalance "${record.id}" lost its counterbalance part';
    var state = new cadkit.modeling.AssemblyState(materia.assembly.AssemblyDefinitionCodec
      .decode(materia.assembly.AssemblyDefinitionCodec.encode(flat.definition)));
    var lift = state.worldConnector(record.cylinder, part.liftConnector());
    var pull = AssemblyFrames.transformVector(lift, 0, 1, 0);
    for (joint in flat.definition.joints) {
      if (joint.id == record.joint) {
        if (joint.type != AssemblyJointType.Prismatic || joint.role != AssemblyJointRole.Tree)
          throw 'Counterbalance "${record.id}" needs a sliding tree joint';
        var axis = AssemblyFrames.transformVector(state.worldConnector(joint.parent, joint.parentConnector),
          joint.axis.x, joint.axis.y, joint.axis.z);
        var dot = pull.x * axis.x + pull.y * axis.y + pull.z * axis.z;
        if (Math.abs(dot) < 0.999999) throw 'Counterbalance "${record.id}" must pull along its joint\'s axis';
        return dot > 0 ? 1.0 : -1.0;
      }
    }
    throw 'Counterbalance "${record.id}" names missing joint "${record.joint}"';
  }

  /** The constant force, N, every counterbalanced joint carries: each cylinder's area times its regulated air. */
  public static function compileCounterbalances(flat:FlatAssembly):Map<String, Float> {
    var forces:Map<String, Float> = [];
    for (record in flat.counterbalances) {
      var part = flat.member(record.cylinder).counterbalanceSpec();
      if (part == null) throw 'Counterbalance "${record.id}" lost its counterbalance part';
      var force = fluidPressure(flat, record.cylinder, part.airPort()) * part.liftAreaMm2() * 1e-6
        * counterbalanceSign(flat, record);
      forces.set(record.joint, (forces.exists(record.joint) ? forces.get(record.joint) : 0.0) + force);
    }
    return forces;
  }
}
