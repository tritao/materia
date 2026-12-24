package machinekit.power;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentParameterType;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValue;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** What a `PowerSwitch` does to the power it passes. */
enum PowerSwitchKind {
  /** A hand-worked main switch that disconnects the circuit. */
  Isolator;
  /** A relay for power: its coil (`control`) closes it, and it drops open when the coil is not held. */
  Contactor;
  /** A thyristor phase-angle regulator: its `control` set point sets the share of each mains half-wave it passes. */
  PhaseAngleRegulator;
}

/**
 * A DIN-rail device in a mains circuit: power comes in at `line` and leaves at `load` (a pass-through of the service
 * network), rated for a current at a voltage. A contactor's coil and a regulator's set point come in at `control`.
 * Sizes are typical module widths, assumed.
 */
class PowerSwitch extends MachineComponent {
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public final kind:PowerSwitchKind;
  public final ratedCurrent:Float;
  public final ratedVoltage:Float;
  public final width:Float;
  public final height:Float;
  public final depth:Float;

  public function new(kind:PowerSwitchKind, ratedCurrent:Float, ratedVoltage:Float = 240) {
    if (!(ratedCurrent > 0) || !Math.isFinite(ratedCurrent) || !(ratedVoltage > 0) || !Math.isFinite(ratedVoltage))
      throw "A power switch needs a finite positive current and voltage rating";
    var name = switch kind {
      case Isolator: "Main isolator switch";
      case Contactor: "Contactor";
      case PhaseAngleRegulator: "Phase-angle power regulator";
    };
    super(numberFor(kind, ratedCurrent, ratedVoltage),
      '$name, ${Dimension.format(ratedCurrent)} A ${Dimension.format(ratedVoltage)} V', "plastic");
    this.kind = kind;
    this.ratedCurrent = ratedCurrent;
    this.ratedVoltage = ratedVoltage;
    // Module widths of 18 mm: a 2-module isolator, a 3-module contactor; a regulator is a heatsinked block.
    width = switch kind {
      case Isolator: 36.0;
      case Contactor: 54.0;
      case PhaseAngleRegulator: 100.0;
    };
    height = switch kind {
      case PhaseAngleRegulator: 120.0;
      case _: 90.0;
    };
    depth = switch kind {
      case PhaseAngleRegulator: 110.0;
      case _: 70.0;
    };
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "line", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: true});
    addPort({name: "load", kind: ElectricalPower, role: Supply, iface: Unspecified, required: false});
    addBridge("line", "load");
    if (kind != Isolator) addPort({name: "control", kind: Signal, role: Consumer, iface: Unspecified, required: true});
  }

  static function kindFromToken(token:String):PowerSwitchKind return switch token {
    case "isolator": Isolator;
    case "phase-angle-regulator": PhaseAngleRegulator;
    case _: Contactor;
  };

  static function kindToken(kind:PowerSwitchKind):String return switch kind {
    case Isolator: "isolator";
    case Contactor: "contactor";
    case PhaseAngleRegulator: "phase-angle-regulator";
  };

  static function numberFor(kind:PowerSwitchKind, ratedCurrent:Float, ratedVoltage:Float):String {
    var label = switch kind {
      case Isolator: "ISOLATOR";
      case Contactor: "CONTACTOR";
      case PhaseAngleRegulator: "SCR-REGULATOR";
    };
    return '$label-${Dimension.format(ratedCurrent)}A-${Dimension.format(ratedVoltage)}V';
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.power.power-switch", [
      ComponentRecipeSupport.choice("kind", ["isolator", "contactor", "phase-angle-regulator"], "contactor"),
      new ComponentParameter("ratedCurrent", ComponentParameterType.Scalar, ComponentValue.Number(25), "A", 0.001),
      new ComponentParameter("ratedVoltage", ComponentParameterType.Scalar, ComponentValue.Number(240), "V", 0.001)
    ], v -> new PowerSwitch(kindFromToken(v.token("kind")), v.number("ratedCurrent"), v.number("ratedVoltage")))
      .numbered(v -> numberFor(kindFromToken(v.token("kind")), v.number("ratedCurrent"), v.number("ratedVoltage")))
      .procured(_ -> Buy(null, null, null))
      .requiringInputs(["kind", "ratedVoltage"], ["ratedCurrent"], []));
  }

  override public function componentType():Null<ComponentType>
    return isExactly(PowerSwitch) ? recipeType() : null;

  override public function values():ComponentValues return new ComponentValues()
    .setToken("kind", kindToken(kind))
    .setNumber("ratedCurrent", ratedCurrent)
    .setNumber("ratedVoltage", ratedVoltage)
    .setToken("material", materialSpec());

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Body");
}
