package app.editor;

import app.RepositoryFiles;
import app.editor.ExampleBrowser.ExampleFamily;
import app.editor.ExampleCatalog.ExampleEntry;
import haxeon.ui.Canvas;
import haxeon.ui.Canvas.LineCap;
import haxeon.ui.Canvas.LineJoin;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Image;
import haxeon.ui.Image.ImageFilter;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.core.View;
import haxeon.ui.style.Mask;
import haxeon.ui.style.StyleSheet;
import haxeon.ui.style.StyleSheet.StyleSelector;
import haxeon.ui.style.StyleValue;
import haxeon.ui.widgets.CanvasView;
import haxeon.ui.widgets.ImageView;
import haxeon.ui.widgets.ImageView.ImageFit;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.ScopedStyleSheet;

/**
 * The picture at the top of an example's card: a pre-rendered screenshot of the example or of its family when one ships
 * with the editor, otherwise a line drawing. Each family has its own drawing, which all of its variants share.
 */
class StartExamplePreview {
  /** The size the drawings are laid out in. A wider or narrower card keeps them centred. */
  static inline final DRAWING_WIDTH:Float = 226.0;
  static inline final DRAWING_HEIGHT:Float = 88.0;

  /** The gap between a screenshot and the card's edge. */
  static inline final FRAME_MARGIN:Float = 4.0;
  static inline final FRAME_BORDER:Float = 1.0;
  static inline final FRAME_RADIUS:Float = 5.0;

  /** Where screenshots ship, from the repository root. */
  static inline final REPOSITORY_DIRECTORY = "app/assets/previews";

  /** Where they ship beside an installed program, and in `app/`. */
  static inline final INSTALLED_DIRECTORY = "assets/previews";

  /** Screenshots by example or family id; null records one that is missing or failed to load, so it is tried once. */
  @:processWide("shipped pictures, which do not change during a run, on the editor's thread")
  static final screenshots:Map<String, Null<Image>> = new Map();
  @:processWide("where the program ships its pictures, which cannot change, on the editor's thread")
  static var searched:Null<Array<String>> = null;
  @:processWide("one constant style sheet, made on the editor's thread")
  static var roundedImages:Null<StyleSheet> = null;

  /**
   * The preview of `entry` for a card `cardWidth` wide; `ink` colours a drawing and `border` frames a screenshot. A
   * picture in `thumbnails` of the example's own project, from the user saving it, comes before the shipped one.
   */
  public static function build(family:ExampleFamily,
      entry:ExampleEntry,
      ink:Color,
      border:Color,
      cardWidth:Float,
      thumbnails:DocumentThumbnails):View {
    var image = savedPicture(entry, thumbnails);
    if (image == null) image = screenshot(entry.id);
    if (image == null) image = screenshot(family.id);
    return image == null ? drawing(family.id, ink, Math.max(1.0, cardWidth - 24.0)) : framed(image, border, cardWidth);
  }

  /** The user's own picture of an example's project. Variants share one project file, so theirs would be ambiguous. */
  static function savedPicture(entry:ExampleEntry, thumbnails:DocumentThumbnails):Null<Image> {
    if (entry.variantId != null) return null;
    return switch entry.kind {
      case Project(path) | DocumentProject(path) | DesignFile(path): thumbnails.load(RepositoryFiles.resolve(path));
      default: null;
    };
  }

  /** `image` cropped to fill a rounded, bordered frame, as tall with its margin as a drawing. */
  public static function framed(image:Image, border:Color, cardWidth:Float):View {
    var imageStyle = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    // The card's button already names the example, so the image has no accessible name of its own.
    var picture = new ScopedStyleSheet(imageRounding(), new ImageView(image, null, imageStyle, ImageFit.Cover));
    // An image paints over its own box's border, so the border is the frame showing around it.
    var frameStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      padding = new Insets(FRAME_BORDER, FRAME_BORDER, FRAME_BORDER, FRAME_BORDER),
      background = border,
      radius = CornerRadii.all(FRAME_RADIUS)
    };
    var style = new LayoutStyle {
      width = LayoutAxis.fixed(cardWidth),
      height = LayoutAxis.fixed(DRAWING_HEIGHT),
      padding = new Insets(FRAME_MARGIN, FRAME_MARGIN, FRAME_MARGIN, 0.0)
    };
    return new Column([new Keyed("frame", new Column([new Keyed("image", picture)], frameStyle))], style);
  }

  /** Rounds an image's corners to the inside of the frame; layout clips are rectangular. */
  static function imageRounding():StyleSheet {
    var existing = roundedImages;
    if (existing != null) return existing;
    var sheet = new StyleSheet("start-example-preview");
    sheet.rule(StyleSelector.widget(ImageView.Kind),
      [StyleValue.mask(Mask.roundedRect(FRAME_RADIUS - FRAME_BORDER))]);
    roundedImages = sheet;
    return sheet;
  }

  /** The screenshot named `id`, loaded the first time it is asked for. */
  static function screenshot(id:String):Null<Image> {
    if (screenshots.exists(id)) return screenshots.get(id);
    var image = load(id);
    screenshots.set(id, image);
    return image;
  }

  /** The first readable `id`.png, then `id`.jpg; null without one, or without a renderer to hold it. */
  static function load(id:String):Null<Image> {
    for (extension in ["png", "jpg"]) {
      for (directory in directories()) {
        var path = std.fs.Path.of(directory).join(id + "." + extension).toString();
        if (!std.fs.Files.metadata(path).isOk()) continue;
        try {
          return Image.loadFile(path, ImageFilter.Linear);
        } catch (_:Exception) {
          // Missing or unreadable screenshot candidate; try the next extension/directory.
        }
      }
    }
    return null;
  }

  /** The directories screenshots may be in: the checkout's, the one beside the program, then the working directory's. */
  static function directories():Array<String> {
    var known = searched;
    if (known != null) return known;
    var found = [RepositoryFiles.resolve(REPOSITORY_DIRECTORY)];
    #if !wasm
    if (std.fs.Files.canonical(std.process.Environment.programPath().toString()) is Ok(program)) {
      var beside = program.parent();
      if (beside != null) found.push(beside.join(INSTALLED_DIRECTORY).toString());
    }
    #end
    found.push(INSTALLED_DIRECTORY);
    searched = found;
    return found;
  }

  static function drawing(id:String, ink:Color, width:Float):View {
    var style = new LayoutStyle {width = LayoutAxis.fixed(width), height = LayoutAxis.fixed(DRAWING_HEIGHT)};
    return new CanvasView((canvas, geometry) -> {
      var left = (width - DRAWING_WIDTH) * 0.5;
      // Outlines carry the silhouette; details are thinner so small features stay legible.
      var outline = new PreviewPen(left);
      var detail = new PreviewPen(left);
      draw(id, outline, detail);
      detail.stroke(canvas, ink, 1.25);
      outline.stroke(canvas, ink, 2.25);
    }, style, null, false);
  }

  static function draw(id:String, o:PreviewPen, d:PreviewPen):Void {
    switch id {
      case "picking-station", "machine-picking-station":
        pickingStation(o, d);
      case "robot-arm", "machine-robot-arm":
        robotArm(o, d);
      case "reference-arms":
        referenceArms(o, d);
      case "arm-comparison":
        armComparison(o, d);
      case "machine-cobot-arm":
        cobots(o, d);
      case "gantry-picker", "machine-gantry-picker", "machine-xyz-stage":
        gantryPicker(o, d);
      case "overhead-arm", "machine-overhead-arm":
        overheadArm(o, d);
      case "mobile-base", "machine-mobile-base":
        mobileBase(o, d);
      case "tending-controllers", "machine-cabinet-assembly":
        tendingControllers(o, d);
      case "machine-tending", "machine-machine-tending":
        machineTending(o, d);
      case "robot-screwdriving", "machine-robot-screwdriver":
        robotScrewdriving(o, d);
      case "robot-welding", "machine-robot-welder":
        robotWelding(o, d);
      case "mobile-welding":
        mobileWelding(o, d);
      case "gantry-welder", "machine-gantry-welder":
        gantryWelder(o, d);
      case "track-welder", "machine-track-arm":
        trackWelder(o, d);
      case "flexspline-hobber":
        flexsplineHobber(o, d);
      case "mill":
        machiningCentre(o, d);
      case "bench-mills", "machine-bench-mill":
        benchMill(o, d);
      case "cnc-router", "machine-cnc-router":
        desktopRouter(o, d);
      case "sheet-router", "machine-sheet-router":
        sheetRouter(o, d);
      case "foam-cutter", "machine-foam-cutter":
        foamCutter(o, d);
      case "press-brake", "machine-press-brake":
        pressBrake(o, d);
      case "printer", "machine-printer", "machine-corexy":
        printer(o, d);
      case "extrusion-frame":
        extrusionFrame(o, d);
      case "motor-shaft-bearings":
        motorShaftBearings(o, d);
      case "cad-modeling":
        cadModeling(o, d);
      case "two-robot":
        twoRobots(o, d);
      case "worker-rack-to-table":
        workerRackToTable(o, d);
      case "worker-gallery":
        workerGallery(o, d);
      case "housing-two-storey-hip", "housing-t2", "warehouse-500", "plot-two-houses-warehouse":
        architectureBuilding(o, d);
      default:
        drawingSheet(o, d);
    }
  }

  /** Two-storey hip-roof house silhouette with dormer and ground/upper windows. */
  static function architectureBuilding(o:PreviewPen, d:PreviewPen):Void {
    o.line([36, 78, 190, 78]);
    o.line([56, 78, 56, 36, 170, 36, 170, 78]);
    o.line([48, 36, 86, 14, 140, 14, 178, 36]);
    d.line([56, 57, 170, 57]);
    // Dormer on front slope
    o.line([100, 30, 100, 20, 126, 20, 126, 30]);
    d.rect(106, 23, 14, 6);
    // Entry door and windows
    d.rect(72, 62, 14, 16);
    d.rect(98, 62, 22, 10);
    d.rect(134, 62, 22, 10);
    d.rect(70, 42, 18, 10);
    d.rect(104, 42, 18, 10);
    d.rect(138, 42, 18, 10);
  }

  /** A rack of addressed bins with pick lights, beside an operator bench with a monitor. */
  static function pickingStation(o:PreviewPen, d:PreviewPen):Void {
    o.line([38, 80, 38, 10, 128, 10, 128, 80]);
    o.line([38, 40, 128, 40]);
    o.line([38, 70, 128, 70]);
    for (row in 0...2) {
      for (column in 0...3) {
        var x = 43.0 + column * 28.0;
        var y = 22.0 + row * 30.0;
        d.line([x, y, x + 3, y + 15, x + 21, y + 15, x + 24, y], true);
        d.circle(x + 12, y - 6, 2);
      }
    }
    o.line([142, 56, 198, 56]);
    o.line([147, 56, 147, 80]);
    o.line([193, 56, 193, 80]);
    o.rect(156, 24, 30, 20);
    d.line([171, 44, 171, 56]);
    d.line([161, 31, 175, 31]);
    d.line([161, 37, 170, 37]);
  }

  /** One articulated arm on a pedestal, reaching for a block. */
  static function robotArm(o:PreviewPen, d:PreviewPen):Void {
    o.line([68, 80, 74, 62, 102, 62, 108, 80], true);
    o.arm([88, 52, 74, 22, 126, 16, 152, 34], 8.5);
    gripper(o, 152, 39);
    d.rect(145, 66, 14, 14);
    d.line([50, 80, 180, 80]);
  }

  /** Three arms of one catalogue in rising sizes. */
  static function referenceArms(o:PreviewPen, d:PreviewPen):Void {
    o.arm([44, 72, 36, 54, 56, 46, 62, 56], 4.5);
    o.arm([98, 70, 86, 40, 114, 28, 124, 42], 5.5);
    o.arm([164, 68, 148, 24, 184, 12, 198, 32], 6.5);
    for (x in [44.0, 98.0, 164.0]) o.line([x - 11, 80, x + 11, 80]);
    d.line([22, 80, 206, 80]);
    d.line([22, 76, 22, 84]);
    d.line([206, 76, 206, 84]);
  }

  /** The same arm mounted on the floor, the wall and the ceiling. */
  static function armComparison(o:PreviewPen, d:PreviewPen):Void {
    o.line([28, 80, 64, 80]);
    o.arm([46, 71, 34, 44, 60, 32, 68, 46], 5.5);
    o.line([92, 24, 92, 64]);
    o.arm([101, 44, 122, 60, 136, 34, 124, 24], 5.5);
    o.line([160, 8, 198, 8]);
    o.arm([180, 17, 168, 44, 192, 56, 184, 71], 5.5);
    for (i in 0...4) {
      d.line([30 + i * 9, 86, 35 + i * 9, 80]);
      d.line([86, 32 + i * 9, 92, 27 + i * 9]);
      d.line([162 + i * 9, 8, 167 + i * 9, 2]);
    }
  }

  /** A slim arm under its nested reach envelopes. */
  static function cobots(o:PreviewPen, d:PreviewPen):Void {
    o.line([100, 80, 126, 80]);
    o.arm([113, 71, 98, 48, 122, 34, 138, 44], 5.5);
    for (radius in [44.0, 56.0, 68.0]) {
      d.curve(113 - radius, 78, 113 - radius, 78 - radius * 1.1, 113, 78 - radius * 1.1);
      d.curve(113, 78 - radius * 1.1, 113 + radius, 78 - radius * 1.1, 113 + radius, 78);
    }
    d.line([36, 80, 94, 80]);
    d.line([132, 80, 190, 80]);
  }

  /** A portal with a suction column, holding a carton over a stacked pallet. */
  static function gantryPicker(o:PreviewPen, d:PreviewPen):Void {
    o.line([34, 80, 34, 10, 192, 10, 192, 80]);
    d.line([34, 18, 192, 18]);
    o.rect(70, 6, 20, 16);
    o.line([80, 22, 80, 38]);
    d.line([70, 42, 74, 38, 86, 38, 90, 42]);
    o.rect(66, 42, 28, 18);
    d.line([80, 42, 80, 50]);
    for (x in [116.0, 144.0]) {
      o.rect(x, 54, 28, 18);
      d.line([x + 14, 54, x + 14, 61]);
    }
    o.rect(116, 36, 28, 18);
    d.line([130, 36, 130, 43]);
    d.line([110, 75, 178, 75, 178, 80, 110, 80], true);
  }

  /** An inverted arm hanging from the carriage of an overhead bridge, above a table. */
  static function overheadArm(o:PreviewPen, d:PreviewPen):Void {
    o.line([22, 6, 204, 6, 204, 14, 22, 14], true);
    for (i in 0...13) d.line([29 + i * 14, 14, 36 + i * 14, 6]);
    o.rect(84, 14, 30, 9);
    o.arm([99, 30, 122, 42, 146, 30, 152, 50], 6.5);
    d.line([146, 58, 158, 58]);
    d.line([152, 57, 152, 62]);
    d.rect(142, 62, 20, 9);
    o.line([48, 72, 178, 72]);
    o.line([58, 72, 58, 84]);
    o.line([168, 72, 168, 84]);
  }

  /** A low drive base on wheels with a scanning lidar on its deck. */
  static function mobileBase(o:PreviewPen, d:PreviewPen):Void {
    o.line([58, 66, 58, 50, 66, 42, 160, 42, 168, 50, 168, 66], true);
    o.circle(113, 67, 13);
    d.circle(113, 67, 4);
    d.circle(72, 73, 7);
    d.circle(154, 73, 7);
    o.rect(103, 28, 20, 14);
    d.line([103, 34, 123, 34]);
    for (i in 0...3) {
      var reach = 12.0 + i * 12.0;
      var spread = 7.0 + i * 5.0;
      d.curve(123 + reach, 34 - spread, 128 + reach, 34, 123 + reach, 34 + spread * 0.5);
      d.curve(103 - reach, 34 - spread, 98 - reach, 34, 103 - reach, 34 + spread * 0.5);
    }
    d.line([40, 80, 186, 80]);
  }

  /** A controller cabinet wired to an arm on one side and a mill on the other. */
  static function tendingControllers(o:PreviewPen, d:PreviewPen):Void {
    o.rect(88, 8, 50, 58);
    d.line([113, 8, 113, 66]);
    for (i in 0...3) {
      d.rect(94, 15 + i * 11, 13, 6);
      d.rect(119, 15 + i * 11, 13, 6);
    }
    d.circle(100, 56, 3);
    d.circle(126, 56, 3);
    o.line([24, 80, 48, 80]);
    o.arm([36, 71, 26, 46, 48, 34, 58, 46], 5.5);
    o.rect(166, 28, 40, 52);
    d.rect(172, 35, 20, 22);
    d.line([182, 35, 182, 47]);
    d.line([100, 66, 100, 76, 48, 76]);
    d.line([126, 66, 126, 76, 166, 76]);
  }

  /** An arm reaching through the open door of a mill enclosure, with a parts tray. */
  static function machineTending(o:PreviewPen, d:PreviewPen):Void {
    o.rect(112, 8, 92, 72);
    o.rect(120, 18, 52, 42);
    d.line([180, 18, 180, 60]);
    d.line([186, 24, 198, 24, 198, 40, 186, 40], true);
    d.line([150, 18, 150, 32]);
    d.line([145, 32, 155, 32, 152, 39, 148, 39], true);
    d.rect(140, 51, 22, 9);
    o.line([50, 80, 78, 80]);
    o.arm([64, 71, 58, 36, 94, 28, 118, 44], 6.0);
    d.line([124, 41, 132, 41]);
    d.line([124, 48, 132, 48]);
    d.line([20, 64, 46, 64]);
    d.line([24, 64, 24, 80]);
    d.line([42, 64, 42, 80]);
    d.rect(23, 56, 8, 8);
    d.rect(35, 56, 8, 8);
  }

  /** An arm driving a screw into a plate, with one screw enlarged beside it. */
  static function robotScrewdriving(o:PreviewPen, d:PreviewPen):Void {
    o.line([26, 80, 54, 80]);
    o.arm([40, 71, 32, 38, 72, 20, 100, 24], 6.5);
    o.rect(94, 32, 12, 16);
    d.line([100, 48, 100, 58]);
    d.line([95, 58, 105, 58]);
    o.rect(74, 64, 62, 14);
    for (x in [84.0, 126.0]) d.line([x - 4, 64, x - 4, 60, x + 4, 60, x + 4, 64]);
    d.line([100, 58, 100, 72]);
    o.line([162, 24, 162, 14, 194, 14, 194, 24], true);
    o.line([171, 24, 171, 68, 178, 78, 185, 68, 185, 24]);
    d.line([174, 14, 174, 19, 182, 19, 182, 14]);
    for (i in 0...7) d.line([169, 36 + i * 5, 187, 32 + i * 5]);
  }

  /** An arm with a torch striking an arc at a T-joint, fed from a wire spool. */
  static function robotWelding(o:PreviewPen, d:PreviewPen):Void {
    o.line([46, 80, 76, 80]);
    o.arm([61, 71, 48, 34, 90, 18, 118, 26], 7.0);
    o.line([123, 32, 134, 42, 144, 58]);
    d.circle(78, 8, 6);
    d.curve(84, 8, 112, 4, 122, 20);
    o.line([118, 76, 200, 76]);
    o.line([158, 76, 158, 40]);
    o.line([164, 76, 164, 40, 158, 40]);
    spark(d, 151, 68);
  }

  /** A wheeled cart carrying a welding arm to a tall workpiece. */
  static function mobileWelding(o:PreviewPen, d:PreviewPen):Void {
    o.rect(30, 52, 84, 18);
    o.circle(48, 74, 8);
    o.circle(96, 74, 8);
    d.rect(35, 34, 24, 18);
    d.line([40, 40, 54, 40]);
    d.circle(47, 46, 2);
    o.arm([88, 44, 78, 20, 112, 12, 134, 24], 5.5);
    o.line([139, 28, 154, 40]);
    spark(d, 163, 46);
    o.line([174, 82, 174, 14, 182, 14, 182, 82]);
    d.line([182, 60, 198, 82]);
    d.line([20, 82, 206, 82]);
  }

  /** A portal carrying an angled torch along a long beam. */
  static function gantryWelder(o:PreviewPen, d:PreviewPen):Void {
    o.line([30, 80, 30, 8, 196, 8, 196, 80]);
    o.line([30, 18, 196, 18]);
    o.rect(100, 4, 24, 26);
    d.circle(112, 13, 5);
    o.line([112, 30, 112, 38, 124, 52]);
    spark(d, 130, 60);
    o.line([52, 68, 176, 68]);
    o.line([52, 80, 176, 80]);
    d.line([52, 71, 176, 71]);
    d.line([52, 77, 176, 77]);
    for (i in 0...7) d.curve(58 + i * 9, 68, 62 + i * 9, 62, 66 + i * 9, 68);
  }

  /** An arm on a carriage that travels a long rail, welding a seam as long as the rail. */
  static function trackWelder(o:PreviewPen, d:PreviewPen):Void {
    o.line([18, 74, 208, 74, 208, 82, 18, 82], true);
    for (i in 0...18) d.line([28 + i * 10, 74, 28 + i * 10, 78]);
    o.rect(48, 64, 40, 10);
    o.arm([68, 57, 56, 30, 92, 16, 112, 24], 6.0);
    o.line([117, 28, 128, 42]);
    spark(d, 133, 48);
    o.line([104, 56, 204, 56]);
    d.line([204, 56, 204, 62, 104, 62, 104, 56]);
    d.line([26, 58, 40, 58]);
    d.line([31, 54, 26, 58, 31, 62]);
  }

  /** A thin toothed ring meshing with a worm-like hob on its arbor. */
  static function flexsplineHobber(o:PreviewPen, d:PreviewPen):Void {
    o.gear(82, 44, 31, 36, 30);
    d.circle(82, 44, 25);
    d.circle(82, 44, 6);
    d.line([70, 44, 94, 44]);
    d.line([82, 32, 82, 56]);
    o.rect(121, 18, 30, 52);
    for (i in 0...6) {
      o.line([121, 20 + i * 8, 117, 24 + i * 8, 121, 28 + i * 8]);
      o.line([151, 20 + i * 8, 155, 24 + i * 8, 151, 28 + i * 8]);
      d.line([121, 28 + i * 8, 151, 20 + i * 8]);
    }
    o.line([131, 18, 131, 6]);
    o.line([141, 18, 141, 6]);
    o.line([131, 70, 131, 82]);
    o.line([141, 70, 141, 82]);
    d.line([136, 2, 136, 86]);
    d.curve(168, 28, 182, 44, 168, 60);
    d.line([169, 53, 168, 60, 175, 59]);
  }

  /** An enclosed vertical machining centre: window, spindle, control panel and chip tray. */
  static function machiningCentre(o:PreviewPen, d:PreviewPen):Void {
    o.line([44, 76, 44, 18, 58, 6, 160, 6, 160, 76], true);
    o.rect(56, 22, 72, 36);
    d.line([92, 22, 92, 58]);
    d.rect(68, 22, 14, 10);
    d.line([75, 32, 75, 44]);
    d.line([64, 52, 86, 52]);
    d.rect(69, 45, 12, 7);
    d.line([88, 34, 88, 46]);
    d.line([96, 34, 96, 46]);
    o.rect(160, 20, 24, 34);
    d.rect(164, 25, 16, 11);
    for (i in 0...3) {
      d.circle(166 + i * 6, 42, 1.5);
      d.circle(166 + i * 6, 48, 1.5);
    }
    d.line([56, 66, 128, 66]);
    d.line([52, 76, 52, 82]);
    d.line([152, 76, 152, 82]);
  }

  /** An open C-frame mill in side view: column, head, vise and sliding table. */
  static function benchMill(o:PreviewPen, d:PreviewPen):Void {
    o.line([152, 80, 152, 10, 132, 10, 132, 66, 68, 66, 68, 80], true);
    o.rect(88, 14, 38, 24);
    d.line([126, 20, 132, 20]);
    d.line([126, 32, 132, 32]);
    d.rect(98, 4, 18, 10);
    o.line([101, 38, 103, 45, 111, 45, 113, 38]);
    d.line([107, 45, 107, 53]);
    o.rect(66, 60, 66, 6);
    d.line([92, 60, 92, 52, 98, 52, 98, 56, 116, 56, 116, 52, 122, 52, 122, 60]);
    d.circle(58, 63, 5);
    d.line([63, 63, 66, 63]);
    d.line([52, 80, 172, 80]);
  }

  /** A small gantry with a spindle standing over an oblique bed. */
  static function desktopRouter(o:PreviewPen, d:PreviewPen):Void {
    o.line([44, 80, 78, 48, 190, 48, 156, 80], true);
    d.line([74, 73, 91, 57, 156, 57, 139, 73], true);
    o.line([58, 66, 58, 18, 172, 18, 172, 66]);
    o.line([58, 30, 172, 30]);
    d.line([58, 24, 172, 24]);
    o.rect(104, 12, 22, 30);
    d.circle(115, 20, 3);
    o.line([110, 42, 110, 48, 120, 48, 120, 42]);
    d.line([115, 48, 115, 64]);
    d.curve(98, 66, 106, 58, 115, 64);
  }

  /** A full sheet in plan with nested parts, the gantry across it and a rack of tools at its end. */
  static function sheetRouter(o:PreviewPen, d:PreviewPen):Void {
    o.rect(22, 14, 160, 60);
    d.rect(28, 20, 30, 22);
    d.rect(28, 47, 46, 21);
    d.circle(76, 31, 11);
    d.line([148, 20, 176, 20, 176, 44, 164, 44, 164, 32, 148, 32], true);
    d.line([148, 68, 176, 68, 176, 50], true);
    o.rect(100, 6, 18, 76);
    d.line([109, 6, 109, 82]);
    o.rect(94, 34, 30, 20);
    d.circle(109, 44, 5);
    for (i in 0...8) d.circle(198, 13.5 + i * 8.7, 3);
    d.rect(192, 8, 12, 72);
  }

  /** Two towers holding a hot wire across a foam block on a table. */
  static function foamCutter(o:PreviewPen, d:PreviewPen):Void {
    o.line([40, 80, 40, 12]);
    o.line([186, 80, 186, 12]);
    o.rect(34, 34, 12, 12);
    o.rect(180, 34, 12, 12);
    d.line([46, 40, 180, 40]);
    o.line([64, 74, 162, 74]);
    o.line([80, 74, 80, 28, 146, 28, 146, 74]);
    d.line([26, 80, 200, 80]);
  }

  /** A press brake from the front, its ram above a V-die and a bent sheet. */
  static function pressBrake(o:PreviewPen, d:PreviewPen):Void {
    o.line([28, 80, 28, 8, 44, 8, 44, 80], true);
    o.line([182, 80, 182, 8, 198, 8, 198, 80], true);
    o.rect(44, 14, 138, 20);
    d.rect(60, 4, 12, 16);
    d.rect(154, 4, 12, 16);
    d.line([66, 20, 66, 28]);
    d.line([160, 20, 160, 28]);
    o.line([104, 34, 104, 42, 113, 56, 122, 42, 122, 34]);
    o.line([70, 42, 113, 62, 156, 42]);
    o.line([86, 78, 86, 62, 98, 62, 113, 72, 128, 62, 140, 62, 140, 78]);
    o.line([44, 78, 182, 78]);
  }

  /** A printer frame with a filament spool, a nozzle and a part rising in layers. */
  static function printer(o:PreviewPen, d:PreviewPen):Void {
    o.rect(56, 8, 104, 72);
    d.line([56, 22, 160, 22]);
    d.line([56, 26, 160, 26]);
    o.line([98, 18, 118, 18, 118, 34, 111, 42, 105, 42, 98, 34], true);
    o.line([68, 70, 148, 70]);
    for (i in 0...6) d.line([90 - i, 48 + i * 4, 126 + i, 48 + i * 4]);
    d.line([90, 46, 84, 70]);
    d.line([126, 46, 132, 70]);
    d.line([108, 42, 108, 46]);
    o.circle(180, 28, 14);
    d.circle(180, 28, 5);
    d.curve(172, 16, 140, -4, 108, 18);
    d.line([76, 70, 76, 80]);
    d.line([140, 70, 140, 80]);
  }

  /** An oblique frame of extrusions beside the slotted section they share. */
  static function extrusionFrame(o:PreviewPen, d:PreviewPen):Void {
    o.rect(28, 30, 76, 50);
    o.rect(35, 37, 62, 36);
    o.line([28, 30, 52, 10, 128, 10, 104, 30]);
    o.line([128, 10, 128, 60, 104, 80]);
    d.line([39, 26, 58, 14, 114, 14, 100, 26], true);
    d.line([109, 34, 123, 22, 123, 55, 109, 67], true);
    d.line([35, 47, 45, 37]);
    d.line([87, 37, 97, 47]);
    o.line([
      154, 22, 172, 22, 172, 27, 167, 27, 167, 32, 185, 32, 185, 27, 180, 27, 180, 22, 198, 22, 198, 40, 193, 40, 193,
      35, 188, 35, 188, 53, 193, 53, 193, 48, 198, 48, 198, 66, 180, 66, 180, 61, 185, 61, 185, 56, 167, 56, 167, 61,
      172, 61, 172, 66, 154, 66, 154, 48, 159, 48, 159, 53, 164, 53, 164, 35, 159, 35, 159, 40, 154, 40
    ], true);
    d.circle(176, 44, 5);
  }

  /** A finned motor coupled to a shaft that runs through two pillow blocks. */
  static function motorShaftBearings(o:PreviewPen, d:PreviewPen):Void {
    o.rect(24, 26, 48, 40);
    for (i in 0...5) d.line([30, 33 + i * 6.5, 60, 33 + i * 6.5]);
    d.line([66, 26, 66, 66]);
    d.rect(36, 17, 20, 9);
    o.rect(78, 38, 18, 16);
    d.line([87, 38, 87, 54]);
    d.line([72, 46, 78, 46]);
    for (x in [122.0, 174.0]) {
      o.line([x - 11, 65, x - 11, 38, x - 5, 30, x + 5, 30, x + 11, 38, x + 11, 65]);
      o.rect(x - 16, 65, 32, 7);
      d.circle(x, 46, 8);
      d.circle(x, 46, 4);
    }
    o.line([96, 42, 111, 42]);
    o.line([96, 50, 111, 50]);
    o.line([133, 42, 163, 42]);
    o.line([133, 50, 163, 50]);
    o.line([185, 42, 204, 42, 204, 50, 185, 50]);
    d.line([20, 72, 206, 72]);
  }

  /** A drilled lug on its base, with the dimensions that drive it. */
  static function cadModeling(o:PreviewPen, d:PreviewPen):Void {
    o.line([62, 76, 62, 62, 84, 62, 84, 36]);
    o.curve(84, 36, 84, 12, 108, 12);
    o.curve(108, 12, 132, 12, 132, 36);
    o.line([132, 36, 132, 62, 154, 62, 154, 76, 62, 76]);
    o.circle(108, 36, 10);
    d.line([90, 36, 126, 36]);
    d.line([108, 18, 108, 54]);
    d.line([62, 79, 62, 86]);
    d.line([154, 79, 154, 86]);
    d.line([62, 83, 154, 83]);
    d.line([136, 12, 176, 12]);
    d.line([158, 76, 176, 76]);
    d.line([172, 12, 172, 76]);
    d.line([169, 18, 172, 12, 175, 18]);
    d.line([169, 70, 172, 76, 175, 70]);
    d.line([115, 29, 136, 22, 150, 22]);
  }

  /** Two single-joint robots facing each other, their lidars sweeping the obstacle between them. */
  static function twoRobots(o:PreviewPen, d:PreviewPen):Void {
    for (side in [-1.0, 1.0]) {
      var base = 113.0 + side * 78.0;
      var head = 113.0 + side * 50.0;
      o.rect(base - 14, 62, 28, 18);
      o.arm([base, 54, head, 34], 6.0);
      for (y in [16.0, 28.0, 40.0, 52.0]) d.line([head - side * 9, 34, 113 + side * 17, y]);
    }
    o.rect(100, 22, 26, 26);
    d.line([100, 22, 107, 15, 133, 15, 133, 41, 126, 48]);
    d.line([126, 22, 133, 15]);
    d.line([20, 80, 206, 80]);
  }

  /** A person walking a tote from a storage rack to a table. */
  static function workerRackToTable(o:PreviewPen, d:PreviewPen):Void {
    o.line([24, 80, 24, 10]);
    o.line([64, 80, 64, 10]);
    for (y in [16.0, 38.0, 60.0]) o.line([24, y, 64, y]);
    d.rect(29, 26, 13, 12);
    d.rect(46, 26, 13, 12);
    d.rect(29, 48, 13, 12);
    o.circle(104, 14, 6);
    o.line([104, 21, 103, 48]);
    o.line([103, 48, 113, 62, 114, 80, 119, 80]);
    o.line([103, 48, 97, 64, 86, 76, 90, 80]);
    o.line([104, 27, 109, 39, 122, 38]);
    o.rect(122, 28, 18, 14);
    d.line([128, 33, 134, 33]);
    o.line([158, 50, 204, 50]);
    o.line([163, 50, 163, 80]);
    o.line([199, 50, 199, 80]);
    d.line([20, 80, 206, 80]);
  }

  /** A row of people in different working postures: reaching, bending, crouching and carrying. */
  static function workerGallery(o:PreviewPen, d:PreviewPen):Void {
    o.circle(40, 22, 5);
    o.line([40, 28, 40, 52]);
    o.line([34, 80, 40, 52, 46, 80]);
    o.line([30, 14, 34, 34, 40, 32, 46, 34, 50, 14]);
    o.circle(100, 38, 5);
    o.line([94, 40, 78, 50, 76, 66, 78, 80]);
    o.line([91, 43, 96, 64]);
    d.rect(88, 66, 16, 14);
    o.circle(140, 38, 5);
    o.line([139, 44, 132, 64, 148, 62, 144, 80]);
    o.line([132, 64, 134, 80, 128, 80]);
    o.line([138, 50, 154, 56]);
    o.circle(186, 20, 5);
    o.line([186, 26, 186, 52]);
    o.line([180, 80, 186, 52, 192, 80]);
    o.line([186, 32, 188, 44, 196, 42]);
    d.rect(196, 32, 12, 14);
    for (x in [60.0, 116.0, 166.0]) d.line([x, 10, x, 80]);
    d.line([20, 80, 210, 80]);
  }

  /** A blank drawing sheet, for a family that has no drawing of its own yet. */
  static function drawingSheet(o:PreviewPen, d:PreviewPen):Void {
    o.rect(56, 8, 114, 72);
    d.rect(61, 13, 104, 62);
    d.line([119, 75, 119, 61, 165, 61]);
    d.line([119, 68, 165, 68]);
    d.circle(95, 38, 14);
    d.line([76, 38, 114, 38]);
    d.line([95, 19, 95, 57]);
  }

  /** Two fingers hanging from a tool flange whose underside is at (`x`, `y`). */
  static function gripper(pen:PreviewPen, x:Float, y:Float):Void {
    pen.line([x, y + 4, x, y + 9]);
    pen.line([x - 10, y + 22, x - 10, y + 9, x + 10, y + 9, x + 10, y + 22]);
  }

  /** Short rays around a welding arc. */
  static function spark(pen:PreviewPen, x:Float, y:Float):Void {
    for (i in 0...8) {
      var angle = i * Math.PI / 4.0 + 0.3;
      var reach = i % 2 == 0 ? 9.0 : 6.0;
      var dx = Math.cos(angle);
      var dy = Math.sin(angle);
      pen.line([x + dx * 3, y + dy * 3, x + dx * reach, y + dy * reach]);
    }
  }
}

/** Collects the strokes of one line weight, shifted right by `left`. */
private class PreviewPen {
  final path:PathBuilder = new PathBuilder();
  final left:Float;

  public function new(left:Float) {
    this.left = left;
  }

  /** Joins `points`, given as alternating x and y. */
  public function line(points:Array<Float>, closed:Bool = false):Void {
    path.moveTo(left + points[0], points[1]);
    var i = 2;
    while (i < points.length) {
      path.lineTo(left + points[i], points[i + 1]);
      i += 2;
    }
    if (closed) path.close();
  }

  public function rect(x:Float, y:Float, width:Float, height:Float):Void {
    line([x, y, x + width, y, x + width, y + height, x, y + height], true);
  }

  public function curve(x:Float, y:Float, controlX:Float, controlY:Float, endX:Float, endY:Float):Void {
    path.moveTo(left + x, y);
    path.quadraticTo(left + controlX, controlY, left + endX, endY);
  }

  public function circle(x:Float, y:Float, radius:Float):Void {
    path.roundRect(left + x - radius, y - radius, radius * 2.0, radius * 2.0, radius);
  }

  /** A toothed wheel whose flanks run between the `root` and `tip` radii. */
  public function gear(x:Float, y:Float, root:Float, tip:Float, teeth:Int):Void {
    var points:Array<Float> = [];
    var pitch = 2.0 * Math.PI / teeth;
    for (tooth in 0...teeth) {
      for (corner in 0...4) {
        var angle = (tooth + corner * 0.25) * pitch;
        var radius = corner == 0 || corner == 3 ? root : tip;
        points.push(x + Math.cos(angle) * radius);
        points.push(y + Math.sin(angle) * radius);
      }
    }
    line(points, true);
  }

  /** A jointed arm: a round housing at each point of `joints` and two parallel edges along each link. */
  public function arm(joints:Array<Float>, radius:Float):Void {
    var i = 0;
    while (i < joints.length) {
      circle(joints[i], joints[i + 1], radius);
      if (i + 3 < joints.length) {
        var dx = joints[i + 2] - joints[i];
        var dy = joints[i + 3] - joints[i + 1];
        var length = Math.sqrt(dx * dx + dy * dy);
        // The edges meet each housing where it is `half` wide, so they never cross into it.
        var half = radius * 0.65;
        var inset = Math.sqrt(radius * radius - half * half);
        var ux = dx / length;
        var uy = dy / length;
        for (side in [-half, half]) {
          line([
            joints[i] + ux * inset - uy * side,
            joints[i + 1] + uy * inset + ux * side,
            joints[i + 2] - ux * inset - uy * side,
            joints[i + 3] - uy * inset + ux * side
          ]);
        }
      }
      i += 2;
    }
  }

  public function stroke(canvas:Canvas, ink:Color, width:Float):Void {
    canvas.strokeTransient(path.build(), ink, width, LineCap.Round, LineJoin.Round);
  }
}
