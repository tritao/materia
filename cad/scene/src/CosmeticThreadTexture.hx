package materia.cad.scene;

import materia.cad.threads.ThreadTexture;
import materia.project.ThreadSpecData;
import nativekit.scene.ImageData;
import std.bytes.Bytes;

/** CadKit's ThreadTexture as a scene image with its mip levels. */
class CosmeticThreadTexture {
  public static inline final SIZE:Int = ThreadTexture.SIZE;
  public static inline final MIPS:Int = ThreadTexture.MIPS;

  public static function image(spec:ThreadSpecData,
      normal:Bool):ImageData return ImageData(SIZE, SIZE).setMipCount(MIPS).setPixels(pixels(spec,
    normal));

  public static function pixels(spec:ThreadSpecData, normal:Bool):Bytes return ThreadTexture.pixels(spec, normal);
}
