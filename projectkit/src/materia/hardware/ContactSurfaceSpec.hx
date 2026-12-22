package materia.hardware;

/** Which contacts a collision hull participates in. */
@:wire enum ContactFilter {
  @:id(1) Layers;
  @:id(2) PairsOnly;
  @:id(3) PairsAndEnvironment;
}

/** Explicit simulation contact settings; zero numerical fields keep backend defaults. */
@:wire typedef ContactSurfaceSpec = {
  @:id(1) var friction:Array<Float>;
  @:id(2) var frictionDimensions:Int;
  @:id(3) var contactTimeConstant:Float;
  @:id(4) var contactDampingRatio:Float;
  @:id(5) var filter:ContactFilter;
}

/** Surface-only contact response without filter, for RobotModel collision shapes and contact pairs. */
@:wire typedef SurfaceResponseSpec = {
  @:id(1) var friction:Array<Float>;
  @:id(2) var frictionDimensions:Int;
  @:id(3) var contactTimeConstant:Float;
  @:id(4) var contactDampingRatio:Float;
}
