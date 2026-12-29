package materia.robot.spatial;

import materia.spatial.Transform3;

/** Static 3D transform edge: `parent_T_child`, the child frame's pose in the parent frame. */
class FrameTransform3 {

  public function new(public final parentFrame:String, public final childFrame:String,
      public final parent_T_child:Transform3) {
    if (parentFrame == null || parentFrame == "" || childFrame == null || childFrame == "" || parentFrame
      == childFrame) {
      throw "Frame transform requires distinct frame IDs and a transform";
    }
  }
}
