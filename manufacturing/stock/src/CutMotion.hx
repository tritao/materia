package materia.stock;

import materia.toolpath.geometry.PathGeometry;

/** How the tool moves during one cut, in the workpiece frame. */
enum CutMotion {
  /** The tool tip follows `geometry` with the tool axis along +Z throughout. */
  Path(geometry:PathGeometry);
  /**
    The tool tip follows `geometry` given in `frame`, the tool axis along the frame's +Z: a three-axis move turned,
    as an indexed rotary axis presents one.
   **/
  Framed(geometry:PathGeometry, frame:CutFrame);
  /** One thickened wire piece; the nominal tool's profile is ignored. */
  Wire(sweep:WireSweep);
}
