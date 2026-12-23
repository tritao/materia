package materia.commands;

/** Why a command refused: a stable `code` for programs, and a `message` for people. */
@:wire struct CommandError {
  @:id(1) public final code:String;
  @:id(2) public final message:String;
  @:id(3) public final details:Null<String> = null;

  /** What a caller over JSON reads, such as `unknown_occurrence: No occurrence "arm"`. */
  public function toString():String
    return details == null ? '$code: $message' : '$code: $message ($details)';
}
