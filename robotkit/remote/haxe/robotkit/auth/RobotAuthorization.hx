package robotkit.auth;


import std.crypto.Sha256;
import std.json.Json;
import std.json.JsonObject;
import std.text.StringBuilder;

/** Strict, versioned operator configuration. No anonymous or loopback fallback. */
class RobotAuthorization {
  final principals:Map<String, AuthPrincipal> = [];
  final hashes:Map<String, String> = [];
  final deployments:Map<String, String> = [];
  public function new(path:String) {
    if (path == null || path.length == 0) throw "robotd requires --auth=FILE";
    var root = Json.parse(std.fs.Files.readText(path).unwrap()).unwrap().asObject();
    if (root == null || root.int("schemaVersion") != 1) throw "Unsupported robot authorization schema version";
    keys(root, ["schemaVersion", "identities", "deployments"]);
    var identities = root.array("identities");
    if (identities == null || identities.length == 0) throw "Authorization configuration requires identities";
    for (rawValue in identities) {
      var value = rawValue.asObject();
      if (value == null) throw "Authorization record is required";
      keys(value, ["id", "tokenSha256", "permissions"]);
      var id = text(value, "id"), digest = text(value, "tokenSha256");
      if (principals.exists(id)
        || !std.regex.Regex.compile("^[0-9a-f]{64}$").unwrap().isMatch(digest))
        throw "Invalid or duplicate authorization identity";
      var raw = value.array("permissions");
      if (raw == null) throw "Authorization permissions must be an array";
      var permissions:Array<String> = [];
      for (rawPermission in raw) {
        var permission = rawPermission.asText();
        if (permission == null || (permission != "observe" && permission != "command" && permission != "deployment")
          || permissions.contains(permission)) throw "Unknown or duplicate authorization permission";
        permissions.push(permission);
      }
      principals.set(id, new AuthPrincipal(id, permissions));
      hashes.set(id, digest);
    }
    var configured = root.object("deployments");
    if (configured != null) for (entry in configured) {
      var relative = text(configured, entry.name);
      deployments.set(entry.name,
        std.fs.Path.of(relative).isAbsolute() ? relative : std.fs.Path.of(({var _p = std.fs.Path.of(path).parent();
      _p == null ? "" : _p.toString();
      })).join(relative).toString());
    }
  }
  public function authenticate(identity:String, token:String):AuthPrincipal {
    if (identity == null || token == null || token.length < 16 || token.length > 4096) throw "Authentication failed";
    var expected = hashes.get(identity);
    var actual = tokenDigest(token);
    var different = 0;
    // Compare all digest bytes even for an unknown identity.
    var reference = expected == null ? StringTools.lpad("", "0", 64) : expected;
    for (index in 0...64) different |= StringTools.fastCodeAt(reference, index) ^ StringTools.fastCodeAt(actual, index);
    var principal = principals.get(identity);
    if (expected == null || different != 0 || principal == null) throw "Authentication failed";
    return principal;
  }
  public function deploymentPath(principal:AuthPrincipal, name:String):String {
    if (principal == null || !principal.mayDeploy) throw "Deployment permission denied";
    var path = deployments.get(name);
    if (path == null) throw "Deployment is not configured";
    return path;
  }
  public static function tokenDigest(token:String):String {
    var digest = Sha256.digest(std.bytes.Bytes.ofString(token));
    var result = new StringBuilder();
    for (i in 0...digest.length) result.append(StringTools.hex(digest.get(i), 2).toLowerCase());
    return result.toString();
  }
  static function text(value:JsonObject, key:String):String {
    var result = value.string(key);
    if (result == null || StringTools.trim(result).length == 0) throw "Authorization text field is required";
    return result;
  }
  static function keys(value:JsonObject, allowed:Array<String>):Void {
    for (entry in value) if (!allowed.contains(entry.name)) throw "Unknown authorization field";
  }
}
