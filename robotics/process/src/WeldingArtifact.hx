package materia.process;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.process.SceneArtifactWelding.SceneArtifactTorch;
import materia.process.SceneArtifactWelding.SceneArtifactWeld;
import materia.process.SceneArtifactWelding.SceneArtifactWeldSegment;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifact.SceneArtifactTorchPose;
import materia.project.SceneArtifactExtension;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import std.wire.MessagePack;

/**
 * Welding as scene artifact extensions: the welder on its `torch` robot tool and the seam on each `weld` step.
 * `validate` checks them against the artifact that carries them; the artifact codec itself does not.
 */
class WeldingArtifact {
  public static inline final ID:String = "materia.process.welding";
  public static inline final TORCH:String = "materia.process.torch";

  public static function weldExtension(weld:SceneArtifactWeld):SceneArtifactExtension
    return {id: ID, payload: MessagePack.encode(weld)};

  public static function torchExtension(welder:SceneArtifactTorch):SceneArtifactExtension
    return {id: TORCH, payload: MessagePack.encode(welder)};

  public static function weld(step:SceneArtifactMissionStep):Null<SceneArtifactWeld> {
    final payload = SceneArtifactExtensions.find(step.extensions, ID);
    if (payload == null) return null;
    return switch MessagePack.decode<SceneArtifactWeld>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene weld payload is corrupt";
    };
  }

  public static function torch(tool:SceneArtifactRobotTool):Null<SceneArtifactTorch> {
    final payload = SceneArtifactExtensions.find(tool.extensions, TORCH);
    if (payload == null) return null;
    return switch MessagePack.decode<SceneArtifactTorch>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene torch payload is corrupt";
    };
  }

  public static function validator():SceneArtifactExtensionValidator return validate;

  /** Check every welding record of an artifact whose header the project core has already validated. */
  public static function validate(data:SceneArtifactData):Void {
    final tools = data.robotTools;
    if (tools != null) validateTools(tools, data);
    final missions = data.missions;
    if (missions != null) {
      for (mission in missions) validateMission(mission, data);
    }
  }

  static function validateTools(tools:Array<SceneArtifactRobotTool>, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact robot tool $detail';
    for (tool in tools) {
      if (tool.kind != "torch" && SceneArtifactExtensions.find(tool.extensions, TORCH) != null)
        fail("has a torch description on another tool kind");
    }
    final torchTools = [for (tool in tools) if (tool.kind == "torch") tool];
    if (torchTools.length == 0) return;
    final definition = data.assemblyDefinition;
    if (definition == null) {
      fail("needs the robot's assembly definition");
      return;
    }
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    // A welder's setpoints share one namespace with every tool's own channel.
    final channels = Map<String, Bool>();
    for (tool in tools) channels.set(tool.channel, true);
    final torches = Map<String, Bool>();
    for (tool in torchTools) {
      // A torch is worked on three channels and reports on one sensor; the weld circuit closes through its work.
      if (tool.gripper != null) fail("is a torch with a jaw description");
      final welder = torch(tool);
      if (welder == null) {
        fail("is a torch with no welder description");
        return;
      }
      if (tool.sensor == null) fail("is a torch with no weld sensor");
      if (torches.exists(tool.controller ?? "")) fail("is a second torch: the robot welds with one");
      torches.set(tool.controller ?? "", true);
      for (name in [welder.wireSpeedChannel, welder.voltageChannel]) {
        if (name == null
          || name == "" || channels.exists(name)) {
          fail("needs wire speed and voltage channels of its own");
        }
        channels.set(name, true);
      }
      if (welder.groundedWork == null || welder.groundedWork.length
        == 0) {
        fail("is a torch with no grounded work: the arc has nothing to return through");
      }
      final grounded = Map<String, Bool>();
      for (id in welder.groundedWork) {
        if (grounded.exists(id) || [for (item in flat.occurrences) if (item.id == id) item].length
          != 1) {
          fail('names grounded work "$id", which is not a distinct occurrence of the assembly');
        }
        grounded.set(id, true);
      }
      if (!(Math.isFinite(welder.maxCurrentA)
        && welder.maxCurrentA > 0 && welder.maxCurrentA <= 2000)) {
        fail("needs a supply rating between 0 and 2000 A");
      }
      if (!(Math.isFinite(welder.efficiency)
        && welder.efficiency > 0 && welder.efficiency <= 1)) {
        fail("needs a supply efficiency in (0, 1]");
      }
      if (!(Math.isFinite(welder.wireDiameterMm)
        && welder.wireDiameterMm >= 0.5 && welder.wireDiameterMm <= 4.0)) {
        fail("needs a wire between 0.5 and 4 mm");
      }
      if (!(Math.isFinite(welder.stickoutMm)
        && welder.stickoutMm > 0 && welder.stickoutMm <= 50)) {
        fail("needs a stickout between 0 and 50 mm");
      }
      if (!(Math.isFinite(welder.maxWireSpeedMPerMin) && welder.maxWireSpeedMPerMin >= 1
        && welder.maxWireSpeedMPerMin <= 60)) {
        fail("needs a top wire speed between 1 and 60 m/min");
      }
      if (!(Math.isFinite(welder.depositionEfficiency) && welder.depositionEfficiency > 0.3
        && welder.depositionEfficiency <= 1)) {
        fail("needs a deposition efficiency between 0.3 and 1");
      }
    }
  }

  static function validateMission(mission:SceneArtifactMission, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact mission $detail';
    final definition = data.assemblyDefinition;
    final flat = definition == null ? null : AssemblyDefinitionFlattener.flattenView(definition);
    final torches = data.robotTools == null ? []
      : [for (tool in data.robotTools) if (tool.controller == mission.controllerId && tool.kind == "torch") tool];
    final feeder = torches.length == 1 ? torch(torches[0]) : null;
    var welds = false;
    for (index in 0...mission.steps.length) {
      final step = mission.steps[index];
      if (step.kind == "stow") welds = true;
      if (step.kind != "weld") {
        if (SceneArtifactExtensions.find(step.extensions, ID) != null)
          fail('step $index has weld data on another step kind');
        continue;
      }
      welds = true;
      final seam = weld(step);
      validateSeam(seam, index, flat, fail);
      if (seam == null) continue;
      final id = seam.trackingSensor;
      if (id != null) {
        final matching = data.robotSensors == null ? [] : [for (sensor in data.robotSensors)
          if (sensor.id == id && sensor.kind == "laser") sensor];
        if (id == "" || matching.length != 1) fail('step $index names no laser tracking sensor "$id"');
      }
      if (feeder != null) {
        for (pass in seam.passes) {
          if (pass.process.wireSpeed > feeder.maxWireSpeedMPerMin)
            fail('step $index pass "${pass.name}" needs ${pass.process.wireSpeed} m/min of wire, past the feeder\'s top speed of ${feeder.maxWireSpeedMPerMin} m/min');
        }
      }
    }
    if (welds && torches.length != 1) fail('welds, but the robot has ${torches.length} torches, not one');
  }

  static function validateSeam(weld:Null<SceneArtifactWeld>,
      index:Int,
      flat:Null<AssemblyDefinition>,
      fail:(String) -> Void):Void {
    if (weld == null) {
      fail('step $index welds nothing');
      return;
    }
    if (flat == null || weld.metal == null || [for (item in flat.occurrences) if (item.id == weld.metal) item].length
      != 1) {
      fail('step $index puts its weld metal on "${weld.metal}", which is not an occurrence of the assembly');
    }
    if (weld.frame != null
      && weld.frame != "" && (flat == null || [for (item in flat.occurrences) if (item.id == weld.frame) item].length
      != 1)) {
      fail('step $index places its path by "${weld.frame}", which is not an occurrence of the assembly');
    }
    if (weld.path == null || weld.path.length == 0) {
      fail('step $index welds no path');
      return;
    }
    if (weld.path.length > 64) fail('step $index welds a path of more than 64 segments');
    function pose(value:Null<SceneArtifactTorchPose>, label:String):Void {
      if (value == null || value.position == null
        || value.position.length != 3 || value.rotation == null || value.rotation.length != 4) {
        fail('step $index has no $label pose');
        return;
      }
      for (number in value.position.concat(value.rotation)) {
        if (!Math.isFinite(number))
          fail('step $index has a $label pose that is not finite');
      }
      final norm = Math.sqrt(value.rotation[0] * value.rotation[0] + value.rotation[1]
        * value.rotation[1] + value.rotation[2] * value.rotation[2] + value.rotation[3] * value.rotation[3]);
      if (Math.abs(norm - 1) > 1e-3) fail('step $index has a $label rotation that is not a unit quaternion');
    }
    var previous:Null<SceneArtifactWeldSegment> = null;
    for (number in 0...weld.path.length) {
      final segment = weld.path[number];
      if (segment == null) {
        fail('step $index has an empty segment');
        return;
      }
      final label = weld.path.length == 1 ? "" : ' segment $number';
      if (segment.kind != "line") fail('step $index$label is a "${segment.kind}", and only lines are welded');
      if (segment.seam == null || segment.seam == "") fail('step $index$label needs a seam name');
      if (segment.faces == null || segment.faces.length != 2) {
        fail('step $index$label needs two CAD seam faces');
        return;
      }
      for (face in segment.faces) {
        if (face == null || face.face == null || face.face == "") {
          fail('step $index$label needs a named CAD face');
          return;
        }
        final member = face.member;
        if (flat == null || [for (item in flat.occurrences) if (item.id == member) item].length
          != 1) {
          fail('step $index$label welds a seam of "$member", which is not an occurrence of the assembly');
        }
      }
      if (segment.joint
        != "fillet") {
        fail('step $index$label welds a "${segment.joint}" joint, and only fillets are deposited');
      }
      pose(segment.start, "start");
      pose(segment.stop, "stop");
      var length = 0.0;
      for (axis in 0...3) {
        length += (segment.stop.position[axis]
          - segment.start.position[axis]) * (segment.stop.position[axis] - segment.start.position[axis]);
      }
      if (!(length > 1e-8)) fail('step $index$label has a seam with no length');
      if (previous != null) {
        var gap = 0.0;
        for (axis in 0...3) {
          gap += (segment.start.position[axis]
            - previous.stop.position[axis]) * (segment.start.position[axis] - previous.stop.position[axis]);
        }
        if (!(gap < 1e-10)) fail('step $index$label does not start where the segment before it ends');
      }
      previous = segment;
      if (segment.normals == null
        || segment.normals.length != 2) {
        fail('step $index$label needs the two faces\' normals');
      }
      else {
        for (normal in segment.normals) {
          if (normal == null || normal.length != 3) {
            fail('step $index$label has a face normal that is not a vector');
            continue;
          }
          var norm = 0.0;
          for (component in normal) {
            if (!Math.isFinite(component))
              fail('step $index$label has a face normal that is not finite');
            norm += component * component;
          }
          if (Math.abs(Math.sqrt(norm) - 1) > 1e-3)
            fail('step $index$label has a face normal that is not a unit vector');
        }
      }
      final a = segment.normals[0];
      final b = segment.normals[1];
      final cosine = a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
      if (Math.abs(cosine)
        > 1 - 1e-6) {
        fail('step $index$label has faces that are parallel, which make no corner to fill');
      }
      // The wire (+Z of the tip pose) points into the corner from its open side: against the sum of the outward normals.
      for (end in [segment.start, segment.stop]) {
        final q = end.rotation;
        final wire = [
          2 * (q[0] * q[2] + q[3] * q[1]),
          2 * (q[1] * q[2] - q[3] * q[0]),
          1 - 2 * (q[0] * q[0] + q[1] * q[1])
        ];
        if (!(wire[0] * (a[0] + b[0]) + wire[1] * (a[1] + b[1]) + wire[2] * (a[2] + b[2])
          < 0)) {
          fail('step $index$label has a wire that points out of the corner, not into it');
        }
      }
    }
    if (!(Math.isFinite(weld.legSize)
      && weld.legSize > 0 && weld.legSize <= 0.05)) {
      fail('step $index needs a leg size between 0 and 50 mm');
    }
    if (weld.passes == null || weld.passes.length == 0 || weld.passes.length > 16) {
      fail('step $index needs between 1 and 16 weld passes');
      return;
    }
    for (pass in weld.passes) {
      if (pass == null) {
        fail('step $index has an empty pass');
        return;
      }
      if (pass.name == null || pass.name == "") fail('step $index has an unnamed pass');
      if (pass.offset == null || pass.offset.length != 2) {
        fail('step $index needs two face offsets');
        return;
      }
      for (offset in pass.offset) {
        if (!(Math.isFinite(offset)
          && offset >= 0 && offset <= 0.05)) {
          fail('step $index needs face offsets between 0 and 50 mm');
        }
      }
      if (!(Math.isFinite(pass.interpassDwell) && pass.interpassDwell >= 0
        && pass.interpassDwell <= 10)) {
        fail('step $index needs interpass dwell between 0 and 10 s');
      }
      final weave = pass.weave;
      if (weave != null) {
        if (weave.pattern != "sine"
          && weave.pattern != "triangle" && weave.pattern != "zigzag") {
          fail('step $index has an unknown weave pattern');
        }
        if (!(Math.isFinite(weave.amplitude) && weave.amplitude > 0
          && weave.amplitude <= 0.025)) {
          fail('step $index needs weave amplitude between 0 and 25 mm');
        }
        if (!(Math.isFinite(weave.cyclesPerMetre) && weave.cyclesPerMetre > 0
          && weave.cyclesPerMetre <= 1000)) {
          fail('step $index needs weave frequency between 0 and 1000 cycles/m');
        }
        if (!(Math.isFinite(weave.edgeDwell)
          && weave.edgeDwell >= 0 && weave.edgeDwell <= 10)) {
          fail('step $index needs edge dwell between 0 and 10 s');
        }
      }
      final process = pass.process;
      if (process == null) {
        fail('step $index has no process');
        return;
      }
      if (!(Math.isFinite(process.wireSpeed) && process.wireSpeed >= 1
        && process.wireSpeed <= 30)) {
        fail('step $index needs a wire speed between 1 and 30 m/min');
      }
      if (!(Math.isFinite(process.voltage)
        && process.voltage > 0 && process.voltage <= 60)) {
        fail('step $index needs a voltage between 0 and 60 V');
      }
      if (!(Math.isFinite(process.travelSpeed) && process.travelSpeed > 0
        && process.travelSpeed <= 0.05)) {
        fail('step $index needs a travel speed between 0 and 50 mm/s');
      }
      if (!(Math.isFinite(process.approach) && process.approach > 0
        && process.approach <= 0.5)) {
        fail('step $index needs an approach distance between 0 and 500 mm');
      }
      for (seconds in [process.startDwell, process.craterDwell]) {
        if (!(Math.isFinite(seconds)
          && seconds >= 0 && seconds <= 10)) {
          fail('step $index needs dwell times between 0 and 10 s');
        }
      }
      if (!(Math.isFinite(process.burnback) && process.burnback >= 0.05 && process.burnback
        <= 10)) {
        fail('step $index needs a burnback between 0.05 and 10 s: with none the wire sticks in the pool');
      }
      if (weave != null && !(2 * process.travelSpeed * weave.edgeDwell * weave.cyclesPerMetre
        < 1)) {
        fail('step $index has edge dwells that consume the entire weave period');
      }
    }
  }
}
