package machinekit.fluid;

/** A part that states gauge pressure in Pa at a fluid supply port. */
interface PressureSource {
  function outputPressure(port:String):Float;
  /**
   * The part's own consumer port that supply `port` is regulated down from, or null for a source that makes its
   * pressure (a compressor's air service, a power unit). Pressure tracing then requires that inlet to be fed at no
   * less than the outlet's pressure.
   */
  function regulatedFrom(port:String):Null<String>;
}
