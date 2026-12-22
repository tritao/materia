import machinekit.pressbrake.planning.GeometricGripCheck;
import machinekit.pressbrake.planning.GripCheck;
import machinekit.pressbrake.planning.PressGeometry;

/** Cell placement supplies reach checks without changing the authored part or press. */
interface BendingGripCheckFactory {
  function create(press:PressGeometry, patch:GeometricGripCheck):GripCheck;
}
