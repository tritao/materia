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
 * pixel scales, writing PNGs, `manifest.json`, and a self-contained `index.html` review viewer into `<DIR>`.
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
    writeViewerHtml(trimmed, width, height, records);
    println('Component Lab golden capture: ${records.length} stories x ${VARIANTS.length} variants '
      + '($totalImages PNGs) written to $trimmed/index.html');
    return 0;
  }

  static function writeManifest(outputDir:String, width:Int, height:Int, records:Array<CapturedStory>):Void {
    final manifest = JsonValue.Object(JsonObject.of([
      JsonField("version", JsonValue.Integer(1)),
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

  static function writeViewerHtml(outputDir:String, width:Int, height:Int, records:Array<CapturedStory>):Void {
    final cards:Array<String> = [];
    for (record in records) {
      final light1x = findShot(record, "light-1x");
      final dark1x = findShot(record, "dark-1x");
      final light2x = findShot(record, "light-2x");
      final dark2x = findShot(record, "dark-2x");
      cards.push('<section class="story" data-group="' + escapeHtml(record.group) + '">'
        + '<header class="story-head">'
        + '<div><span class="eyebrow">' + escapeHtml(record.group) + '</span>'
        + '<h2>' + escapeHtml(record.title) + '</h2>'
        + '<p>' + escapeHtml(record.description) + '</p></div>'
        + '<code>' + escapeHtml(record.id) + '</code>'
        + '</header>'
        + '<div class="pair">'
        + shotFigure("Light", light1x, light2x)
        + shotFigure("Dark", dark1x, dark2x)
        + '</div></section>');
    }

    final doc = '<!DOCTYPE html>\n'
      + '<html lang="en">\n<head>\n<meta charset="utf-8">\n'
      + '<meta name="viewport" content="width=device-width,initial-scale=1">\n'
      + '<title>Materia Component Lab Golden Gallery</title>\n'
      + '<style>\n'
      + ':root{--bg:#0f131a;--card:#171d27;--border:#2b3444;--fg:#e8eef8;--muted:#9aa8be;--accent:#4c9be8;}\n'
      + '*{box-sizing:border-box;}body{margin:0;background:var(--bg);color:var(--fg);'
      + 'font:14px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;}\n'
      + '.top{position:sticky;top:0;z-index:10;display:flex;align-items:center;justify-content:space-between;'
      + 'gap:16px;padding:14px 24px;background:rgba(15,19,26,.94);backdrop-filter:blur(8px);'
      + 'border-bottom:1px solid var(--border);}\n'
      + '.top h1{margin:0;font-size:16px;font-weight:600;}.meta{color:var(--muted);font-size:12px;}\n'
      + '.controls{display:flex;gap:8px;}\n'
      + '.btn{border:1px solid var(--border);background:var(--card);color:var(--fg);padding:6px 12px;'
      + 'border-radius:6px;cursor:pointer;font-size:12px;font-weight:600;}\n'
      + '.btn.active{border-color:var(--accent);background:#1b3352;color:#fff;}\n'
      + 'main{max-width:1680px;margin:0 auto;padding:24px;display:flex;flex-direction:column;gap:24px;}\n'
      + '.story{background:var(--card);border:1px solid var(--border);border-radius:10px;padding:18px;}\n'
      + '.story-head{display:flex;justify-content:space-between;align-items:flex-start;gap:12px;margin-bottom:14px;}\n'
      + '.eyebrow{display:block;font-size:11px;font-weight:700;letter-spacing:.08em;text-transform:uppercase;'
      + 'color:var(--accent);margin-bottom:2px;}\n'
      + '.story-head h2{margin:0;font-size:16px;}.story-head p{margin:4px 0 0;color:var(--muted);font-size:13px;}\n'
      + '.story-head code{color:var(--muted);background:#0d1117;border:1px solid var(--border);'
      + 'padding:3px 8px;border-radius:5px;font-size:12px;white-space:nowrap;}\n'
      + '.pair{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px;}\n'
      + '@media(max-width:980px){.pair{grid-template-columns:1fr;}}\n'
      + 'figure{margin:0;background:#0b0e14;border:1px solid var(--border);border-radius:8px;overflow:hidden;}\n'
      + 'figcaption{display:flex;justify-content:space-between;align-items:center;padding:8px 12px;'
      + 'font-size:12px;color:var(--muted);border-bottom:1px solid var(--border);}\n'
      + 'figure img{display:block;width:100%;height:auto;cursor:zoom-in;}\n'
      + '#lightbox{position:fixed;inset:0;z-index:50;display:none;align-items:center;justify-content:center;'
      + 'background:rgba(0,0,0,.86);padding:24px;cursor:zoom-out;}\n'
      + '#lightbox.open{display:flex;}#lightbox img{max-width:100%;max-height:100%;border-radius:6px;'
      + 'box-shadow:0 16px 48px rgba(0,0,0,.6);}\n'
      + '</style>\n</head>\n<body>\n'
      + '<header class="top"><div><h1>Materia Component Lab Golden Gallery</h1>'
      + '<div class="meta">' + records.length + ' stories &middot; ' + width + '&times;' + height
      + ' logical px &middot; Light &amp; Dark &middot; 1&times; &amp; 2&times;</div></div>'
      + '<div class="controls">'
      + '<button class="btn active" id="scale1" type="button">1&times; Scale</button>'
      + '<button class="btn" id="scale2" type="button">2&times; HiDPI</button>'
      + '</div></header>\n'
      + '<main>\n' + cards.join("\n") + '\n</main>\n'
      + '<div id="lightbox"><img alt="Enlarged story capture"></div>\n'
      + '<script>\n'
      + 'const s1=document.getElementById("scale1"),s2=document.getElementById("scale2");\n'
      + 'function setScale(two){\n'
      + '  s1.classList.toggle("active",!two);s2.classList.toggle("active",two);\n'
      + '  document.querySelectorAll("img[data-1x]").forEach(img=>{\n'
      + '    img.src=two?img.dataset["2x"]:img.dataset["1x"];\n'
      + '    const dim=img.closest("figure").querySelector(".dim");\n'
      + '    if(dim)dim.textContent=two?img.dataset["dim2x"]:img.dataset["dim1x"];\n'
      + '  });\n'
      + '}\n'
      + 's1.onclick=()=>setScale(false);s2.onclick=()=>setScale(true);\n'
      + 'const lb=document.getElementById("lightbox"),lbi=lb.querySelector("img");\n'
      + 'document.querySelectorAll("figure img").forEach(img=>{\n'
      + '  img.onclick=()=>{lbi.src=img.src;lb.classList.add("open");};\n'
      + '});\n'
      + 'lb.onclick=()=>lb.classList.remove("open");\n'
      + 'window.addEventListener("keydown",e=>{if(e.key==="Escape")lb.classList.remove("open");});\n'
      + '</script>\n</body>\n</html>\n';
    final indexPath = outputDir + "/index.html";
    checkIo(Files.writeText(indexPath, doc), 'Failed to write $indexPath');
  }

  static function checkIo<T>(result:Result<T, FileError>, context:String):T {
    return switch result {
      case Ok(value): value;
      case Err(error): throw Exception('$context: $error');
    };
  }

  static function shotFigure(label:String, shot1x:Null<CapturedShot>, shot2x:Null<CapturedShot>):String {
    final s1 = shot1x?.image ?? "";
    final s2 = shot2x?.image ?? s1;
    final d1 = shot1x == null ? "" : '${shot1x.width}x${shot1x.height}';
    final d2 = shot2x == null ? d1 : '${shot2x.width}x${shot2x.height}';
    return '<figure><figcaption><span>' + escapeHtml(label) + '</span>'
      + '<span class="dim">' + escapeHtml(d1) + '</span></figcaption>'
      + '<img src="' + escapeHtml(s1) + '" data-1x="' + escapeHtml(s1) + '" data-2x="' + escapeHtml(s2)
      + '" data-dim1x="' + escapeHtml(d1) + '" data-dim2x="' + escapeHtml(d2)
      + '" alt="' + escapeHtml(label) + ' capture"></figure>';
  }

  static function findShot(record:CapturedStory, variant:String):Null<CapturedShot> {
    for (shot in record.shots) {
      if (shot.variant == variant) return shot;
    }
    return null;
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

  static function escapeHtml(text:String):String
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;");
}
