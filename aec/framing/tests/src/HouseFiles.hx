import materia.arch.Plan;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.document.DocumentVariant;
#if wasm
import std.fs.Files;
import std.fs.Path;
#end

/** Opens canonical Casa Pátio houses and variants with all imports and overlays resolved. */
class HouseFiles {
  static var wasmSeeded = false;

  static final embedded:Map<String, String> = [
    "../../arch/examples/kits/casa-patio-lgs.hxon"
      => Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon"),
    "kits/casa-patio-t2-plan.hxon" => Embed.text("../../examples/kits/casa-patio-t2-plan.hxon"),
    "housing-t1.hxon" => Embed.text("../../examples/housing-t1.hxon"),
    "housing-t1-z-roof.hxon" => Embed.text("../../examples/housing-t1-z-roof.hxon"),
    "housing-t1-panels.hxon" => Embed.text("../../examples/housing-t1-panels.hxon"),
    "housing-t1-workshop.hxon" => Embed.text("../../examples/housing-t1-workshop.hxon"),
    "housing-t2.hxon" => Embed.text("../../examples/housing-t2.hxon"),
    "housing-t2-z-roof.hxon" => Embed.text("../../examples/housing-t2-z-roof.hxon"),
    "housing-t2-panels.hxon" => Embed.text("../../examples/housing-t2-panels.hxon"),
    "housing-t2-workshop.hxon" => Embed.text("../../examples/housing-t2-workshop.hxon"),
    "housing-t3.hxon" => Embed.text("../../examples/housing-t3.hxon"),
    "housing-t3-z-roof.hxon" => Embed.text("../../examples/housing-t3-z-roof.hxon"),
    "housing-t3-panels.hxon" => Embed.text("../../examples/housing-t3-panels.hxon"),
    "housing-t3-workshop.hxon" => Embed.text("../../examples/housing-t3-workshop.hxon"),
    "housing-two-storey-hip.hxon" => Embed.text("../../examples/housing-two-storey-hip.hxon"),
    "housing-z-roof.hxon" => Embed.text("../../examples/housing-z-roof.hxon"),
    "housing-panels.hxon" => Embed.text("../../examples/housing-panels.hxon")
  ];

  /** Seeds the Wasm in-memory filesystem so relative `../examples/...` fixture reads work identically to host. */
  public static function ensureVirtualFs():Void {
    #if wasm
    if (wasmSeeded) return;
    wasmSeeded = true;
    for (dir in ["/aec/arch/examples/kits", "/aec/framing/examples/kits", "/aec/framing/tests"])
      Files.createDirectory(Path.of(dir)).unwrap();
    for (rel => text in embedded) {
      final target = rel.startsWith("../../arch/")
        ? "/aec/" + rel.removePrefix("../../")
        : "/aec/framing/examples/" + rel;
      Files.writeText(Path.of(target), text).unwrap();
    }
    Files.setWorkingDirectory(Path.of("/aec/framing/tests")).unwrap();
    #end
  }

  public static function read(path:String, ?overrides:Map<String, String>):Result<String, String> {
    final text = overrides?.get(path) ?? embedded.get(path);
    return text == null ? Err('Missing $path') : Ok(text);
  }

  public static function source(name:String):String {
    ensureVirtualFs();
    return DocumentVariant.open('../examples/$name').unwrap();
  }

  public static function load(name:String):Plan
    return FramingPipeline.load(source(name), extensions: MepAuthoring.extensions()).unwrap();
}
