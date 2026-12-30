package app.viewport;

import app.core.editor.viewport.DrawingSurface;
import app.core.ui.PerspectiveCamera;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import std.collections.ReadonlyArray;

typedef OrientationTarget = {
  final id:String;
  final label:String;
  final yaw:Float;
  final pitch:Float;
  final isReset:Bool;
}

private typedef CubeFaceSpec = {
  final target:OrientationTarget;
  final corners:ReadonlyArray<Int>;
  final nx:Float;
  final ny:Float;
  final nz:Float;
}

private typedef ProjectedFace = {
  final spec:CubeFaceSpec;
  final depth:Float;
  final shade:Float;
  final pts:Array<Float>;
  final cx:Float;
  final cy:Float;
}

/**
 * Interactive 3D orientation ViewCube painted in the top-right corner of the perspective viewport.
 * Mirrors the live Z-up orbit camera, draws an X/Y/Z axis triad, and snaps smoothly to any of the
 * six orthographic faces or Isometric on click.
 */
class ViewportOrientationCube implements std.Disposable {
  public static final TOP:OrientationTarget = {
    id: "top",
    label: "TOP",
    yaw: -Math.PI / 2,
    pitch: 1.48,
    isReset: false
  };
  public static final BOTTOM:OrientationTarget = {
    id: "bottom",
    label: "BTM",
    yaw: -Math.PI / 2,
    pitch: -1.48,
    isReset: false
  };
  public static final FRONT:OrientationTarget = {
    id: "front",
    label: "FRONT",
    yaw: -Math.PI / 2,
    pitch: 0.0,
    isReset: false
  };
  public static final BACK:OrientationTarget = {
    id: "back",
    label: "BACK",
    yaw: Math.PI / 2,
    pitch: 0.0,
    isReset: false
  };
  public static final RIGHT:OrientationTarget = {
    id: "right",
    label: "RIGHT",
    yaw: 0.0,
    pitch: 0.0,
    isReset: false
  };
  public static final LEFT:OrientationTarget = {
    id: "left",
    label: "LEFT",
    yaw: Math.PI,
    pitch: 0.0,
    isReset: false
  };
  public static final ISO:OrientationTarget = {
    id: "iso",
    label: "ISO",
    yaw: -Math.PI / 4,
    pitch: 0.6154797086703874,
    isReset: false
  };

  static inline final MIN_VIEWPORT_WIDTH:Float = 200.0;
  static inline final MIN_VIEWPORT_HEIGHT:Float = 150.0;
  static inline final CUBE_RADIUS:Float = 22.0;
  static inline final MARGIN_RIGHT:Float = 46.0;
  static inline final MARGIN_TOP:Float = 48.0;
  static inline final ISO_W:Float = 34.0;
  static inline final ISO_H:Float = 18.0;

  // 8 corners of [-1, 1]^3 in Z-up world coordinates.
  static final VERTICES:ReadonlyArray<ReadonlyArray<Float>> = [
    [-1, -1, -1], // 0
    [1, -1, -1], // 1
    [1, 1, -1], // 2
    [-1, 1, -1], // 3
    [-1, -1, 1], // 4
    [1, -1, 1], // 5
    [1, 1, 1], // 6
    [-1, 1, 1] // 7
  ];

  static final FACES:ReadonlyArray<CubeFaceSpec> = [
    {target: TOP, corners: [4, 5, 6, 7], nx: 0, ny: 0, nz: 1},
    {target: BOTTOM, corners: [3, 2, 1, 0], nx: 0, ny: 0, nz: -1},
    {target: FRONT, corners: [0, 1, 5, 4], nx: 0, ny: -1, nz: 0},
    {target: BACK, corners: [2, 3, 7, 6], nx: 0, ny: 1, nz: 0},
    {target: RIGHT, corners: [1, 2, 6, 5], nx: 1, ny: 0, nz: 0},
    {target: LEFT, corners: [3, 0, 4, 7], nx: -1, ny: 0, nz: 0}
  ];

  final surface = DrawingSurface();
  public private(set) var hoveredId:Null<String> = null;
  public private(set) var revision:Int = 0;

  public function new() {}

  public static function visible(width:Float, height:Float):Bool
    return width >= MIN_VIEWPORT_WIDTH && height >= MIN_VIEWPORT_HEIGHT;

  static function centerX(width:Float):Float return width - MARGIN_RIGHT;
  static function centerY():Float return MARGIN_TOP;

  static function isoRect(width:Float):Rect
    return Rect(centerX(width) - ISO_W * 0.5, centerY() + CUBE_RADIUS + 14.0, ISO_W, ISO_H);

  /** Camera basis matching `materia.scene.PerspectiveCamera` (Z-up orbit). */
  static function basis(camera:PerspectiveCamera):{
    rx:Float, ry:Float, rz:Float,
    ux:Float, uy:Float, uz:Float,
    bx:Float, by:Float, bz:Float
  } {
    final back = camera.viewDirection();
    final bx = back[0], by = back[1], bz = back[2];
    final rx = -Math.sin(camera.yaw), ry = Math.cos(camera.yaw), rz = 0.0;
    final ux = by * rz - bz * ry;
    final uy = bz * rx - bx * rz;
    final uz = bx * ry - by * rx;
    return {rx: rx, ry: ry, rz: rz, ux: ux, uy: uy, uz: uz, bx: bx, by: by, bz: bz};
  }

  static function projectPoint(x:Float, y:Float, z:Float, cx:Float, cy:Float,
      b:{rx:Float, ry:Float, rz:Float, ux:Float, uy:Float, uz:Float, bx:Float, by:Float, bz:Float}):Array<Float> {
    final sx = x * b.rx + y * b.ry + z * b.rz;
    final sy = x * b.ux + y * b.uy + z * b.uz;
    final sz = x * b.bx + y * b.by + z * b.bz;
    final persp = 4.2 / (4.2 - sz);
    return [cx + sx * CUBE_RADIUS * persp, cy - sy * CUBE_RADIUS * persp, sz];
  }

  static function visibleFaces(camera:PerspectiveCamera, width:Float):Array<ProjectedFace> {
    final cx = centerX(width);
    final cy = centerY();
    final b = basis(camera);
    final verts = [for (v in VERTICES) projectPoint(v[0], v[1], v[2], cx, cy, b)];
    final result:Array<ProjectedFace> = [];
    for (face in FACES) {
      final dot = face.nx * b.bx + face.ny * b.by + face.nz * b.bz;
      if (dot <= 0.04) continue;
      final pts:Array<Float> = [];
      var fcx = 0.0;
      var fcy = 0.0;
      var depth = 0.0;
      for (idx in face.corners) {
        final p = verts[idx];
        pts.push(p[0]);
        pts.push(p[1]);
        fcx += p[0];
        fcy += p[1];
        depth += p[2];
      }
      result.push({
        spec: face,
        depth: depth * 0.25,
        shade: 0.72 + 0.24 * dot,
        pts: pts,
        cx: fcx * 0.25,
        cy: fcy * 0.25
      });
    }
    // Paint back-to-front; hit-test front-to-back.
    result.sort((first, second) -> std.Comparison.compare(first.depth, second.depth));
    return result;
  }

  static function pointInQuad(px:Float, py:Float, pts:Array<Float>):Bool {
    var pos = false;
    var neg = false;
    for (i in 0...4) {
      final j = (i + 1) % 4;
      final x0 = pts[i * 2];
      final y0 = pts[i * 2 + 1];
      final x1 = pts[j * 2];
      final y1 = pts[j * 2 + 1];
      final cross = (x1 - x0) * (py - y0) - (y1 - y0) * (px - x0);
      if (cross > 0) pos = true;
      else if (cross < 0) neg = true;
      if (pos && neg) return false;
    }
    return true;
  }

  /** Hit-test the ViewCube faces and Iso pill in viewport-local pixel coordinates. */
  public function hit(localX:Float, localY:Float, width:Float, height:Float,
      camera:PerspectiveCamera):Null<OrientationTarget> {
    if (!visible(width, height)) return null;
    final iso = isoRect(width);
    if (localX >= iso.x && localX <= iso.x + iso.width && localY >= iso.y && localY <= iso.y + iso.height)
      return ISO;
    final faces = visibleFaces(camera, width);
    var i = faces.length - 1;
    while (i >= 0) {
      if (pointInQuad(localX, localY, faces[i].pts)) return faces[i].spec.target;
      i--;
    }
    return null;
  }

  /** Update hover state from pointer coordinates; returns true while hovering the cube widget. */
  public function updateHover(localX:Float, localY:Float, width:Float, height:Float,
      camera:PerspectiveCamera):Bool {
    final target = hit(localX, localY, width, height, camera);
    final next = target?.id;
    if (next != hoveredId) {
      hoveredId = next;
      revision++;
    }
    return next != null;
  }

  public function clearHover():Bool {
    if (hoveredId == null) return false;
    hoveredId = null;
    revision++;
    return true;
  }

  public function paint(canvas:Canvas, fonts:Null<FontCollection>, camera:PerspectiveCamera, width:Float,
      height:Float, dark:Bool = false):Void {
    if (!visible(width, height)) return;
    surface.beginPaint();
    final cx = centerX(width);
    final cy = centerY();
    final b = basis(camera);

    // Subtle circular ring backdrop.
    final ring = PathBuilder();
    final ringRadius = CUBE_RADIUS * 1.52;
    for (step in 0...33) {
      final a = step * Math.PI * 2.0 / 32.0;
      final px = cx + Math.cos(a) * ringRadius;
      final py = cy + Math.sin(a) * ringRadius;
      if (step == 0) ring.moveTo(px, py) else ring.lineTo(px, py);
    }
    ring.close();
    canvas.fillTransient(ring.build(),
      dark ? Color.rgba(0.06, 0.08, 0.11, 0.58) : Color.rgba(0.11, 0.13, 0.16, 0.42));

    // Axis triad anchored at the cube's (-1, -1, -1) corner.
    final o = projectPoint(-1.12, -1.12, -1.12, cx, cy, b);
    final ax = projectPoint(0.25, -1.12, -1.12, cx, cy, b);
    final ay = projectPoint(-1.12, 0.25, -1.12, cx, cy, b);
    final az = projectPoint(-1.12, -1.12, 0.25, cx, cy, b);
    for (axis in [
      {end: ax, color: Color.rgba(0.92, 0.32, 0.28, 0.95)},
      {end: ay, color: Color.rgba(0.26, 0.78, 0.44, 0.95)},
      {end: az, color: Color.rgba(0.32, 0.56, 0.96, 0.95)}
    ]) {
      final p = PathBuilder();
      p.moveTo(o[0], o[1]).lineTo(axis.end[0], axis.end[1]);
      canvas.strokeTransient(p.build(), axis.color, 2.0);
    }

    // Visible faces sorted back-to-front.
    for (face in visibleFaces(camera, width)) {
      final pts = face.pts;
      final poly = PathBuilder();
      poly.moveTo(pts[0], pts[1]);
      poly.lineTo(pts[2], pts[3]);
      poly.lineTo(pts[4], pts[5]);
      poly.lineTo(pts[6], pts[7]);
      poly.close();
      final hovered = hoveredId == face.spec.target.id;
      final fill = hovered
        ? Color.rgba(0.27, 0.54, 0.95, 0.96)
        : (dark
          ? Color.rgba(0.27 * face.shade, 0.31 * face.shade, 0.38 * face.shade, 0.94)
          : Color.rgba(0.86 * face.shade, 0.89 * face.shade, 0.93 * face.shade, 0.92));
      canvas.fillTransient(poly.build(), fill);
      final outline = PathBuilder();
      outline.moveTo(pts[0], pts[1]);
      outline.lineTo(pts[2], pts[3]);
      outline.lineTo(pts[4], pts[5]);
      outline.lineTo(pts[6], pts[7]);
      outline.close();
      canvas.strokeTransient(outline.build(),
        dark ? Color.rgba(0.55, 0.62, 0.72, 0.55) : Color.rgba(0.18, 0.22, 0.28, 0.85), 1.0);
      final dot = face.spec.nx * b.bx + face.spec.ny * b.by + face.spec.nz * b.bz;
      if (dot > 0.32) {
        surface.label(canvas, fonts, face.spec.target.label, {
          cx: face.cx,
          cy: face.cy,
          max: 36.0,
          color: hovered ? Color.rgba(1.0, 1.0, 1.0, 1.0)
            : (dark ? Color.rgba(0.90, 0.93, 0.98, 0.95) : Color.rgba(0.13, 0.16, 0.21, 0.95)),
          size: 9.0
        });
      }
    }

    // Compact ISO preset pill beneath the cube.
    final iso = isoRect(width);
    final isoHovered = hoveredId == ISO.id;
    final pill = PathBuilder();
    pill.roundRect(iso.x, iso.y, iso.width, iso.height, 4.0);
    canvas.fillTransient(pill.build(),
      isoHovered ? Color.rgba(0.27, 0.54, 0.95, 0.96)
      : (dark ? Color.rgba(0.20, 0.24, 0.31, 0.92) : Color.rgba(0.14, 0.17, 0.22, 0.78)));
    surface.label(canvas, fonts, "ISO", {
      cx: iso.x + iso.width * 0.5,
      cy: iso.y + iso.height * 0.5,
      max: iso.width - 4.0,
      color: Color.rgba(0.95, 0.97, 1.0, 0.95),
      size: 9.5
    });
  }

  public function dispose():Void {
    surface.dispose();
  }
}
