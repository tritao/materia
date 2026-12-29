package materia.cadbridge;

import materia.cad.modeling.AssemblyState;
import materia.collision.CollisionWorld;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.robot.planning.KinematicCell;

/**
 * The same authored CAD solids used by simulation, in a solver-free planning
 * scene. No geometry fallback to boxes and no regeneration of CAD is required.
 * Moving occurrences are explicit; source mates describe design intent, not
 * executed attachment ownership. Callers qualify transfers in the live cell.
 */
class CadKinematicCell {
  public static function build(definition:AssemblyDefinition,
      metresPerUnit:Float,
      world:CollisionWorld,
      moving:Array<String>,
      clearanceM:Float,
      ?saved:AssemblyStateRecord,
      ?physical:Array<AssemblyPhysicalPart>):KinematicCell {
    if (definition == null || moving == null || !Math.isFinite(metresPerUnit) || metresPerUnit <= 0)
      throw "CAD planning needs a definition, length scale and explicit moving occurrences";
    final flat = AssemblyDefinitionFlattener.flatten(definition);
    final state = AssemblyState(definition, saved);
    final components = Map<String, AssemblyComponentDefinition>();
    for (component in flat.definitions) components.set(component.id, component);
    final parts = Map<String, AssemblyPhysicalPart>();
    if (physical != null) {
      for (part in physical) {
        if (parts.exists(part.id)) throw "Duplicate physical CAD part";
        parts.set(part.id, part);
      }
    }
    final occurrences = Map<String, Bool>();
    for (entry in flat.occurrences) occurrences.set(entry.id, true);
    final selected = Map<String, Bool>();
    for (id in moving) {
      if (!occurrences.exists(id) || selected.exists(id)) throw 'Invalid or repeated moving CAD occurrence "$id"';
      selected.set(id, true);
    }
    final cell = KinematicCell(world, clearanceM);
    try {
      for (entry in flat.occurrences) {
        final component = components.get(entry.definition);
        if (component == null) throw 'Missing CAD definition for "${entry.id}"';
        final pieces = AssemblyPhysical.collisionPieces(entry.id, component, parts.get(entry.definition));
        if (pieces.length == 0) throw 'CAD planning occurrence "${entry.id}" has no collision solids';
        final p = state.worldPose(entry.id);
        cell.add(entry.id,
          AssemblyFrames.toTransform(p, metresPerUnit),
          [for (piece in pieces) [for (v in piece) v * metresPerUnit]],
          !selected.exists(entry.id));
      }
      return cell;
    } catch (error:Exception) {
      cell.dispose();
      throw error;
    }
  }
}
