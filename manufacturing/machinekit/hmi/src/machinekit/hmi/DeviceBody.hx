package machinekit.hmi;

import cadkit.modeling.Vector;
import machinekit.component.BomItem;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentPort;
import machinekit.component.IncludedInPurchase;
import machinekit.component.MachineComponent;

/**
 * One body of an expanded device. The first body is the purchase: it carries the device's bill-of-materials line, so the
 * BOM reads as it did before the device was split. Every other body is included in that purchase. Mass is the device's
 * declared mass shared out by volume.
 */
class DeviceBody extends MachineComponent {
  final spec:DeviceBodySpec;
  final purchase:HmiPart;
  final carriesPurchase:Bool;

  public function new(designation:String,
      description:String,
      material:String,
      spec:DeviceBodySpec,
      purchase:HmiPart,
      carriesPurchase:Bool,
      massKg:Float,
      centreOfMass:Vector,
      ?ports:Array<ComponentPort>) {
    super(designation, description, material, true);
    this.spec = spec;
    this.purchase = purchase;
    this.carriesPurchase = carriesPurchase;
    if (!carriesPurchase) addFacet(new IncludedInPurchase(purchase.bom.partNumber));
    declareMass(massKg, centreOfMass);
    if (ports != null) {
      for (port in ports) {
        // The body is built in the device's frame, so a port keeps the device's frame for its terminals.
        var conn = port.connector;
        if (conn != null && !connectors().any(c -> c.name == conn)) {
          var terminals = purchase.connector(conn);
          addConnector(terminals.name, terminals.role, terminals.frame);
        }
        addPort(port);
      }
    }
  }

  override function get_bom():BomItem return carriesPurchase ? purchase.bom : super.get_bom();

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> return spec.record(b);
}
