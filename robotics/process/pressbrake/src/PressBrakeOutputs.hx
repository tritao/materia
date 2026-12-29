package materia.process.pressbrake;

/** Handshake image and command fields for `PressBrakeOutputs`. */
typedef PressBrakeOutputsImage = {
  phase:PressBrakePhase,
  alarm:PressBrakeAlarm,
  command:PressBrakeCommand,
  ready:Bool,
  backgaugeInPosition:Bool,
  atTop:Bool,
  clamping:Bool,
  atBottom:Bool,
  decompressed:Bool,
  retractBackgauge:Bool,
  ramPositionMm:Float,
  fingerLeft:Bool,
  fingerRight:Bool,
  ?extractionReady:Bool
}

/** The complete handshake image and requests after one controller update. */
class PressBrakeOutputs {
  public final phase:PressBrakePhase;
  public final alarm:PressBrakeAlarm;
  public final command:PressBrakeCommand;
  public final ready:Bool;
  public final backgaugeInPosition:Bool;
  public final atTop:Bool;
  public final clamping:Bool;
  public final atBottom:Bool;
  public final decompressed:Bool;
  public final retractBackgauge:Bool;
  public final ramPositionMm:Float;
  public final fingerLeft:Bool;
  public final fingerRight:Bool;
  /** Unloaded neutral hold with measured ram standstill, distinct from the top switch. */
  public final extractionReady:Bool;

  public function new(image:PressBrakeOutputsImage) {
    phase = image.phase;
    alarm = image.alarm;
    command = image.command;
    ready = image.ready;
    backgaugeInPosition = image.backgaugeInPosition;
    atTop = image.atTop;
    clamping = image.clamping;
    atBottom = image.atBottom;
    decompressed = image.decompressed;
    retractBackgauge = image.retractBackgauge;
    ramPositionMm = image.ramPositionMm;
    fingerLeft = image.fingerLeft;
    fingerRight = image.fingerRight;
    extractionReady = image.extractionReady ?? false;
  }
}
