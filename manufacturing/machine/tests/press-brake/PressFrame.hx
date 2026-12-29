import materia.cad.modeling.Part;
import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartRecordings;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.component.ProcurementIntent;
import materia.machine.pressbrake.planning.PressEnvelope;
import materia.machine.welding.Weldment;
import materia.machine.welding.Weldment.WeldmentSeams;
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
    addFacet(ProcurementIntent(Make("steel fabrication and machining"), [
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
      final name = side < 0 ? "Left" : "Right";
      final lo = side < 0 ? -850.0 : 800.0;
      final hi = lo + 50;
      plate('lower$name', lo, -100, 0, hi, 230, 800);
      plate('web$name', lo, 230, 0, hi, 500, 1600);
      plate('upper$name', lo, -110, 1120, hi, 230, 1600);
      join('lower$name', 'web$name');
      join('upper$name', 'web$name');
      join("bed", 'lower$name');
      join("top", 'web$name');
      join("rear-tie", 'web$name');
      join("cylinder-crossmember", 'upper$name');
      final padLo = side < 0 ? -800.0 : 775.0;
      plate('guide-pad$name', padLo, -75, 1000, padLo + 25, 25, 1400);
      join('guide-pad$name', 'upper$name');
      plate('scale-pad$name', side < 0 ? -855 : 850, 175, 1020, side < 0 ? -850 : 855, 185, 1160);
      join('scale-pad$name', 'upper$name');
      final scalePose:AssemblyFrame = AssemblyFrame(side * 856, 180.0, 1020.0, 0.0, 0.0, Math.sqrt(0.5),
        Math.sqrt(0.5));
      addConnector('scale$name', Mount, AssemblyFrames.compose(scalePose, AssemblyFrames.axial(0, 0, 0)));
      plate('curtain-arm$name', side < 0 ? -915 : 850, -315, 580, side < 0 ? -850 : 915, -85, 600);
      join('curtain-arm$name', 'lower$name');
      addConnector('curtain$name', Mount, AssemblyFrames.axial(side * 900, -300, 600));
      plate('gauge-post$name', side * 200 - 20, 480, 500, side * 200 + 20, 500, 627);
      plate('gauge-beam$name', side * 200 - 20, 170, 627, side * 200 + 20, 820, 647);
      join('gauge-post$name', "rear-tie");
      join('gauge-beam$name', 'gauge-post$name');
      final railPose = materia.machine.assembly.AxisBuilder.orient(side * 200, 170, 655, [0.0, 0.0, 1.0], [
        0.0,
        1.0,
        0.0
      ]);
      addConnector('gaugeRail$name', Mount, AssemblyFrames.compose(railPose, AssemblyFrames.translation(0, -8, 0)));
      seat('guide$name', side * 775, -50, 1000);
      addConnector('cylinder$name', Mount,
        AssemblyFrames.compose(AssemblyFrame(side * 650, 0, 1570, 1, 0, 0, 0), AssemblyFrames.axial(0, 0, 0)));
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
    final driveRotation = materia.machine.assembly.AxisBuilder.orient(0, 0, 0, [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]);
    addConnector("gaugeMotorPlate", Mount, AssemblyFrames.compose(AssemblyFrames.translation(0, 185, 595),
      driveRotation));
    for (end in 0...2) {
      final y = end == 0 ? 205.0 : 817.5;
      addConnector(end == 0 ? "gaugeNearSupport" : "gaugeFarSupport", Mount,
        AssemblyFrames.compose(materia.machine.assembly.AxisBuilder.orient(0, y, 635, [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]),
        materia.machine.motion.ScrewSupportUnit.bk12().connector("mount").frame));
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
    final flipZ:AssemblyFrame = AssemblyFrame(640, 500, 1000, 0, 0, 1, 0);
    addConnector("depthRail", Mount, flipZ);
    addConnector("depthMotorPlate", Mount, AssemblyFrames.translation(730, 407, 945));
    for (end in 0...2) {
      addConnector(end == 0 ? "depthNearSupport" : "depthFarSupport", Mount,
        AssemblyFrames.compose(AssemblyFrames.translation(730, 447, end == 0 ? 965 : 1227.5),
        materia.machine.motion.ScrewSupportUnit.bk12().connector("mount").frame));
    }
    plate("hydraulic-platform", 850, 100, 480, 1100, 300, 500);
    join("hydraulic-platform", "lowerRight");
    join("hydraulic-platform", "webRight");
    addConnector("hydraulicSupply", Mount, AssemblyFrames.axial(950, 200, 500));
    seat("cabinet", -850, 300, 400);
    seat("left", -800, 0, 800);
    seat("right", 800, 0, 800);
    seat("throat", 0, 230, 800);
    addFacet(materia.machine.component.CollisionHullFacet.fromBoxes([for (plate in plates) {
      final b = plate.box;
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
    plates.push({name: name, box: PressEnvelope(x0, y0, z0, x1, y1, z1)});

  function join(a:String, b:String):Void joints.push({a: a, b: b});

  public function weldment():Weldment {
    final result = Weldment("bed", [for (plate in plates) plate.name]);
    for (joint in joints) result.join(joint.a, joint.b, 6);
    return result;
  }

  function part(plate:FramePlate):Part {
    final box = plate.box;
    return PartRecordings.evaluate(b -> b.label(b.boxBetween(box.minX, box.maxX, box.minY, box.maxY, box.minZ,
      box.maxZ), plate.name));
  }

  /** Check every declared weld against the actual plate geometry. */
  public function seams():WeldmentSeams {
    final parts:Map<String, Part> = [];
    defer {
      for (part in parts) part.close();
    }
    for (plate in plates) parts.set(plate.name, part(plate));
    final result = weldment().find(parts);
    return result;
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final features:Array<materia.cad.parametric.Feature> = [for (plate in plates) {
      final box = plate.box;
      b.label(b.boxBetween(box.minX, box.maxX, box.minY, box.maxY, box.minZ, box.maxZ), plate.name);
    }];
    return b.label(b.unionAll(features), "Frame");
  }
}
