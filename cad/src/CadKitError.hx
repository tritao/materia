package materia.cad;

import CadKit;

/** Checked failure raised by a CadKit result-policy wrapper. */
class CadKitError extends Exception {
  /** The native result code; null when the call failed before it reached the kernel (an unreadable file). */
  public final status:Null<CadKit.Result>;

  public function new(status:Null<CadKit.Result>, public final operation:String, public final diagnostic:Null<String>) {
    this.status = status;
    super(diagnostic == null || diagnostic == "" ? operation + " failed" : operation + " failed: " + diagnostic);
  }

  /** What a checked CadKit call throws for the failed `status`. */
  public static function failure(status:Null<CadKit.Result>, operation:String, diagnostic:Null<String>):CadKitError {
    return CadKitError(status, operation, diagnostic);
  }
}
