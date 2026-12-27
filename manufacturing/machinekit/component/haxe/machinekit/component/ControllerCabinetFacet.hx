package machinekit.component;

import materia.project.CabinetKind;

/** Marks a component as a physical controller cabinet with typed signal and analog I/O terminals. */
class ControllerCabinetFacet implements ComponentFacet {
  public final kind:CabinetKind;
  public final analogInputs:Int;
  public final analogOutputs:Int;
  final generalOutputs:Array<String>;

  public function new(kind:CabinetKind, analogInputs:Int, analogOutputs:Int, generalOutputs:Array<String>) {
    this.kind = kind;
    this.analogInputs = analogInputs;
    this.analogOutputs = analogOutputs;
    this.generalOutputs = generalOutputs.copy();
  }

  /** Whether `port` is an analog terminal; every other signal terminal is digital. */
  public function analogTerminal(port:String):Bool {
    for (i in 0...analogInputs) {
      if (port == 'analogInput${i + 1}') return true;
    }
    for (i in 0...analogOutputs) {
      if (port == 'analogOutput${i + 1}') return true;
    }
    return false;
  }

  /** General signal terminals, distinct from drive references and valve coil outputs. */
  public function signalOutputs():Array<String>
    return generalOutputs.concat([for (i in 0...analogOutputs) 'analogOutput${i + 1}']);

  public function check(component:MachineComponent):Void {}

  public function describe():String return 'controller cabinet $kind';

  public static function of(component:MachineComponent):Null<ControllerCabinetFacet> {
    for (facet in component.facets()) {
      if (facet is ControllerCabinetFacet) return facet;
    }
    return null;
  }
}
