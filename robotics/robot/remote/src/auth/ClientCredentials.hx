package materia.robot.auth;
/** Explicit bearer credentials. They are never synthesized by a client or server. */
class ClientCredentials {
  public function new(public final identity:String, public final token:String) {
    if (identity == null || identity.trim() == "" || token == null
      || token.codePointCount() < 16) {
      throw "Robot credentials require an identity and a token of at least 16 characters";
    }
  }
}
