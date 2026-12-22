import machinekit.component.ComponentDetail.*;
import machinekit.component.MachineComponent;
import machinekit.component.SupplierCadComponent;
import machinekit.milling.ZppComponent;
import machinekit.motion.ScrewSupportUnit;

/** Purchased bearings and hardware remain distinct in Preview, with one conservative Envelope. */
class SupplierEnvelopeTests {
  public static function main():Void run();

  public static function run():Void {
    var imported = new SupplierCadComponent(ZppComponent.directory() + "/CV15075.stp",
      ZppComponent.hash("CV15075"),
      "CV15075-SUPPLIER-CAD",
      "ZPP CV15075 complete supplier STEP");
    try {
      var components:Array<MachineComponent> = [
        ScrewSupportUnit.model("BK12", "vallder"),
        ScrewSupportUnit.model("BF12", "vallder"),
        new ZppComponent("body"),
        new ZppComponent("positive-jaw"),
        imported
      ];
      for (component in components) {
        var preview = component.geometry(Preview);
        try {
          var envelope = component.geometry(Envelope);
          try {
            check(preview.valid() && preview.solidCount() > 1,
              component.designation + " preserves supplier assembly solids");
            check(envelope.valid() && envelope.solidCount() == 1, component.designation + " has one envelope solid");
            var actual = preview.shape.bounds(), outer = envelope.shape.bounds();
            var lo = actual.get_min(), hi = actual.get_max(), lower = outer.get_min(), upper = outer.get_max();
            check(lower.get_x() <= lo.get_x() + 1e-6 && lower.get_y() <= lo.get_y() + 1e-6
              && lower.get_z() <= lo.get_z() + 1e-6 && upper.get_x() >= hi.get_x() - 1e-6
              && upper.get_y() >= hi.get_y() - 1e-6 && upper.get_z() >= hi.get_z() - 1e-6,
              component.designation + " envelope contains the complete supplier assembly");
          } catch (error:Exception) {
            envelope.close();
            throw error;
          }
          envelope.close();
        } catch (error:Exception) {
          preview.close();
          throw error;
        }
        preview.close();
      }
    } catch (error:Exception) {
      imported.close();
      throw error;
    }
    imported.close();
    println("Supplier envelope checks passed");
  }

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
}
