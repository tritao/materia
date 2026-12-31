package materia.machine.sim.runtime;

import materia.robot.simulation.SimulationPresentationSnapshot;
import materia.sim.SimFrame;

/** Synchronize material before physics capture and consume the same native frame before it is released. */
interface MaterialPresentation {
  function prepareMaterialPreview():Void;
  function preparePresentation(physics:SimulationPresentationSnapshot, frame:SimFrame):Void;
}
