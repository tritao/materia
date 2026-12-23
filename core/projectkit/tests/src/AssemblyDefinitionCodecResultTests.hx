import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionError;
import materia.assembly.AssemblyDefinitionError.AssemblyDefinitionErrors;
import materia.assembly.AssemblyFrames;
import std.wire.JsonWire;

/** Exercises typed `Result<..., AssemblyDefinitionError>` seams on `AssemblyDefinitionCodec`. */
class AssemblyDefinitionCodecResultTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function sampleDefinition():AssemblyDefinition {
    return {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "result-test",
      lengthUnit: "mm",
      definitions: [
        {
          id: "base",
          connectors: [{name: "mount", frame: AssemblyFrames.identity()}]
        },
        {
          id: "arm",
          connectors: [{name: "pivot", frame: AssemblyFrames.identity()}]
        }
      ],
      occurrences: [
        {id: "base-1", definition: "base", initialPose: AssemblyFrames.identity()},
        {id: "arm-1", definition: "arm", initialPose: AssemblyFrames.identity()}
      ],
      joints: [{
        id: "shoulder",
        type: AssemblyJointType.Revolute,
        role: AssemblyJointRole.Tree,
        parent: "base-1",
        parentConnector: "mount",
        child: "arm-1",
        childConnector: "pivot",
        axis: new AssemblyVector(0, 0, 1),
        defaultValue: 0,
        limits: {
          lower: -1,
          upper: 1,
          velocity: null,
          effort: null
        }
      }]
    };
  }

  public static function run():Void {
    var def = sampleDefinition();
    var validJson = AssemblyDefinitionCodec.encode(def);

    // Ok: tryValidate and tryDecode
    switch AssemblyDefinitionCodec.tryValidate(def) {
      case Ok(validated):
        check(validated.id == "result-test", "tryValidate returns definition");
      case Err(error):
        throw 'unexpected tryValidate error: ${AssemblyDefinitionErrors.format(error)}';
    }
    switch AssemblyDefinitionCodec.tryDecode(validJson) {
      case Ok(decoded):
        check(decoded.id == def.id && decoded.joints.length == 1, "tryDecode round-trips valid definition");
      case Err(error):
        throw 'unexpected tryDecode error: ${AssemblyDefinitionErrors.format(error)}';
    }

    // Ok: tryValidateState, tryValidateStateForValidatedDefinition, tryDecodeState
    var state:AssemblyStateRecord = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: def.id,
      jointCoordinates: [{joint: "shoulder", value: 0.25}],
      rootPoses: []
    };
    var stateJson = AssemblyDefinitionCodec.encodeState(def, state);
    switch AssemblyDefinitionCodec.tryValidateState(def, state) {
      case Ok(validated):
        check(validated.jointCoordinates.length == 1, "tryValidateState accepts valid state");
      case Err(error):
        throw 'unexpected tryValidateState error: ${AssemblyDefinitionErrors.format(error)}';
    }
    switch AssemblyDefinitionCodec.tryValidateStateForValidatedDefinition(def, state) {
      case Ok(validated):
        check(validated.definition == def.id, "tryValidateStateForValidatedDefinition accepts valid state");
      case Err(error):
        throw 'unexpected tryValidateStateForValidatedDefinition error: ${AssemblyDefinitionErrors.format(error)}';
    }
    switch AssemblyDefinitionCodec.tryDecodeState(def, stateJson) {
      case Ok(decoded):
        check(Math.abs(decoded.jointCoordinates[0].value - 0.25) < 1e-12, "tryDecodeState round-trips valid state");
      case Err(error):
        throw 'unexpected tryDecodeState error: ${AssemblyDefinitionErrors.format(error)}';
    }

    // Err: CorruptWire
    switch AssemblyDefinitionCodec.tryDecode("{not json") {
      case Err(CorruptWire(_)):
      case other:
        throw 'expected CorruptWire from tryDecode, got $other';
    }
    switch AssemblyDefinitionCodec.tryDecodeState(def, "{not json") {
      case Err(CorruptWire(_)):
      case other:
        throw 'expected CorruptWire from tryDecodeState, got $other';
    }

    // Err: UnsupportedVersion
    var baseOldDef = sampleDefinition();
    var oldDef:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION - 1,
      id: baseOldDef.id,
      lengthUnit: baseOldDef.lengthUnit,
      definitions: baseOldDef.definitions,
      occurrences: baseOldDef.occurrences,
      joints: baseOldDef.joints
    };
    switch AssemblyDefinitionCodec.tryDecode(JsonWire.encode(oldDef)) {
      case Err(UnsupportedVersion(found, expected)):
        check(found == AssemblyDefinitionCodec.VERSION - 1 && expected == AssemblyDefinitionCodec.VERSION,
          "UnsupportedVersion reports found and expected versions");
      case other:
        throw 'expected UnsupportedVersion from tryDecode, got $other';
    }
    var oldState:AssemblyStateRecord = {
      schemaVersion: AssemblyDefinitionCodec.VERSION - 1,
      definition: def.id,
      jointCoordinates: [],
      rootPoses: []
    };
    switch AssemblyDefinitionCodec.tryDecodeState(def, JsonWire.encode(oldState)) {
      case Err(UnsupportedVersion(found, expected)):
        check(found == AssemblyDefinitionCodec.VERSION - 1 && expected == AssemblyDefinitionCodec.VERSION,
          "UnsupportedVersion on state reports found and expected versions");
      case other:
        throw 'expected UnsupportedVersion from tryDecodeState, got $other';
    }

    // Err: ValidationFailed
    var baseBadDef = sampleDefinition();
    var baseJoint = baseBadDef.joints[0];
    var badDef:AssemblyDefinition = {
      schemaVersion: baseBadDef.schemaVersion,
      id: baseBadDef.id,
      lengthUnit: baseBadDef.lengthUnit,
      definitions: baseBadDef.definitions,
      occurrences: baseBadDef.occurrences,
      joints: [{
        id: baseJoint.id,
        type: baseJoint.type,
        role: baseJoint.role,
        parent: baseJoint.parent,
        parentConnector: baseJoint.parentConnector,
        child: baseJoint.child,
        childConnector: baseJoint.childConnector,
        axis: baseJoint.axis,
        defaultValue: baseJoint.defaultValue,
        limits: {
          lower: 2,
          upper: -2,
          velocity: null,
          effort: null
        }
      }]
    };
    switch AssemblyDefinitionCodec.tryValidate(badDef) {
      case Err(ValidationFailed(message)):
        check(message.length > 0, "ValidationFailed carries message");
      case other:
        throw 'expected ValidationFailed from tryValidate, got $other';
    }
    var badState:AssemblyStateRecord = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: def.id,
      jointCoordinates: [{joint: "shoulder", value: 99}],
      rootPoses: []
    };
    switch AssemblyDefinitionCodec.tryValidateState(def, badState) {
      case Err(ValidationFailed(message)):
        check(message.length > 0, "state ValidationFailed carries message");
      case other:
        throw 'expected ValidationFailed from tryValidateState, got $other';
    }
    switch AssemblyDefinitionCodec.tryValidateStateForValidatedDefinition(def, badState) {
      case Err(ValidationFailed(message)):
        check(message.length > 0, "validated-def state ValidationFailed carries message");
      case other:
        throw 'expected ValidationFailed from tryValidateStateForValidatedDefinition, got $other';
    }

    // Format helper sanity
    check(AssemblyDefinitionErrors.format(UnsupportedVersion(1, 13)).indexOf("v1") >= 0,
      "format includes found version");
  }
}
