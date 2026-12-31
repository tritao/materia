package materia.extensions.runtime;

import std.bytes.Bytes;
import std.fs.Files;
import std.fs.Path;

/** Options for scaffolding a new runtime `.hx` Materia extension package. */
struct ScaffoldExtensionOptions {
  /** Extension identifier (for example `"acme.bolt-checker"`). */
  public final id:String;

  /** Target environment: `"editor"`, `"headless"`, or `"both"`. */
  public final target:String = "editor";

  /** Optional human-readable name shown in the Extensions panel (derived from `id` when omitted). */
  public final displayName:Null<String> = null;

  /** Optional output folder; defaults to `<userExtensionsDir>/<slug>`. */
  public final outputDirectory:Null<Path> = null;

  /** Whether to overwrite an existing `plugin.toml` / `.hx` file in the target folder. */
  public final overwrite:Bool = false;
}

/** Files created by `SourceExtensionScaffolder.scaffold(...)`. */
struct ScaffoldExtensionResult {
  public final id:String;
  public final target:String;
  public final displayName:String;
  public final directory:Path;
  public final manifestPath:Path;
  public final sourcePath:Path;
}

/**
 * Generates ready-to-run `plugin.toml` + `.hx` runtime extension skeletons into the user's Materia
 * extensions directory (or an explicit path) for `"editor"`, `"headless"`, or `"both"` targets.
 */
class SourceExtensionScaffolder {
  /** Creates a new extension package on disk and returns the generated file paths. */
  public static function scaffold(options:ScaffoldExtensionOptions):Result<ScaffoldExtensionResult, String> {
    final normalizedId = options.id.trim();
    if (!isValidId(normalizedId)) {
      return Err('Invalid extension id "$normalizedId" (use lowercase letters, digits, ".", "-", or "_")');
    }
    final target = options.target.trim().toLowerCase();
    if (target != "editor" && target != "headless" && target != "both") {
      return Err('Unsupported extension target "$target" (expected "editor", "headless", or "both")');
    }
    final slug = slugify(normalizedId);
    final displayName = resolveDisplayName(options.displayName, normalizedId);
    final sourceFileName = toPascalCase(slug) + "Extension.hx";

    final targetDir = options.outputDirectory ?? {
      final base = SourceExtensionLoader.defaultUserDirectory();
      if (base == null) {
        return Err("Cannot resolve user extensions directory; pass --dir=<path> or set MATERIA_EXTENSIONS_DIR");
      }
      base.join(slug);
    };
    final manifestPath = targetDir.join("plugin.toml");
    final sourcePath = targetDir.join(sourceFileName);

    if (!options.overwrite) {
      if (Files.metadata(manifestPath) is Ok(_)) {
        return Err('Manifest already exists at "$manifestPath" (pass --force to overwrite)');
      }
      if (Files.metadata(sourcePath) is Ok(_)) {
        return Err('Source file already exists at "$sourcePath" (pass --force to overwrite)');
      }
    }

    ensureDirectoryTree(targetDir);
    final manifestText = buildManifest(normalizedId, displayName, sourceFileName, target, slug);
    final sourceText = buildSource(displayName, target, slug);

    if (Files.writeText(manifestPath, manifestText) is Err(err)) {
      return Err('Failed to write "$manifestPath": $err');
    }
    if (Files.writeText(sourcePath, sourceText) is Err(err)) {
      return Err('Failed to write "$sourcePath": $err');
    }
    return Ok(ScaffoldExtensionResult(normalizedId, target, displayName, targetDir, manifestPath, sourcePath));
  }

  static function buildManifest(id:String, displayName:String, sourceFileName:String, target:String,
      slug:String):String {
    final escapedName = escapeToml(displayName);
    if (target == "headless") {
      final domain = domainFromId(id, slug);
      return [
        'id = "$id"',
        'version = "0.1.0"',
        'apiVersion = ${SourceExtensionHost.API_VERSION}',
        'displayName = "$escapedName"',
        'source = "$sourceFileName"',
        'targets = ["headless"]',
        'capabilities = ["part.read"]',
        'commandDomain = "$domain"',
        '',
        '[[commands]]',
        'name = "$domain.ping"',
        'doc = "Sample command for $escapedName"',
        'readOnly = true',
        'handler = "runCommand"',
      ].join("\n") + "\n";
    }
    final targetsToml = target == "both" ? '["editor", "headless"]' : '["editor"]';
    final capsToml = target == "both" ? '["scene.read", "part.read"]' : '["scene.read"]';
    final lines:Array<String> = [
      'id = "$id"',
      'version = "0.1.0"',
      'apiVersion = ${SourceExtensionHost.API_VERSION}',
      'displayName = "$escapedName"',
      'source = "$sourceFileName"',
      'targets = $targetsToml',
      'capabilities = $capsToml',
    ];
    if (target == "both") {
      final domain = domainFromId(id, slug);
      lines.push('commandDomain = "$domain"');
    }
    lines.push("");
    lines.push("[workbench]");
    lines.push('id = "$slug"');
    lines.push('title = "$escapedName"');
    lines.push('domain = "all"');
    lines.push('description = "Custom runtime extension $escapedName"');
    lines.push("defaultEnabled = true");
    lines.push("");
    lines.push("[[commands]]");
    lines.push('id = "$id.run"');
    if (target == "both") {
      final domain = domainFromId(id, slug);
      lines.push('name = "$domain.run"');
      lines.push('doc = "Run $escapedName"');
      lines.push("readOnly = true");
    }
    lines.push('label = "$escapedName: Run"');
    lines.push('handler = "runCommand"');
    lines.push("");
    lines.push("[[panels]]");
    lines.push('id = "$slug-panel"');
    lines.push('title = "$escapedName"');
    lines.push('handler = "renderPanel"');
    lines.push('region = "right"');
    lines.push("menuOrder = 99");
    return lines.join("\n") + "\n";
  }

  static function buildSource(displayName:String, target:String, slug:String):String {
    final escapedName = escapeHaxe(displayName);
    if (target == "headless") {
      return [
        'import materia.ExtensionHost;',
        '',
        'function runCommand():String {',
        '  final part = ExtensionHost.currentPartSource();',
        '  _ = ExtensionHost.log("$escapedName ran (part bytes=" + part.byteLength() + ")");',
        '  return \'{"ok":true,"extensionId":"\' + ExtensionHost.extensionId() + \'","bytes":\' + part.byteLength() + \'}\';',
        '}',
        '',
        'function main():Void {}',
      ].join("\n") + "\n";
    }
    if (target == "both") {
      return [
        'import materia.Host;',
        '',
        'function runCommand():String {',
        '  final extId = Host.extensionId();',
        '  _ = Host.log("$escapedName ran (" + extId + ")");',
        '  return \'{"ok":true,"id":"\' + extId + \'"}\';',
        '}',
        '',
        'function renderPanel():String {',
        '  return "$escapedName ready (" + Host.extensionId() + ")";',
        '}',
        '',
        'function main():Void {}',
      ].join("\n") + "\n";
    }
    return [
      'import haxeon.ui.Insets;',
      'import haxeon.ui.LayoutAxis;',
      'import haxeon.ui.LayoutStyle;',
      'import haxeon.ui.PluginUi;',
      'import haxeon.ui.widgets.Keyed;',
      'import haxeon.ui.widgets.controls.Button;',
      'import haxeon.ui.widgets.controls.StatusBadge;',
      'import haxeon.ui.widgets.controls.StatusBadge.StatusTone;',
      'import haxeon.ui.widgets.layout.Column;',
      'import haxeon.ui.widgets.layout.Row;',
      'import haxeon.ui.widgets.text.Text;',
      'import materia.EditorHost;',
      '',
      'function runCommand():String {',
      '  final count = EditorHost.sceneObjectCount();',
      '  _ = EditorHost.log("$escapedName: " + count + " scene objects");',
      '  return "ok";',
      '}',
      '',
      'function renderPanel():String {',
      '  final count = EditorHost.sceneObjectCount();',
      '  return PluginUi.render(Column([',
      '    Keyed("hdr", Row([',
      '      Keyed("title", Text("$escapedName")),',
      '      Keyed("badge", StatusBadge(count + " objects", StatusTone.Info))',
      '    ], LayoutStyle {childGap = 6.0})),',
      '    Keyed("run", Button("Log Scene Count", onClick: () -> {',
      '      _ = runCommand();',
      '    }))',
      '  ], LayoutStyle {',
      '    width = LayoutAxis.grow(),',
      '    childGap = 6.0,',
      '    padding = Insets(8.0, 8.0, 8.0, 8.0)',
      '  }), "$slug-panel");',
      '}',
      '',
      'function main():Void {}',
    ].join("\n") + "\n";
  }

  static function isValidId(id:String):Bool {
    if (id.isEmpty()) return false;
    final raw = Bytes.ofString(id);
    for (i in 0...raw.length) {
      final code = raw.get(i);
      final ok = (code >= 97 && code <= 122) || (code >= 48 && code <= 57) || code == 46 || code == 45 || code == 95;
      if (!ok) return false;
    }
    return !id.startsWith(".") && !id.endsWith(".") && !id.contains("..");
  }

  static function slugify(id:String):String {
    var out = id.replace(".", "-").replace("_", "-");
    while (out.contains("--")) out = out.replace("--", "-");
    return out;
  }

  static function domainFromId(id:String, slug:String):String {
    final parts = id.split(".");
    final first = parts.length > 0 ? parts[0].trim() : "";
    return first.isEmpty() ? slug.replace("-", "_") : first;
  }

  static function resolveDisplayName(explicit:Null<String>, id:String):String {
    final trimmed = explicit?.trim() ?? "";
    if (!trimmed.isEmpty()) return trimmed;
    final tokens = slugify(id).split("-");
    final words:Array<String> = [];
    for (token in tokens) {
      if (token.isEmpty()) continue;
      words.push(capitalize(token));
    }
    return words.length == 0 ? id : words.join(" ");
  }

  static function toPascalCase(slug:String):String {
    final tokens = slug.split("-");
    var out = "";
    for (token in tokens) {
      if (!token.isEmpty()) out += capitalize(token);
    }
    return out.isEmpty() ? "Custom" : out;
  }

  static function capitalize(word:String):String {
    if (word.isEmpty()) return word;
    final start = word.startIndex();
    final next = word.indexAfter(start);
    return word.slice(start, next).toUpperCase() + word.slice(next, word.endIndex());
  }

  static function escapeToml(value:String):String return value.replace("\\", "\\\\").replace('"', '\\"');

  static function escapeHaxe(value:String):String return value.replace("\\", "\\\\").replace('"', '\\"');

  static function ensureDirectoryTree(dir:Path):Void {
    if (Files.metadata(dir) is Ok(_)) return;
    final parent = dir.parent();
    if (parent != null && parent.toString() != dir.toString()) ensureDirectoryTree(parent);
    _ = Files.createDirectory(dir);
  }
}
