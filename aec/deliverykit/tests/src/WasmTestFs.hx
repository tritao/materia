#if wasm
import std.fs.Files;
import std.fs.Path;
#end

/** Seeds the Wasm in-memory filesystem with embedded example fixtures so path-based delivery tests run unmodified. */
class WasmTestFs {
  static var seeded = false;

  public static function ensure():Void {
    #if wasm
    if (seeded) return;
    seeded = true;
    final dirs = [
      "/aec/archkit/examples/kits",
      "/aec/framingkit/examples/kits",
      "/aec/deliverykit/examples",
      "/aec/deliverykit/tests/build"
    ];
    for (dir in dirs) Files.createDirectory(Path.of(dir)).unwrap();
    final files:Map<String, String> = [
      "/aec/archkit/examples/kits/casa-patio-lgs.hxon"
        => Embed.text("../../../archkit/examples/kits/casa-patio-lgs.hxon"),
      "/aec/framingkit/examples/kits/casa-patio-t2-plan.hxon"
        => Embed.text("../../../framingkit/examples/kits/casa-patio-t2-plan.hxon"),
      "/aec/framingkit/examples/housing-t1.hxon" => Embed.text("../../../framingkit/examples/housing-t1.hxon"),
      "/aec/framingkit/examples/housing-t2.hxon" => Embed.text("../../../framingkit/examples/housing-t2.hxon"),
      "/aec/framingkit/examples/housing-t2-z-roof.hxon"
        => Embed.text("../../../framingkit/examples/housing-t2-z-roof.hxon"),
      "/aec/framingkit/examples/housing-z-roof.hxon" => Embed.text("../../../framingkit/examples/housing-z-roof.hxon"),
      "/aec/framingkit/examples/housing-two-storey-hip.hxon"
        => Embed.text("../../../framingkit/examples/housing-two-storey-hip.hxon"),
      "/aec/deliverykit/examples/warehouse-500.hxon" => Embed.text("../../examples/warehouse-500.hxon"),
      "/aec/deliverykit/examples/plot-two-houses-warehouse.hxon"
        => Embed.text("../../examples/plot-two-houses-warehouse.hxon")
    ];
    for (path => text in files) Files.writeText(Path.of(path), text).unwrap();
    Files.setWorkingDirectory(Path.of("/aec/deliverykit/tests")).unwrap();
    #end
  }
}
