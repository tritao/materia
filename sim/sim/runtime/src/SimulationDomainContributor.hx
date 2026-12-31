package materia.sim.runtime;

import materia.process.session.SessionBuild;
import materia.process.session.SessionMember;
import materia.project.scene.SceneObjectData;
import materia.sim.SimObject;
import materia.sim.SimWorldOptions;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.spatial.Transform3;

/** Stateless workbench contribution. Keep mutable state on the candidate build and its session members. */
interface SimulationDomainContributor {
  function prepare(build:SessionBuild, scene:SimulationSceneHost, project:Null<SimulationProjectHost>):Void {}
  function actorProvider(scene:SimulationSceneHost):Null<String> return null;
  function showAuthored(scene:SimulationSceneHost, visible:Bool):Void {}
  function blocksPreview(project:SimulationProjectHost):Bool return false;
  function solver(project:SimulationProjectHost, fidelity:SimulationFidelity):Null<SimWorldOptions> return null;
  /** Claim an object now. The returned factory runs after the main topology batch closes. */
  function body(project:SimulationProjectHost, object:SceneObjectData):Null<BodyFactory> return null;
}

typedef BodyFactory = (SessionBuild) -> SimObject;

/** A session member whose body frame differs from its visual frame and whose mesh changes during playback. */
interface GeometryPresentation extends SessionMember {
  var geometryId:String {
    get;
  }
  function visualPose(root:Transform3):{position:Array<Float>, rotation:Array<Float>};
  function capturePresentation():GeometryOverlay;
  function presentSnapshot(snapshot:GeometryOverlay):Void;
}
