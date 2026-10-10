import machinekit.sensing.LaserLineProfiler;
import machinekit.sensing.LaserLineProfilerFacet;
import machinekit.robotics.RobotFlange;
import machinekit.robot.RobotScene;
import materia.assembly.AssemblyFrames;

class LaserCadTests {
  static var checks=0;
  static function check(value:Bool,message:String):Void {checks++;if(!value)throw message;}
  static function main():Int {
    var profiler=new LaserLineProfiler();
    var facet=LaserLineProfilerFacet.of(profiler);
    check(facet!=null,"Physical profiler declares its optical calibration");
    var config=facet.configuration();
    check(config.width==256 && config.height==64 && config.nearMeters==0.02 && config.sheetNormal[2]==1 &&
      config.transverseAxis[1]==-1 && config.deliveryLatencySeconds==0.02,"CAD calibration preserves camera axes, metric units and timing");
    config.sheetNormal[2]=0;
    check(facet.configuration().sheetNormal[2]==1,"Export cannot mutate physical optical calibration");
    check(Math.abs(profiler.massProperties().mass-LaserLineProfiler.MASS)<1e-9,"Profiler has declared physical mass");
    var body=profiler.geometry();
    check(Math.abs(body.shape.volume()-LaserLineProfiler.LENGTH*LaserLineProfiler.WIDTH*LaserLineProfiler.HEIGHT)<0.01,
      "Profiler housing is derived from its declared CAD dimensions");
    var bounds=body.shape.bounds();
    var minY=bounds.get_min().get_y(),maxY=bounds.get_max().get_y();
    check(Math.abs(minY+LaserLineProfiler.WINDOW_INSET)<1e-5 &&
      Math.abs(maxY-minY-LaserLineProfiler.WIDTH)<1e-5,
      "Full CAD housing sits behind its explicitly inset optical window");
    check(Math.abs(profiler.massProperties().centreOfMass.y-(minY+maxY)/2)<1e-5,
      "Declared mass centre follows the actual housing around the offset window");
    body.close();
    var tracking=new ArmWeldingTool(45,true).build(new RobotFlange(50));
    var sensors=RobotScene.robotSensors(tracking,"tool/");
    check(sensors.length==1 && sensors[0].kind=="laser" && sensors[0].mount.occurrence=="tool/profiler" &&
      sensors[0].mount.connector=="camera","Tracking tool exports its mounted sensor from CAD facets");
    var poses=tracking.solvedPoses();
    var camera=AssemblyFrames.compose(poses.get("profiler"),tracking.memberConnectorFrame("profiler","camera"));
    var tcp=AssemblyFrames.compose(poses.get("torch"),tracking.memberConnectorFrame("torch","tcp"));
    var relative=AssemblyFrames.compose(AssemblyFrames.inverse(tcp),camera);
    var exposed=machinekit.welding.WeldingTorch.STICKOUT+machinekit.welding.WeldingTorch.TIP_PROTRUSION;
    check(Math.abs(relative.x)<1e-8 && relative.y>0 && -relative.z>exposed &&
      -relative.z<exposed+machinekit.welding.WeldingTorch.NOZZLE_LENGTH,
      "Physical optical window is beside the nozzle rather than behind its neck");
    var rimDistance=relative.y*exposed/(-relative.z);
    check(rimDistance>=machinekit.welding.WeldingTorch.NOZZLE_R+LaserLineProfiler.OPTICAL_CLEARANCE-1e-8,
      "CAD optical ray reaches the wire tip without passing through the nozzle rim");
    var tipDistance=relative.y*machinekit.welding.WeldingTorch.STICKOUT/(-relative.z);
    check(tipDistance>=machinekit.welding.WeldingTorch.TIP_R+LaserLineProfiler.OPTICAL_CLEARANCE,
      "CAD optical ray also clears the exposed contact tip");
    var sheetNormal=AssemblyFrames.transformPoint(relative,0,0,1);
    check(Math.abs(sheetNormal.x-relative.x-1)<1e-8 && Math.abs(sheetNormal.y-relative.y)<1e-8 &&
      Math.abs(sheetNormal.z-relative.z)<1e-8,"Calibrated sheet normal follows the authored TCP travel axis");
    check(RobotScene.robotSensors(new ArmWeldingTool().build(new RobotFlange(50)),"tool/").length==0,
      "Ordinary torch does not acquire an undeclared optical device");
    var mobile=new MobileWeldingRobot(null,null,null,true);
    var mobileSensors=RobotScene.robotSensors(mobile,"robot/");
    var laserSensors=[for(sensor in mobileSensors)if(sensor.kind=="laser")sensor];
    check(mobile.tracking && laserSensors.length==1 && laserSensors[0].mount.occurrence=="robot/arm/tool/profiler",
      "Mobile tracking configuration carries and exports its physical torch profiler");
    check([for(sensor in mobileSensors)if(sensor.kind=="lidar")sensor].length==1,
      "Torch profiling and base lidar retain distinct CAD-mounted devices");
    Sys.println('CAD laser profiler: $checks checks passed');
    return 0;
  }
}
