package materia.robot.simulation;

import NativeKitSim;
import materia.spatial.Transform3;
import nativekit.sim.SimObject;

/** Retains an identified environment body on a live fixture and reports its actual native ownership. */
interface SimulationObjectFixture {
  function retain(body:SimObject, world:Transform3):Void;
  /** Final rigid retention at the measured pose; dynamic fixtures must retain the member's physical mass. */
  function retainRigid(body:SimObject):Void;
  /** Release this fixture's retained body at its measured pose for a qualified continuation. */
  function releaseRigid(body:SimObject):Void;
  function carries(body:SimObject):Bool;
  /** The native body a fastener threads into: the member's own, or its robot link's. */
  function threadedBody():nksim_body;
}
