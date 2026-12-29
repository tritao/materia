package materia.robot.material;

/** Named fork mechanism joint map and load envelope. */
class ForkConfig {
  public final tilt:Null<ForkAxisConfig>;
  public final spread:Null<ForkAxisConfig>;

  public function new(public final lift:ForkAxisConfig, public final loadLimits:LoadLimits, ?tilt:ForkAxisConfig,
      ?spread:ForkAxisConfig) {
    if (lift == null || loadLimits == null) throw "Fork configuration requires lift axis and load limits";
    final names = [lift.jointName];
    for (axis in [tilt, spread]) {
      if (axis != null) {
        if (names.contains(axis.jointName)) throw "Fork axes must map to distinct robot joints";
        names.push(axis.jointName);
      }
    }
    this.tilt = tilt;
    this.spread = spread;
  }
}
