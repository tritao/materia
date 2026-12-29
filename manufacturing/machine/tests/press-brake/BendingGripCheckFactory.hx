import materia.machine.pressbrake.planning.GeometricGripCheck;
import materia.machine.pressbrake.planning.GripCheck;
import materia.machine.pressbrake.planning.PressGeometry;

/** Cell placement supplies reach checks without changing the authored part or press. */
interface BendingGripCheckFactory {
  function create(press:PressGeometry, patch:GeometricGripCheck):GripCheck;
}
