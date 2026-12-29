package materia.machine.testing;

import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.PosedParts.PartBox;
import materia.machine.assembly.Transmission;
import materia.machine.component.ComponentDetail;
import materia.machine.gantry.Gantry;
import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition;

/** OCCT checks across moving bodies; fixed-body contacts and declared drive meshes are interfaces. */
class GantryClearanceChecks {
  final posedCache = PosedParts();
  final members = Map<String, materia.machine.component.MachineComponent>();
  final localBoxes = Map<String, PartBox>();
  final body = Map<String, String>();
  final interfaces = Map<String, Bool>();
  final sensors = Map<String, Bool>();
  final rackMeshes:Array<{pinion:String, rack:String}> = [];
  final shaftSeatings:Array<{parent:String, child:String}> = [];
  final chains:Array<{id:String, axis:String, chain:materia.machine.motion.CableChain, offset:Float}> = [];
  final chainById = Map<String, {id:String, axis:String, chain:materia.machine.motion.CableChain, offset:Float}>();
  final chainPositions:Map<String, Float> = [];
  final chainRouted:Map<String, Float> = [];
  final clearPairs:Map<String, Bool> = [];
  final clearMeshPhases:Map<String, Bool> = [];
  final shaftJoints:Map<String, String> = [];
  final pinions:Map<String, materia.machine.component.MachineComponent> = [];

  public function new(gantry:Gantry, definition:AssemblyDefinition, ?seatedInterfaces:Array<{a:String, b:String}>) {
    if (seatedInterfaces != null) {
      for (pair in seatedInterfaces) allow(pair.a, pair.b);
    }
    for (group in AssemblyBodies.of(definition)) {
      for (member in group.occurrences) body.set(member, group.id);
    }
    for (binding in gantry.cableChainBindings) {
      final entry = {id: binding.member, axis: binding.axis, chain: binding.chain, offset: binding.positionOffset};
      chains.push(entry);
      chainById.set(binding.member, entry);
      chainPositions.set(binding.member, 0.0);
      chainRouted.set(binding.member, binding.chain.n("travel") / 2);
      body.set(binding.member, binding.member);
    }
    // A shaft is seated inside the motor or journal on its moving mate.
    for (joint in definition.joints) {
      if (joint.type
        == materia.assembly.AssemblyDefinition.AssemblyJointType.Continuous) {
        shaftJoints.set(joint.child, joint.id);
        allow(joint.parent, joint.child);
        shaftSeatings.push({parent: joint.parent, child: joint.child});
      }
    }
    final description = gantry.describe().machine;
    if (definition.switches != null) {
      for (contact in definition.switches) sensors.set(contact.part, true);
    }
    final transmissions = description.transmissions;
    if (transmissions != null) {
      for (relation in transmissions) {
        switch relation.source {
          case LeadScrew(screw, nut):
            allow(screw, nut);
          case TimingBelt(belt, pulley) | BeltIdler(belt, pulley):
            allow(belt, pulley);
          case RackAndPinion(pinion, rack):
            if (rack != null) {
              allow(pinion, rack);
              rackMeshes.push({pinion: pinion, rack: rack});
              pinions.set(pinion, gantry.component(pinion));
            }
          case _:
            throw "Unexpected drive in the translational gantry";
        }
      }
    }
    final paths = description.beltPaths;
    if (paths != null) {
      for (path in paths) {
        final clamp = path.clamp;
        if (clamp != null) allow(path.belt, clamp.instanceId);
      }
    }
    try {
      for (member in gantry.components()) {
        if (!body.exists(member.id)) throw 'Gantry body ownership is missing for ${member.id}';
        members.set(member.id, member.component);
        localBoxes.set(member.id, PosedParts.boxOf(posedCache.local(member.component, ComponentDetail.Preview)));
      }
    } catch (error:Exception) {
      close();
      throw error;
    }
  }

  function allow(a:String, b:String):Void {
    interfaces.set(a + "|" + b, true);
    interfaces.set(b + "|" + a, true);
  }

  public function close():Void {
    posedCache.close();
  }

  static function boxesOverlap(a:PartBox,
      b:PartBox):Bool return Math.min(a.maxX, b.maxX) - Math.max(a.minX, b.minX) > 1e-7 && Math.min(a.maxY,
    b.maxY) - Math.max(a.minY,
    b.minY) > 1e-7 && Math.min(a.maxZ,
    b.maxZ) - Math.max(a.minZ,
    b.minZ) > 1e-7;

  /** Members are moved to their poses only for pairs whose boxes, the local boxes carried to the poses, overlap. */
  public function check(state:AssemblyState):Void {
    final placed = Map<String, Part>();
    final boxes = Map<String, PartBox>();
    final ids:Array<String> = [];
    function dispose():Void {
      for (part in placed) {
        if (!part.shape.isClosed()) part.close();
      }
    }
    function at(id:String):Part {
      final world = placed.get(id);
      if (world != null) return world;
      final chain = chainById.get(id);
      var moved:Part;
      if (chain != null) {
        final active = chain;
        final routed = chainRouted.get(id) ?? active.chain.n("travel") / 2;
        moved = materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(active.chain.recordAt(b,
          routed, ComponentDetail.Preview), state.worldPose(id)));
      } else {
        final component = members.get(id);
        if (component == null) throw "Gantry clearance member is missing";
        moved = posedCache.posed(component, state.worldPose(id), ComponentDetail.Preview);
      }
      placed.set(id, moved);
      return moved;
    }
    function signature(a:String, b:String):String {
      final relative =
        materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(state.worldPose(a)),
        state.worldPose(b));
      var rotation = [relative.qx, relative.qy, relative.qz, relative.qw];
      var largest = 0;
      for (i in 1...4) {
        if (Math.abs(rotation[i]) > Math.abs(rotation[largest])) largest = i;
      }
      if (rotation[largest] < 0) rotation = [for (value in rotation) -value];
      final values = [relative.x, relative.y, relative.z].concat(rotation);
      return a + "|" + b + "|" + [for (value in values) '${Math.ffloor(value
        * 1e12 + 0.5)}'].join(",") + "|"
        + '${chainPositions.get(a)}' + "|" + '${chainPositions.get(b)}';
    }
    function overlap(a:String, b:String):Float {
      final first = at(a);
      final second = at(b);
      final common = first.intersect(second);
      defer common.close();
      final volume = common.volume();
      return volume;
    }
    {
      defer dispose();
      for (binding in chains) {
        final position = state.joint(binding.axis);
        if (chainPositions.get(binding.id) != position) {
          final routed = binding.chain.geometryAt(position + binding.offset);
          localBoxes.set(binding.id, PosedParts.boxOf(routed));
          routed.close();
          chainPositions.set(binding.id, position);
          chainRouted.set(binding.id, position + binding.offset);
        }
      }
      for (id in members.keys()) {
        final local = localBoxes.get(id);
        if (local == null) throw "Missing gantry geometry";
        boxes.set(id, PosedParts.carried(local, state.worldPose(id)));
        ids.push(id);
      }
      final clashes:Array<String> = [];
      for (i in 0...ids.length) {
        for (j in i + 1...ids.length) {
          final a = ids[i];
          final b = ids[j];
          // Separate sensor bodies cannot occupy the same space even when
          // both mounts belong to one fixed structural body.
          final sensorPair = sensors.exists(a) && sensors.exists(b);
          if ((!sensorPair && body.get(a) == body.get(b)) || interfaces.exists(a + "|" + b)) continue;
          final boxA = boxes.get(a);
          final boxB = boxes.get(b);
          if (boxA == null || boxB == null) throw "Missing gantry bounds";
          if (!boxesOverlap(boxA, boxB)) continue;
          final key = signature(a, b);
          if (clearPairs.exists(key)) continue;
          final volume = overlap(a, b);
          if (volume <= 1e-3) clearPairs.set(key, true);
          if (volume > 1e-3) clashes.push('$a / $b: $volume mm³');
        }
      }
      if (clashes.length > 0) {
        throw "Gantry interference at " + [state.joint("x"),
          state.joint("y"), state.joint("z")].join(", ") + ":\n" + clashes.join("\n");
      }
      for (pair in shaftSeatings) {
        final parentBox = boxes.get(pair.parent);
        final childBox = boxes.get(pair.child);
        if (parentBox == null || childBox == null) throw "Missing shaft seating bounds";
        if (!boxesOverlap(parentBox, childBox)) continue;
        final key = signature(pair.parent, pair.child);
        if (clearPairs.exists(key)) continue;
        final volume = overlap(pair.parent, pair.child);
        if (volume <= 1e-3) clearPairs.set(key, true);
        if (volume > 1e-3) throw 'Shaft does not fit ${pair.child}: $volume mm³';
      }
      // These teeth must actually mesh, unlike the belt's nominal band envelope.
      for (pair in rackMeshes) {
        // A rack repeats every pitch and a pinion every tooth. Reuse only
        // congruent relative poses; the separate tooth sweep covers the period.
        final part = pinions.get(pair.pinion);
        if (part == null) throw "Missing rack pinion";
        final wheel = materia.machine.motion.transmission.RackGeometry.pinion(part);
        final relative =
          materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(state.worldPose(pair.rack)),
          state.worldPose(pair.pinion));
        final joint = shaftJoints.get(pair.pinion);
        if (joint == null) throw "Rack pinion has no shaft joint";
        function periodic(value:Float, period:Float):Float {
          final phase = value - period * Math.ffloor(value / period);
          return phase < 1e-9 || period - phase < 1e-9 ? 0 : phase;
        }
        final key = pair.pinion + "|" + [for (value in [
          relative.x,
          relative.y,
          periodic(relative.z, Math.PI * wheel.moduleSize),
          periodic(state.joint(joint), 2 * Math.PI / wheel.teeth)
        ]) '${Math.ffloor(value * 1e9 + 0.5)}'].join(",");
        if (clearMeshPhases.exists(key)) continue;
        final volume = overlap(pair.pinion, pair.rack);
        if (volume <= 0.05) clearMeshPhases.set(key, true);
        if (volume > 0.05) throw 'Rack/pinion tooth interference ${pair.pinion}: $volume mm³';
      }
    }
  }
}
