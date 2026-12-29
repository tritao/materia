package materia.process.session;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.robot.simulation.KinematicGeometry;

/** An authored CAD frame on a link, posed by exact commanded joints. */
class KinematicStockPose implements StockPoseSource {

  public function new(final geometry:KinematicGeometry, final link:String, final offset:AssemblyFrame) {}

  public function pose():{position:Array<Float>,
    rotation:Array<Float>} return AssemblyRobot.compose(geometry.linkPose(link),
    offset);
}
