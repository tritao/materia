import materia.assembly.AssemblyDefinition;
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
  public static function main():Void {
    var model = fixture(1001), roundtrip = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    check(roundtrip.occurrences.length == 1001, "complete hardware survives codec round trip");
    AssemblyDefinitionCodec.validate(fixture(AssemblyDefinitionCodec.MAX_PARTS));
    var rejected = false;
    try AssemblyDefinitionCodec.validate(fixture(AssemblyDefinitionCodec.MAX_PARTS
      + 1)) catch (_:Exception) rejected = true;
    check(rejected, "oversize occurrence payload remains bounded");
    var baseMany = fixture(1);
    var manyDefs = [for (i in 0...AssemblyDefinitionCodec.MAX_PARTS) {
      id: "definition" + i, connectors: []
    }];
    var many:AssemblyDefinition = {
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
    var baseConnected = fixture(1);
    var connectedPorts = [for (i in 0...AssemblyDefinitionCodec.MAX_CONNECTORS) {
      name: "mount" + i, frame: AssemblyFrames.identity()
    }];
    var connected:AssemblyDefinition = {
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
