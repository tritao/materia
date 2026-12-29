import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblySubdefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;

/** Regression: physical hardware takes a complete router past 1,000 parts. */
class AssemblyLargePartsTests {
  static function check(v:Bool, s:String):Void {
    if (!v) throw s;
  }
  static function fixture(count:Int):AssemblyDefinition return {
    schemaVersion: AssemblyDefinitionCodec.VERSION,
    id: "hardware",
    lengthUnit: "mm",
    definitions: [{
      id: "bolt",
      connectors: []
    }],
    occurrences: [for (i in 0...count) {
      id: "bolt" + i, definition: "bolt", initialPose: AssemblyFrames.identity()
    }],
    joints: []
  };
  static function include(id:String, assembly:String):AssemblyComponentOccurrence return {
    id: id,
    definition: assembly,
    assembly: assembly,
    initialPose: AssemblyFrames.identity()
  };
  static function nested(occurrences:Array<AssemblyComponentOccurrence>,
      assemblies:Array<AssemblySubdefinition>):AssemblyDefinition return {
        schemaVersion: AssemblyDefinitionCodec.VERSION,
        id: "nested",
        lengthUnit: "mm",
        definitions: [],
        occurrences: occurrences,
        joints: [],
        assemblies: assemblies
      };
  /** Each level includes the next twice; the last holds `leaves`. */
  static function fanOut(levels:Int, leaves:Array<AssemblyComponentOccurrence>):AssemblyDefinition {
    final assemblies:Array<AssemblySubdefinition> = [for (i in 0...levels) {
      id: "level" + i,
      definitions: [],
      occurrences: [include("a", "level" + (i + 1)), include("b", "level" + (i + 1))],
      joints: []
    }];
    assemblies.push({
      id: "level" + levels,
      definitions: [{id: "bolt", connectors: []}],
      occurrences: leaves,
      joints: []
    });
    return nested([include("top", "level0")], assemblies);
  }
  static function expansionBudget():Void {
    final leaf = fixture(1);
    for (leaves in [leaf.occurrences, []]) {
      var message = "";
      try AssemblyDefinitionCodec.validate(fanOut(20,
        leaves)) catch (error:Exception) message = error.message;
      check(message.contains("Assembly expansion exceeds"), 'branching references stop early, got "$message"');
    }
    // 4,096 components behind one wrapper each: twice the part limit in visits, and still valid.
    final full = nested([for (i in 0...AssemblyDefinitionCodec.MAX_PARTS) include("use" + i, "wrapper")],
      [{id: "wrapper", definitions: leaf.definitions, occurrences: leaf.occurrences, joints: []}]);
    AssemblyDefinitionCodec.validate(full);
  }
  public static function main():Void {
    expansionBudget();
    final model = fixture(1001);
    final roundtrip = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    check(roundtrip.occurrences.length == 1001, "complete hardware survives codec round trip");
    AssemblyDefinitionCodec.validate(fixture(AssemblyDefinitionCodec.MAX_PARTS));
    var rejected = false;
    try AssemblyDefinitionCodec.validate(fixture(AssemblyDefinitionCodec.MAX_PARTS
      + 1)) catch (_:Exception) rejected = true;
    check(rejected, "oversize occurrence payload remains bounded");
    final baseMany = fixture(1);
    final manyDefs = [for (i in 0...AssemblyDefinitionCodec.MAX_PARTS) {
      id: "definition" + i, connectors: []
    }];
    final many:AssemblyDefinition = {
      schemaVersion: baseMany.schemaVersion,
      id: baseMany.id,
      lengthUnit: baseMany.lengthUnit,
      definitions: manyDefs,
      occurrences: [{
        id: baseMany.occurrences[0].id,
        definition: "definition0",
        initialPose: baseMany.occurrences[0].initialPose
      }],
      joints: baseMany.joints
    };
    AssemblyDefinitionCodec.validate(many);
    manyDefs.push({id: "overflow", connectors: []});
    rejected = false;
    try AssemblyDefinitionCodec.validate(many) catch (_:Exception) rejected = true;
    check(rejected, "oversize definition payload remains bounded");
    final baseConnected = fixture(1);
    final connectedPorts = [for (i in 0...AssemblyDefinitionCodec.MAX_CONNECTORS) {
      name: "mount" + i, frame: AssemblyFrames.identity()
    }];
    final connected:AssemblyDefinition = {
      schemaVersion: baseConnected.schemaVersion,
      id: baseConnected.id,
      lengthUnit: baseConnected.lengthUnit,
      definitions: [{id: baseConnected.definitions[0].id, connectors: connectedPorts}],
      occurrences: baseConnected.occurrences,
      joints: baseConnected.joints
    };
    AssemblyDefinitionCodec.validate(connected);
    connectedPorts.push({name: "overflow", frame: AssemblyFrames.identity()});
    rejected = false;
    try AssemblyDefinitionCodec.validate(connected) catch (_:Exception) rejected = true;
    check(rejected, "connector payload remains bounded after admitting real long hosts");
    println("AssemblyLargePartsTests: physical hardware round trip and decode bounds pass");
  }
}
