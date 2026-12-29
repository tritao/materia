package materia.cad.cache;

import std.bytes.Bytes;
import std.crypto.Sha256;
import std.thread.Guarded;

private class SharedDiskStoreState {
  public var shared:Null<DiskStore> = null;
  public var resolved = false;
  /** For tests: forces verify mode on or off; null follows the environment. */
  public var verifyOverride:Null<Bool> = null;

  public function new() {}
}

/**
 * The disk store behind the kernel operation cache (`OpCache`) and the generated artifacts of Materia projects: one file per entry in a directory, named by the SHA-256 of the full key, with a
 * size cap and least-recently-used eviction (by file modification time, which a hit refreshes).
 *
 * Writes are atomic (temp file then rename), so concurrent writers and readers, in this or another process, see either the
 * whole entry or none. They are not flushed to the device (a durable write cost about a third of a cold open): every entry
 * carries its length, so one cut short by a crash reads as a miss. Two writers of one key write the same bytes, since the
 * key names everything the value depends on. A failed read or write is a miss, never an error: the cache only ever makes a
 * run faster.
 *
 * Environment: `MATERIA_CACHE_DIR` (directory; default `materia/memo` in the user's cache directory, `Environment.cacheDirectory`),
 * `MATERIA_CACHE=off` (no persistent tier), `MATERIA_CACHE_MAX_MB` (cap, default 2048), `MATERIA_CACHE_VERIFY=1` (see `OpCache`).
 */
class DiskStore {
  static final defaultCapMegabytes = 2048;
  /** A hit older than this is rewritten to refresh its recency; younger hits cost nothing. */
  static final refreshSeconds = 3600;
  /** Every file starts with this tag and the payload's length (two 32-bit words). */
  static final magic = 0x4D454D31;
  static final headerBytes = 8;

  public final directory:String;
  public final capBytes:Float;
  var written:Float;
  var checked:Bool;

  public function new(directory:String, capBytes:Float) {
    this.directory = directory;
    this.capBytes = capBytes;
    written = 0;
    checked = false;
    // The store's files are the cache, not inputs of the program that uses it (see `std.build.InputFiles`).
    std.build.InputFiles.ignorePrefix(directory);
  }

  @:processWide("the one disk store of the process and its test override of verify mode, guarded")
  static final sharedState = Guarded(SharedDiskStoreState());

  /** For tests: forces verify mode on or off (null: follow the environment). */
  public static function forceVerify(on:Null<Bool>):Void sharedState.withVoid(s -> s.verifyOverride = on);

  /** The process-wide store from the environment, or null when the persistent tier is off. */
  public static function process():Null<DiskStore> {
    return sharedState.with(s -> {
      if (!s.resolved) {
        s.resolved = true;
        s.shared = fromEnvironment();
      }
      s.shared;
    });
  }

  /** For tests: replaces (or with null, switches off) the process-wide store. */
  public static function useProcess(store:Null<DiskStore>):Void {
    sharedState.withVoid(s -> {
      s.resolved = true;
      s.shared = store;
    });
  }

  /** Whether every persistent hit must be recomputed and compared. */
  public static function verifying():Bool {
    final forced = sharedState.with(s -> s.verifyOverride);
    if (forced != null) return forced;
    final value = (#if wasm (null:Null<String>) #else std.process.Environment.variable("MATERIA_CACHE_VERIFY") #end);
    return value != null && value != "" && value != "0";
  }

  static function fromEnvironment():Null<DiskStore> {
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("MATERIA_CACHE") #end) == "off")
      return null;
    var directory = (#if wasm (null:Null<String>) #else std.process.Environment.variable("MATERIA_CACHE_DIR") #end);
    if (directory == null || directory == "") {
      #if wasm
      // A browser has no user cache directory.
      return null;
      #else
      var cache = std.process.Environment.cacheDirectory();
      if (cache == null) return null;
      directory = cache.join("materia/memo").toString();
      #end
    }
    var megabytes:Float = defaultCapMegabytes;
    final text = (#if wasm (null:Null<String>) #else std.process.Environment.variable("MATERIA_CACHE_MAX_MB") #end);
    if (text != null && text != "") {
      final parsed = Float.parse(text.trim()).unwrapOr(Float.NaN);
      if (!Math.isNaN(parsed) && parsed >= 0) megabytes = parsed;
    }
    return DiskStore(directory, megabytes * 1024 * 1024);
  }

  /** The file name for a key. */
  public function fileFor(key:String):String return directory + "/"
    + Sha256.digest(Bytes.ofString(key)).toHex() + ".memo";

  public function read(key:String):Null<Bytes> {
    final path = fileFor(key);
    final meta = switch std.fs.Files.metadata(path) {
      case Ok(m): m;
      case Err(_): return null;
    };
    final stored = switch std.fs.Files.read(path) {
      case Ok(bytes): bytes;
      case Err(_): return null;
    };
    if (stored.length < headerBytes || stored.getInt32(0) != magic
      || stored.getInt32(4) != stored.length - headerBytes) {
      return null;
    }
    if (std.time.Clock.unixTime().toInt() - meta.modified.toInt() > refreshSeconds) publish(path, stored);
    return stored.sub(headerBytes, stored.length - headerBytes);
  }

  /** Temp file, then rename over the destination: whole or absent to every reader. */
  static function publish(path:String, content:Bytes):Bool {
    final temporary = path + "." + std.random.Random.fromEntropy().int(1 << 30) + "."
      + Math.round(std.time.Clock.unixTime() * 1000) + ".tmp";
    if (std.fs.Files.write(temporary, content) is Err(_)) {
      deleteQuietly(temporary);
      return false;
    }
    switch std.fs.Files.rename(temporary, path) {
      case Ok(_):
        return true;
      case Err(_):
        deleteQuietly(temporary);
        return false;
    }
  }

  public function write(key:String, bytes:Bytes):Void {
    if (!ensureDirectory()) return;
    final framed = Bytes.alloc(headerBytes + bytes.length);
    framed.setInt32(0, magic);
    framed.setInt32(4, bytes.length);
    framed.blit(headerBytes, bytes, 0, bytes.length);
    if (!publish(fileFor(key), framed)) return;
    written += bytes.length;
    // Re-check the cap after about a tenth of it has been written since the last check, not on every write.
    if (!checked || written > capBytes / 10) {
      checked = true;
      written = 0;
      evict();
    }
  }

  /** Drops one entry (a damaged one, for instance). */
  public function remove(key:String):Void deleteQuietly(fileFor(key));

  /** Deletes every entry. */
  public function clear():Void {
    for (name in entries()) deleteQuietly(directory + "/" + name);
  }

  /** Total bytes of all entries. */
  public function usage():Float {
    var total = 0.0;
    for (name in entries()) {
      final meta = switch std.fs.Files.metadata(directory + "/" + name) {
        case Ok(m): m;
        case Err(_): null;
      };
      if (meta != null) total += meta.size.toFloat();
    }
    return total;
  }

  public function count():Int return entries().length;

  /** Drops the least recently used entries until the store is at 90 % of its cap (or under it already). */
  public function evict():Void {
    final items:Array<{path:String, size:Float, modified:Int}> = [];
    var total = 0.0;
    for (name in entries()) {
      final path = directory + "/" + name;
      final meta = switch std.fs.Files.metadata(path) {
        case Ok(m): m;
        case Err(_): null;
      };
      if (meta == null) continue;
      items.push({path: path, size: meta.size.toFloat(), modified: meta.modified.toInt()});
      total += meta.size.toFloat();
    }
    if (total <= capBytes) return;
    items.sort((a,
      b) -> if (a.modified < b.modified) -1 else if (a.modified > b.modified) 1 else std.Comparison.compare(a.path,
      b.path));
    final target = capBytes * 0.9;
    for (item in items) {
      if (total <= target) break;
      deleteQuietly(item.path);
      total -= item.size;
    }
  }

  function entries():Array<String> {
    return switch std.fs.Files.list(directory) {
      case Ok(list): [for (entry in list) if (entry.name.endsWith(".memo")) entry.name];
      case Err(_): [];
    };
  }

  function ensureDirectory():Bool {
    if (std.fs.Files.metadata(directory).isOk()) return true;
    final parts = directory.split("/");
    var path = "";
    for (part in parts) {
      path = if (path == "")(if (part == "") "/" else part) else if (path == "/") "/" + part else path + "/" + part;
      if (part != "" && !std.fs.Files.metadata(path).isOk()) {
        if (std.fs.Files.createDirectory(path) is Err(_)) {
          if (!std.fs.Files.metadata(path).isOk()) return false;
        }
      }
    }
    return true;
  }

  static function deleteQuietly(path:String):Void {
    switch std.fs.Files.delete(path) {
      case Ok(_):
      case Err(_):
    }
  }
}
