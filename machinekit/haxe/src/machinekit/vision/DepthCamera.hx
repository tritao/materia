package machinekit.vision;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.sensing.CameraFacet;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactCameraModel;

/**
 * A compact short-range stereo depth camera with an RGB imager, in the style of an Intel RealSense D405: a
 * `HOUSING_MM` square housing `DEPTH_MM` deep. Origin at the centre of its back face, `mount` there; it looks along
 * +Z through the `optical` connector on its front face, whose +X is the view axis and +Z the image's up (+Y here).
 * Design values are assumed, not measured: 640 x 480 at f = 400 px (77 by 62 degrees), 0.07 to 0.5 m.
 */
class DepthCamera extends MachineComponent {
  public static inline var HOUSING_MM:Float = 42;
  public static inline var DEPTH_MM:Float = 23;
  public static inline var MASS_KG:Float = 0.06;
  static final recipe = new machinekit.cache.Once<ComponentType>();

  /** Assumed pinhole model and noise: depth error grows with the square of range, as stereo matching's does. */
  public static function model():SceneArtifactCameraModel return {
    width: 640,
    height: 480,
    fx: 400,
    fy: 400,
    cx: 319.5,
    cy: 239.5,
    nearPlane: 0.07,
    farPlane: 0.5,
    imageNoise: 0.01,
    depthNoiseConstant: 0.0001,
    depthNoiseQuadratic: 0.001,
    depthQuantization: 0.0001
  };

  public function new() {
    super("DEPTH-CAMERA-D405-STYLE", "Short-range depth camera", "aluminium 6061");
    addFacet(new machinekit.component.EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Assumed").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("optical", Sensing, opticalFrame());
    addFacet(new CameraFacet("optical", model(), 30));
    declareMass(MASS_KG, new cadkit.modeling.Vector(0, 0, DEPTH_MM / 2));
  }

  /** Its optical centre on the front face: +X along the view (CAD +Z), +Z the image's up (CAD +Y). */
  public static function opticalFrame():AssemblyFrame {
    // Columns X = (0, 0, 1), Y = (1, 0, 0), Z = (0, 1, 0): a turn of -120 degrees about (1, 1, 1).
    return {x: 0, y: 0, z: DEPTH_MM, qx: -0.5, qy: -0.5, qz: -0.5, qw: 0.5};
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var half = HOUSING_MM / 2;
    return b.label(b.boxBetween(-half, half, -half, half, 0, DEPTH_MM), "Housing");
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.vision.depth-camera", [], _ -> new DepthCamera(), false,
      false)
      .numbered(_ -> "DEPTH-CAMERA-D405-STYLE")
      .procured(_ -> Buy(null, null, null)));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return new ComponentValues().setToken("material", materialSpec());
}
