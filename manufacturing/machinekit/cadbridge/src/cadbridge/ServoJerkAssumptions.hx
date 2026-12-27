package cadbridge;

import materia.assembly.AssemblyDefinition;
import robotkit.model.DriveLoads;
import robotkit.model.RobotModel;

/** Conditional commissioning limits, derived from a stated configuration-invariant physical load model.
 * These are engineering assumptions, not drive or motor supplier ratings.
 */
class ServoJerkAssumptions {
  public static function apply(definition:AssemblyDefinition,
      model:RobotModel,
      driverByActuator:Map<String, machinekit.motion.MotorDriver>,
      axes:Array<String>,
      torqueLagFraction:Float,
      metresPerUnit:Float,
      provenance:String):Void {
    if (axes.length == 0 || !(torqueLagFraction > 0
      && torqueLagFraction <= 1) || !Math.isFinite(torqueLagFraction) || !Math.isFinite(metresPerUnit)
      || metresPerUnit <= 0 || provenance == null || provenance.trim() == "") {
      throw "Servo jerk commissioning assumptions need axes, a stated torque-lag allocation, units and provenance";
    }
    var loads = DriveLoads.of(model, null, axes);
    if (loads.length != axes.length) throw "Servo jerk assumptions need every stated physical axis load";
    var demand = new Map<String, Float>(), slew = new Map<String, Float>(), source = new Map<String, String>();
    for (load in loads) {
      for (motor in load.motors) {
        var id = motor.actuator.id;
        demand.set(id, (demand.exists(id) ? value(demand, id) : 0.0) + 1.0);
        if (slew.exists(id)) continue;
        var driver = driverByActuator.get(id);
        var loop = driver?.rating?.currentLoop;
        if (driver == null || loop == null)
          throw 'Servo drive "$id" needs a stated current-loop bandwidth and source';
        var drive = motor.actuator.drive;
        var servo = drive?.servo();
        var loopSource = loop.source;
        if (servo == null || !(loop.bandwidthHz > 0) || !Math.isFinite(loop.bandwidthHz) || loopSource == null
          || loopSource.trim() == "") {
          throw 'Servo drive "$id" has invalid torque-slew assumption data';
        }
        // A first-order current loop tracking a torque ramp lags by rate/(2 pi f).
        // Allocate an explicitly stated fraction of rated torque to that lag.
        var rate = 2 * Math.PI * loop.bandwidthHz * torqueLagFraction * servo.ratedTorque;
        slew.set(id, rate);
        source.set(id,
          'OM-D2 ' + provenance + ': ' + driver.rating.designation
          + ', ' + loop.source + '; first-order current loop ' + loop.bandwidthHz + ' Hz, allowed torque lag fraction '
          + torqueLagFraction + ' of rated ' + servo.ratedTorque + ' Nm, torque slew '
          + rate + ' Nm/s; CAD mass/inertia, screw ratios/efficiencies and DriveLoads equal-share model; '
          + 'constant load/friction within each phase; replace with commissioned drive/load measurements');
      }
    }
    var axisJ = new Map<String, Float>(), axisSource = new Map<String, String>();
    for (load in loads) {
      var limit = Math.POSITIVE_INFINITY, text = "";
      for (motor in load.motors) {
        var ratio = Math.abs(motor.ratio);
        var coefficient = motor.rotorInertia * ratio + motor.share * load.mass / (ratio * motor.efficiency);
        if (!(coefficient > 0) || !Math.isFinite(coefficient)) throw "Servo jerk needs positive reflected inertia";
        var id = motor.actuator.id;
        var participants:Float = value(demand, id);
        var candidate = value(slew, id) / (participants * coefficient);
        if (candidate < limit) {
          limit = candidate;
          text = source.get(id)
            + '; axis ' + load.axis + ' torque-slew coefficient ' + coefficient + ', equal budget across '
            + value(demand,
            id) + ' participating axes';
        }
      }
      axisJ.set(load.axis, limit);
      axisSource.set(load.axis, text);
      state(definition, load.axis, limit, text, metresPerUnit);
    }
    // Preserve the simultaneous axis box above. Its projected shaft bound is
    // a co-limit of that stated torque allocation, not an independent rating.
    var shafts = new Map<String, Float>(), shaftSource = new Map<String, String>();
    for (load in loads) {
      for (motor in load.motors) {
        var id = '${motor.joint}';
        var ratio = switch motor.actuator.transmission {
          case SimpleTransmission(_, r, _):
            Math.abs(r);
        };
        var contribution = Math.abs(motor.ratio) / ratio * value(axisJ, load.axis);
        shafts.set(id, (shafts.exists(id) ? value(shafts, id) : 0.0) + contribution);
        shaftSource.set(id, (shaftSource.exists(id) ? shaftSource.get(id) + "; " : "") + axisSource.get(load.axis));
      }
    }
    for (id in shafts.keys()) {
      state(definition,
        id,
        value(shafts, id),
        'Projected shaft co-limit, valid together with the authored axis jerk box; ' + shaftSource.get(id),
        metresPerUnit);
    }
  }

  static function value(values:Map<String, Float>, id:String):Float {
    var result = values.get(id);
    if (result == null) throw 'Servo jerk assumption for "$id" is missing';
    return result;
  }

  static function state(definition:AssemblyDefinition,
      id:String, value:Float, source:String, metresPerUnit:Float):Void {
    if (!(value > 0) || !Math.isFinite(value)) throw 'Servo joint "$id" needs a positive finite jerk assumption';
    for (i in 0...definition.joints.length) {
      var joint = definition.joints[i];
      if (joint.id == id) {
        // Convert SI prismatic jerk to the declared assembly length unit.
        var scale = joint.type
          == materia.assembly.AssemblyDefinition.AssemblyJointType.Prismatic ? 1.0 / metresPerUnit : 1.0;
        var limits = joint.limits;
        definition.joints[i] = {
          id: joint.id,
          type: joint.type,
          role: joint.role,
          parent: joint.parent,
          parentConnector: joint.parentConnector,
          child: joint.child,
          childConnector: joint.childConnector,
          axis: joint.axis,
          limits: {
            lower: limits.lower,
            upper: limits.upper,
            velocity: limits.velocity,
            effort: limits.effort,
            overtravel: limits.overtravel,
            acceleration: limits.acceleration,
            jerk: {maximum: value * scale, source: source},
            rackingTolerance: limits.rackingTolerance,
            assumptions: limits.assumptions,
            detents: limits.detents,
            rest: limits.rest
          },
          defaultValue: joint.defaultValue,
          closureTolerance: joint.closureTolerance,
          driven: joint.driven,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: joint.stop,
          biasForce: joint.biasForce
        };
        return;
      }
    }
    throw 'Servo jerk joint "$id" is missing';
  }
}
