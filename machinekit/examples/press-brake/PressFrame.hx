import cadkit.modeling.Part;
import machinekit.component.BomRevision;
import machinekit.component.ComponentDetail;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.PartRecordings;
import machinekit.component.Procurement.ProcurementCodec;
import machinekit.component.ProcurementIntent;
import machinekit.pressbrake.planning.PressEnvelope;
import machinekit.welding.Weldment;
import machinekit.welding.Weldment.WeldmentSeams;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

private typedef FramePlate = {
  var name:String;
  var box:PressEnvelope;
}

/** Fabricated C-frame. Plates, mounting pads and their welds share one rigid body.
 * Coordinates are millimetres; the bed top is z=800 and the punch line y=0.
 */
class PressFrame extends MachineComponent {
  final plates:Array<FramePlate> = [];
  final joints:Array<{a:String, b:String}> = [];

  public function new() {
    super("PRESS-FRAME-1600", "Welded 1600 mm C-frame", "steel", true);
    declareDrawingNumber("PRESS-FRAME-1600");
    addFacet(new ProcurementIntent(Make("steel fabrication and machining"), [
      ProcurementCodec.requirement("bedLength", "mm", null, null, 1600),
      ProcurementCodec.requirement("throat", "mm", null, null, 230),
      ProcurementCodec.requirement("openHeight", "mm", null, null, 320)
    ]));
    addFacet(EngineeringMetadata.assumed(""));
    plate("bed", -800, -25, 0, 800, 25, 800);
    plate("top", -800, 250, 1480, 800, 450, 1600);
    plate("cylinder-crossmember", -800, -110, 1570, 800, 110, 1600);
    plate("rear-tie", -800, 480, 400, 800, 500, 500);
    for (side in [-1, 1]) {
      var name = side < 0 ? "Left" : "Right";
      var lo = side < 0 ? -850.0 : 800.0, hi = lo + 50;
      plate('lower$name', lo, -100, 0, hi, 230, 800);
      plate('web$name', lo, 230, 0, hi, 500, 1600);
      plate('upper$name', lo, -110, 1120, hi, 230, 1600);
      join('lower$name', 'web$name');
      join('upper$name', 'web$name');
      join("bed", 'lower$name');
      join("top", 'web$name');
      join("rear-tie", 'web$name');
      join("cylinder-crossmember", 'upper$name');
      var padLo = side < 0 ? -800.0 : 775.0;
      plate('guide-pad$name', padLo, -75, 1000, padLo + 25, 25, 1400);
      join('guide-pad$name', 'upper$name');
      plate('scale-pad$name', side < 0 ? -855 : 850, 175, 1020, side < 0 ? -850 : 855, 185, 1160);
      join('scale-pad$name', 'upper$name');
      var scalePose:AssemblyFrame = {
        x: side * 856,
        y: 180.0,
        z: 1020.0,
        qx: 0.0,
        qy: 0.0,
        qz: Math.sqrt(0.5),
        qw: Math.sqrt(0.5)
      };
      addConnector('scale$name', Mount, AssemblyFrames.compose(scalePose, AssemblyFrames.axial(0, 0, 0)));
      plate('curtain-arm$name', side < 0 ? -915 : 850, -315, 580, side < 0 ? -850 : 915, -85, 600);
      join('curtain-arm$name', 'lower$name');
      addConnector('curtain$name', Mount, AssemblyFrames.axial(side * 900, -300, 600));
      plate('gauge-post$name', side * 200 - 20, 480, 500, side * 200 + 20, 500, 627);
      plate('gauge-beam$name', side * 200 - 20, 170, 627, side * 200 + 20, 820, 647);
      join('gauge-post$name', "rear-tie");
      join('gauge-beam$name', 'gauge-post$name');
      var railPose = machinekit.assembly.AxisBuilder.orient(side * 200, 170, 655, [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]);
      addConnector('gaugeRail$name', Mount, AssemblyFrames.compose(railPose, AssemblyFrames.translation(0, -8, 0)));
      seat('guide$name', side * 775, -50, 1000);
      addConnector('cylinder$name', Mount, AssemblyFrames.compose({
        x: side * 650,
        y: 0,
        z: 1570,
        qx: 1,
        qy: 0,
        qz: 0,
        qw: 0
      }, AssemblyFrames.axial(0, 0, 0)));
      seat('support$name', side * 450, -25, 780);
    }
    plate("gauge-drive-post", -40, 480, 500, 40, 500, 560);
    plate("gauge-drive-beam", -40, 180, 560, 40, 830, 580);
    plate("gauge-motor-foot", -40, 180, 580, 40, 190, 595);
    plate("gauge-near-foot", -30, 192.5, 580, 30, 217.5, 610);
    plate("gauge-far-foot", -30, 807.5, 580, 30, 827.5, 610);
    join("gauge-drive-post", "rear-tie");
    join("gauge-drive-beam", "gauge-drive-post");
    for (foot in ["gauge-motor-foot", "gauge-near-foot", "gauge-far-foot"]) join(foot, "gauge-drive-beam");
    var driveRotation = machinekit.assembly.AxisBuilder.orient(0, 0, 0, [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]);
    addConnector("gaugeMotorPlate", Mount, AssemblyFrames.compose(AssemblyFrames.translation(0, 185, 595),
      driveRotation));
    for (end in 0...2) {
      var y = end == 0 ? 205.0 : 817.5;
      addConnector(end == 0 ? "gaugeNearSupport" : "gaugeFarSupport", Mount,
        AssemblyFrames.compose(machinekit.assembly.AxisBuilder.orient(0, y, 635, [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]),
        machinekit.motion.ScrewSupportUnit.bk12().connector("mount").frame));
    }
    plate("depth-hanger", 570, 450, 1480, 710, 520, 1500);
    plate("depth-guide-column", 570, 500, 940, 710, 520, 1480);
    plate("depth-motor-column", 690, 397, 940, 770, 407, 1480);
    plate("depth-near-pad", 700, 407, 952.5, 760, 422, 977.5);
    plate("depth-far-pad", 700, 407, 1217.5, 760, 422, 1237.5);
    join("depth-hanger", "top");
    join("depth-guide-column", "depth-hanger");
    join("depth-motor-column", "top");
    join("depth-near-pad", "depth-motor-column");
    join("depth-far-pad", "depth-motor-column");
    var flipZ:AssemblyFrame = {x: 640, y: 500, z: 1000, qx: 0, qy: 0, qz: 1, qw: 0};
    addConnector("depthRail", Mount, flipZ);
    addConnector("depthMotorPlate", Mount, AssemblyFrames.translation(730, 407, 945));
    for (end in 0...2) addConnector(end == 0 ? "depthNearSupport" : "depthFarSupport", Mount,
      AssemblyFrames.compose(AssemblyFrames.translation(730, 447, end == 0 ? 965 : 1227.5),
      machinekit.motion.ScrewSupportUnit.bk12().connector("mount").frame));
    plate("hydraulic-platform", 850, 100, 480, 1100, 300, 500);
    join("hydraulic-platform", "lowerRight");
    join("hydraulic-platform", "webRight");
    addConnector("hydraulicSupply", Mount, AssemblyFrames.axial(950, 200, 500));
    seat("cabinet", -850, 300, 400);
    seat("left", -800, 0, 800);
    seat("right", 800, 0, 800);
    seat("throat", 0, 230, 800);
    addFacet(machinekit.component.CollisionHullFacet.fromBoxes([for (plate in plates) {
      var b = plate.box;
      [b.minX, b.minY, b.minZ, b.maxX, b.maxY, b.maxZ];
    }]));
  }

  override public function revisionFingerprint():Null<String>
    return BomRevision.fingerprint(["PRESS-FRAME-1600", materialSpec(), '${plates.length}',
      '${joints.length}'].join("|"),
      1);

  function seat(name:String, x:Float, y:Float, z:Float):Void
    addConnector(name, Mount, AssemblyFrames.translation(x, y, z));

  function plate(name:String, x0:Float, y0:Float, z0:Float, x1:Float, y1:Float, z1:Float):Void
    plates.push({name: name, box: new PressEnvelope(x0, y0, z0, x1, y1, z1)});

  function join(a:String, b:String):Void joints.push({a: a, b: b});

  public function weldment():Weldment {
    var result = new Weldment("bed", [for (plate in plates) plate.name]);
    for (joint in joints) result.join(joint.a, joint.b, 6);
    return result;
  }

  function part(plate:FramePlate):Part {
    var box = plate.box;
    return PartRecordings.evaluate(b -> b.label(b.boxBetween(box.minX, box.maxX, box.minY, box.maxY, box.minZ,
      box.maxZ), plate.name));
  }

  /** Check every declared weld against the actual plate geometry. */
  public function seams():WeldmentSeams {
    var parts:Map<String, Part> = [];
    try {
      for (plate in plates) parts.set(plate.name, part(plate));
      var result = weldment().find(parts);
      for (part in parts) part.close();
      return result;
    } catch (error:Exception) {
      for (part in parts) part.close();
      throw error;
    }
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var features:Array<cadkit.parametric.Feature> = [for (plate in plates) {
      var box = plate.box;
      b.label(b.boxBetween(box.minX, box.maxX, box.minY, box.maxY, box.minZ, box.maxZ), plate.name);
    }];
    return b.label(b.unionAll(features), "Frame");
  }
}
