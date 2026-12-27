package robotkit.auth;

import robotkit.core.HexDigits;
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
    if (path == null || path == "") throw "robotd requires --auth=FILE";
    var source = switch std.fs.Files.readText(path) {
      case Ok(content): content;
      case Err(error): throw new Exception('robotd: could not read authorization file $path: ${error.describe()}');
    };
    var root = switch Json.parse(source) {
      case Ok(value): value.asObject();
      case Err(error): throw new Exception('robotd: authorization file $path is not valid JSON: $error');
    };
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
        || !HexDigits.isLower(digest, 64)) {
        throw "Invalid or duplicate authorization identity";
      }
      var raw = value.array("permissions");
      if (raw == null) throw "Authorization permissions must be an array";
      var permissions:Array<String> = [];
      for (rawPermission in raw) {
        var permission = rawPermission.asText();
        if (permission == null || (permission != "observe" && permission != "command" && permission != "deployment")
          || permissions.contains(permission)) {
          throw "Unknown or duplicate authorization permission";
        }
        permissions.push(permission);
      }
      principals.set(id, new AuthPrincipal(id, permissions));
      hashes.set(id, digest);
    }
    var configured = root.object("deployments");
    if (configured != null) {
      for (entry in configured) {
        var relative = text(configured, entry.name);
        deployments.set(entry.name,
          std.fs.Path.of(relative).isAbsolute() ? relative : std.fs.Path.of(({var _p = std.fs.Path.of(path).parent();
        _p?.toString() ?? "";
        })).join(relative).toString());
      }
    }
  }
  public function authenticate(identity:String, token:String):AuthPrincipal {
    if (identity == null || token == null || token.codePointCount() < 16
      || token.byteLength() > 4096) {
      throw "Authentication failed";
    }
    var expected = hashes.get(identity);
    var actual = tokenDigest(token);
    var different = 0;
    // Compare all digest bytes even for an unknown identity.
    var reference = expected ?? "".padStart(64, "0");
    var referenceBytes = reference.utf8Bytes();
    var actualBytes = actual.utf8Bytes();
    for (index in 0...64) different |= referenceBytes.get(index) ^ actualBytes.get(index);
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
    for (i in 0...digest.length) result.append(std.text.Format.hex(digest.get(i), 2));
    return result.toString();
  }
  static function text(value:JsonObject, key:String):String {
    var result = value.string(key);
    if (result == null || result.trim() == "") throw "Authorization text field is required";
    return result;
  }
  static function keys(value:JsonObject, allowed:Array<String>):Void {
    for (entry in value) {
      if (!allowed.contains(entry.name)) throw "Unknown authorization field";
    }
  }
}
