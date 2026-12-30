import materia.image.ShadedMeshPrimitives;
import materia.image.ShadedMeshPrimitives.ShadedMaterialStyle;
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

    // 5. Shared ShadedMeshPrimitives builders (box, orientedBox, cylinder, cylinderBetween, tubeSegments,
    // dashedSegments, extractCreaseEdges).
    runPrimitiveTests();

    // 6. Multi-frame panel-tiled rendering (software CPU path + shared locked bounds + labels).
    runPanelFrameTests(boxA);

    return assertions;
  }

  static function runPanelFrameTests(boxA:ShadedMeshItem):Void {
    final boxMid = makeBox("carriage-mid", [10.0, -10.0, 25.0], [30.0, 10.0, 40.0], 1);
    final boxEnd = makeBox("carriage-end", [35.0, -10.0, 25.0], [55.0, 10.0, 40.0], 3);
    final frames:Array<ShadedMeshRenderer.ShadedPanelFrame> = [
      {label: "t=0.00s", items: [boxA]},
      {label: "q=50%", items: [boxA, boxMid]},
      {label: "t=1.20s [CLASH]", items: [boxA, boxEnd]}
    ];

    final plan = switch ShadedMeshRenderer.resolveFrameGridPlan(frames, {
      width: 720,
      height: 240,
      perspective: true,
      showAxes: false
    }) {
      case Ok(p): p;
      case Err(msg): throw 'resolveFrameGridPlan failed: $msg';
    };
    check(plan.cols == 3 && plan.rows == 1, 'expected 3x1 horizontal strip, got ${plan.cols}x${plan.rows}');
    check(plan.panels.length == 3, "expected 3 panels");
    check(plan.panels[0].label == "t=0.00s" && plan.panels[1].label == "q=50%"
      && plan.panels[2].label == "t=1.20s [CLASH]", "panel labels match frame labels");
    check(plan.panels[0].ux == plan.panels[1].ux && plan.panels[1].ux == plan.panels[2].ux
      && plan.panels[0].wy == plan.panels[1].wy && plan.panels[0].wz == plan.panels[2].wz,
      "all frame panels share identical camera basis");
    check(approx(plan.maxX, 55.0), 'shared bounds should include frame 2 maxX=55, got ${plan.maxX}');
    check(plan.triangleCount == 60, 'expected 12+24+24=60 triangles, got ${plan.triangleCount}');
    check(plan.bodyCount == 5, 'expected 1+2+2=5 bodies, got ${plan.bodyCount}');

    final rendered = switch ShadedMeshRenderer.renderFramesWithBackend(frames, {
      width: 720,
      height: 240,
      backend: "cpu",
      showAxes: false
    }) {
      case Ok(r): r;
      case Err(msg): throw 'renderFramesWithBackend cpu failed: $msg';
    };
    assertValidPng(rendered.png, 720, 240, "3-frame panel strip");
    check(rendered.views.length == 3 && rendered.views[0] == "t=0.00s" && rendered.views[1] == "q=50%"
      && rendered.views[2] == "t=1.20s [CLASH]", 'unexpected frame views: ${rendered.views.join(",")}');
    check(rendered.triangleCount == 60 && rendered.bodyCount == 5, "frame render counts");

    // 5 frames should switch to a 2x3 grid.
    final fivePlan = switch ShadedMeshRenderer.resolveFrameGridPlan([
      {label: "f1", items: [boxA]},
      {label: "f2", items: [boxA]},
      {label: "f3", items: [boxA]},
      {label: "f4", items: [boxA]},
      {label: "f5", items: [boxA]}
    ], {
      width: 600,
      height: 400
    }) {
      case Ok(p): p;
      case Err(msg): throw '5-frame resolveFrameGridPlan failed: $msg';
    };
    check(fivePlan.cols == 3 && fivePlan.rows == 2,
      'expected 3x2 grid for 5 frames, got ${fivePlan.cols}x${fivePlan.rows}');

    check(ShadedMeshRenderer.renderFramesWithBackend([], {backend: "cpu"}).isErr(), "rejects empty frames");
    check(ShadedMeshRenderer.renderFramesWithBackend(frames, {backend: "gpu"}).isErr(),
      "gpu mode requires backend");
    check(ShadedMeshRenderer.renderFramesWithBackend(frames, {backend: "bogus"}).isErr(),
      "rejects unknown backend");
  }

  static function approx(a:Float, b:Float, eps:Float = 1e-6):Bool {
    return Math.abs(a - b) <= eps;
  }

  static function assertNormalsUnit(item:ShadedMeshItem, label:String):Void {
    final norms = item.normals;
    check(norms != null && norms.length == item.vertexCount * 24, '$label: normals byte length');
    if (norms == null) return;
    for (i in 0...item.vertexCount) {
      final nx = norms.getDouble(i * 24);
      final ny = norms.getDouble(i * 24 + 8);
      final nz = norms.getDouble(i * 24 + 16);
      final len = Math.sqrt(nx * nx + ny * ny + nz * nz);
      check(approx(len, 1.0, 1e-5), '$label: vertex $i normal not unit ($len)');
    }
  }

  static function assertOutwardWinding(item:ShadedMeshItem, label:String):Void {
    final norms = item.normals;
    if (norms == null) return;
    final triCount = Math.trunc(item.indexCount / 3);
    for (t in 0...triCount) {
      final i0 = item.indices.getInt32(t * 12);
      final i1 = item.indices.getInt32(t * 12 + 4);
      final i2 = item.indices.getInt32(t * 12 + 8);
      final x0 = item.vertices.getDouble(i0 * 24);
      final y0 = item.vertices.getDouble(i0 * 24 + 8);
      final z0 = item.vertices.getDouble(i0 * 24 + 16);
      final ex1 = item.vertices.getDouble(i1 * 24) - x0;
      final ey1 = item.vertices.getDouble(i1 * 24 + 8) - y0;
      final ez1 = item.vertices.getDouble(i1 * 24 + 16) - z0;
      final ex2 = item.vertices.getDouble(i2 * 24) - x0;
      final ey2 = item.vertices.getDouble(i2 * 24 + 8) - y0;
      final ez2 = item.vertices.getDouble(i2 * 24 + 16) - z0;
      final fnx = ey1 * ez2 - ez1 * ey2;
      final fny = ez1 * ex2 - ex1 * ez2;
      final fnz = ex1 * ey2 - ey1 * ex2;
      final vnDot = fnx * norms.getDouble(i0 * 24) + fny * norms.getDouble(i0 * 24 + 8)
        + fnz * norms.getDouble(i0 * 24 + 16);
      check(vnDot > 0.0, '$label: triangle $t winding opposes vertex normal ($vnDot)');
    }
  }

  static function runPrimitiveTests():Void {
    final style:ShadedMaterialStyle = {r: 0.2, g: 0.5, b: 0.8, metallic: 0.4, roughness: 0.3};

    // Axis-aligned box.
    final pBox = ShadedMeshPrimitives.box("unit-box",
      {cx: 1.0, cy: 2.0, cz: 3.0, hx: 4.0, hy: 5.0, hz: 6.0}, style);
    check(pBox.vertexCount == 24 && pBox.indexCount == 36, "box vertex/index counts");
    check(pBox.vertices.length == 24 * 24 && pBox.indices.length == 36 * 4, "box buffer sizes");
    check(pBox.edgeSegments != null && pBox.edgeSegments.length == 12 * 48, "box 12 crease edges");
    assertNormalsUnit(pBox, "box");
    assertOutwardWinding(pBox, "box");

    // Oriented box rotated 90 deg around Z plus translation transform.
    final oBox = ShadedMeshPrimitives.orientedBox("rot-box", {x: 0.0, y: 0.0, z: 0.0},
      {x: 10.0, y: 2.0, z: 1.0}, [0.0, 1.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 1.0], style,
      (x, y, z) -> {x: x + 100.0, y: y - 50.0, z: z + 5.0});
    check(oBox.vertexCount == 24 && oBox.indexCount == 36, "orientedBox counts");
    check(oBox.edgeSegments != null && oBox.edgeSegments.length == 12 * 48, "orientedBox edges");
    var minX = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    for (i in 0...oBox.vertexCount) {
      final vx = oBox.vertices.getDouble(i * 24);
      final vy = oBox.vertices.getDouble(i * 24 + 8);
      if (vx < minX) minX = vx;
      if (vx > maxX) maxX = vx;
      if (vy < minY) minY = vy;
      if (vy > maxY) maxY = vy;
    }
    check(approx(minX, 98.0) && approx(maxX, 102.0), "orientedBox rotated+translated X bounds");
    check(approx(minY, -60.0) && approx(maxY, -40.0), "orientedBox rotated+translated Y bounds");
    assertNormalsUnit(oBox, "orientedBox");
    assertOutwardWinding(oBox, "orientedBox");

    // Vertical cylinder.
    final cyl = ShadedMeshPrimitives.cylinder("bar",
      {cx: 5.0, cy: -3.0, z0: 2.0, radius: 10.0, height: 40.0}, style, 16);
    check(cyl.vertexCount == 16 * 4 + 2 && cyl.indexCount == 16 * 12, "cylinder counts");
    check(cyl.edgeSegments != null && cyl.edgeSegments.length == 16 * 2 * 48, "cylinder rim edges");
    assertNormalsUnit(cyl, "cylinder");
    assertOutwardWinding(cyl, "cylinder");

    // Cylinder between arbitrary 3D points + degenerate rejection.
    final pipe = ShadedMeshPrimitives.cylinderBetween("pipe", {x: 0.0, y: 0.0, z: 0.0},
      {x: 30.0, y: 40.0, z: 0.0}, 2.5, style, 10);
    check(pipe != null, "cylinderBetween returns item");
    if (pipe != null) {
      check(pipe.vertexCount == 10 * 4 + 2 && pipe.indexCount == 10 * 12, "cylinderBetween counts");
      check(pipe.edgeSegments != null && pipe.edgeSegments.length == 10 * 2 * 48,
        "cylinderBetween rim edges");
      assertNormalsUnit(pipe, "cylinderBetween");
      assertOutwardWinding(pipe, "cylinderBetween");
    }
    check(ShadedMeshPrimitives.cylinderBetween("tiny", {x: 0.0, y: 0.0, z: 0.0},
      {x: 0.0, y: 0.0, z: 0.0}, 1.0, style) == null, "cylinderBetween rejects zero length");
    check(ShadedMeshPrimitives.cylinderBetween("bad-r", {x: 0.0, y: 0.0, z: 0.0},
      {x: 0.0, y: 0.0, z: 10.0}, 0.0, style) == null, "cylinderBetween rejects zero radius");

    // Dashed segments + 4-sided prism tubes.
    final dashes = ShadedMeshPrimitives.dashedSegments([
      {ax: 0.0, ay: 0.0, az: 0.0, bx: 100.0, by: 0.0, bz: 0.0},
      {ax: 0.0, ay: 0.0, az: 0.0, bx: 0.0, by: 0.0, bz: 0.0}
    ], 20.0, 10.0);
    check(dashes.length == 4, 'expected 4 dash segments (0-20, 30-50, 60-80, 90-100), got ${dashes.length}');
    check(approx(dashes[0].ax, 0.0) && approx(dashes[0].bx, 20.0), "first dash bounds");
    check(approx(dashes[3].ax, 90.0) && approx(dashes[3].bx, 100.0), "final partial dash clamped");
    check(ShadedMeshPrimitives.dashedSegments(dashes, 0.0, 5.0).length == 0,
      "dashedSegments rejects non-positive dashLen");

    final tube = ShadedMeshPrimitives.tubeSegments("trails", dashes, 0.5, style);
    check(tube != null, "tubeSegments returns item");
    if (tube != null) {
      check(tube.vertexCount == dashes.length * 8 && tube.indexCount == dashes.length * 24,
        "tubeSegments counts");
      check(tube.edgeSegments == null, "tubeSegments omits edgeSegments");
      assertNormalsUnit(tube, "tubeSegments");
      assertOutwardWinding(tube, "tubeSegments");
    }
    check(ShadedMeshPrimitives.tubeSegments("empty", [], 1.0, style) == null,
      "tubeSegments returns null for empty input");

    // Crease edge extraction: coplanar quad keeps 4 boundary edges (drops shared diagonal);
    // folded 90-deg quad keeps all 5 edges (4 boundary + 1 sharp crease).
    final flatVerts = Bytes.alloc(4 * 24);
    flatVerts.setDouble(24, 10.0);
    flatVerts.setDouble(48, 10.0);
    flatVerts.setDouble(48 + 8, 10.0);
    flatVerts.setDouble(72 + 8, 10.0);
    final quadIdxs = Bytes.alloc(6 * 4);
    final triVals = [0, 1, 2, 0, 2, 3];
    for (i in 0...6) quadIdxs.setInt32(i * 4, triVals[i]);
    final flatEdges = ShadedMeshPrimitives.extractCreaseEdges(flatVerts, quadIdxs, 2);
    check(flatEdges != null && flatEdges.length == 4 * 48, "coplanar quad keeps only 4 boundary edges");

    final foldedVerts = Bytes.alloc(4 * 24);
    foldedVerts.setDouble(24, 10.0);
    foldedVerts.setDouble(48, 10.0);
    foldedVerts.setDouble(48 + 8, 10.0);
    foldedVerts.setDouble(72 + 16, 10.0);
    final foldedEdges = ShadedMeshPrimitives.extractCreaseEdges(foldedVerts, quadIdxs, 2);
    check(foldedEdges != null && foldedEdges.length == 5 * 48,
      "folded quad keeps 4 boundary + 1 sharp crease edge");
    check(ShadedMeshPrimitives.extractCreaseEdges(flatVerts, quadIdxs, 0) == null,
      "extractCreaseEdges returns null for 0 triangles");
  }
}
