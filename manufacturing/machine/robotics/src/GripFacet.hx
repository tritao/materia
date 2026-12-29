package materia.machine.robotics;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;

/** Control ports and sensing/contact references for `GripFacet`. */
typedef GripInterfaceSpec = {
  openPort:String,
  closePort:String,
  graspSensor:String,
  contactConnector:String
}

/** Commissioned workpiece width envelope for `GripFacet`, in mm. */
typedef GripPartWidthRange = {
  minimumMm:Float,
  nominalMm:Float,
  maximumMm:Float
}

/** Finger pad geometry, friction and contact member declarations for `GripFacet`. */
typedef GripFingerSpec = {
  lengthMm:Float,
  padFrictionCoefficient:Float,
  padTorsionalFrictionMm:Float,
  padMembers:Array<String>,
  ?supportStep:Bool
}

/** Gripper jaws with `strokeMm` of travel, opened and closed through two ports. */
class GripFacet implements ComponentFacet {
  /** Grip force in N, when known. */
  public final forceN:Null<Float>;
  public final openPort:String;
  public final closePort:String;
  /** Joint-switch id within the assembly that owns this gripper. */
  public final graspSensor:String;
  /** Connector at the centre of the finger working zone. */
  public final contactConnector:String;
  /** Assumed blank-width range for which the physical jaw travel can close. */
  public final minimumPartWidthMm:Float;
  public final nominalPartWidthMm:Float;
  public final maximumPartWidthMm:Float;
  /** Usable finger length measured from the TCP toward the tool flange. */
  public final fingerLengthMm:Float;
  /** Assumed sliding friction coefficient of the replaceable finger pads. */
  public final fingerPadFrictionCoefficient:Float;
  /** Assumed torsional friction of the pads: friction torque about their normal per newton pressing them, mm. */
  public final fingerPadTorsionalFrictionMm:Float;
  /** Whether fingers have a physical support toe beneath the fingertip plane. */
  public final supportStep:Bool;
  /** Contact members in the containing gripper assembly, declared by its design. */
  public final padMembers:Array<String>;

  public function new(public final strokeMm:Float,
      forceN:Null<Float>,
      control:GripInterfaceSpec,
      partWidth:GripPartWidthRange,
      finger:GripFingerSpec) {
    this.forceN = forceN;
    this.openPort = control.openPort;
    this.closePort = control.closePort;
    this.graspSensor = control.graspSensor;
    this.contactConnector = control.contactConnector;
    this.minimumPartWidthMm = partWidth.minimumMm;
    this.nominalPartWidthMm = partWidth.nominalMm;
    this.maximumPartWidthMm = partWidth.maximumMm;
    this.fingerLengthMm = finger.lengthMm;
    this.fingerPadFrictionCoefficient = finger.padFrictionCoefficient;
    this.fingerPadTorsionalFrictionMm = finger.padTorsionalFrictionMm;
    this.supportStep = finger.supportStep ?? false;
    final padMembers = finger.padMembers;
    if (padMembers == null || padMembers.length == 0) throw "Gripper needs named contact members";
    this.padMembers = padMembers.copy();
  }

  public function check(component:MachineComponent):Void {
    component.port(openPort);
    component.port(closePort);
    if (graspSensor == null || graspSensor == "" || contactConnector == null
      || contactConnector == "" || !(minimumPartWidthMm > 0) || !(minimumPartWidthMm <= nominalPartWidthMm)
      || !(nominalPartWidthMm <= maximumPartWidthMm) || !(fingerLengthMm > 0) || !(fingerPadFrictionCoefficient > 0)
      || !(fingerPadTorsionalFrictionMm > 0)
      || !Math.isFinite(minimumPartWidthMm + nominalPartWidthMm + maximumPartWidthMm
      + fingerLengthMm + fingerPadFrictionCoefficient
      + fingerPadTorsionalFrictionMm)) {
      throw "Gripper needs a grasp sensor and contact frame";
    }
    component.connector(contactConnector);
  }

  public function describe():String return 'grip $strokeMm mm, $minimumPartWidthMm–$maximumPartWidthMm mm parts, '
    + '$forceN N, $openPort/$closePort, $graspSensor, ' + (supportStep
    ? 'with fingertip support toes' : 'flat fingers');

  /** The facet of this kind on `component`, or null. */
  public static function of(component:MachineComponent):Null<GripFacet> {
    for (facet in component.facets()) {
      if (facet is GripFacet) return facet;
    }
    return null;
  }
}
