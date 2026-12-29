package materia.machine.sensing;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;
import materia.project.SceneArtifact.SceneArtifactCameraModel;

/**
 * A camera with RGB and depth: it images along its connector `opticalConnector`'s +X with +Z up in its image,
 * through `model`'s pinhole intrinsics and noise, at up to `rateHz` frames a second.
 */
class CameraFacet implements ComponentFacet {

  public function new(public final opticalConnector:String, public final model:SceneArtifactCameraModel,
      public final rateHz:Float) {}

  public function check(component:MachineComponent):Void {
    component.connector(opticalConnector);
    if (model.width < 1 || model.height < 1 || !(model.fx > 0) || !(model.fy > 0) || !(model.nearPlane > 0)
      || !(model.farPlane > model.nearPlane) || !(rateHz > 0)) {
      throw 'Camera on "${component.designation}" needs an image, focal lengths, a depth range and a rate';
    }
  }

  public function describe():String
    return 'camera $opticalConnector ${model.width}x${model.height} f ${model.fx}/${model.fy} px $rateHz Hz';

  /** The facet of this kind on `component`, or null. */
  public static function of(component:MachineComponent):Null<CameraFacet> {
    for (facet in component.facets()) {
      if (facet is CameraFacet) return facet;
    }
    return null;
  }
}
