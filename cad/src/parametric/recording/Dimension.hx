package materia.cad.parametric.recording;

import materia.cad.parametric.NamedParameter;

/** A builder dimension: a shared named parameter, or a plain value that belongs to its feature alone. */
abstract Dimension(DimensionSource) {
  inline function new(source:DimensionSource) {
    this = source;
  }

  @:from public static function ofValue(value:Float):Dimension return Dimension(DimensionSource(value, null));

  @:from public static function ofInt(value:Int):Dimension return Dimension(DimensionSource(value, null));

  @:from public static function ofNamed(named:NamedParameter):Dimension return Dimension(DimensionSource(named.value,
    named));

  public inline function number():Float return this.value;

  public inline function named():Null<NamedParameter> return this.named;
}

private class DimensionSource {

  public function new(public final value:Float, public final named:Null<NamedParameter>) {}
}
