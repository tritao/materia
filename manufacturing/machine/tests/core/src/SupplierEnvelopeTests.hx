import materia.cad.Shape;
import materia.machine.catalog.SupplierLibraries;
import materia.machine.component.ComponentDetail.Envelope;
import materia.machine.component.ComponentDetail.Preview;
import materia.machine.component.MachineComponent;
import materia.machine.component.SupplierCadComponent;
import materia.machine.milling.ZppComponent;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.VallderSupportData;
import std.text.StringBuilder;

/** Purchased bearings and hardware remain distinct in Preview, with one conservative Envelope. */
class SupplierEnvelopeTests {
  public static function main():Void run();

  public static function run():Void {
    // Always verify multi-solid Preview vs single-solid Envelope hermetically using a generated STEP assembly.
    final directory =
      std.fs.Path.of(std.process.Environment.variable("TMPDIR") ?? "/tmp").join("materia-supplier-envelope-"
      + std.random.Random.fromEntropy().int(1000000000)).toString();
    std.fs.Files.createDirectory(directory).unwrap();
    defer {
      for (entry in [for (e in std.fs.Files.list(directory).unwrap()) e.name])
        std.fs.Files.delete(std.fs.Path.of(directory).join(entry).toString()).unwrap();
      std.fs.Files.delete(directory).unwrap();
    }
    final syntheticPath = std.fs.Path.of(directory).join("synthetic-assembly.step").toString();
    final body = Shape.box(40, 30, 20);
    final bearing = Shape.box(12, 12, 8);
    final bearingPlaced = bearing.translate(materia.cad.modeling.Vector(55, 5, 4).native());
    final compound = Shape.compound([body, bearingPlaced]);
    compound.exportStep(syntheticPath);
    for (shape in [body, bearing, bearingPlaced, compound]) shape.close();
    final synthetic = SupplierCadComponent(syntheticPath,
      sha256(syntheticPath),
      "SYNTHETIC-SUPPLIER-CAD",
      "Synthetic multi-solid supplier STEP fixture");
    defer synthetic.close();
    verify(synthetic);

    // Additionally check optional external supplier STEP models when prepared in the local supplier library.
    final components:Array<MachineComponent> = [];
    for (model in ["BK12", "BF12"]) {
      final assetPath = SupplierLibraries.asset(SupplierLibraries.vallder(), VallderSupportData.get(model).sha256);
      if (std.fs.Files.metadata(assetPath).isOk()) components.push(ScrewSupportUnit.model(model, "vallder"));
      else println('Supplier envelope: $model (vallder) skipped, $assetPath is not in the supplier library');
    }
    final zppPath = ZppComponent.directory() + "/CV15075.stp";
    var imported:Null<SupplierCadComponent> = null;
    defer {
      imported?.close();
    }
    if (std.fs.Files.metadata(zppPath).isOk()) {
      imported = SupplierCadComponent(zppPath,
        ZppComponent.hash("CV15075"),
        "CV15075-SUPPLIER-CAD",
        "ZPP CV15075 complete supplier STEP");
      components.push(ZppComponent("body"));
      components.push(ZppComponent("positive-jaw"));
      components.push(imported);
    } else {
      println('Supplier envelope: ZPP CV15075 skipped, $zppPath is not in the supplier library (python3 tools/suppliers/zppcnc.py --prepare)');
    }
    for (component in components) verify(component);
    println('Supplier envelope checks passed (${components.length + 1} assemblies verified)');
  }

  static function verify(component:MachineComponent):Void {
    final preview = component.geometry(Preview);
    defer preview.close();
    final envelope = component.geometry(Envelope);
    defer envelope.close();
    check(preview.valid() && preview.solidCount() > 1,
      component.designation + " preserves supplier assembly solids");
    check(envelope.valid() && envelope.solidCount() == 1, component.designation + " has one envelope solid");
    final actual = preview.shape.bounds();
    final outer = envelope.shape.bounds();
    final lo = actual.get_min();
    final hi = actual.get_max();
    final lower = outer.get_min();
    final upper = outer.get_max();
    check(lower.get_x() <= lo.get_x() + 1e-6 && lower.get_y() <= lo.get_y() + 1e-6
      && lower.get_z() <= lo.get_z() + 1e-6 && upper.get_x() >= hi.get_x() - 1e-6
      && upper.get_y() >= hi.get_y() - 1e-6 && upper.get_z() >= hi.get_z() - 1e-6,
      component.designation + " envelope contains the complete supplier assembly");
  }

  static function sha256(path:String):String {
    final bytes = std.crypto.Sha256.digest(std.fs.Files.read(path).unwrap());
    final hex = StringBuilder();
    for (i in 0...bytes.length) hex.append(std.text.Format.hex(bytes.get(i), 2));
    return hex.toString();
  }

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
}
