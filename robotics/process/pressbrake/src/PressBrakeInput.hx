package materia.process.pressbrake;

/** Sampled controller input fields for `PressBrakeInput`; ram travel is millimetres downward from top. */
typedef PressBrakeInputImage = {
  requestStroke:Bool,
  requestClampOnly:Bool,
  requestOpen:Bool,
  programStep:Int,
  clear:Bool,
  holding:Bool,
  faultReset:Bool,
  safetyReady:Bool,
  fingerLeft:Bool,
  fingerRight:Bool,
  configuredStep:Int,
  axesInPosition:Bool,
  depthStopInPosition:Bool,
  backgaugeWithdrawn:Bool,
  atTop:Bool,
  atClamp:Bool,
  atBottom:Bool,
  decompressed:Bool,
  ramPositionMm:Float,
  ?holdAfterDecompression:Bool,
  ?ramStationary:Bool
}

/** One immutable controller image; ram travel is millimetres downward from top. */
class PressBrakeInput {
  public final requestStroke:Bool;
  public final requestClampOnly:Bool;
  public final requestOpen:Bool;
  public final programStep:Int;
  public final clear:Bool;
  public final holding:Bool;
  public final faultReset:Bool;
  public final safetyReady:Bool;
  public final fingerLeft:Bool;
  public final fingerRight:Bool;
  public final configuredStep:Int;
  public final axesInPosition:Bool;
  public final depthStopInPosition:Bool;
  public final backgaugeWithdrawn:Bool;
  public final atTop:Bool;
  public final atClamp:Bool;
  public final atBottom:Bool;
  public final decompressed:Bool;
  public final ramPositionMm:Float;
  /** Return mode latched on the open request: pause after unloading until fresh robot clearance. */
  public final holdAfterDecompression:Bool;
  /** Measured standstill; absence of a measurement cannot acknowledge extraction. */
  public final ramStationary:Bool;

  public function new(image:PressBrakeInputImage) {
    requestStroke = image.requestStroke;
    requestClampOnly = image.requestClampOnly;
    requestOpen = image.requestOpen;
    programStep = image.programStep;
    clear = image.clear;
    holding = image.holding;
    faultReset = image.faultReset;
    safetyReady = image.safetyReady;
    fingerLeft = image.fingerLeft;
    fingerRight = image.fingerRight;
    configuredStep = image.configuredStep;
    axesInPosition = image.axesInPosition;
    depthStopInPosition = image.depthStopInPosition;
    backgaugeWithdrawn = image.backgaugeWithdrawn;
    atTop = image.atTop;
    atClamp = image.atClamp;
    atBottom = image.atBottom;
    decompressed = image.decompressed;
    ramPositionMm = image.ramPositionMm;
    holdAfterDecompression = image.holdAfterDecompression ?? false;
    ramStationary = image.ramStationary ?? false;
  }
}
