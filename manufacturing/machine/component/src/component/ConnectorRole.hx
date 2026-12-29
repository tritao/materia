package materia.machine.component;

/** Descriptive tag for a connector frame; mating always uses the frame itself. */
enum ConnectorRole {
  /** Rotation or symmetry axis along the frame's +Y. */
  Axis;
  /** Planar contact face whose outward normal is the frame's +Y. */
  Face;
  /** Mounting interface, such as a flange face or bolt position. */
  Mount;
  /** End of a drive shaft that receives a coupling, pulley, or gear. */
  Shaft;
  /** Contact datum on a gear or rack's theoretical pitch surface. */
  Pitch;
  /** Where wires are attached to a device's terminals; the wires leave along the frame's +Y. */
  Terminal;
  /** A sensor's measuring frame, such as a camera's optical centre looking along the frame's +X. */
  Sensing;
}
