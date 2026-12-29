package materia.process.screwdriving.openprotocol;

/** Typed configuration, state, transport, and protocol failures for `OpenProtocolClient`. */
enum OpenProtocolError {
  InvalidConfig(message:String);
  Disconnected;
  InvalidState(message:String);
  BacklogFull;
  ClockMovedBackwards;
  Rejected(mid:Int, code:Int);
  Timeout(message:String);
  Protocol(message:String);
  Transport(message:String);
}

/** Human-readable formatting helpers for `OpenProtocolError`. */
class OpenProtocolErrors {
  public static function format(error:OpenProtocolError):String return switch error {
    case InvalidConfig(message): message;
    case Disconnected: "Open Protocol client is disconnected";
    case InvalidState(message): message;
    case BacklogFull: "Open Protocol command backlog exceeded";
    case ClockMovedBackwards: "Open Protocol owner clock moved backwards";
    case Rejected(mid, code): 'Open Protocol rejected MID $mid: error $code';
    case Timeout(message): message;
    case Protocol(message): message;
    case Transport(message): message;
  };
}
