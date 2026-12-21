package machinekit.motion;

import cadkit.modeling.Part;
import machinekit.catalog.Catalog;
import machinekit.catalog.CatalogMetadata.Conformance;
import machinekit.catalog.CatalogMetadata.DimensionKind;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

enum MotorDriverFamily {
  Stepper;
  Servo;
}

enum MotorDriverControl {
  StepDir;
  Bus;
}

typedef MotorDriverRating = {
  var designation:String;
  var family:MotorDriverFamily;
  var control:MotorDriverControl;
  var minimumVoltage:Float;
  var maximumVoltage:Float;
  var maximumCurrent:Float;
  var efficiency:Float;
  var maximumMicrosteps:Int;
  var maximumStepRate:Float;
  /** Assumed drive position-loop frequency in Hz; zero for stepper drivers. */
  var positionLoopRate:Float;
  /** Explicit current-loop assumption; null when the drive has no stated slew basis. */
  var currentLoop:Null<{bandwidthHz:Float, source:String}>;
  var width:Float;
  var height:Float;
  var depth:Float;
}

/** A motor amplifier and its settings. The generic envelopes and ratings are assumptions,
 * not verified product specifications. A stated voltage is used only without a wired supply.
 */
class MotorDriver extends MachineComponent {
  /** Leadshine EL7 servo drive catalogue: ratings and dimensions by model. */
  public static inline final LEADSHINE_EL7 =
    "https://www.leadshine.com/upfiles/downloads/9093d684c62d8b411035dfe209cdbb9d_1733988353259.pdf";
  static final table = new machinekit.cache.Once<Catalog<MotorDriverRating>>();
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public final rating:MotorDriverRating;
  public final current:machinekit.power.PhaseRmsCurrent;
  public final microsteps:Int;
  public final statedVoltage:Null<machinekit.power.DcVoltage>;

  public static function catalog():Catalog<MotorDriverRating> {
    return table.get(() -> new Catalog("motor driver",
      row -> row.designation,
      [{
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
    // The amplifier built into the eRob 110 actuator (ErobActuatorData): the 48 V bus band and the motor's peak current.
    designation: ErobActuatorData.INTEGRATED_AMPLIFIER,
      family: Servo,
      control: Bus,
      minimumVoltage: ErobActuatorData.BUS_VOLTS * (1 - ErobActuatorData.BUS_TOLERANCE),
      maximumVoltage: ErobActuatorData.BUS_VOLTS * (1 + ErobActuatorData.BUS_TOLERANCE),
      maximumCurrent: ErobActuatorData.MOTOR_MAX_CURRENT,
      efficiency: 0.95,
      maximumMicrosteps: 1,
      maximumStepRate: 0.0,
      positionLoopRate: 4000.0,
      currentLoop: null,
      width: 110.0,
      height: 110.0,
      depth: 80.2},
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
      // Leadshine's EtherCAT servo drive for 200–240 VAC mains: the bus is the rectified line's peak, 283–339 V.
      // Maximum current is the peak output; efficiency and the position loop rate are not published (assumed).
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
      }],
      row -> row.designation == ErobActuatorData.INTEGRATED_AMPLIFIER ? ({
        source: ErobActuatorData.SOURCE + "; the loop rate and efficiency are assumed",
        standard: null,
        standardEdition: null,
        dimensionKind: Nominal,
        conformance: NominalEnvelope
      }) : StringTools.startsWith(row.designation, "LEADSHINE-") ? ({
        source: LEADSHINE_EL7,
        standard: null,
        standardEdition: null,
        dimensionKind: Nominal,
        conformance: NominalEnvelope,
        verifiedFields: ["minimumVoltage", "maximumVoltage", "maximumCurrent", "width", "height", "depth"]
      }) : ({
        source: "Assumed generic driver class; ratings and envelope are unverified",
        standard: null,
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: GenericApproximation
      })));
  }

  public function new(designation:String,
      current:machinekit.power.PhaseRmsCurrent,
      microsteps:Int = 1,
      ?statedVoltage:machinekit.power.DcVoltage) {
    var row = catalog().get(designation);
    if (!(current.amps() > 0 && current.amps() <= row.maximumCurrent)
      || !Math.isFinite(current.amps())) throw 'Driver "$designation" current must be positive and within its rating';
    if (microsteps < 1 || microsteps > row.maximumMicrosteps || (microsteps & (microsteps - 1))
      != 0) throw 'Driver "$designation" needs a supported power-of-two microstep setting';
    if (row.family == Servo && microsteps != 1) throw "A servo driver has no microstep setting";
    if (statedVoltage != null) validateVoltage(row, statedVoltage);
    super('$designation-${Dimension.format(current.amps())}A-M$microsteps' + (statedVoltage
      == null ? "-WIRED" : '-${Dimension.format(statedVoltage.volts())}V'),
      '$designation motor driver, ${Dimension.format(row.maximumCurrent)} A rms maximum',
      "aluminium 6061");
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    this.rating = row;
    this.current = current;
    this.microsteps = microsteps;
    this.statedVoltage = statedVoltage;
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "power",
      kind: ElectricalPower, role: Consumer, iface: Unspecified, required: statedVoltage == null});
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

  public static function validateVoltage(row:MotorDriverRating, voltage:machinekit.power.DcVoltage):Void {
    if (!Math.isFinite(voltage.volts()) || voltage.volts() < row.minimumVoltage || voltage.volts() > row.maximumVoltage)
      throw 'Driver "${row.designation}" supply is outside ${row.minimumVoltage}–${row.maximumVoltage} V';
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.motion.motor-driver",
      [
        ComponentRecipeSupport.catalog("designation", catalog(), "GENERIC-TMC2209"),
        ComponentRecipeSupport.scalar("current", 1.68, 0.001),
        ComponentRecipeSupport.count("microsteps", 1),
        ComponentRecipeSupport.flag("wiredSupply", true),
        ComponentRecipeSupport.scalar("voltage", 24, 0.001)
      ],
      v -> new MotorDriver(v.token("designation"),
      new machinekit.power.PhaseRmsCurrent(v.number("current")),
      v.integer("microsteps"),
      v.boolean("wiredSupply") ? null : new machinekit.power.DcVoltage(v.number("voltage"))),
      false,
      false,
      ["current", "microsteps", "wiredSupply", "voltage"]).numbered(v -> {
        var model = v.token("designation");
        return StringTools.startsWith(model, "GENERIC-")
          ? "DRIVER-ASSUMED-" + model.substr("GENERIC-".length) : model;
      }).procured(_ -> Buy(null, null, null)).requiring(v -> {
      var row = catalog().get(v.token("designation"));
      var req = machinekit.component.Procurement.ProcurementCodec.requirement;
      var choice = machinekit.component.Procurement.ProcurementCodec.choice;
      var terms = [
        choice("family", Std.string(row.family)),
        choice("control", Std.string(row.control)),
        req("minimumVoltage", "V", null, row.minimumVoltage),
        req("maximumVoltage", "V", row.maximumVoltage),
        req("maximumCurrent", "A rms", row.maximumCurrent)
      ];
      if (row.positionLoopRate > 0) terms.push(req("positionLoopRate", "Hz", row.positionLoopRate));
      return terms;
    }));
  }

  override public function componentType():Null<ComponentType> return Std.isExactType(this,
    MotorDriver) ? recipeType() : null;
  override public function values():ComponentValues return new ComponentValues().setToken("designation",
    rating.designation).setNumber("current",
    current.amps()).setInteger("microsteps",
    microsteps).setBoolean("wiredSupply",
    statedVoltage == null).setNumber("voltage",
    statedVoltage == null ? 24 : statedVoltage.volts()).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  /** A finned heat-sink body with its screw terminals along the top (`DeviceHousing.panelModule`); the envelope box sets the mass. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    return detail == Envelope ? machinekit.power.DeviceHousing.envelope(b, rating.width, rating.height,
      rating.depth) : machinekit.power.DeviceHousing.panelModule(b, rating.width, rating.height, rating.depth, {
        fins: 7,
        terminals: 6
      });
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);

  override public function presentationView():Null<machinekit.component.ComponentView> return machinekit.power
    .DeviceHousing.panelView();

}
