package materia.gear;

typedef GearInspectionOptions = {
  ?measurementRadius:Float,
  ?pitchZ:Float,
  ?profileZ:Float,
  ?tipFormRadius:Float,
  ?profileCutoff:Float,
  ?helixCutoff:Float
}

/** Designer supplies the active profile control radius; a mating gear is needed to infer it.
    Defaults for tip form, 95% roll evaluation and end exclusions follow ISO 1328-1:2013.
    Gaussian cutoff lengths are mm; zero selects unfiltered diagnostic measurement. */
class GearInspection {
  public final spec:GearSpec;
  public final tipFormRadius:Float;
  public final measurementRadius:Float;
  public final pitchZ:Float;
  public final profileZ:Float;
  public final rollStart:Float;
  public final rollEnd:Float;
  public final rollTip:Float;
  public final axialStart:Float;
  public final axialEnd:Float;
  public final profileCutoff:Float;
  public final helixCutoff:Float;
  public function new(s:GearSpec,
      public final controlRadius:Float,
      ?options:GearInspectionOptions) {
    spec = s;
    final p = s.profile();
    this.tipFormRadius = options?.tipFormRadius ?? s.tipRadius() - s.sign() * s.tipFilletRadius;
    this.measurementRadius = options?.measurementRadius ?? s.pitchRadius();
    this.pitchZ = options?.pitchZ ?? s.faceWidth / 2;
    this.profileZ = options?.profileZ ?? s.faceWidth / 2;
    final profileCutoff = options?.profileCutoff;
    final helixCutoff = options?.helixCutoff;
    final lo = Math.min(p.rootJoinRadius(), p.tipJoinRadius());
    final hi = Math.max(p.rootJoinRadius(), p.tipJoinRadius());
    for (r in [controlRadius, this.tipFormRadius, this.measurementRadius]) {
      if (!Math.isFinite(r)
        || r < lo || r > hi) {
        throw "inspection radius is outside the unrounded flank";
      }
    }
    if (s.sign() * (this.tipFormRadius - controlRadius) <= 0) throw "profile control must precede tip form";
    for (z in [this.pitchZ,
      this.profileZ]) {
      if (!Math.isFinite(z) || z < 0 || z > s.faceWidth) throw "inspection Z outside face";
    }
    rollStart = p.profileCoordinate(controlRadius);
    rollTip = p.profileCoordinate(s.tipRadius());
    rollEnd = rollStart + 0.95 * (p.profileCoordinate(this.tipFormRadius) - rollStart);
    final trim = Math.min(0.05 * s.faceWidth, s.module);
    axialStart = trim;
    axialEnd = s.faceWidth - trim;
    final pc = Math.max(Math.abs(rollEnd - rollStart) / 30, 0.25);
    this.profileCutoff = profileCutoff ?? pc;
    this.helixCutoff = helixCutoff ?? Math.max(s.faceWidth / 30, pc);
    for (c in [this.profileCutoff,
      this.helixCutoff]) {
      if (!Math.isFinite(c) || c < 0) throw "filter cutoff must be finite and non-negative";
    }
    if (this.profileCutoff > pc || this.helixCutoff > Math.max(s.faceWidth / 30,
      pc)) {
      throw "filter cutoff exceeds ISO recommended maximum";
    }
  }
}
