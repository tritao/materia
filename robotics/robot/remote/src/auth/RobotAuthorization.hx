package materia.robot.auth;

import materia.robot.core.HexDigits;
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
    final source = switch std.fs.Files.readText(path) {
      case Ok(content): content;
      case Err(error): throw Exception('robotd: could not read authorization file $path: ${error.describe()}');
    };
    final root = switch Json.parse(source) {
      case Ok(value): value.asObject();
      case Err(error): throw Exception('robotd: authorization file $path is not valid JSON: $error');
    };
    if (root == null || root.int("schemaVersion") != 1) throw "Unsupported robot authorization schema version";
    keys(root, ["schemaVersion", "identities", "deployments"]);
    final identities = root.array("identities");
    if (identities == null || identities.length == 0) throw "Authorization configuration requires identities";
    for (rawValue in identities) {
      final value = rawValue.asObject();
      if (value == null) throw "Authorization record is required";
      keys(value, ["id", "tokenSha256", "permissions"]);
      final id = text(value, "id");
      final digest = text(value, "tokenSha256");
      if (principals.exists(id)
        || !HexDigits.isLower(digest, 64)) {
        throw "Invalid or duplicate authorization identity";
      }
      final raw = value.array("permissions");
      if (raw == null) throw "Authorization permissions must be an array";
      final permissions:Array<String> = [];
      for (rawPermission in raw) {
        final permission = rawPermission.asText();
        if (permission == null || (permission != "observe" && permission != "command" && permission != "deployment")
          || permissions.contains(permission)) {
          throw "Unknown or duplicate authorization permission";
        }
        permissions.push(permission);
      }
      principals.set(id, AuthPrincipal(id, permissions));
      hashes.set(id, digest);
    }
    final configured = root.object("deployments");
    if (configured != null) {
      for (entry in configured) {
        final relative = text(configured, entry.name);
        deployments.set(entry.name,
          std.fs.Path.of(relative).isAbsolute() ? relative : std.fs.Path.of(({final _p = std.fs.Path.of(path).parent();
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
    final expected = hashes.get(identity);
    final actual = tokenDigest(token);
    var different = 0;
    // Compare all digest bytes even for an unknown identity.
    final reference = expected ?? "".padStart(64, "0");
    final referenceBytes = reference.utf8Bytes();
    final actualBytes = actual.utf8Bytes();
    for (index in 0...64) different |= referenceBytes.get(index) ^ actualBytes.get(index);
    final principal = principals.get(identity);
    if (expected == null || different != 0 || principal == null) throw "Authentication failed";
    return principal;
  }
  public function deploymentPath(principal:AuthPrincipal, name:String):String {
    if (principal == null || !principal.mayDeploy) throw "Deployment permission denied";
    final path = deployments.get(name);
    if (path == null) throw "Deployment is not configured";
    return path;
  }
  public static function tokenDigest(token:String):String {
    final digest = Sha256.digest(std.bytes.Bytes.ofString(token));
    final result = StringBuilder();
    for (i in 0...digest.length) result.append(std.text.Format.hex(digest.get(i), 2));
    return result.toString();
  }
  static function text(value:JsonObject, key:String):String {
    final result = value.string(key);
    if (result == null || result.trim() == "") throw "Authorization text field is required";
    return result;
  }
  static function keys(value:JsonObject, allowed:Array<String>):Void {
    for (entry in value) {
      if (!allowed.contains(entry.name)) throw "Unknown authorization field";
    }
  }
}
