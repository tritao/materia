import materia.machine.assembly.PosedParts;
import materia.machine.hobbing.HobSpindle;
import materia.machine.tooling.CastingSectionContours;
import materia.project.FileAccess;

/** Writes the hob spindle package from the model: a STEP file per made part in its own
    frame, a STEP of the posed cartridge, and each made part's exact axial section
    (lines and arcs, section plane through the axis) for spindle_package.py.
    The arbor is the one FlexsplineHobber installs. Usage: hl main.hl <output dir> */
class SpindlePackageExport {
  // Members we have made; everything else in the cartridge is bought.
  static final MADE = ["arbor"];

  static function main() run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Void {
    if (args.length != 1) throw "usage: hl main.hl <output dir>";
    final dir = args[0];
    FileAccess.createDirectory(dir);
    // The installed arbor, shared with FlexsplineHobber.
    final spindle = HobSpindle();
    spindle.validate();
    final poses = spindle.solvedPoses();
    final cache = PosedParts();
    final plane = CastingSectionContours.normalFrame({x: 0, y: 1, z: 0}, "spindle-axial");
    final made:Array<Any> = [];
    final bought:Array<Any> = [];
    final posed:Array<materia.cad.Shape> = [];
    final members:Array<Any> = [];
    {
      defer cache.close();
      for (m in spindle.components()) {
        final part = cache.local(m.component);
        final pose = poses.get(m.id);
        if (pose == null) throw 'unposed member ${m.id}';
        posed.push(cache.posed(m.component, pose).shape);
        final axis = materia.assembly.AssemblyFrames.transformVector(pose, 0, 0, 1);
        members.push({
          id: m.id,
          partNumber: m.component.bom.partNumber,
          description: m.component.bom.description,
          position: [pose.x, pose.y, pose.z],
          axisZ: axis.z
        });
        if (!MADE.contains(m.id)) continue;
        final file = 'spindle-${m.id}.step';
        part.shape.exportStep(dir + "/" + file);
        final contours = CastingSectionContours.section(part, plane, m.id);
        final b = part.shape.bounds();
        made.push({
          id: m.id,
          partNumber: m.component.bom.partNumber,
          description: m.component.bom.description,
          material: m.component.materialSpec(),
          massKg: m.component.massProperties().mass,
          step: file,
          axialMin: b.get_min().get_z(),
          axialMax: b.get_max().get_z(),
          outsideDiameter: 2 * Math.max(b.get_max().get_x(), -b.get_min().get_x()),
          section: [for (c in contours) {
            depth: c.depth,
            segments: [for (s in c.contour) {
              kind: '${s.kind}',
              start: [s.start.x, s.start.y],
              end: [s.end.x, s.end.y],
              center: s.center == null ? null : [s.center.x, s.center.y],
              sweep: s.sweep
            }]
          }]
        });
      }
      materia.cad.Shape.compound(posed).exportStep(dir + "/spindle-assembly.step");
      for (line in spindle.billOfMaterials().lines()) {
        bought.push({
          partNumber: line.partNumber,
          description: line.description,
          quantity: line.quantity,
          material: line.material
        });
      }
    }
    final motor = spindle.motor.rating;
    final data = {
      source: "materia manufacturing/machine/haxe/src/machinekit/hobbing/HobSpindle.hx (HobSpindle, as FlexsplineHobber installs it)",
      units: "mm; section x = radial, y = axial from the housing rear datum (tool face at 180) for cartridge parts, from the gauge face for the arbor",
      spindleInterface: spindle.interfaceName(),
      motor: {
        designation: motor.designation,
        ratedTorque: motor.ratedTorque,
        ratedRpm: motor.ratedSpeed * 60 / (2 * Math.PI),
        maxRpm: motor.maxSpeed * 60 / (2 * Math.PI),
        shaftDiameter: motor.shaftDiameter,
        shaftLength: motor.shaftLength,
        face: motor.bodyDiameter
      },
      layout: {
        shaftRear: HobSpindle.SHAFT_REAR,
        encoderLength: HobSpindle.ENCODER_LENGTH,
        encoderDiameter: HobSpindle.ENCODER_DIAMETER,
        encoderCounts: HobSpindle.ENCODER_COUNTS,
        pulleyFront: HobSpindle.pulleyFront(motor.shaftLength),
        pulleyWidth: HobSpindle.PULLEY_WIDTH,
        pulleyTeeth: HobSpindle.SPINDLE_TEETH,
        motorTeeth: HobSpindle.MOTOR_TEETH,
        centres: HobSpindle.centres(),
        toolFace: 180.0
      },
      arbor: {
        length: spindle.arbor.parameterNumber("height"),
        hobSeatDiameter: spindle.arbor.parameterNumber("outside"),
        hobSeatLength: spindle.arbor.parameterNumber("hobSeatLength"),
        hobCentre: spindle.arbor.parameterNumber("hobCentreOffset"),
        supportDiameter: spindle.arbor.parameterNumber("supportDiameter"),
        supportLength: spindle.arbor.parameterNumber("supportLength")
      },
      made: made,
      members: members,
      bom: bought
    };
    FileAccess.writeText(dir + "/spindle-package.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(data), "  "));
    println('wrote $dir: ${made.length} made parts, ${bought.length} BOM lines');
  }
}
