package machinekit.assembly;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.motion.AxisMotor;
import machinekit.motion.LeadshineServo;
import machinekit.motion.MotorFlange;
import machinekit.motion.NemaStepper;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;

typedef ProfilePlateMount = {
  var systemId:String;
  var railSpacing:Float;
  var alongPitch:Float;
  var holeDiameter:Float;
}

/**
 * A flat plate a flanged motor bolts to, for any motor with a declared `MotorFlange`: a pilot hole and clearance
 * holes on the flange's pattern. Screws go through the plate into a tapped flange; a drilled flange takes through
 * bolts and nuts. Optionally drilled for T-slot profile rails on its far face. Its back at z=0 mates to the motor face.
 */
class MotorPlate extends MachineComponent {
  public static inline final MINIMUM_ENGAGEMENT_DIAMETERS:Float = 1.3;
  public static inline final TIP_CLEARANCE:Float = 0.5;
  public final motor:MachineComponent;
  public final flange:MotorFlange;
  final axis:AxisMotor;
  public final thickness:Float;
  public final size:Float;
  public final margin:Float;
  final profileMount:Null<ProfilePlateMount>;
  static final recipe = new machinekit.cache.Once<ComponentType>();

  public function new(motor:MachineComponent, thickness:Float, margin:Float = 10, ?profileMount:ProfilePlateMount) {
    if (!Math.isFinite(thickness) || thickness <= 0
      || !Math.isFinite(margin) || margin < 0) {
      throw "Motor plate needs a positive thickness and nonnegative margin";
    }
    var axis = AxisMotor.of(motor), flange = axis.flange;
    if (flange.thread == null && flange.screw == null && !(flange.holeDiameter
      > 0)) {
      throw 'Motor ${motor.designation} flange declares neither a thread nor clearance holes';
    }
    var plateSize = flange.face + 2 * margin;
    if (!Math.isFinite(plateSize)) throw "Motor plate size must be finite";
    if (profileMount != null) validateProfileMount(flange, boltRadius(flange), plateSize, profileMount);
    super(machinekit.component.PartNumbers.bounded('PLATE-${motor.designation}-${Dimension.format(thickness)}' + (margin
      == 10 ? "" : "-W" + Dimension.format(plateSize)) + (profileMount == null ? ""
      : '-${profileMount.systemId}-${profileMount.railSpacing}x${profileMount.alongPitch}-D${profileMount.holeDiameter}')),
      'Motor plate for ${motor.designation}',
      "aluminium 6061");
    this.motor = motor;
    this.axis = axis;
    this.flange = flange;
    this.thickness = thickness;
    this.margin = margin;
    this.profileMount = profileMount == null ? null : {
      systemId: profileMount.systemId,
      railSpacing: profileMount.railSpacing,
      alongPitch: profileMount.alongPitch,
      holeDiameter: profileMount.holeDiameter
    };
    size = plateSize;
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
    addConnector("motor", Mount, AssemblyFrames.axial(0, 0, 0));
    var i = 1;
    for (point in flange.holes) addConnector('bolt${i++}', Face, AssemblyFrames.axial(point.x, point.y, thickness));
    // Behind a drilled flange, where the nut's washer seats against it.
    if (MotorBoltStack.drilled(flange) && flange.flangeThickness > 0) {
      i = 1;
      for (point in flange.holes) {
        addConnector('nutSeat${i++}', Face,
          AssemblyFrames.axial(point.x, point.y, -flange.flangeThickness));
      }
    }
    i = 1;
    for (point in profileHolePositions()) {
      addConnector('profileBolt${i++}',
        Face,
        AssemblyFrames.axial(point.x, point.y, thickness));
    }
  }

  /** Parallel extrusion rails run along local Y, on the plate's +Z face.
   * Grid spacing is a nominal interface candidate, not supplier fit certification.
   */
  static function validateProfileMount(flange:MotorFlange, motorRadius:Float, size:Float, m:ProfilePlateMount):Void {
    var pitch = switch m.systemId {
      case "TSLOT-30-SLOT8":
        30.0;
      case "TSLOT-40-SLOT8":
        40.0;
      default:
        throw "Unsupported profile mounting system";
    };
    if (!Math.isFinite(m.railSpacing + m.alongPitch + m.holeDiameter) || m.railSpacing <= 0 || m.alongPitch <= 0
      || m.holeDiameter <= 0 || Math.abs(m.railSpacing / pitch - Math.fround(m.railSpacing / pitch))
      > 0.000001) {
      throw "Profile rail spacing must be a positive multiple of its grid pitch";
    }
    var radius = m.holeDiameter / 2;
    if (Math.max(m.railSpacing, m.alongPitch) / 2 + radius + 2 > size / 2 || m.alongPitch
      < m.holeDiameter + 2) {
      throw "Profile holes need 2 mm edge and inter-hole ligaments; increase plate margin";
    }
    // Reserve a clear passage between the nominal rail bodies for the motor pilot/shaft.
    if (m.railSpacing - pitch < flange.pilotDiameter + 0.2) throw "Profile rails obstruct the motor pilot passage";
    for (x in [-m.railSpacing / 2, m.railSpacing / 2]) {
      for (y in [-m.alongPitch / 2, m.alongPitch / 2]) {
        if (Math.sqrt(x * x + y * y)
          < radius + (flange.pilotDiameter + 0.2) / 2 + 2) {
          throw "Profile hole overlaps motor pilot clearance";
        }
        for (p in flange.holes) {
          if (Math.sqrt((x - p.x) * (x - p.x) + (y - p.y) * (y - p.y))
            < radius + motorRadius + 2) {
            throw "Profile hole overlaps a motor mounting hole";
          }
        }
      }
    }
  }
  public function profileHolePositions():Array<{x:Float, y:Float}> {
    var m = profileMount;
    if (m == null) return [];
    return [for (x in [-m.railSpacing / 2, m.railSpacing / 2]) for (y in [-m.alongPitch / 2, m.alongPitch / 2]) {
      x: x, y: y
    }];
  }
  /** Plate-side radius of a motor bolt hole: the clearance of the flange's screw. */
  static function boltRadius(flange:MotorFlange):Float {
    final size = flange.thread ?? flange.screw ?? throughSize(flange);
    return SocketHeadCapScrew.catalog().get(size).clearanceMedium / 2;
  }

  /** The largest metric screw size a drilled flange's holes clear. */
  static function throughSize(flange:MotorFlange):String {
    var best:Null<String> = null, bestDiameter = 0.0;
    for (size in SocketHeadCapScrew.catalog().designations().copy()) {
      var spec = SocketHeadCapScrew.catalog().get(size);
      if (spec.clearanceMedium <= flange.holeDiameter && spec.diameter > bestDiameter) {
        best = size;
        bestDiameter = spec.diameter;
      }
    }
    if (best == null) throw "Motor flange holes clear no catalogue screw";
    return best;
  }

  /** The motors a saved plate can name: NEMA stepper variants and Leadshine servos. */
  static function motorModels():Array<String> return NemaStepper.variantCatalog().designations()
    .concat(LeadshineServo.catalog().designations().copy());

  static function namedMotor(model:String):MachineComponent return LeadshineServo.catalog().exists(model)
    ? LeadshineServo.model(model) : NemaStepper.model(model);

  function motorModel():Null<String> {
    final stepper = motor as? NemaStepper;
    if (stepper != null) {
      return stepper.componentType() == NemaStepper.namedRecipeType() ? stepper.variant.designation : null;
    }
    if (motor is LeadshineServo) return motor.rating.designation;
    return null;
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.assembly.motor-plate", [
      P.choice("motor", motorModels(), "17HS19-1684S1"),
      P.length("thickness", 6),
      P.length("margin", 10),
      P.choice("profileSystem", ["None", "TSLOT-30-SLOT8", "TSLOT-40-SLOT8"], "None"),
      P.length("railSpacing", 0),
      P.length("alongPitch", 0),
      P.length("profileHoleDiameter", 0)
    ], v -> {
      var mount:Null<ProfilePlateMount> = null;
      if (v.token("profileSystem") == "None") {
        if (v.number("railSpacing") != 0 || v.number("alongPitch") != 0
          || v.number("profileHoleDiameter") != 0) {
          throw "Profile hole dimensions require a profile mounting system";
        }
      } else {
        mount = {
          systemId: v.token("profileSystem"),
          railSpacing: v.number("railSpacing"),
          alongPitch: v.number("alongPitch"),
          holeDiameter: v.number("profileHoleDiameter")
        };
      }
      return new MotorPlate(namedMotor(v.token("motor")), v.number("thickness"), v.number("margin"), mount);
    }).numbered(v -> 'MOTOR-PLATE-${v.token("motor")}-T${Dimension.format(v.number("thickness"))}'
      + (v.token("profileSystem") == "None" ? "" : '-${v.token("profileSystem")}')));
  }
  override public function componentType():Null<ComponentType> return motorModel() != null ? recipeType() : null;
  override public function values():ComponentValues {
    var model = motorModel();
    if (model == null) throw "Custom/generic motor plate requires an explicit interface recipe";
    var m = profileMount;
    return new ComponentValues().setToken("motor",
      model).setNumber("thickness", thickness).setNumber("margin", margin).setToken("profileSystem",
      m?.systemId ?? "None").setNumber("railSpacing",
      m?.railSpacing ?? 0).setNumber("alongPitch",
      m?.alongPitch ?? 0).setNumber("profileHoleDiameter",
      m?.holeDiameter ?? 0).setToken("material",
      materialSpec());
  }

  /** The motor screws into a tapped flange, by the MotorShaftBearings rule: 0.5 mm tip clearance and at least 1.3 diameters of engagement. */
  public function mountScrew():SocketHeadCapScrew {
    if (flange.thread != null) {
      var depth:Float = flange.threadDepth ?? 0;
      var screw = SocketHeadCapScrew.metric(flange.thread, Math.ffloor(thickness + depth - TIP_CLEARANCE));
      if (screw.length - thickness
        < MINIMUM_ENGAGEMENT_DIAMETERS * screw.diameter) {
        throw "Mount screw engagement is too short";
      }
      return screw;
    }
    throw "A drilled motor flange needs through bolts and nuts";
  }

  public function pilotBoreDiameter():Float return flange.pilotDiameter + 0.2;
  public function boltBoreDiameter():Float return 2 * boltRadius(flange);

  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var plate = b.label(b.boxBetween(-size / 2, size / 2, -size / 2, size / 2, 0, thickness), "Plate");
    if (detail == Envelope) return plate;
    var holes = [machinekit.component.MountingHoles.bore("pilot", pilotBoreDiameter(), thickness)]
      .concat(machinekit.component.MountingHoles.clearance([for (p in flange.holes) {x: p.x, y: p.y}],
      boltBoreDiameter(), thickness));
    var m = profileMount;
    if (m != null) {
      holes = holes.concat(machinekit.component.MountingHoles.clearance([for (p in profileHolePositions()) {
        x: p.x,
        y: p.y
      }], m.holeDiameter, thickness, "profile"));
    }
    return b.label(b.holes(plate, holes), "Motor holes");
  }
}
