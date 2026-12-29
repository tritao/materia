package materia.material;

/** Unit and color conversions at the boundary of the portable material record. */
class MaterialProperties {
  public static function massKg(item:MaterialDef, volumeMm3:Float):Float
    return volumeMm3 / 1e9 * item.physical.density;

  public static function rgb(item:MaterialDef):Int {
    final color = item.visual.baseColor;
    return (Math.round(color[0] * 255) << 16) | (Math.round(color[1] * 255) << 8) | Math.round(color[2] * 255);
  }

  /** A local material with only a measured density and a display color.
      No mechanical grade or process data is inferred from its name. */
  public static function basic(id:String, name:String, rgb:Int, density:Float):Result<MaterialDef, String> {
    if (id.trim() == "" || name.trim() == "") return Err("Missing material ID or name");
    if (rgb < 0 || rgb > 0xffffff) return Err("Invalid material color");
    if (!Math.isFinite(density) || density <= 0) return Err('Invalid density on material #$id');
    final color = [((rgb >> 16) & 255) / 255, ((rgb >> 8) & 255) / 255, (rgb & 255) / 255];
    final item:MaterialDef = {
      id: id, name: name,
      visual: {baseColor: color, metallic: 0.0, roughness: 0.65},
      physical: {density: density, spec: name}
    };
    return Ok(item);
  }
}
