package materia.machine.screwdriving;

import materia.assembly.AssemblyFrames;
import materia.machine.standard.SocketHeadCapScrew;

/** Existing supported pickup nest with an explicit rear inlet for oriented feed. */
class AutomaticScrewPresenter extends ScrewPresenter {
  public function new(screw:SocketHeadCapScrew) {
    super(screw);
    addMemberConnector("nest", "feed", AssemblyFrames.translation(0, -25, screw.length + 15));
    exposeConnector("feed", "nest", "feed");
  }
}
