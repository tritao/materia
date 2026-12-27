package processkit.session;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import robotkit.simulation.KinematicGeometry;

/** An authored CAD frame on a link, posed by exact commanded joints. */
class KinematicStockPose implements StockPoseSource {

  public function new(final geometry:KinematicGeometry, final link:String, final offset:AssemblyFrame) {}

  public function pose():{position:Array<Float>,
    rotation:Array<Float>} return AssemblyRobot.compose(geometry.linkPose(link),
    offset);
}
