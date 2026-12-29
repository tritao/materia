package materia.machine.process;

import NativeKitScene;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.ComponentValues;
import materia.machine.motion.CableChain;
import materia.machine.motion.PackedCableChainMesh;
import materia.process.session.AssemblyRobot;
import materia.process.session.AssemblyRobot.AssemblyPart;
import materia.process.session.SessionBuildContext;
import materia.project.SceneArtifact.SceneArtifactCableChainVisual;
import materia.project.SceneArtifact.SceneArtifactChainEnd;
import materia.robot.simulation.SimulationPresentationSnapshot;
import nativekit.scene.GeometryData;

private class ChainAttachment {
  public final part:AssemblyPart;
  public final connector:AssemblyFrame;
  public var world:AssemblyFrame = F.identity();
  public function new(project:SessionBuildContext, robot:AssemblyRobot, end:SceneArtifactChainEnd, scale:Float) {
    part = robot.part(project.assemblySceneId(end.occurrence));
    final source = project.assemblyDefinition();
    if (source == null) throw "Cable chain visuals need a physical assembly";
    final definition = materia.assembly.AssemblyDefinitionFlattener.flattenView(source);
    final occurrence = [for (o in definition.occurrences) if (o.id == end.occurrence) o][0];
    final component = [for (c in definition.definitions) if (c.id == occurrence.definition) c][0];
    final local = [for (c in component.connectors) if (c.name == end.connector) c.frame][0];
    connector = F.withTranslation(local, local.x * scale, local.y * scale, local.z * scale);
  }
}
private class ChainDisplay {
  public final visual:SceneArtifactCableChainVisual;
  public final part:AssemblyPart;
  public final fixed:ChainAttachment;
  public final moving:ChainAttachment;
  public final chain:CableChain;
  public final mesh = PackedCableChainMesh();
  public var last:Null<Array<Float>> = null;
  public function new(project:SessionBuildContext,
      robot:AssemblyRobot, v:SceneArtifactCableChainVisual, scale:Float) {
    visual = v;
    part = robot.part(project.assemblySceneId(v.occurrence));
    fixed = ChainAttachment(project, robot, v.fixed, scale);
    moving = ChainAttachment(project, robot, v.moving, scale);
    chain = CableChain(ComponentValues().setNumber("bendRadius", v.bendRadius).setNumber("innerWidth",
      v.innerWidth).setNumber("innerHeight",
      v.innerHeight).setNumber("wall",
      v.wall).setNumber("travel",
      v.travel).setNumber("fillArea",
      0));
  }
}
/** Runtime replacement of the exported static mesh, from both live end poses. */
class CableChainVisuals {
  final scale:Float;
  final displays:Array<ChainDisplay> = [];
  public private(set) var updates = 0;
  public function new(final project:SessionBuildContext,
      robot:AssemblyRobot,
      final simulation:materia.robot.simulation.Simulation,
      chains:Array<SceneArtifactCableChainVisual>) {
    final physical = project.physical();
    if (physical == null) throw "Cable chain visuals need physical units";
    scale = physical.metresPerUnit;
    for (v in chains) displays.push(ChainDisplay(project, robot, v, scale));
  }
  function frame(part:AssemblyPart, poses:Null<SimulationPresentationSnapshot>):AssemblyFrame {
    final link = poses?.linkPose(part.robotIndex, part.linkIndex);
    if (link == null) {
      final p = simulation.linkPose(part.robotIndex, part.linkIndex);
      return AssemblyRobot.composeFrame(p.position, p.rotation, part.offset);
    }
    return AssemblyRobot.composeFrame(link.position, link.rotation, part.offset);
  }
  public function reset():Void {
    for (d in displays) {
      d.last = null;
      project.runtimeGeometry().clearRuntimeGeometry(project.assemblySceneId(d.visual.occurrence));
    }
  }
  public function present(?poses:SimulationPresentationSnapshot):Void {
    final changed:Map<String, GeometryData> = [];
    for (d in displays) {
      final inverse = F.inverse(frame(d.part, poses));
      for (end in [d.fixed, d.moving]) end.world = F.compose(frame(end.part, poses), end.connector);
      final relative = F.compose(F.inverse(d.fixed.world), d.moving.world);
      var position = relative.y / scale + d.chain.n("travel") / 2;
      // Physics has metre precision; tolerate a small display-only endpoint drift.
      if (Math.abs(relative.x / scale) > 0.05 || Math.abs(relative.z / scale - 2 * d.chain.n("bendRadius"))
        > 0.05) {
        throw "Live cable chain ends leave its supported routing plane";
      }
      if (!Math.isFinite(position)
        || position < -0.05 || position > d.chain.n("travel") + 0.05) {
        throw "Live cable chain end exceeds its travel";
      }
      position = Math.max(0, Math.min(d.chain.n("travel"), position));
      final inPart = F.compose(inverse, d.fixed.world);
      final fixed = F.withTranslation(inPart, inPart.x / scale, inPart.y / scale, inPart.z / scale);
      final key = [position, fixed.x, fixed.y, fixed.z, fixed.qx, fixed.qy, fixed.qz, fixed.qw];
      final prior = d.last;
      var same = prior != null;
      if (prior != null) {
        for (i in 0...key.length) {
          if (Math.abs(key[i] - prior[i]) > 1e-7) same = false;
        }
      }
      if (same) continue;
      d.mesh.update(d.chain, position, scale, d.part.center, fixed);
      final mesh = d.mesh;
      final g = GeometryData();
      g.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, mesh.positions, mesh.vertexCount, 12);
      g.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, mesh.normals, mesh.vertexCount, 12);
      g.setIndexBuffer(mesh.indices, mesh.indexCount);
      g.setBounds(mesh.minimum[0], mesh.minimum[1], mesh.minimum[2], mesh.maximum[0], mesh.maximum[1], mesh.maximum[2]);
      changed.set(project.assemblySceneId(d.visual.occurrence), g);
      d.last = key;
    }
    var count = 0;
    for (_ in changed) count++;
    if (count > 0) {
      try project.runtimeGeometry().setRuntimeGeometries(changed) catch (e:Exception) {
        for (d in displays) {
          if (changed.exists(project.assemblySceneId(d.visual.occurrence))) d.last = null;
        }
        throw e;
      }
      updates += count;
    }
  }
}
