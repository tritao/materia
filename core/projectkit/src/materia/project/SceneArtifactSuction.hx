package materia.project;

/** Explicit ideal-seal assumptions in kPa below ambient; neither value is a cup holding rating. */
@:wire typedef SceneArtifactSuction = {
  @:id(1) var sealedVacuumKpa:Float;
  @:id(2) var graspThresholdKpa:Float;
  /** Planned pickup penetration past the authored grasp datum, in metres. */
  @:id(3) var pickupPressDepthMetres:Float;
  /**
   * The gap, in metres, a simulated cup holds its part at, for a tool whose plans count on one: sealing moves the part
   * away from the cup to it. Left out, the part stays where the cup sealed on it, as a compressed cup leaves it.
   */
  @:id(4) @:optional var holdGapMetres:Float;
}

class SuctionModels {
  /** Existing ordinary-cell assumptions, stated in each current source artifact. */
  public static function standard():SceneArtifactSuction return ideal(80);

  public static function ideal(sealedVacuumKpa:Float, graspThresholdKpa:Float = 40,
      pickupPressDepthMetres:Float = 0.003):SceneArtifactSuction {
    var model = {
      sealedVacuumKpa: sealedVacuumKpa,
      graspThresholdKpa: graspThresholdKpa,
      pickupPressDepthMetres: pickupPressDepthMetres
    };
    validate(model);
    return model;
  }

  public static function validate(model:Null<SceneArtifactSuction>):Void {
    var gap = model == null ? null : model.holdGapMetres;
    if (gap != null && (!Math.isFinite(gap) || gap < 0)) throw "Suction hold gap must be finite and not negative";
    if (model == null || !Math.isFinite(model.sealedVacuumKpa) || !Math.isFinite(model.graspThresholdKpa)
      || !Math.isFinite(model.pickupPressDepthMetres) || model.pickupPressDepthMetres < 0
      || model.graspThresholdKpa <= 0 || model.graspThresholdKpa >= model.sealedVacuumKpa)
      throw "Suction model needs finite positive grasp pressure below its ideal sealed pressure";
  }
}
