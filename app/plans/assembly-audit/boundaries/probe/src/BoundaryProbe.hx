import archkit.Plan;
import framingkit.ConnectionPattern.Rivet;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.ResolvedFraming;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import std.fs.Files;
import std.test.Expect;

/** Physical steel of one house, read from FramingKit and offered to ProjectKit. `run.sh` supplies the house. */
class House {
  public final members:Array<String> = [];
  public final pairs:Array<{first:String, second:String}> = [];
  public var pins = 0;
  public var crossHost = 0;
  public var unresolved = 0;
  final known:Map<String, Bool> = [];
  final joined:Map<String, Bool> = [];

  public function new() {
    final source = switch Files.readText("probe/tests/house.txt") {
      case Ok(text): text;
      case Err(_): switch Files.readText("aec/framingkit/examples/housing-t2-m3.hxon") {
          case Ok(text): text;
          case Err(error): throw new Exception("Missing house fixture: " + error);
        }
    };
    final frame = new ResolvedFraming(Plan.load(source).unwrap().building);
    for (run in frame.walls) add(run.wall.id, run.schedule);
    for (floor in frame.floors) add(floor.panel.id, floor.schedule);
    for (unit in frame.cassettes) add(unit.id, unit.schedule);
    for (run in frame.walls) {
      for (pin in run.rivets) join(run.wall.id, pin);
    }
    for (floor in frame.floors) {
      for (pin in floor.rivets) join(floor.panel.id, pin);
    }
    for (unit in frame.cassettes) {
      for (pin in unit.rivets) join(unit.id, pin);
    }
  }

  function add(host:String, schedule:Array<MemberSchedule>):Void for (entry in schedule) {
    final id = host + "/" + entry.member.component.id;
    if (known.exists(id)) throw new Exception("Duplicate member " + id);
    known.set(id, true);
    members.push(id);
  }

  function join(host:String, pin:Rivet):Void {
    pins++;
    if (pin.secondHost != "") crossHost++;
    final a = host + "/" + pin.first, b = (pin.secondHost == "" ? host : pin.secondHost) + "/" + pin.second;
    // Some cassette and blocking pins name their endpoints by rule, not by member.
    if (!known.exists(a) || !known.exists(b) || a == b) {
      unresolved++;
      return;
    }
    final key = a < b ? a + "|" + b : b + "|" + a;
    if (joined.exists(key)) return;
    joined.set(key, true);
    pairs.push({first: a, second: b});
  }

  /** Independent loops of the connection graph. A tree has none. */
  public function loops():Int {
    final root:Map<String, String> = [];
    function find(id:String):String {
      var at = id;
      while (true) {
        final up = root.get(at);
        if (up == null) return at;
        at = up;
      }
    }
    var closed = 0;
    for (pair in pairs) {
      final a = find(pair.first), b = find(pair.second);
      if (a == b) closed++;
      else root.set(a, b);
    }
    return closed;
  }

  public function occurrences():Array<AssemblyComponentOccurrence>
    return [for (id in members) {id: id, definition: "member", initialPose: AssemblyFrames.identity()}];
}

function definition(occurrences:Array<AssemblyComponentOccurrence>, joints:Array<KinematicJoint>):AssemblyDefinition
  return {
    schemaVersion: AssemblyDefinitionCodec.VERSION,
    id: "house",
    lengthUnit: "mm",
    definitions: [{id: "member", connectors: [{name: "origin", frame: AssemblyFrames.identity()}]}],
    occurrences: occurrences,
    joints: joints
  };

function refusal(value:AssemblyDefinition):String return switch AssemblyDefinitionCodec.tryValidate(value) {
  case Ok(_): "";
  case Err(ValidationFailed(message)): message;
  case Err(_): "other";
};

@:test function membersFitAsPlacedOccurrences():Void {
  final house = new House();
  println('PROBE members=${house.members.length} pins=${house.pins} cross_host=${house.crossHost} '
    + 'member_pairs=${house.pairs.length} loops=${house.loops()} unresolved_pins=${house.unresolved}');
  Expect.that(house.members.length > 0);
  Expect.equal(refusal(definition(house.occurrences(), [])), "");
}

@:test function rivetedConnectionsAreNotAJointTree():Void {
  final house = new House();
  Expect.that(house.loops() > 0);
  final joints:Array<KinematicJoint> = [for (i => pair in house.pairs) {
    id: "pair-" + i,
    type: AssemblyJointType.Fixed,
    role: AssemblyJointRole.Tree,
    parent: pair.first,
    parentConnector: "origin",
    child: pair.second,
    childConnector: "origin",
    axis: new AssemblyVector(0, 0, 1),
    limits: {lower: null, upper: null, velocity: null, effort: null},
    defaultValue: 0
  }];
  final reason = refusal(definition(house.occurrences(), joints));
  println("PROBE joints=" + reason);
  Expect.that(reason.contains("multiple tree parents"));
}

@:test function pinsAsOccurrencesReachTheDefinitionBound():Void {
  final house = new House();
  final all = house.occurrences();
  for (i in 0...house.pins) all.push({id: "pin-" + i, definition: "member", initialPose: AssemblyFrames.identity()});
  final reason = refusal(definition(all, []));
  println('PROBE members_and_pins=${all.length} bound=${AssemblyDefinitionCodec.MAX_PARTS} refusal=$reason');
  Expect.equal(reason != "", all.length > AssemblyDefinitionCodec.MAX_PARTS);
}

@:test function memberIdsCannotBeLocalIdsOfANestedAssembly():Void {
  final house = new House();
  final host = house.members[0].split("/")[0];
  final local = [for (id in house.members) if (id.startsWith(host + "/")) id.substr(host.length + 1)];
  final slashed = local.find(id -> id.contains("/")) ?? throw new Exception("Expected a derived member path");
  final nested:AssemblyDefinition = {
    schemaVersion: AssemblyDefinitionCodec.VERSION,
    id: "house",
    lengthUnit: "mm",
    definitions: [],
    occurrences: [{id: host, definition: "wall", assembly: "wall", initialPose: AssemblyFrames.identity()}],
    joints: [],
    assemblies: [{
      id: "wall",
      definitions: [{id: "member", connectors: []}],
      occurrences: [{id: slashed, definition: "member", initialPose: AssemblyFrames.identity()}],
      joints: []
    }]
  };
  final reason = refusal(nested);
  println('PROBE nested_local_id=$slashed refusal=$reason');
  Expect.that(reason.contains("invalid or duplicate occurrence"));
}
