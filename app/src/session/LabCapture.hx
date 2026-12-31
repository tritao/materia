package app.session;

import haxeon.image.ImageTypes.PixelFormat;
import haxeon.image.Images;
import haxeon.platform.app.Runtime;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import haxeon.ui.host.HeadlessUiHost;
import haxeon.ui.lab.ComponentLab;
import haxeon.ui.theme.Theme;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.fs.FileError;
import std.fs.Files;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
#if !wasm
import std.process.Command;
#end

private typedef CaptureVariant = {
  final id:String;
  final label:String;
  final themeName:String;
  final scale:Float;
  final dark:Bool;
}

private typedef CapturedShot = {
  final variant:String;
  final image:String;
  final width:Int;
  final height:Int;
}

private typedef CapturedStory = {
  final id:String;
  final slug:String;
  final title:String;
  final group:String;
  final description:String;
  final shots:Array<CapturedShot>;
}

/**
 * Headless Component Lab golden capture (`--lab-capture=<DIR>`).
 *
 * Renders every `--lab` story using `HeadlessUiHost` (zero window, zero Xvfb) across light + dark themes and 1x + 2x
 * pixel scales, writing PNGs and `manifest.json` (`"kind": "component-lab"`), then delegates `index.html` generation
 * to `app/tools/visual-gallery.py`.
 */
class LabCapture {
  static inline final DEFAULT_WIDTH = 1280;
  static inline final DEFAULT_HEIGHT = 800;

  static final VARIANTS:ReadonlyArray<CaptureVariant> = [
    {id: "light-1x", label: "Light 1x", themeName: "light", scale: 1.0, dark: false},
    {id: "dark-1x", label: "Dark 1x", themeName: "dark", scale: 1.0, dark: true},
    {id: "light-2x", label: "Light 2x", themeName: "light", scale: 2.0, dark: false},
    {id: "dark-2x", label: "Dark 2x", themeName: "dark", scale: 2.0, dark: true}
  ];

  public static function run(outputDir:String, args:Array<String>):Int {
    final trimmed = outputDir.trim();
    if (trimmed == "") {
      println("materia: --lab-capture requires a non-empty directory path");
      return 2;
    }
    var width = DEFAULT_WIDTH;
    var height = DEFAULT_HEIGHT;
    var filterStory:Null<String> = null;
    for (arg in args) {
      if (arg.startsWith("--width=")) {
        switch Int.parse(arg.removePrefix("--width=").trim()) {
          case Ok(v) if (v >= 480): width = v;
          case _:
            println("materia: --width requires at least 480 pixels");
            return 2;
        }
      } else if (arg.startsWith("--height=")) {
        switch Int.parse(arg.removePrefix("--height=").trim()) {
          case Ok(v) if (v >= 360): height = v;
          case _:
            println("materia: --height requires at least 360 pixels");
            return 2;
        }
      } else if (arg.startsWith("--story=")) {
        final id = arg.removePrefix("--story=").trim();
        if (id == "") {
          println("materia: --story requires an ID");
          return 2;
        }
        filterStory = id;
      }
    }

    final catalog = ComponentLab();
    final stories = filterStory == null ? catalog.stories
      : [for (story in catalog.stories) if (story.id == filterStory) story];
    if (stories.length == 0) {
      println('materia: unknown --story "$filterStory"; available: '
        + [for (story in catalog.stories) story.id].join(", "));
      return 2;
    }

    checkIo(Files.createDirectory(trimmed), 'Failed to create output directory $trimmed');
    for (variant in VARIANTS) {
      final dir = trimmed + "/" + variant.id;
      checkIo(Files.createDirectory(dir), 'Failed to create variant directory $dir');
    }

    final runtime = Runtime.start();
    defer runtime.dispose();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.addDefaultFonts();
    final host = HeadlessUiHost(fonts, runtime.events);
    defer host.dispose();

    final records:Array<CapturedStory> = [
      for (story in stories) {
        id: story.id,
        slug: slugify(story.id),
        title: story.title,
        group: story.group,
        description: story.description,
        shots: []
      }
    ];

    var totalImages = 0;
    for (variant in VARIANTS) {
      final theme = variant.dark ? Theme.dark() : Theme.light();
      final fbWidth = Math.max(1.0, Math.round(width * variant.scale)).toInt();
      final fbHeight = Math.max(1.0, Math.round(height * variant.scale)).toInt();
      final frame = LayoutFrame(width, height);
      frame.pixelScale = variant.scale;
      var rgba:Null<Bytes> = null;

      for (index in 0...stories.length) {
        final story = stories[index];
        final record = records[index];
        final ui = UiContext(null, fonts, theme);
        defer ui.dispose();
        ui.buildContext.environment.reducedMotion = true;
        final lab = ComponentLab(story.id);
        // Two submits so layout metrics and inspector content settle deterministically.
        ui.submit(lab.view(ui), frame);
        ui.submit(lab.view(ui), frame);
        rgba = host.captureRgba(ui, width, height, variant.scale, rgba);

        final relPath = variant.id + "/" + record.slug + ".png";
        final fullPath = trimmed + "/" + relPath;
        final png = switch Images.encodePng(rgba, fbWidth, fbHeight, PixelFormat.Rgba8) {
          case Ok(bytes): bytes;
          case Err(error): throw Exception('Failed to encode PNG $fullPath: ${error.describe()}');
        };
        checkIo(Files.write(fullPath, png), 'Failed to write PNG $fullPath');
        record.shots.push({
          variant: variant.id,
          image: relPath,
          width: fbWidth,
          height: fbHeight
        });
        totalImages++;
      }
    }

    writeManifest(trimmed, width, height, records);
    final htmlGenerated = generateGalleryHtml(trimmed);
    println('Component Lab golden capture: ${records.length} stories x ${VARIANTS.length} variants '
      + '($totalImages PNGs) written to $trimmed' + (htmlGenerated ? "/index.html" : "/manifest.json"));
    return 0;
  }

  static function writeManifest(outputDir:String, width:Int, height:Int, records:Array<CapturedStory>):Void {
    final manifest = JsonValue.Object(JsonObject.of([
      JsonField("version", JsonValue.Integer(1)),
      JsonField("kind", JsonValue.Text("component-lab")),
      JsonField("logicalWidth", JsonValue.Integer(std.Int64.ofInt(width))),
      JsonField("logicalHeight", JsonValue.Integer(std.Int64.ofInt(height))),
      JsonField("variants", JsonValue.List([
        for (variant in VARIANTS) JsonValue.Object(JsonObject.of([
          JsonField("id", JsonValue.Text(variant.id)),
          JsonField("label", JsonValue.Text(variant.label)),
          JsonField("theme", JsonValue.Text(variant.themeName)),
          JsonField("scale", JsonValue.Number(variant.scale))
        ]))
      ])),
      JsonField("stories", JsonValue.List([
        for (record in records) JsonValue.Object(JsonObject.of([
          JsonField("id", JsonValue.Text(record.id)),
          JsonField("title", JsonValue.Text(record.title)),
          JsonField("group", JsonValue.Text(record.group)),
          JsonField("description", JsonValue.Text(record.description)),
          JsonField("shots", JsonValue.List([
            for (shot in record.shots) JsonValue.Object(JsonObject.of([
              JsonField("variant", JsonValue.Text(shot.variant)),
              JsonField("image", JsonValue.Text(shot.image)),
              JsonField("width", JsonValue.Integer(std.Int64.ofInt(shot.width))),
              JsonField("height", JsonValue.Integer(std.Int64.ofInt(shot.height)))
            ]))
          ]))
        ]))
      ]))
    ]));
    final manifestPath = outputDir + "/manifest.json";
    checkIo(Files.writeText(manifestPath, Json.print(manifest, "  ") + "\n"),
      'Failed to write $manifestPath');
  }

  static function findGalleryScript():Null<String> {
    for (candidate in ["app/tools/visual-gallery.py", "tools/visual-gallery.py", "../app/tools/visual-gallery.py"]) {
      if (Files.metadata(candidate).isOk()) return candidate;
    }
    return null;
  }

  static function generateGalleryHtml(outputDir:String):Bool {
    #if !wasm
    final script = findGalleryScript();
    if (script == null) {
      println('materia: skipped index.html (visual-gallery.py not found); run visual-gallery.py lab "$outputDir"');
      return false;
    }
    return switch Command("python3").args([script, "lab", outputDir]).status() {
      case Ok(exit) if (exit.succeeded()): true;
      case Ok(exit):
        println('materia: visual-gallery.py failed (${exit.describe()}); manifest written to $outputDir/manifest.json');
        false;
      case Err(error):
        println('materia: failed to run visual-gallery.py ($error); run visual-gallery.py lab "$outputDir"');
        false;
    };
    #else
    return false;
    #end
  }

  static function checkIo<T>(result:Result<T, FileError>, context:String):T {
    return switch result {
      case Ok(value): value;
      case Err(error): throw Exception('$context: $error');
    };
  }

  static function slugify(id:String):String {
    final chars:Array<String> = [];
    for (code in id.codePoints()) {
      final isAlphaNum = (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
      chars.push(isAlphaNum ? String.fromCharCode(code).toLowerCase() : "-");
    }
    final joined = chars.join("");
    return joined == "" ? "story" : joined;
  }
}
