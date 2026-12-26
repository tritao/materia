import archkit.Plan;
import framingkit.authoring.FramingPipeline;
import projectkit.authoring.DocumentVariant;

/** Opens canonical Casa Pátio houses and variants with all imports and overlays resolved. */
class HouseFiles {
  static final embedded:Map<String, String> = [
    "../../archkit/examples/kits/casa-patio-lgs.hxon"
      => Embed.text("../../../archkit/examples/kits/casa-patio-lgs.hxon"),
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

  public static function read(path:String, ?overrides:Map<String, String>):Result<String, String> {
    final text = overrides?.get(path) ?? embedded.get(path);
    return text == null ? Err('Missing $path') : Ok(text);
  }

  public static function source(name:String):String
    return DocumentVariant.open('../examples/$name').unwrap();

  public static function load(name:String):Plan
    return FramingPipeline.load(source(name)).unwrap();
}
