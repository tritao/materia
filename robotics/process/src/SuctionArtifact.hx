package materia.process;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.process.SceneArtifactSuction.SuctionModels;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactExtension;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import std.wire.MessagePack;

/** A suction head's seal assumptions and the CAD cups that touch parts. */
@:wire typedef SceneArtifactSuctionTool = {
  @:id(1) var model:SceneArtifactSuction;
  @:id(2) var contacts:Array<SceneArtifactPlace>;
}

/**
 * Suction tools as a robot tool extension. `validate` checks them against the artifact that carries them; the artifact
 * codec itself does not.
 */
class SuctionArtifact {
  public static inline final ID:String = "materia.process.suction";

  public static function toolExtension(model:SceneArtifactSuction,
      contacts:Array<SceneArtifactPlace>):SceneArtifactExtension {
    final record:SceneArtifactSuctionTool = {model: model, contacts: contacts};
    return {id: ID, payload: MessagePack.encode(record)};
  }

  public static function suction(tool:SceneArtifactRobotTool):Null<SceneArtifactSuctionTool> {
    final payload = SceneArtifactExtensions.find(tool.extensions, ID);
    if (payload == null) return null;
    return switch MessagePack.decode<SceneArtifactSuctionTool>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene suction payload is corrupt";
    };
  }

  public static function validator():SceneArtifactExtensionValidator return validate;

  /** Check every suction tool of an artifact whose header the project core has already validated. */
  public static function validate(data:SceneArtifactData):Void {
    final tools = data.robotTools;
    if (tools == null) return;
    function fail(detail:String):Void throw 'Scene artifact robot tool $detail';
    for (tool in tools) {
      final suction = suction(tool);
      if (tool.kind != "suction") {
        if (suction != null) fail("has suction assumptions on another tool kind");
        continue;
      }
      if (tool.torch != null || tool.gripper != null) fail("is a suction tool with another tool description");
      final definition = data.assemblyDefinition;
      if (suction == null || definition == null) {
        fail("needs its suction model and cup contacts");
        return;
      }
      SuctionModels.validate(suction.model);
      final flat = AssemblyDefinitionFlattener.flattenView(definition);
      final memberIds = Map<String, Bool>();
      for (member in tool.members) memberIds.set(member, true);
      final cups = suction.contacts;
      if (cups == null || cups.length == 0) {
        fail("needs its actual suction cup contacts");
      }
      else {
        final cupIds = Map<String, Bool>();
        for (cup in cups) {
          if (cup == null || !memberIds.exists(cup.occurrence)) {
            fail("has a cup outside its mounted tool");
          }
          else {
            final key = cup.occurrence + "/" + cup.connector;
            if (cupIds.exists(key)) fail("repeats a suction cup contact");
            cupIds.set(key, true);
            final cupOccurrence = [for (item in flat.occurrences) if (item.id == cup.occurrence) item];
            var connected = false;
            for (component in flat.definitions) {
              if (component.id
                == cupOccurrence[0].definition) {
                for (connector in component.connectors) {
                  if (connector.name
                    == cup.connector) {
                    connected = true;
                  }
                }
              }
            }
            if (!connected) fail("has a cup without its CAD contact connector");
          }
        }
      }
    }
  }
}
