package materia.machine.contracts;

import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ComponentView;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import materia.machine.contracts.ElectricalRatings.DcVoltage;
import materia.machine.contracts.ElectricalRatings.PhaseRmsCurrent;
import std.thread.Once;

enum MotorDriverFamily {
  Stepper;
  Servo;
}

enum MotorDriverControl {
  StepDir;
  Bus;
}

typedef MotorDriverRating = {
  final designation:String;
  final family:MotorDriverFamily;
  final control:MotorDriverControl;
  final minimumVoltage:Float;
  final maximumVoltage:Float;
  final maximumCurrent:Float;
  final efficiency:Float;
  final maximumMicrosteps:Int;
  final maximumStepRate:Float;
  /** Assumed drive position-loop frequency in Hz; zero for stepper drivers. */
  final positionLoopRate:Float;
  /** Explicit current-loop assumption; null when the drive has no stated slew basis. */
  final currentLoop:Null<{
    final bandwidthHz:Float;
    final source:String;
  }>;
  final width:Float;
  final height:Float;
  final depth:Float;
}

/** A motor amplifier and its settings. The generic envelopes and ratings are assumptions,
 * not verified product specifications. A stated voltage is used only without a wired supply.
 */
class MotorDriver extends MachineComponent {
  /** Leadshine EL7 servo drive catalogue: ratings and dimensions by model. */
  public static inline final LEADSHINE_EL7 =
    "https://www.leadshine.com/upfiles/downloads/9093d684c62d8b411035dfe209cdbb9d_1733988353259.pdf";
  static inline final EROB_INTEGRATED_AMPLIFIER = "EROB110I-INTEGRATED-AMP";
  static inline final EROB_SOURCE =
    "ZeroErr eRob110I-18EX V6 MC2E.DX drawing (eRob110H x x I-XX-18EX_V6_MC2E.DX.XX.pdf)";
  static inline final EROB_BUS_VOLTS = 48.0;
  static inline final EROB_BUS_TOLERANCE = 0.10;
  static inline final EROB_MOTOR_MAX_CURRENT = 56.7;

  static final table = Once<Catalog<MotorDriverRating>>();
  static final recipe = Once<ComponentType>();
  public final rating:MotorDriverRating;
  public final statedVoltage:Null<DcVoltage>;

  public static function catalog():Catalog<MotorDriverRating> {
    return table.get(() -> Catalog("motor driver",
      row -> row.designation,
      [
        {
          designation: "GENERIC-TMC2209",
          family: Stepper,
          control: StepDir,
          minimumVoltage: 5.0,
          maximumVoltage: 29.0,
          maximumCurrent: 2.0,
          efficiency: 0.95,
          maximumMicrosteps: 256,
          maximumStepRate: 250000.0,
          positionLoopRate: 0.0,
          currentLoop: null,
          width: 20.0,
          height: 16.0,
          depth: 12.0
        },
        {
          designation: "GENERIC-DM542",
          family: Stepper,
          control: StepDir,
          minimumVoltage: 18.0,
          maximumVoltage: 50.0,
          maximumCurrent: 3.0,
          efficiency: 0.95,
          maximumMicrosteps: 128,
          maximumStepRate: 200000.0,
          positionLoopRate: 0.0,
          currentLoop: null,
          width: 118.0,
          height: 75.0,
          depth: 34.0
        },
        {
          designation: "GENERIC-SERVO-AMP",
          family: Servo,
          control: Bus,
          minimumVoltage: 12.0,
          maximumVoltage: 60.0,
          maximumCurrent: 10.0,
          efficiency: 0.95,
          maximumMicrosteps: 1,
          maximumStepRate: 0.0,
          positionLoopRate: 4000.0,
          currentLoop: null,
          width: 100.0,
          height: 60.0,
          depth: 30.0
        },
        {
          designation: "GENERIC-AC-SERVO-AMP",
          family: Servo,
          control: Bus,
          minimumVoltage: 200.0,
          maximumVoltage: 400.0,
          maximumCurrent: 20.0,
          efficiency: 0.95,
          maximumMicrosteps: 1,
          maximumStepRate: 0.0,
          positionLoopRate: 4000.0,
          currentLoop: null,
          width: 120.0,
          height: 80.0,
          depth: 45.0
        },
        {
          designation: "GENERIC-400V-SERVO-AMP",
          family: Servo,
          control: Bus,
          minimumVoltage: 450.0,
          maximumVoltage: 680.0,
          maximumCurrent: 20.0,
          efficiency: 0.95,
          maximumMicrosteps: 1,
          maximumStepRate: 0.0,
          positionLoopRate: 4000.0,
          currentLoop: {
            bandwidthHz: 1000.0,
            source: "engineering assumption, generic drive; replace when a real drive is chosen; 1 kHz, conservative against the assumed 1–3 kHz commercial 400 V AC servo class"
          },
          width: 120.0,
          height: 80.0,
          depth: 45.0
        },
        {
          designation: EROB_INTEGRATED_AMPLIFIER,
          family: Servo,
          control: Bus,
          minimumVoltage: EROB_BUS_VOLTS * (1 - EROB_BUS_TOLERANCE),
          maximumVoltage: EROB_BUS_VOLTS * (1 + EROB_BUS_TOLERANCE),
          maximumCurrent: EROB_MOTOR_MAX_CURRENT,
          efficiency: 0.95,
          maximumMicrosteps: 1,
          maximumStepRate: 0.0,
          positionLoopRate: 4000.0,
          currentLoop: null,
          width: 110.0,
          height: 110.0,
          depth: 80.2
        },
        {
          designation: "GENERIC-LV-SERVO-AMP",
          family: Servo,
          control: Bus,
          minimumVoltage: 24.0,
          maximumVoltage: 60.0,
          maximumCurrent: 150.0,
          efficiency: 0.95,
          maximumMicrosteps: 1,
          maximumStepRate: 0.0,
          positionLoopRate: 4000.0,
          currentLoop: {
            bandwidthHz: 1000.0,
            source: "engineering assumption, generic drive; replace when a real drive is chosen; 1 kHz, conservative against the assumed 1–3 kHz commercial LV servo class"
          },
          width: 120.0,
          height: 70.0,
          depth: 45.0
        },
        {
          designation: "LEADSHINE-EL7-EC1500N",
          family: Servo,
          control: Bus,
          minimumVoltage: 200 * Math.sqrt(2),
          maximumVoltage: 240 * Math.sqrt(2),
          maximumCurrent: 31.1,
          efficiency: 0.95,
          maximumMicrosteps: 1,
          maximumStepRate: 0.0,
          positionLoopRate: 4000.0,
          currentLoop: null,
          width: 80.0,
          height: 175.0,
          depth: 179.0
        }
      ],
      row -> if (row.designation == EROB_INTEGRATED_AMPLIFIER)({
        source: EROB_SOURCE + "; the loop rate and efficiency are assumed",
        standard: null,
        standardEdition: null,
        dimensionKind: Nominal,
        conformance: NominalEnvelope
      }) else if (row.designation.startsWith("LEADSHINE-"))({
        source: LEADSHINE_EL7,
        standard: null,
        standardEdition: null,
        dimensionKind: Nominal,
        conformance: NominalEnvelope,
        verifiedFields: ["minimumVoltage", "maximumVoltage", "maximumCurrent", "width", "height", "depth"]
      }) else ({
        source: "Assumed generic driver class; ratings and envelope are unverified",
        standard: null,
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: GenericApproximation
      })));
  }

  public function new(designation:String,
      public final current:PhaseRmsCurrent,
      public final microsteps:Int = 1,
      ?statedVoltage:DcVoltage) {
    final row = catalog().get(designation);
    if (!(current.amps() > 0 && current.amps() <= row.maximumCurrent)
      || !Math.isFinite(current.amps())) {
      throw 'Driver "$designation" current must be positive and within its rating';
    }
    if (microsteps < 1 || microsteps > row.maximumMicrosteps || (microsteps & (microsteps - 1))
      != 0) {
      throw 'Driver "$designation" needs a supported power-of-two microstep setting';
    }
    if (row.family == Servo && microsteps != 1) throw "A servo driver has no microstep setting";
    if (statedVoltage != null) validateVoltage(row, statedVoltage);
    super('$designation-${Dimension.format(current.amps())}A-M$microsteps' + (statedVoltage
      == null ? "-WIRED" : '-${Dimension.format(statedVoltage.volts())}V'),
      '$designation motor driver, ${Dimension.format(row.maximumCurrent)} A rms maximum',
      "aluminium 6061");
    this.rating = row;
    this.statedVoltage = statedVoltage;
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({
      name: "power",
      kind: ElectricalPower,
      role: Consumer,
      iface: Unspecified,
      required: statedVoltage == null
    });
    addPort({name: "motor", kind: ElectricalPower, role: Supply, iface: Unspecified, required: false});
    addPort({
      name: row.control == StepDir ? "step-dir" : "bus",
      kind: Signal,
      role: Consumer,
      iface: Unspecified,
      required: false
    });
  }

  override public function motorDriver():Null<MotorDriver> return this;

  public static function validateVoltage(row:MotorDriverRating, voltage:DcVoltage):Void {
    if (!Math.isFinite(voltage.volts()) || voltage.volts() < row.minimumVoltage || voltage.volts() > row.maximumVoltage)
      throw 'Driver "${row.designation}" supply is outside ${row.minimumVoltage}–${row.maximumVoltage} V';
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.motor-driver",
      [
        ComponentRecipeSupport.catalog("designation", catalog(), "GENERIC-TMC2209"),
        ComponentRecipeSupport.scalar("current", 1.68, 0.001),
        ComponentRecipeSupport.count("microsteps", 1),
        ComponentRecipeSupport.flag("wiredSupply", true),
        ComponentRecipeSupport.scalar("voltage", 24, 0.001)
      ],
      v -> MotorDriver(v.token("designation"),
      PhaseRmsCurrent(v.number("current")),
      v.integer("microsteps"),
      v.boolean("wiredSupply") ? null : DcVoltage(v.number("voltage"))),
      false, {bomExcludedInputs: ["current", "microsteps", "wiredSupply", "voltage"]}).numbered(v -> {
        final model = v.token("designation");
        return model.startsWith("GENERIC-")
          ? "DRIVER-ASSUMED-" + model.removePrefix("GENERIC-") : model;
      }).procured(_ -> Buy(null, null, null)).requiring(v -> {
      final row = catalog().get(v.token("designation"));
      final req = Procurement.ProcurementCodec.requirement;
      final choice = Procurement.ProcurementCodec.choice;
      final terms = [
        choice("family", '${row.family}'),
        choice("control", '${row.control}'),
        req("minimumVoltage", "V", null, row.minimumVoltage),
        req("maximumVoltage", "V", row.maximumVoltage),
        req("maximumCurrent", "A rms", row.maximumCurrent)
      ];
      if (row.positionLoopRate > 0) terms.push(req("positionLoopRate", "Hz", row.positionLoopRate));
      return terms;
    }));
  }

  override public function componentType():Null<ComponentType> return isExactly(MotorDriver) ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setToken("designation",
    rating.designation).setNumber("current",
    current.amps()).setInteger("microsteps",
    microsteps).setBoolean("wiredSupply",
    statedVoltage == null).setNumber("voltage",
    statedVoltage?.volts() ?? 24).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? DeviceHousing.envelope(b, rating.width, rating.height,
      rating.depth) : DeviceHousing.panelModule(b, rating.width, rating.height, rating.depth, {
        fins: 7,
        terminals: 6
      });
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);

  override public function presentationView():Null<ComponentView> return DeviceHousing.panelView();
}
