import materia.image.ShadedMeshRenderer;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import std.bytes.Bytes;

/** Pure-Haxe unit tests for `materia.image.Png` zlib compression and `ShadedMeshRenderer`. */
class ShadedMeshRendererTests {
  static var assertions = 0;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  static function readU32BE(bytes:Bytes, offset:Int):Int {
    return ((bytes.get(offset) & 0xFF) << 24)
      | ((bytes.get(offset + 1) & 0xFF) << 16)
      | ((bytes.get(offset + 2) & 0xFF) << 8)
      | (bytes.get(offset + 3) & 0xFF);
  }

  static function assertValidPng(png:Bytes, expectedWidth:Int, expectedHeight:Int, label:String):Void {
    check(png.length > 40, '$label: PNG byte length too small (${png.length})');
    check(png.get(0) == 0x89 && png.get(1) == 0x50 && png.get(2) == 0x4E && png.get(3) == 0x47,
      '$label: invalid PNG signature');
    check(png.get(4) == 0x0D && png.get(5) == 0x0A && png.get(6) == 0x1A && png.get(7) == 0x0A,
      '$label: invalid PNG CRLF signature');
    check(png.get(12) == 73 && png.get(13) == 72 && png.get(14) == 68 && png.get(15) == 82,
      '$label: missing IHDR chunk');
    check(readU32BE(png, 16) == expectedWidth, '$label: expected IHDR width $expectedWidth');
    check(readU32BE(png, 20) == expectedHeight, '$label: expected IHDR height $expectedHeight');
    // Zlib-compressed studio render should be far smaller than raw RGBA pixel buffer.
    check(png.length < expectedWidth * expectedHeight * 4,
      '$label: expected zlib compression smaller than raw RGBA (${png.length})');
  }

  static function makeBox(label:String, min:Array<Float>, max:Array<Float>, colorIdx:Int):ShadedMeshItem {
    final pts = [
      [min[0], min[1], min[2]],
      [max[0], min[1], min[2]],
      [max[0], max[1], min[2]],
      [min[0], max[1], min[2]],
      [min[0], min[1], max[2]],
      [max[0], min[1], max[2]],
      [max[0], max[1], max[2]],
      [min[0], max[1], max[2]]
    ];
    final vertices = Bytes.alloc(pts.length * 24);
    for (i in 0...pts.length) {
      vertices.setDouble(i * 24, pts[i][0]);
      vertices.setDouble(i * 24 + 8, pts[i][1]);
      vertices.setDouble(i * 24 + 16, pts[i][2]);
    }
    final tris = [
      4, 5, 6, 4, 6, 7,
      0, 2, 1, 0, 3, 2,
      0, 1, 5, 0, 5, 4,
      1, 2, 6, 1, 6, 5,
      0, 4, 7, 0, 7, 3,
      3, 7, 6, 3, 6, 2
    ];
    final indices = Bytes.alloc(tris.length * 4);
    for (i in 0...tris.length) indices.setInt32(i * 4, tris[i]);

    final edges = [
      [0, 1], [1, 2], [2, 3], [3, 0],
      [4, 5], [5, 6], [6, 7], [7, 4],
      [0, 4], [1, 5], [2, 6], [3, 7]
    ];
    final edgeSegments = Bytes.alloc(edges.length * 48);
    for (i in 0...edges.length) {
      final a = pts[edges[i][0]];
      final b = pts[edges[i][1]];
      final off = i * 48;
      edgeSegments.setDouble(off, a[0]);
      edgeSegments.setDouble(off + 8, a[1]);
      edgeSegments.setDouble(off + 16, a[2]);
      edgeSegments.setDouble(off + 24, b[0]);
      edgeSegments.setDouble(off + 32, b[1]);
      edgeSegments.setDouble(off + 40, b[2]);
    }
    final c = ShadedMeshRenderer.paletteColor(colorIdx);
    return {
      label: label,
      vertices: vertices,
      normals: null,
      indices: indices,
      edgeSegments: edgeSegments,
      vertexCount: pts.length,
      indexCount: tris.length,
      r: c[0],
      g: c[1],
      b: c[2],
      metallic: 0.3,
      roughness: 0.4
    };
  }

  static function bytesEqual(a:Bytes, b:Bytes):Bool {
    if (a.length != b.length) return false;
    for (i in 0...a.length) {
      if (a.get(i) != b.get(i)) return false;
    }
    return true;
  }

  public static function run():Int {
    assertions = 0;

    // 1. Default 4-view light studio render with zlib PNG compression.
    final boxA = makeBox("housing", [-20.0, -15.0, 0.0], [20.0, 15.0, 25.0], 0);
    final res4 = switch ShadedMeshRenderer.renderPng([boxA], {width: 320, height: 240}) {
      case Ok(r): r;
      case Err(msg): throw '4-view shaded PNG render failed: $msg';
    };
    assertValidPng(res4.png, 320, 240, "4-view light");
    check(res4.width == 320 && res4.height == 240, "4-view dimensions match");
    check(res4.views.length == 4 && res4.views[0] == "FRONT" && res4.views[3] == "ISO",
      'unexpected default views: ${res4.views.join(",")}');
    check(res4.triangleCount == 12, 'expected 12 triangles, got ${res4.triangleCount}');
    check(res4.bodyCount == 1, 'expected 1 body, got ${res4.bodyCount}');

    // 2. Single custom orbit view with dark backdrop.
    final resCustom = switch ShadedMeshRenderer.renderPng([boxA], {
      width: 240,
      height: 180,
      azimuthDeg: 42.0,
      elevationDeg: 28.0,
      background: "dark"
    }) {
      case Ok(r): r;
      case Err(msg): throw 'custom camera shaded PNG render failed: $msg';
    };
    assertValidPng(resCustom.png, 240, 180, "custom dark");
    check(resCustom.views.length == 1 && resCustom.views[0] == "AZ 42 EL 28",
      'expected single custom view label, got ${resCustom.views.join(",")}');

    // 3. Multi-body render vs analytical half-space section cut along Y.
    final boxB = makeBox("cap", [-12.0, -12.0, 25.0], [12.0, 12.0, 40.0], 1);
    final uncut = switch ShadedMeshRenderer.renderPng([boxA, boxB], {
      width: 240,
      height: 180,
      views: ["iso"]
    }) {
      case Ok(r): r;
      case Err(msg): throw 'multi-body uncut render failed: $msg';
    };
    final sectioned = switch ShadedMeshRenderer.renderPng([boxA, boxB], {
      width: 240,
      height: 180,
      views: ["iso"],
      sectionAxis: "y",
      sectionOffsetMm: 0.0
    }) {
      case Ok(r): r;
      case Err(msg): throw 'multi-body sectioned render failed: $msg';
    };
    assertValidPng(uncut.png, 240, 180, "multi-body uncut");
    assertValidPng(sectioned.png, 240, 180, "multi-body sectioned");
    check(uncut.bodyCount == 2 && uncut.triangleCount == 24, "multi-body counts");
    check(!bytesEqual(uncut.png, sectioned.png), "section plane must alter rendered PNG");

    // 4. View list parsing, palette wrap-around, and empty-mesh error handling.
    final parsedViews = switch ShadedMeshRenderer.parseViewList("front, iso_back , top") {
      case Ok(list): list;
      case Err(msg): throw 'parseViewList failed: $msg';
    };
    check(parsedViews.length == 3 && parsedViews[1] == "iso_back", "parseViewList normalizes tokens");
    check(ShadedMeshRenderer.parseViewList("front,bogus").isErr(), "parseViewList rejects unknown view");
    check(ShadedMeshRenderer.renderPng([]).isErr(), "renderPng rejects empty mesh list");
    final c0 = ShadedMeshRenderer.paletteColor(0);
    final c1 = ShadedMeshRenderer.paletteColor(1);
    final cWrap = ShadedMeshRenderer.paletteColor(12);
    check(c0[0] != c1[0] || c0[1] != c1[1] || c0[2] != c1[2], "distinct palette entries");
    check(cWrap.length == 3, "palette wraps cleanly");

    return assertions;
  }
}
