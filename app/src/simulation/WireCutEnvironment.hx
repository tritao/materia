package app.simulation;

import app.project.ProjectDocumentSession;
import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyPhysical;
import materia.project.SceneWireCutting;
import processkit.session.AssemblyRobot;
import toolpathkit.setup.Fixture;
import toolpathkit.setup.SetupStock;

/**
 * Conservative envelopes of fixed CAD stock and stationary collision pieces,
 * in the assembly's machine frame. Moving workholding requires a new placed setup.
 */
class WireCutEnvironment {
  public final stock:SetupStock;

  public function new(job:SceneWireCutting, project:ProjectDocumentSession) {
    var definition = project.projectAssemblyDefinition, physical = project.projectPhysical;
    if (definition == null || physical == null)
      throw "Wire preflight needs the loaded assembly and physical geometry";
    var flat = AssemblyDefinitionFlattener.flattenView(definition);
    var placement = new AssemblyState(definition, project.projectAssemblyState);
    var parents = new Map<String, String>(), moving = new Map<String, Bool>();
    for (joint in flat.joints) {
      if (joint.role == AssemblyJointRole.Tree) {
        parents.set(joint.child, joint.parent);
        if (joint.type != AssemblyJointType.Fixed) moving.set(joint.child, true);
      }
    }
    function stationary(id:String):Bool {
      var seen = new Map<String, Bool>(), next:Null<String> = id;
      while (next != null) {
        if (moving.exists(next)) return false;
        if (seen.exists(next)) throw "Wire preflight found a cyclic occurrence hierarchy";
        seen.set(next, true);
        next = parents.get(next);
      }
      return true;
    }
    var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    var fixtures:Array<Fixture> = [], stocks = new Map<String, Bool>();
    for (id in job.program.stocks) stocks.set(id, true);
    var found = 0, scale = physical.metresPerUnit;
    for (occurrence in flat.occurrences) {
      var isStock = stocks.exists(occurrence.id), record = project.scene.object(project.assemblySceneId(occurrence.id));
      if (record == null) throw 'Wire preflight has no scene occurrence "${occurrence.id}"';
      if (isStock && (!stationary(occurrence.id) || record.dynamicBody))
        throw 'Wire stock "${occurrence.id}" requires a fixed setup';
      if (!isStock && (!stationary(occurrence.id) || record.dynamicBody || !record.collisionEnabled)) continue;
      var component = [for (item in flat.definitions) if (item.id == occurrence.definition) item];
      var shape = [for (part in physical.parts) if (part.id == occurrence.definition) part];
      if (component.length != 1 || shape.length != 1)
        throw 'Wire preflight lacks geometry for "${occurrence.id}"';
      var pieces = AssemblyPhysical.collisionPieces(occurrence.id, component[0], shape[0]);
      if (pieces.length == 0) throw 'Wire preflight lacks collision pieces for "${occurrence.id}"';
      var pose = placement.worldPose(occurrence.id), rotation = [pose.qx, pose.qy, pose.qz, pose.qw];
      for (index in 0...pieces.length) {
        var piece = pieces[index];
        var a = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
        var b = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
        for (vertex in 0...(piece.length / 3).toInt()) {
          var point = AssemblyRobot.rotate(rotation,
            [piece[vertex * 3] * scale, piece[vertex * 3 + 1] * scale, piece[vertex * 3 + 2] * scale]);
          for (axis in 0...3) {
            var value = point[axis] + [pose.x, pose.y, pose.z][axis] * scale;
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
          fixtures.push(new Fixture(occurrence.id + ":" + index, a[0], b[0], a[1], b[1], a[2], b[2]));
        }
      }
      if (isStock) found++;
    }
    if (found != job.program.stocks.length) throw "Wire preflight cannot resolve every stock occurrence";
    var safe = high[2];
    for (fixture in fixtures) safe = Math.max(safe, fixture.maxZ);
    stock = new SetupStock(low[0], high[0], low[1], high[1], high[2], low[2], safe + 0.05, fixtures);
  }
}
