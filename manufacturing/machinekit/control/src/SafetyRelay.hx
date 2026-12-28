package machinekit.control;

import machinekit.component.AssumedCatalogComponent;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineIo;
import materia.assembly.AssemblyFrames as F;

/** Assumed catalogue-class dual-channel safety relay with delayed contacts. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class SafetyRelay extends AssumedCatalogComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.quantity("supplyVoltage", 24, "V"),
    P.quantity("stopDelay", 2, "s"),
    P.count("immediateContacts", 2),
    P.count("delayedContacts", 2),
    P.length("width", 45),
    P.length("depth", 120),
    P.length("height", 100)
  ];
  public function new(?v:ComponentValues) {
    super("safety-relay", "dual-channel safety relay with delayed contacts", "device housing", inputs(), v);
    positive(["supplyVoltage", "stopDelay", "width", "depth", "height"]);
    require(parameterCount("immediateContacts") > 0 && parameterCount("delayedContacts") > 0,
      "relay needs immediate and delayed contacts");
    addConnector("din", Mount, F.translation(0, 0, 0));
    for (i in 1...3) {
      addPort({
        name: "safety_input" + i,
        kind: Signal,
        role: Consumer,
        iface: Plug("24V", 1),
        required: true
      });
    }
    for (i in 0...parameterCount("immediateContacts")) {
      addPort({
        name: "immediate" + (i + 1),
        kind: Signal,
        role: Supply,
        iface: Plug("dry-contact", 2),
        required: true
      });
    }
    for (i in 0...parameterCount("delayedContacts")) {
      addPort({
        name: "delayed" + (i + 1),
        kind: Signal,
        role: Supply,
        iface: Plug("dry-contact", 2),
        required: true
      });
    }
    addPort({name: "feedback_loop", kind: Signal, role: Consumer, iface: Plug("dry-contact", 2), required: true});
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.control.safety-relay",
      inputs(),
      v -> SafetyRelay(v)).numbered(v -> 'SAFETY-RELAY-ASSUMED-${Dimension.format(v.number("supplyVoltage"))}V-'
      + '${Dimension.format(v.number("stopDelay"))}S-${v.integer("immediateContacts")}I-${v.integer("delayedContacts")}D')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["supplyVoltage"], [
        "immediateContacts",
        "delayedContacts"
      ], ["stopDelay"]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /** A housing, not a solid block: mass from the envelope at an assumed effective density. */
  override function effectiveDensity():Null<Float> return machinekit.component.EffectiveDensities.DinRailElectronics;

  override public function presentationView():Null<machinekit.component.ComponentView> return machinekit.power.DinRailDevice
    .view();

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    return detail == Envelope ? machinekit.power.DeviceHousing.envelope(b, n("width"), n("depth"),
      n("height")) : machinekit.power.DinRailDevice.record(b, n("width"), n("depth"), n("height"));
  }
  override public function io():MachineIo return {inputs: ["healthy"], outputs: [], analogOutputs: []};

}
