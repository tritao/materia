package visionkit;

import VisionKitNative;
import spatialkit.Transform3;
import std.bytes.Bytes;

/** One detected board corner: its row-major inner-corner index and pixel. */
struct BoardCorner {
  public final id:Int;
  public final x:Float;
  public final y:Float;
}

/**
 * A calibration board. Chessboard dimensions count inner corners; ChArUco dimensions count squares, with
 * markers from `dictionary` (`MarkerDetector` dictionary codes). Metres.
 */
class BoardSpec {
  public static inline final CHESSBOARD:Int = 1;
  public static inline final CHARUCO:Int = 2;

  public final kind:Int;
  public final columns:Int;
  public final rows:Int;
  public final squareSize:Float;
  public final markerSize:Float;
  public final dictionary:Int;

  public function new(kind:Int, columns:Int, rows:Int, squareSize:Float, markerSize:Float = 0, dictionary:Int = 1) {
    if ((kind != CHESSBOARD && kind != CHARUCO) || columns < 3 || rows < 3 || !(squareSize > 0)
      || (kind == CHARUCO && !(markerSize > 0 && markerSize < squareSize))) {
      throw "Invalid calibration board";
    }
    this.kind = kind;
    this.columns = columns;
    this.rows = rows;
    this.squareSize = squareSize;
    this.markerSize = markerSize;
    this.dictionary = dictionary;
  }

  public function native():vk_board_spec {
    var n = new vk_board_spec();
    n.set_struct_size(vk_board_spec.byteSize());
    n.set_kind(kind);
    n.set_columns(columns);
    n.set_rows(rows);
    n.set_square_size_m(squareSize);
    n.set_marker_size_m(markerSize);
    n.set_dictionary(dictionary);
    n.set_legacy_pattern(0);
    return n;
  }

  /** Inner corners: one fewer than squares along each side for ChArUco. */
  public function cornerCount():Int return kind == CHESSBOARD ? columns * rows : (columns - 1) * (rows - 1);

  /** The board's printed face as gray8 pixels filling `width` x `height`, without margin. */
  public function image(width:Int, height:Int):Bytes {
    var result = VisionKitNative.vk_board_image(native(), width, height, width * height);
    if (result.status != VkResult.Ok) throw 'Board image failed with VisionKit error ${result.status}';
    var bytes = Bytes.alloc(width * height);
    for (i in 0...width * height) bytes.set(i, result.out_pixels[i]);
    return bytes;
  }

  /** The board's corners found in `image`. */
  public function detect(image:ImageView):Array<BoardCorner> {
    var result = VisionKitNative.vk_board_detect(image.native(), native(), cornerCount());
    if (result.status != VkResult.Ok) throw 'Board detection failed with VisionKit error ${result.status}';
    return [for (i in 0...result.out_count) {
      var corner = result.out_corners[i];
      new BoardCorner(corner.get_id(), corner.get_pixel().get_x(), corner.get_pixel().get_y());
    }];
  }

  /**
   * camera_T_board from detected corners and a known camera model. The board's +X points into its printed
   * face; the corner at board point (u, v) of the printed image is at (0, -u, -v).
   */
  public function pose(model:CameraModel, corners:Array<BoardCorner>):{cameraTBoard:Transform3, rms:Float} {
    var input:Array<vk_board_corner> = [];
    for (corner in corners) {
      var n = new vk_board_corner();
      n.set_id(corner.id);
      var pixel = new vk_pixel();
      pixel.set_x(corner.x);
      pixel.set_y(corner.y);
      n.set_pixel(pixel);
      input.push(n);
    }
    var out = new vk_pose3();
    out.set_struct_size(vk_pose3.byteSize());
    var result = VisionKitNative.vk_board_pose(model.native(), native(), input, out);
    if (result.status != VkResult.Ok) throw 'Board pose failed with VisionKit error ${result.status}';
    return {
      cameraTBoard: new Transform3(out.get_x(),
        out.get_y(),
        out.get_z(),
        out.get_qx(),
        out.get_qy(),
        out.get_qz(),
        out.get_qw()),
      rms: result.out_rms
    };
  }
}
