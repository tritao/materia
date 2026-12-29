package materia.toolpath.foam;

import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifactExtension;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.toolpath.foam.SceneWireCutting;
import materia.toolpath.foam.SceneWireCutting.SceneWireCuttingCodec;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.printing.PrintingArtifact;
import std.wire.MessagePack;

/**
 * A hot-wire cutting job as a scene artifact extension. `validate` checks it against the artifact that carries it; the
 * artifact codec itself does not.
 */
class WireCuttingArtifact {
  public static inline final ID:String = "materia.process.wire-cutting";

  public static function wireExtension(wire:SceneWireCutting):SceneArtifactExtension
    return {id: ID, payload: MessagePack.encode(wire)};

  public static function wireCutting(extensions:Null<Array<SceneArtifactExtension>>):Null<SceneWireCutting> {
    final payload = SceneArtifactExtensions.find(extensions, ID);
    if (payload == null) return null;
    return switch MessagePack.decode<SceneWireCutting>(payload) {
      case Ok(value): value;
      case Err(_): throw "Scene wire-cutting payload is corrupt";
    };
  }

  public static function validator():SceneArtifactExtensionValidator return validate;

  /** Check the wire job of an artifact whose header the project core has already validated. */
  public static function validate(data:SceneArtifactData):Void {
    final job = wireCutting(data.extensions);
    if (job == null) return;
    final motion = data.machineMotion;
    if (SceneArtifactExtensions.find(data.extensions, MachiningArtifact.ID) != null
      || SceneArtifactExtensions.find(data.extensions, PrintingArtifact.ID) != null || data.missions != null
      || (motion != null && (motion.program != null || motion.digitalProgram != null || motion.pressBrake != null
      || motion.hobbing != null || motion.enclosureGuard != null))) {
      throw "Scene artifact wire cutting needs exclusive execution ownership";
    }
    SceneWireCuttingCodec.validate(job, data);
    final target = job.program.target;
    for (part in data.parts) {
      if (part.id == target && part.comparisonTarget != true)
        throw 'Scene artifact wire-cutting job target "$target" must be marked as a comparison target';
    }
  }
}
