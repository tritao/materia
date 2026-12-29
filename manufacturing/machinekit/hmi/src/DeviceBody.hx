package machinekit.hmi;

import machinekit.component.BomItem;
import machinekit.component.ComponentDetail;
import machinekit.component.IncludedInPurchase;
import machinekit.component.MachineComponent;
import materia.cad.modeling.Vector;

/** Mass and centre of mass for an expanded device body. */
typedef DeviceBodyMass = {
  massKg:Float,
  centreOfMass:Vector
}

/**
 * One body of an expanded device. The first body is the purchase: it carries the device's bill-of-materials line, so the
 * BOM reads as it did before the device was split. Every other body is included in that purchase. Mass is the device's
 * declared mass shared out by volume.
 */
class DeviceBody extends MachineComponent {

  public function new(designation:String,
      final spec:DeviceBodySpec,
      final purchase:HmiPart,
      final carriesPurchase:Bool,
      mass:DeviceBodyMass) {
    super(designation, spec.label, spec.material, true);
    if (!carriesPurchase) addFacet(IncludedInPurchase(purchase.bom.partNumber));
    declareMass(mass.massKg, mass.centreOfMass);
    for (port in spec.ports) {
      // The body is built in the device's frame, so a port keeps the device's frame for its terminals.
      final conn = port.connector;
      if (conn != null && !connectors().any(c -> c.name == conn)) {
        final terminals = purchase.connector(conn);
        addConnector(terminals.name, terminals.role, terminals.frame);
      }
      addPort(port);
    }
  }

  override function get_bom():BomItem return carriesPurchase ? purchase.bom : super.get_bom();

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> return spec.record(b);
}
