package cadkit;

/** Checked failure raised by a CadKit result-policy wrapper. */
class CadKitError extends Exception {
  public final status:Dynamic;
  public final operation:String;
  public final diagnostic:Null<String>;

  public function new(status:Dynamic, operation:String, diagnostic:Null<String>) {
    this.status = status;
    this.operation = operation;
    this.diagnostic = diagnostic;
    super(diagnostic == null || diagnostic.length == 0 ? operation + " failed" : operation + " failed: " + diagnostic);
  }

  /** What a checked CadKit call throws for the failed `status`. */
  public static function failure(status:Dynamic, operation:String, diagnostic:Null<String>):CadKitError {
    return new CadKitError(status, operation, diagnostic);
  }
}
