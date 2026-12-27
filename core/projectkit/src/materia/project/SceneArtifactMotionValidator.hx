package materia.project;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.artifact.SceneArtifactMotionTypes;
import materia.project.artifact.SceneArtifactTypes;

/** Validation routines for `SceneArtifact` machine motion, guards, belts, presses, and programs. */
@:allow(materia.project)
class SceneArtifactMotionValidator {
  static function validateMachineMotion(motion:SceneArtifactMachineMotion, data:SceneArtifactData):Void {
    final source = data.assemblyDefinition;
    if (source == null) throw "Machine motion needs an assembly";
    if (motion.belts == null || motion.belts.length > 128) throw "Machine motion needs a bounded belt list";
    final definition = AssemblyDefinitionFlattener.flattenView(source);
    final occurrences = [for (value in definition.occurrences) value.id];
    final joints = [for (value in definition.joints) value.id];
    final guard = motion.enclosureGuard;
    if (guard != null) {
      if (motion.program != null || motion.digitalProgram != null
        || motion.pressBrake != null || motion.virtualDevice == true || data.machining != null || data.printing != null
        || data.wireCutting != null || data.missions != null) {
        throw "Enclosure guard currently requires exclusive hobber/door execution ownership";
      }
      if (!joints.contains(guard.doorJoint)
        || guard.spindleJoints == null || guard.axisJoints == null || guard.spindleJoints.length == 0
        || guard.axisJoints.length == 0) {
        throw "Enclosure guard needs a door, spindle and axis bindings";
      }
      for (v in [
        guard.stroke,
        guard.setupSpeedLimit,
        guard.timeoutSeconds,
        guard.lockTravelSeconds,
        guard.linearStandstillTolerance,
        guard.rotaryStandstillTolerance,
        guard.standstillConfirmationSeconds
      ]) {
        if (!Math.isFinite(v) || v <= 0) throw "Enclosure guard policy must be finite and positive";
      }
      if (guard.standstillConfirmationSeconds
        >= guard.timeoutSeconds) {
        throw "Standstill confirmation must fit inside the guard timeout";
      }
      final observed = [guard.doorJoint];
      for (id in guard.spindleJoints.concat(guard.axisJoints)) {
        if (!joints.contains(id)
          || observed.contains(id)) {
          throw "Enclosure guard observations must name distinct existing joints";
        }
        observed.push(id);
      }
      if (motion.hobbing != null) {
        for (id in motion.hobbing.axes) {
          if (!observed.contains(id)
            || id == guard.doorJoint) {
            throw "Enclosure guard must observe every cutting axis";
          }
        }
      }
      if (guard.closedSensor == guard.openSensor) throw "Enclosure guard needs separate end switches";
      for (id in [guard.closedSensor,
        guard.openSensor]) {
        if (definition.sensors == null || [for (sensor in definition.sensors) if (sensor.id == id
          && sensor.kind == "joint_switch" && sensor.joint == guard.doorJoint) sensor].length
          != 1) {
          throw "Enclosure guard end switches must observe its actual door joint";
        }
      }
    }

    final hobbing = motion.hobbing;
    if (hobbing != null) {
      if (hobbing.scenario != null && ((switch hobbing.scenario {
        case "idle" | "cutting" | "loading": false;
        default: true;
      }) || guard == null
        || hobbing.handling == null)) {
        throw "Unified hobbing scenarios require a guard and handling configuration";
      }
      if (motion.program != null || motion.digitalProgram != null
        || motion.pressBrake != null || motion.virtualDevice == true || data.machining != null
        || data.printing != null || data.wireCutting != null
        || data.missions != null) {
        throw "Hobbing requires exclusive machine-program ownership";
      }
      if (hobbing.axes == null || hobbing.axes.length != 6
        || !occurrences.contains(hobbing.stock)) {
        throw "Hobbing needs six joints and a stock occurrence";
      }
      for (i in 0...6) {
        if (!joints.contains(hobbing.axes[i])
          || hobbing.axes.indexOf(hobbing.axes[i]) != i) {
          throw "Invalid hobbing joint bindings";
        }
      }
      for (v in [
        hobbing.module,
        hobbing.width,
        hobbing.outside,
        hobbing.length,
        hobbing.wall,
        hobbing.radialStep,
        hobbing.axialStep,
        hobbing.tolerance,
        hobbing.feed,
        hobbing.cuttingSpeed,
        hobbing.controllerHz
      ]) {
        if (!Math.isFinite(v) || v <= 0) throw "Invalid hobbing dimensions or timing";
      }
      if (hobbing.teeth < 3 || hobbing.starts < 1 || hobbing.gashes < 2
        || hobbing.gashes > 128 || hobbing.teeth > 2000 || hobbing.starts > 16 || hobbing.controllerHz < 1
        || hobbing.controllerHz > 20000 || !Math.isFinite(hobbing.pressureAngle) || hobbing.pressureAngle <= 0
        || hobbing.pressureAngle >= Math.PI / 2) {
        throw "Invalid hobbing gear or controller";
      }
      final circles = Math.ceil((2.25
        * hobbing.module + hobbing.wall) / hobbing.radialStep) * Math.ceil(hobbing.width / hobbing.axialStep);
      if (!Math.isFinite(circles) || circles > 250000 || hobbing.module * hobbing.teeth
        / 2 - 1.25 * hobbing.module - hobbing.wall <= 0) {
        throw "Hobbing stock exceeds the retained allocation budget";
      }
    }
    for (belt in motion.belts) {
      if (!occurrences.contains(belt.occurrence)
        || !joints.contains(belt.driverJoint) || belt.wraps == null || belt.wraps.length < 2
        || belt.wraps.length > 128 || belt.driverWrap < 0 || belt.driverWrap >= belt.wraps.length
        || (belt.driverSign != 1.0 && belt.driverSign != -1.0)) {
        throw "Invalid moving belt attachments";
      }
      for (value in [belt.pitch,
        belt.width, belt.thickness]) {
        if (!Math.isFinite(value) || value <= 0.0) throw "Invalid moving belt dimensions";
      }
      for (wrap in belt.wraps) {
        if (!occurrences.contains(wrap.occurrence)
          || wrap.connector == null || wrap.connector == "" || !Math.isFinite(wrap.radius)
          || wrap.radius <= 0.0 || (wrap.side != 1 && wrap.side != -1)) {
          throw "Invalid moving belt wrap";
        }
        final occurrence = [for (value in definition.occurrences) if (value.id == wrap.occurrence) value][0];
        var found = false;
        for (component in definition.definitions) {
          if (component.id
            == occurrence.definition) {
            for (connector in component.connectors) {
              if (connector.name
                == wrap.connector) {
                found = true;
              }
            }
          }
        }
        if (!found) throw "Moving belt wrap connector is missing";
      }
    }
    final chains = motion.cableChains;
    if (chains != null) {
      if (chains.length > 128) throw "Too many moving cable chains";
      final seen:Map<String, Bool> = [];
      for (chain in chains) {
        if (!occurrences.contains(chain.occurrence) || seen.exists(chain.occurrence)
          || !joints.contains(chain.axisJoint)) {
          throw "Cable chain needs a distinct occurrence and known joint";
        }
        seen.set(chain.occurrence, true);
        for (v in [chain.bendRadius, chain.innerWidth, chain.innerHeight, chain.wall,
          chain.travel]) {
          if (!SceneArtifactValidator.finite(v)
            || v <= 0) {
            throw "Cable chain dimensions must be finite and positive";
          }
        }
        if (chain.bendRadius <= chain.innerHeight / 2 + chain.wall) throw "Cable chain bend is too tight";
        for (end in [chain.fixed, chain.moving]) {
          var found = false;
          if (end == null) throw "Cable chain end is missing";
          for (o in definition.occurrences) {
            if (o.id == end.occurrence) {
              for (c in definition.definitions) {
                if (c.id
                  == o.definition) {
                  for (k in c.connectors) {
                    if (k.name == end.connector) found = true;
                  }
                }
              }
            }
          }
          if (!found) throw "Cable chain end connector is missing";
        }
      }
    }
    final contacts = motion.contacts;
    if (contacts != null) {
      if (contacts.length > 1000) throw "Machine contact surface list is too large";
      final seen = Map<String, Bool>();
      for (contact in contacts) {
        if (!occurrences.contains(contact.occurrence)
          || seen.exists(contact.occurrence)) {
          throw "Machine contact surfaces need distinct known occurrences";
        }
        seen.set(contact.occurrence, true);
        final surface = contact.surface;
        if (surface == null || surface.friction == null || surface.friction.length != 3
          || surface.filter == null) {
          throw "Machine contact surface needs friction and a filter";
        }
        for (value in surface.friction) {
          if (!SceneArtifactValidator.finite(value)
            || value < 0) {
            throw "Machine contact friction must be finite and non-negative";
          }
        }
        if (surface.frictionDimensions != 0
          && surface.frictionDimensions != 1 && surface.frictionDimensions != 3 && surface.frictionDimensions != 4
          && surface.frictionDimensions != 6) {
          throw "Machine contact friction dimensions must be 0, 1, 3, 4 or 6";
        }
        for (value in [surface.contactTimeConstant, surface.contactDampingRatio]) {
          if (!SceneArtifactValidator.finite(value)
            || value < 0) {
            throw "Machine contact compliance must be finite and non-negative";
          }
        }
      }
    }
    final patterns = motion.printedPatterns;
    if (patterns != null) {
      if (patterns.length > 1000) throw "Printed pattern list is too large";
      for (pattern in patterns) {
        if (pattern == null || !occurrences.contains(pattern.occurrence))
          throw "A printed pattern needs a known occurrence";
        if (pattern.position == null || pattern.position.length != 3 || pattern.rotation == null
          || pattern.rotation.length != 4) {
          throw "A printed pattern needs a position and a rotation";
        }
        var norm = 0.0;
        for (value in pattern.position) {
          if (!SceneArtifactValidator.finite(value))
            throw "A printed pattern's position must be finite";
        }
        for (value in pattern.rotation) {
          if (!SceneArtifactValidator.finite(value)) throw "A printed pattern's rotation must be finite";
          norm += value * value;
        }
        if (Math.abs(norm - 1) > 1e-6) throw "A printed pattern's rotation must be a unit quaternion";
        if (!SceneArtifactValidator.finite(pattern.widthMm) || pattern.widthMm <= 0
          || !SceneArtifactValidator.finite(pattern.heightMm)
          || pattern.heightMm <= 0) {
          throw "A printed pattern needs a positive size";
        }
        final marker = pattern.marker;
        final board = pattern.board;
        if ((marker == null) == (board == null)) throw "A printed pattern is exactly one marker or board";
        if (marker != null && (marker.dictionary < 1 || marker.dictionary > 3
          || marker.id < 0)) {
          throw "A printed marker needs a VisionKit dictionary and an id";
        }
        if (board != null && (board.columns < 3 || board.rows < 3 || board.columns > 100 || board.rows > 100
          || !SceneArtifactValidator.finite(board.squareMm) || !SceneArtifactValidator.finite(board.markerMm)
          || board.markerMm <= 0
          || board.markerMm >= board.squareMm || board.dictionary < 1 || board.dictionary > 3)) {
          throw "A printed board needs 3 to 100 squares a side, markers smaller than its squares and a dictionary";
        }
      }
    }
    final press = motion.pressBrake;
    if (press != null) {
      if (motion.digitalProgram != null
        || motion.virtualDevice == true) {
        throw "Press controller cannot share timed outputs or a virtual axis device";
      }
      final owned = [press.ramJoint, press.depthAxis, press.gaugeX];
      if (press.gaugeR != null) owned.push(press.gaugeR);
      final seen = Map<String, Bool>();
      for (id in owned) {
        if (id == null || !joints.contains(id)
          || seen.exists(id)) {
          throw "Press controller needs distinct known ram and positioning axes";
        }
        for (joint in definition.joints) {
          if (joint.id == id && joint.type != materia.assembly.AssemblyDefinition.AssemblyJointType.Prismatic) {
            throw 'Press controller axis "$id" must have linear travel';
          }
        }
        seen.set(id, true);
      }
      if (press.fingerSwitches == null || press.fingerSwitches.length != 2
        || press.fingerSwitches[0] == press.fingerSwitches[1] || press.fingerSwitches.contains(press.topSwitch)) {
        throw "Press controller needs distinct top and two finger switches";
      }
      for (id in [press.topSwitch].concat(press.fingerSwitches)) {
        var found = false;
        final sensors = definition.sensors;
        if (sensors != null) {
          for (sensor in sensors) {
            if (sensor.id == id && sensor.kind == "joint_switch") found = true;
          }
        }
        if (!found) throw 'Press controller switch "$id" is missing';
      }
      for (value in [
        press.positionToleranceMm,
        press.requestTimeoutSeconds,
        press.releaseTravelMm,
        press.releaseClosingForceN
      ]) {
        if (!SceneArtifactValidator.finite(value)
          || value <= 0) {
          throw "Press controller needs positive finite tolerances and unloading limits";
        }
      }
      final extraction = press.extraction;
      if (extraction != null) {
        for (value in [extraction.stationarySpeedMmPerSecond, extraction.stationarySeconds]) {
          if (!SceneArtifactValidator.finite(value)
            || value <= 0) {
            throw "Press extraction needs positive finite standstill limits";
          }
        }
      }
      if (press.steps == null || press.steps.length == 0
        || press.steps.length > 10000) {
        throw "Press controller needs a bounded nonempty program";
      }
      function pressTravel(id:String, millimetres:Float):Void {
        for (joint in definition.joints) {
          if (joint.id == id) {
            final bounds = joint.limits;
            final coordinate = millimetres * 0.001 / data.metresPerUnit;
            if (bounds == null || bounds.lower == null || bounds.upper == null || coordinate < bounds.lower
              || coordinate > bounds.upper) {
              throw 'Press program exceeds bounded travel of axis "$id"';
            }
          }
        }
      }
      final gaugeClearanceRmm = press.gaugeClearanceRmm;
      if (gaugeClearanceRmm != null) {
        final gaugeR = press.gaugeR;
        if (gaugeR == null || !SceneArtifactValidator.finite(gaugeClearanceRmm))
          throw "Press gauge clearance needs a finite R coordinate";
        pressTravel(gaugeR, gaugeClearanceRmm);
      }
      for (step in press.steps) {
        if (step.station == null || step.station == "")
          throw "Press program step needs an installed station identity";
        if (step.holdAfterDecompression == true && press.extraction == null)
          throw "An extraction hold needs the measured readiness capability";
        for (value in [step.gaugeXmm, step.clampTravelMm, step.depthTravelMm, step.withdrawalMm]) {
          if (!SceneArtifactValidator.finite(value)
            || value < 0) {
            throw "Press program coordinates must be finite and nonnegative";
          }
        }
        if (!SceneArtifactValidator.finite(step.gaugeRmm) || (step.gaugeRmm < 0 && press.gaugeClearanceRmm == null))
          throw "Below-zero R registration needs a finite coordinate and a derived clearance position";
        if (step.depthTravelMm <= step.clampTravelMm || step.clampTravelMm <= press.positionToleranceMm
          || press.releaseTravelMm >= step.depthTravelMm - step.clampTravelMm
          || step.withdrawalMm <= 0 || (press.gaugeR == null
          && step.gaugeRmm != 0)) {
          throw "Press program needs ordered clamp/depth travel, withdrawal and supported R";
        }
        pressTravel(press.ramJoint, step.clampTravelMm);
        pressTravel(press.ramJoint, step.depthTravelMm);
        pressTravel(press.depthAxis, step.depthTravelMm);
        pressTravel(press.gaugeX, step.gaugeXmm);
        pressTravel(press.gaugeX, step.gaugeXmm + step.withdrawalMm);
        if (press.gaugeR != null) pressTravel(press.gaugeR, step.gaugeRmm);
      }
      final controls = data.controllers;
      if (controls != null && controls.length > 0) {
        final matches = [for (control in controls) if (control.id == press.controllerId) control];
        if (matches.length != 1) throw "Press controller binding is missing";
        for (id in owned) {
          if (!matches[0].joints.contains(id)) throw 'Press controller does not own joint "$id"';
        }
        for (id in [press.topSwitch].concat(press.fingerSwitches)) {
          if (!matches[0].sensors.contains(id)) {
            throw 'Press controller does not own switch "$id"';
          }
        }
      } else if (press.controllerId != null) throw "Press controller binding names an absent cabinet";
      final bending = press.bending;
      if (bending != null) {
        SceneBending.validatePress(bending, at -> SceneArtifactValidator.frameExists(definition, at),
          id -> occurrences.contains(id));
        for (step in press.steps) {
          if ([for (station in bending.stations) if (station.id == step.station) station].length != 1)
            throw 'Press program station "${step.station}" has no unique installed process binding';
        }
      }
    }
    final digital = motion.digitalProgram;
    if (digital != null) {
      if (motion.program != null || motion.virtualDevice == true || data.machining != null
        || data.missions != null) {
        throw "Machine digital program needs exclusive execution ownership";
      }
      if (!SceneArtifactValidator.finite(digital.durationSec) || digital.durationSec <= 0
        || digital.durationSec * 1e9 > 9007199254740991.0 || digital.events == null || digital.events.length == 0
        || digital.events.length > 10000) {
        throw "Machine digital program needs a bounded duration and output list";
      }
      var previous = 0.0;
      final times = Map<String, Float>();
      for (event in digital.events) {
        if (!SceneArtifactValidator.finite(event.timeSec)
          || event.timeSec < previous || event.timeSec >= digital.durationSec || event.channel == null
          || event.channel == "") {
          throw "Machine digital events need ordered times before the end and a channel";
        }
        final last = times.get(event.channel);
        if (last != null && last == event.timeSec) throw "Machine digital output is assigned twice at one time";
        times.set(event.channel, event.timeSec);
        previous = event.timeSec;
      }
    }
    final program = motion.program;
    if (motion.virtualDevice == true && program == null) throw "A virtual machine device needs an axis program";
    if (program != null) {
      if (program.positionTolerance != null && (!Math.isFinite(program.positionTolerance)
        || program.positionTolerance <= 0.0)) {
        throw "Machine program position tolerance must be finite and positive";
      }
      if (program.axes == null || program.axes.length < 1 || program.axes.length > 64 || program.waypoints == null
        || program.waypoints.length < 1 || program.waypoints.length > 10000) {
        throw "Invalid machine axis program";
      }
      final seen = Map<String, Bool>();
      for (id in program.axes) {
        if (!joints.contains(id) || seen.exists(id)) throw "Machine program needs distinct known axes";
        seen.set(id, true);
      }
      for (point in program.waypoints) {
        if (point == null || point.length != program.axes.length) throw "Machine waypoint joint count mismatch";
        for (value in point) {
          if (!Math.isFinite(value)) throw "Machine waypoint must be finite";
        }
      }
    }
  }

}
