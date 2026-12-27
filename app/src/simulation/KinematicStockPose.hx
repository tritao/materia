package app.simulation;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import processkit.session.AssemblyRobot;
import processkit.session.StockPoseSource;
import robotkit.simulation.KinematicGeometry;

/** An authored CAD frame on a link, posed by exact commanded joints. */
class KinematicStockPose implements StockPoseSource {
  final geometry:KinematicGeometry;
  final link:String;
  final offset:AssemblyFrame;

  public function new(geometry:KinematicGeometry, link:String, offset:AssemblyFrame) {
    this.geometry = geometry;
    this.link = link;
    this.offset = offset;
  }

  public function pose():{position:Array<Float>,
    rotation:Array<Float>} return AssemblyRobot.compose(geometry.linkPose(link),
    offset);
}
