package materia.project;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.artifact.SceneArtifactMissionTypes;
import materia.project.artifact.SceneArtifactProcessTypes;
import materia.project.artifact.SceneArtifactTypes;

/** Validation routines for `SceneArtifact` printing, machining, and power-up offsets. */
class SceneArtifactProcessValidator {
  internal static function validatePrinting(job:SceneArtifactPrinting, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact print job $detail';
    final assemblyDefinition = data.assemblyDefinition;
    if (assemblyDefinition == null) {
      fail("needs the printer's assembly definition");
      return;
    }
    final definition = AssemblyDefinitionFlattener.flattenView(assemblyDefinition);
    final joints = Map<String, String>();
    for (joint in definition.joints) joints.set(joint.id, '${joint.type}');
    final occurrences = [for (item in definition.occurrences) item.id];
    if (job.source == null || job.source == "") fail("has no program");
    if (job.axes == null || job.axes.length != 3) fail("needs three axes");
    for (index in 0...3) {
      final axis = job.axes[index];
      if (!joints.exists(axis) || joints.get(axis) != "prismatic"
        || job.axes.indexOf(axis) != index) {
        fail('axis "$axis" is not a distinct prismatic joint');
      }
    }
    if (!joints.exists(job.extruder)
      || job.axes.contains(job.extruder)) {
      fail('extruder "${job.extruder}" is not a joint of its own');
    }
    for (value in [job.filamentDiameter,
      job.gearRadius, job.maxFlow, job.rampLength, job.pressureAdvanceWindow]) {
      if (!SceneArtifactValidator.finite(value)
        || value <= 0.0) {
        fail("has a filament, gear, flow, ramp or window size that is not positive");
      }
    }
    if (!SceneArtifactValidator.finite(job.pressureAdvance)
      || job.pressureAdvance < 0.0 || job.pressureAdvance > 1.0) {
      fail("has a pressure advance outside 0 to 1 s");
    }
    if (!SceneArtifactValidator.finite(job.meltLag) || job.meltLag < 0.0
      || job.meltLag > 1.0) {
      fail("has a melt lag outside 0 to 1 s");
    }
    if (!SceneArtifactValidator.finite(job.minExtrusionTemperature)
      || job.minExtrusionTemperature < 0.0) {
      fail("has a minimum extrusion temperature below 0");
    }
    if (job.controller == null || job.controller.stepTickHz <= 0) fail("needs a controller step rate");
    if (job.deposit != null && !occurrences.contains(job.deposit))
      fail('shows what is printed on "${job.deposit}", which is no occurrence');
    final shaped = Map<String, Bool>();
    if (job.shaping != null) {
      for (shaper in job.shaping) {
        if (!job.axes.contains(shaper.axis) || shaped.exists(shaper.axis))
          fail('shapes axis "${shaper.axis}", which is not one of its axes or is shaped twice');
        shaped.set(shaper.axis, true);
        if ((switch shaper.kind {
          case "zv" | "mzv" | "ei": false;
          default: true;
        })) {
          fail('has an input shaper of unknown kind "${shaper.kind}"');
        }
        if (!SceneArtifactValidator.finite(shaper.frequency) || shaper.frequency < 1.0
          || shaper.frequency > 1000.0) {
          fail("has an input shaper frequency outside 1 to 1000 Hz");
        }
        if (!SceneArtifactValidator.finite(shaper.damping)
          || shaper.damping < 0.0 || shaper.damping > 0.9) {
          fail("has an input shaper damping outside 0 to 0.9");
        }
      }
    }
    if (job.heaters == null || job.heaters.length == 0 || job.heaters.length > 2) fail("needs one or two heaters");
    final slots = Map<Int, Bool>();
    final channels = Map<String, Bool>();
    for (heater in job.heaters) {
      if (heater.slot < 0 || heater.slot > 7
        || slots.exists(heater.slot)) {
        fail('heater "${heater.name}" has a bad or repeated sensor slot');
      }
      slots.set(heater.slot, true);
      if (!occurrences.contains(heater.mount)) fail('heater "${heater.name}" is mounted on no occurrence');
      for (channel in [heater.target, heater.fan]) {
        if (channel != null) {
          if (channel == "" || channels.exists(channel)) fail('channel "$channel" is empty or repeated');
          channels.set(channel, true);
        }
      }
      for (value in [
        heater.r0Ohm,
        heater.t0Celsius,
        heater.beta,
        heater.pullupOhm,
        heater.vRef,
        heater.kp,
        heater.ki,
        heater.kd,
        heater.maxDuty,
        heater.maxTemperature,
        heater.bandCelsius,
        heater.pidRangeCelsius,
        heater.gainWindowSeconds,
        heater.gainMinCelsius,
        heater.hysteresisCelsius,
        heater.hysteresisWindowSeconds,
        heater.heatCapacity,
        heater.power,
        heater.loss,
        heater.fanLoss,
        heater.ambient
      ]) {
        if (!SceneArtifactValidator.finite(value)) fail('heater "${heater.name}" has a value that is not a number');
      }
      // The board's own rules (`HeaterConfig::valid`, `Plant::valid`), so a job the device would refuse is refused when it is read.
      for (value in [
        heater.r0Ohm,
        heater.beta,
        heater.pullupOhm,
        heater.vRef,
        heater.maxDuty,
        heater.bandCelsius,
        heater.pidRangeCelsius,
        heater.gainMinCelsius,
        heater.hysteresisCelsius,
        heater.maxTemperature,
        heater.gainWindowSeconds,
        heater.hysteresisWindowSeconds,
        heater.heatCapacity,
        heater.power,
        heater.loss
      ]) {
        if (!(value
          > 0.0)) {
          fail('heater "${heater.name}" needs its thermistor, limits, windows and plant to be positive');
        }
      }
      if (heater.kp < 0.0 || heater.ki < 0.0
        || heater.kd < 0.0 || heater.fanLoss < 0.0) {
        fail('heater "${heater.name}" has a negative gain or fan loss');
      }
      if (heater.maxDuty > 1.0) fail('heater "${heater.name}" has a duty limit above 1');
      if (!(heater.t0Celsius > -273.0)) fail('heater "${heater.name}" has a reference temperature below absolute zero');
      if (!(heater.ambient > -50.0
        && heater.ambient < 60.0)) {
        fail('heater "${heater.name}" has a room temperature outside -50 to 60 C');
      }
      if (job.minExtrusionTemperature >= heater.maxTemperature && heater.feedsExtruder)
        fail('heater "${heater.name}" cannot reach the minimum extrusion temperature of its material');
    }
  }

  internal static function validatePowerUpSideOffsets(offsets:Null<Array<SceneArtifactPowerUpSideOffset>>,
      definition:Null<AssemblyDefinition>):Void {
    if (offsets == null) return;
    if (definition == null || offsets.length > 512) throw "Power-up sides require a bounded machine layout";
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    final seen = Map<String, Bool>();
    for (entry in offsets) {
      if (entry == null || entry.homeSwitch == null
        || !SceneArtifactValidator.finite(entry.offset)) {
        throw "Invalid power-up side offset";
      }
      var drive:Null<String> = null;
      if (flat.switches != null) {
        for (contact in flat.switches) {
          if (contact.id == entry.homeSwitch
            && contact.role == "home" && contact.driveJoint != contact.joint) {
            for (joint in flat.joints) {
              if (joint.id == contact.joint
                && '${joint.type}' == "prismatic") {
                drive = contact.driveJoint;
              }
            }
          }
        }
      }
      if (drive == null || seen.exists(drive)) throw "Power-up sides require distinct home motor drives";
      seen.set(drive, true);
    }
  }

  internal static function validatePowerUpOffsets(offsets:Null<Array<SceneArtifactPowerUpOffset>>,
      definition:Null<AssemblyDefinition>):Void {
    if (offsets == null) return;
    if (definition == null || offsets.length > 512) throw "Power-up offsets require a bounded machine layout";
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    final seen = Map<String, Bool>();
    for (entry in offsets) {
      if (entry == null || entry.joint == null || seen.exists(entry.joint)
        || !SceneArtifactValidator.finite(entry.offset)) {
        throw "Power-up offsets require distinct joints and finite SI displacements";
      }
      seen.set(entry.joint, true);
      var found = false;
      var home = false;
      for (joint in flat.joints) {
        if (joint.id == entry.joint && '${joint.type}' == "prismatic") found = true;
      }
      if (flat.switches != null) {
        for (contact in flat.switches) {
          if (contact.joint == entry.joint
            && contact.role == "home") {
            home = true;
          }
        }
      }
      if (!found || !home) throw 'Power-up joint "${entry.joint}" requires a prismatic home axis';
    }
  }

  internal static function validateMachining(machining:SceneArtifactMachining,
      parts:Map<String, Bool>,
      definition:Null<AssemblyDefinition>):Void {
    function fail(detail:String):Void throw 'Scene artifact machining job $detail';
    if (machining.mission != null) {
      for (text in [machining.mission.id, machining.mission.label]) {
        if (text == null
          || text.trim() == "" || text.byteLength() > 500) {
          fail("has an invalid mission identity");
        }
        final textBytes = text.utf8Bytes();
        for (i in 0...textBytes.length) {
          if (textBytes.get(i) == 0) fail("has an invalid mission identity");
        }
      }
      if (machining.loop == true) fail("mission must finish rather than loop automatically");
    }
    validatePowerUpOffsets(machining.powerUpOffsets, definition);
    validatePowerUpSideOffsets(machining.powerUpSideOffsets, definition);
    SceneArtifactProgram.validate(machining);
    if (machining.channelScope == null) fail("has no process-channel scope");
    if (machining.channelScope != "") {
      for (part in machining.channelScope.split("/")) {
        if (part.trim()
          != part || part == "" || part == "." || part == "..") {
          fail("has an invalid process-channel scope");
        }
      }
    }
    if (definition == null) throw "Scene artifact machining job needs the machine's assembly definition";
    final occurrences = Map<String, Bool>();
    final joints = Map<String, Bool>();
    for (occurrence in definition.occurrences) occurrences.set(occurrence.id, true);
    for (joint in definition.joints) joints.set(joint.id, true);
    final setupIds = Map<String, Bool>();
    if (machining.setupJoints != null) {
      for (condition in machining.setupJoints) {
        if (!joints.exists(condition.joint) || setupIds.exists(condition.joint)
          || !SceneArtifactValidator.finite(condition.position)
          || !SceneArtifactValidator.finite(condition.tolerance)
          || condition.tolerance <= 0) {
          fail("has an invalid setup joint condition");
        }
        setupIds.set(condition.joint, true);
        if (machining.axes != null
          && machining.axes.contains(condition.joint)) {
          fail("setup condition cannot constrain a machining axis");
        }
      }
    }
    if (machining.axes == null || machining.axes.length != 3) fail("needs three axes");
    for (index in 0...3) {
      final axis = machining.axes[index];
      if (!joints.exists(axis) || machining.axes.indexOf(axis) != index) fail('axis "$axis" is not a distinct joint');
    }
    if (machining.rotaryAxis != null
      && (!joints.exists(machining.rotaryAxis) || machining.axes.contains(machining.rotaryAxis))) {
      fail('rotary axis "${machining.rotaryAxis}" is not a joint apart from the linear axes');
    }
    if (machining.kinematicPreview == true) {
      for (axis in machining.axes) {
        final limit:materia.assembly.AssemblyDefinition.AssemblyJointLimits = [for (j in definition.joints) if (j.id
          == axis) j.limits][0];
        final velocity = limit.velocity;
        final acceleration = limit.acceleration;
        if (velocity == null || acceleration == null
          || !SceneArtifactValidator.finite(velocity) || !SceneArtifactValidator.finite(acceleration) || velocity <= 0
          || acceleration
          <= 0) {
          fail("kinematic preview requires explicit positive velocity and acceleration bounds");
        }
      }
    }
    if (!occurrences.exists(machining.spindle)) fail('spindle "${machining.spindle}" is not an occurrence');
    if (machining.stocks == null) fail("needs a stock occurrence list");
    final stockIds = Map<String, Bool>();
    for (stock in machining.stocks) {
      if (!occurrences.exists(stock)) fail('stock "$stock" is not an occurrence');
      if (stockIds.exists(stock)) fail('stock "$stock" is listed more than once');
      stockIds.set(stock, true);
    }
    if (machining.sacrificial != null) {
      for (id in machining.sacrificial) {
        if (!occurrences.exists(id))
          fail('sacrificial part "$id" is not an occurrence');
      }
    }
    if (machining.toolPart != null
      && !occurrences.exists(machining.toolPart)) {
      fail('tool part "${machining.toolPart}" is not an occurrence');
    }
    if (machining.workOffset == null || machining.workOffset.length != 3
      || !SceneArtifactValidator.finite(machining.workOffset[0])
      || !SceneArtifactValidator.finite(machining.workOffset[1])
      || !SceneArtifactValidator.finite(machining.workOffset[2])) {
      fail("needs a finite work offset");
    }
    final load = machining.loadPosition;
    if (load != null
      && (load.length != 3 || !SceneArtifactValidator.finite(load[0]) || !SceneArtifactValidator.finite(load[1])
      || !SceneArtifactValidator.finite(load[2]))) {
      fail("needs a finite three-axis load position");
    }
    final offsets = Map<Int, Bool>();
    offsets.set(54, true);
    if (machining.workOffsets != null) {
      for (entry in machining.workOffsets) {
        if (entry.number < 55 || entry.number > 59 || offsets.exists(entry.number)
          || entry.offset == null || entry.offset.length != 3) {
          fail("has an invalid or duplicate additional work offset");
        }
        for (value in entry.offset) {
          if (!SceneArtifactValidator.finite(value)) fail("has a non-finite work offset");
        }
        offsets.set(entry.number, true);
      }
    }
    final stockSpacing = machining.stockSpacing;
    if (stockSpacing != null
      && (!SceneArtifactValidator.finite(stockSpacing) || stockSpacing <= 0)) {
      fail("needs positive finite stock spacing");
    }
    final targetIds = Map<String, Bool>();
    final targets = machining.targets;
    if (targets != null) {
      if (machining.target != null) fail("cannot combine legacy target and per-part targets");
      for (entry in targets) {
        if (entry.id == null || entry.id.trim() == "" || targetIds.exists(entry.id)
          || !parts.exists(entry.part) || !stockIds.exists(entry.stock) || entry.position == null
          || entry.position.length != 3
          || !SceneArtifactValidator.finite(entry.angle)) {
          fail("has an invalid per-part target");
        }
        for (value in entry.position) {
          if (!SceneArtifactValidator.finite(value))
            fail("has a non-finite target position");
        }
        targetIds.set(entry.id, true);
      }
    }
    if (machining.tools == null || machining.tools.length == 0) fail("needs a tool table");
    final numbers = Map<Int, Bool>();
    for (tool in machining.tools) {
      if (tool.number <= 0
        || numbers.exists(tool.number)) {
        fail('has a duplicate or invalid tool number ${tool.number}');
      }
      numbers.set(tool.number, true);
      if (!SceneArtifactValidator.finite(tool.length)
        || tool.length <= 0) {
        fail('tool ${tool.number} needs a positive length');
      }
      if (tool.profile == null || tool.profile.length == 0) fail('tool ${tool.number} has no profile');
      for (row in tool.profile) {
        if (row == null) throw 'Scene artifact machining job tool ${tool.number} has an empty profile row';
        for (value in row) {
          if (!SceneArtifactValidator.finite(value)) fail('tool ${tool.number} profile is not finite');
        }
      }
    }
    if (machining.loadedTool != null && !numbers.exists(machining.loadedTool))
      fail('starts with tool ${machining.loadedTool}, which is not in its tool table');
    if (machining.target != null
      && !parts.exists(machining.target)) {
      fail('target "${machining.target}" is not one of its parts');
    }
    final controller = machining.controller;
    if (controller != null && controller.stepTickHz < 1) fail("has a controller with no step rate");
  }
}
