package app;

import robotkit.runtime.KinematicGeometry;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** An authored CAD frame on a link, posed by exact commanded joints. */
class KinematicStockPose implements StockPoseSource {
  final geometry:KinematicGeometry;
  final link:String;
  final offset:AssemblyFrame;
  public function new(geometry:KinematicGeometry,link:String,offset:AssemblyFrame) {
    if (geometry==null || offset==null) throw "Kinematic stock pose needs geometry and its authored offset";
    this.geometry=geometry; this.link=link; this.offset=offset;
  }
  public function pose():{position:Array<Float>,rotation:Array<Float>}
    return AssemblyRobot.compose(geometry.linkPose(link),offset);
}
