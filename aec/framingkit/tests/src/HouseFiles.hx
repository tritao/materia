import projectkit.authoring.DocumentVariant;

/** Opens a house version together with the files it is built from. */
class HouseFiles {
  static final files:Map<String, String> = [
    "housing-t2-m3.hxon" => Embed.text("../../examples/housing-t2-m3.hxon"),
    "housing-z-roof.hxon" => Embed.text("../../examples/housing-z-roof.hxon"),
    "housing-t2-m3-z-roof.hxon" => Embed.text("../../examples/housing-t2-m3-z-roof.hxon")
  ];

  public static function source(name:String):String {
    final variant = DocumentVariant.load(name, path -> {
      final text = files.get(path);
      return text == null ? Err('Missing $path') : Ok(text);
    }).unwrap();
    return variant == null ? files.get(name) ?? throw new Exception('Missing $name') : variant.source;
  }
}
