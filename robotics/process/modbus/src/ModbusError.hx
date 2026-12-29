package materia.process.modbus;

/** Typed transport and protocol failures for `ModbusTcpClient`. */
enum ModbusError {
  InvalidConfig(message:String);
  Disconnected;
  QueueFull;
  ClockMovedBackwards;
  UnexpectedTransaction(message:String);
  ServerException(code:Int);
  Timeout;
  Transport(message:String);
  MalformedResponse(message:String);
}

/** Human-readable formatting helpers for `ModbusError`. */
class ModbusErrors {
  public static function format(error:ModbusError):String return switch error {
    case InvalidConfig(message): message;
    case Disconnected: "Modbus client is disconnected";
    case QueueFull: "Modbus request queue exceeded";
    case ClockMovedBackwards: "Modbus owner clock moved backwards";
    case UnexpectedTransaction(message): message;
    case ServerException(_): "Modbus server exception";
    case Timeout: "Modbus response timed out";
    case Transport(message): message;
    case MalformedResponse(message): message;
  };
}
