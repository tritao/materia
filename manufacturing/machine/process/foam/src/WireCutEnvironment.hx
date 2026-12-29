package materia.machine.process.foam;

import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyPhysical;
import materia.cad.modeling.AssemblyState;
import materia.process.session.AssemblyRobot;
import materia.toolpath.foam.SceneWireCutting;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.SetupStock;

/**
 * Conservative envelopes of fixed CAD stock and stationary collision pieces,
 * in the assembly's machine frame. Moving workholding requires a new placed setup.
 */
class WireCutEnvironment {
  public final stock:SetupStock;

  public function new(job:SceneWireCutting, project:WireCutProjectSource) {
    final definition = project.projectAssemblyDefinition;
    final physical = project.projectPhysical;
    if (definition == null || physical == null)
      throw "Wire preflight needs the loaded assembly and physical geometry";
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    final placement = AssemblyState(definition, project.projectAssemblyState);
    final parents = Map<String, String>();
    final moving = Map<String, Bool>();
    for (joint in flat.joints) {
      if (joint.role == AssemblyJointRole.Tree) {
        parents.set(joint.child, joint.parent);
        if (joint.type != AssemblyJointType.Fixed) moving.set(joint.child, true);
      }
    }
    function stationary(id:String):Bool {
      final seen = Map<String, Bool>();
      var next:Null<String> = id;
      while (next != null) {
        if (moving.exists(next)) return false;
        if (seen.exists(next)) throw "Wire preflight found a cyclic occurrence hierarchy";
        seen.set(next, true);
        next = parents.get(next);
      }
      return true;
    }
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    final fixtures:Array<Fixture> = [];
    final stocks = Map<String, Bool>();
    for (id in job.program.stocks) stocks.set(id, true);
    var found = 0;
    final scale = physical.metresPerUnit;
    for (occurrence in flat.occurrences) {
      final isStock = stocks.exists(occurrence.id);
      final record = project.wireSceneObjectFlags(project.assemblySceneId(occurrence.id));
      if (record == null) throw 'Wire preflight has no scene occurrence "${occurrence.id}"';
      if (isStock && (!stationary(occurrence.id) || record.dynamicBody))
        throw 'Wire stock "${occurrence.id}" requires a fixed setup';
      if (!isStock && (!stationary(occurrence.id) || record.dynamicBody || !record.collisionEnabled)) continue;
      final component = [for (item in flat.definitions) if (item.id == occurrence.definition) item];
      final shape = [for (part in physical.parts) if (part.id == occurrence.definition) part];
      if (component.length != 1 || shape.length != 1)
        throw 'Wire preflight lacks geometry for "${occurrence.id}"';
      final pieces = AssemblyPhysical.collisionPieces(occurrence.id, component[0], shape[0]);
      if (pieces.length == 0) throw 'Wire preflight lacks collision pieces for "${occurrence.id}"';
      final pose = placement.worldPose(occurrence.id);
      final rotation = [pose.qx, pose.qy, pose.qz, pose.qw];
      for (index in 0...pieces.length) {
        final piece = pieces[index];
        final a = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
        final b = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
        for (vertex in 0...(piece.length / 3).toInt()) {
          final point = AssemblyRobot.rotate(rotation,
            [piece[vertex * 3] * scale, piece[vertex * 3 + 1] * scale, piece[vertex * 3 + 2] * scale]);
          for (axis in 0...3) {
            final value = point[axis] + [pose.x, pose.y, pose.z][axis] * scale;
            a[axis] = Math.min(a[axis], value);
            b[axis] = Math.max(b[axis], value);
          }
        }
        if (isStock) {
          for (axis in 0...3) {
            low[axis] = Math.min(low[axis], a[axis]);
            high[axis] = Math.max(high[axis], b[axis]);
          }
        }
        else {
          fixtures.push(Fixture(occurrence.id + ":" + index, a[0], b[0], a[1], b[1], a[2], b[2]));
        }
      }
      if (isStock) found++;
    }
    if (found != job.program.stocks.length) throw "Wire preflight cannot resolve every stock occurrence";
    var safe = high[2];
    for (fixture in fixtures) safe = Math.max(safe, fixture.maxZ);
    stock = SetupStock({
      minX: low[0],
      maxX: high[0],
      minY: low[1],
      maxY: high[1],
      top: high[2],
      bottom: low[2],
      safeZ: safe + 0.05,
      fixtures: fixtures
    });
  }
}
