package tests;

import spatialkit.Transform3;
import std.bytes.Bytes;
import visionkit.BoardSpec;
import visionkit.CameraCalibration;
import visionkit.CameraModel;
import visionkit.HandEye;
import visionkit.ImageView;
import visionkit.MarkerDetector;
import visionkit.UndistortMap;
import visionkit.VisionKit;

class VisionKitSmokeTests {
  static function main():Void {
    if (VisionKit.version() != 1) throw "unexpected VisionKit ABI version";
    var model = new CameraModel(64, 48, 40, 40, 32, 24, 1, -0.1, 0.01, 0.002, -0.001, 0.003);
    var centre = model.project([{x: 1.0, y: 0.0, z: 0.0}])[0];
    if (centre.x < 31.9 || centre.x > 32.1 || centre.y < 23.9 || centre.y > 24.1) throw "projection failed";
    var ray = model.unproject([centre])[0];
    if (ray.x < 0.999
      || ray.y < -0.001 || ray.y > 0.001 || ray.z < -0.001 || ray.z > 0.001) {
      throw "unprojection failed";
    }
    var calibration = new CameraCalibration(model, 0.2, "2026-09-29T00:00:00Z", "chessboard 9x6", "test fixture");
    var decoded = CameraCalibration.fromJson(calibration.toJson());
    if (decoded.model.fx != model.fx || decoded.model.k3 != model.k3
      || decoded.rmsReprojectionError != calibration.rmsReprojectionError || decoded.calibrationTime
      != calibration.calibrationTime || decoded.boardDescription != calibration.boardDescription
      || decoded.source != calibration.source) {
      throw "calibration JSON round-trip failed";
    }
    var rejected = false;
    try CameraCalibration.fromJson('{"version":2,"cameraModel":{}}') catch (_:Exception) rejected = true;
    if (!rejected) throw "unsupported calibration version accepted";
    for (bad in [
      calibration.toJson().replace('"width":64', '"width":"64"'),
      calibration.toJson().replace('"fx":40', '"fx":"40"'),
      calibration.toJson().replace('"source":"test fixture"', '"source":5')
    ]) {
      rejected = false;
      try CameraCalibration.fromJson(bad) catch (_:Exception) rejected = true;
      if (!rejected) throw "malformed calibration field accepted";
    }
    rejected = false;
    try new CameraModel(64, 48, Math.NaN, 40, 32, 24) catch (_:Exception) rejected = true;
    if (!rejected) throw "NaN camera model accepted";
    var map = new UndistortMap(new CameraModel(64, 48, 40, 40, 32, 24));
    var input = Bytes.alloc(64 * 48);
    input.set(24 * 64 + 32, 173);
    var output = Bytes.alloc(64 * 48);
    map.remap(new ImageView(64, 48, 64, 2, input), new ImageView(64, 48, 64, 2, output));
    if (output.get(24 * 64 + 32) != 173) throw "image remap failed";
    map.dispose();
    var half = 0.1;
    var objectPoints = [
      {x: 0.0, y: half, z: half},
      {x: 0.0, y: -half, z: half},
      {x: 0.0, y: -half, z: -half},
      {x: 0.0, y: half, z: -half}
    ];
    var cameraPoints = [for (p in objectPoints) {
      x: p.x + 1.0, y: p.y, z: p.z
    }];
    var imagePoints = model.project(cameraPoints);
    var estimate = model.solvePnP(objectPoints, imagePoints, true);
    if (estimate.camera_T_object.x < 0.999 || estimate.camera_T_object.x > 1.001) throw "PnP failed";
    var detector = new MarkerDetector(MarkerDetector.ARUCO_4X4_50);
    // A generated marker, padded with white, is found again.
    var side = 120, pad = 40, size = side + 2 * pad;
    var marker = MarkerDetector.image(MarkerDetector.ARUCO_4X4_50, 7, side);
    var padded = Bytes.alloc(size * size);
    for (i in 0...size * size) padded.set(i, 255);
    for (y in 0...side) {
      for (x in 0...side) padded.set((y + pad) * size + pad + x, marker.get(y * side + x));
    }
    var found = detector.detect(new ImageView(size, size, size, 2, padded),
      new CameraModel(size, size, 500, 500, size / 2, size / 2),
      0.05);
    if (found.length != 1 || found[0].id != 7) throw "generated marker not detected";
    detector.dispose();
    // A generated ChArUco board at 100 pixels per square, seen by an f = 1000 px camera, is 0.4 m away.
    var board = new BoardSpec(BoardSpec.CHARUCO, 8, 6, 0.04, 0.03, MarkerDetector.ARUCO_4X4_50);
    var face = board.image(800, 600);
    var corners = board.detect(new ImageView(800, 600, 800, 2, face));
    if (corners.length != board.cornerCount()) throw 'board corners not all detected (${corners.length})';
    var seen = board.pose(new CameraModel(800, 600, 1000, 1000, 0, 0), corners);
    if (Math.abs(seen.cameraTBoard.x - 0.4) > 1e-3 || Math.abs(seen.cameraTBoard.y) > 1e-3 || seen.rms > 0.2)
      throw 'board pose wrong: ${seen.cameraTBoard.x}, ${seen.cameraTBoard.y}, rms ${seen.rms}';
    // Hand-eye: a camera 5 cm along the flange's +Z, views turned about different axes.
    function pose(x:Float, y:Float, z:Float, ax:Float, ay:Float, az:Float, angle:Float):Transform3 {
      var s = Math.sin(angle / 2), n = Math.sqrt(ax * ax + ay * ay + az * az);
      return new Transform3(x, y, z, ax / n * s, ay / n * s, az / n * s, Math.cos(angle / 2));
    }
    var camera = pose(0.0, 0.01, 0.05, 0, 1, 0, 0.2), target = pose(0.6, 0.0, 0.0, 0, 0, 1, 0.1);
    var flanges = [
      pose(0.4, 0.1, 0.5, 1, 0, 0, 0.3),
      pose(0.45, -0.1, 0.45, 0, 1, 0, 0.4),
      pose(0.35, 0.0, 0.55, 0, 0, 1, 0.5),
      pose(0.4, 0.05, 0.5, 1, 1, 0, -0.3)
    ];
    var observations = [for (flange in flanges) camera.inverse().compose(flange.inverse().compose(target))];
    var solved = HandEye.solve(flanges, observations);
    var t = solved.flangeTCamera;
    if (Math.abs(t.x - camera.x) + Math.abs(t.y - camera.y) + Math.abs(t.z - camera.z) > 1e-6
      || solved.translationSpread > 1e-6) {
      throw 'hand-eye solve wrong: ${t.x}, ${t.y}, ${t.z}';
    }
    var fitCorners:Array<{x:Float, y:Float, z:Float}> = [],
      fitPixels:Array<{x:Float, y:Float}> = [],
      viewIndices:Array<Int> = [];
    for (view in 0...flanges.length) {
      for (point in objectPoints) {
        var at = observations[view].compose(new Transform3(point.x, point.y, point.z, 0, 0, 0, 1));
        fitCorners.push(point);
        fitPixels.push(model.project([{x: at.x, y: at.y, z: at.z}])[0]);
        viewIndices.push(view);
      }
    }
    var refined = HandEye.refine(model, flanges, observations, fitCorners, fitPixels, viewIndices).flangeTCamera;
    if (Math.abs(refined.x - camera.x) + Math.abs(refined.y - camera.y) + Math.abs(refined.z - camera.z) > 1e-6)
      throw "hand-eye image refinement FFI returned the wrong mount";
    trace("VisionKit smoke passed");
  }
}
