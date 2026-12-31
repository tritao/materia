package materia.process.session;

import materia.assembly.AssemblyDefinition;
import materia.project.PatternTexture;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.SceneArtifact.SceneArtifactPrintedPattern;
import materia.scene.GeometryData;
import materia.vision.BoardSpec;
import materia.vision.MarkerDetector;
import std.bytes.Bytes;

/** One printed face being laid out: its mesh vertices, their face coordinates (mm) and its texture region. */
private class PrintedFace {
  public final vertices:Array<Int> = [];
  public final u:Array<Float> = [];
  public final v:Array<Float> = [];
  public var u0:Float = Math.POSITIVE_INFINITY;
  public var v0:Float = Math.POSITIVE_INFINITY;
  public var u1:Float = Math.NEGATIVE_INFINITY;
  public var v1:Float = Math.NEGATIVE_INFINITY;
  public var x:Int = 0;
  public var width:Int = 0;
  public var height:Int = 0;

  public function new(public final pattern:SceneArtifactPrintedPattern) {}
}

/** A part's printed faces as texture coordinates for its mesh, one per vertex (float32 u, v), and their texture. */
typedef PrintedSurface = {texcoords:Bytes, texture:PatternTexture};

/**
 * Prints a part's patterns onto its own mesh: each printed face (the mesh's vertices on a pattern's plane whose
 * normals face out of it) maps onto its own region of one texture, white where the face extends past the
 * pattern, and every other face onto a white strip. The part then shows its patterns wherever it is drawn or seen.
 */
class PrintedPatternTextures {
  /** Texture resolution on the printed face: fine enough for a camera at a few hundred millimetres. */
  public static inline final PIXELS_PER_MM:Float = 8.0;
  static inline final MAX_SIDE:Int = 4096;
  /** Width of the white strip unprinted faces sample, pixels. */
  static inline final BLANK:Int = 2;

  /** Index one print per shared mesh and attach its UV stream as geometry is restored. */
  public static function forArtifact(artifact:SceneArtifactData,
      assemblyDefinition:Null<AssemblyDefinition>):(SceneArtifactPart, GeometryData) -> Null<PatternTexture> {
    final patternsByDefinition = Map<String, Array<SceneArtifactPrintedPattern>>();
    final printedPatterns = artifact.machineMotion?.printedPatterns;
    if (printedPatterns != null && printedPatterns.length > 0 && assemblyDefinition != null) {
      final definitionOf = Map<String, String>();
      for (occurrence in assemblyDefinition.occurrences) {
        definitionOf.set(occurrence.id,
          occurrence.definition);
      }
      // Occurrences of one definition share its mesh, so the patterns of the first occurrence carrying them print it.
      final printer = Map<String, String>();
      for (pattern in printedPatterns) {
        final definition = definitionOf.get(pattern.occurrence);
        if (definition == null) throw 'Printed pattern on unknown occurrence "${pattern.occurrence}"';
        if (!printer.exists(definition)) printer.set(definition, pattern.occurrence);
        if (printer.get(definition) != pattern.occurrence) continue;
        var list = patternsByDefinition.get(definition);
        if (list == null) {
          list = [];
          patternsByDefinition.set(definition, list);
        }
        list.push(pattern);
      }
    }

    return (component, geometry) -> {
      final patterns = patternsByDefinition.get(component.id);
      if (patterns != null) {
        #if wasm
        // The browser's host has no VisionKit to draw a marker with (app/web/README.md).
        println('Materia project: "${component.id}" is shown without its printed pattern, which needs the desktop editor');
        #else
        final printed = PrintedPatternTextures.build(component, patterns);
        geometry.addStream(NativeKitScene.NksceneVertexSemantic.Texcoord0,
          NativeKitScene.NksceneVertexFormat.Float32x2,
          printed.texcoords,
          component.vertexCount,
          8);
        return printed.texture;
        #end
      }
      return null;
    };
  }

  public static function build(part:SceneArtifactPart, patterns:Array<SceneArtifactPrintedPattern>):PrintedSurface {
    if (patterns.length == 0) throw 'Part "${part.id}" has no printed pattern to texture';
    final count = part.vertexCount;
    final faces:Array<PrintedFace> = [];
    final claimed = Map<Int, Bool>();
    for (pattern in patterns) {
      final q = pattern.rotation;
      final t = pattern.position;
      final qx = q[0];
      final qy = q[1];
      final qz = q[2];
      final qw = q[3];
      // The pattern frame's axes in the part's frame.
      final ax = [1 - 2 * (qy * qy + qz * qz), 2 * (qx * qy + qz * qw), 2 * (qx * qz - qy * qw)];
      final ay = [2 * (qx * qy - qz * qw), 1 - 2 * (qx * qx + qz * qz), 2 * (qy * qz + qx * qw)];
      final az = [2 * (qx * qz + qy * qw), 2 * (qy * qz - qx * qw), 1 - 2 * (qx * qx + qy * qy)];
      final face = PrintedFace(pattern);
      for (index in 0...count) {
        final dx = part.vertices.getDouble(index * 24) - t[0];
        final dy = part.vertices.getDouble(index * 24 + 8) - t[1];
        final dz = part.vertices.getDouble(index * 24 + 16) - t[2];
        final nx = part.normals.getDouble(index * 24);
        final ny = part.normals.getDouble(index * 24 + 8);
        final nz = part.normals.getDouble(index * 24 + 16);
        // On the printed plane, with the outward normal along the pattern's -X.
        if (Math.abs(dx * ax[0] + dy * ax[1] + dz * ax[2]) > 1e-3
          || -(nx * ax[0] + ny * ax[1] + nz * ax[2]) < 0.999) {
          continue;
        }
        final u = -(dx * ay[0] + dy * ay[1] + dz * ay[2]);
        final v = -(dx * az[0] + dy * az[1] + dz * az[2]);
        face.vertices.push(index);
        face.u.push(u);
        face.v.push(v);
        face.u0 = Math.min(face.u0, u);
        face.u1 = Math.max(face.u1, u);
        face.v0 = Math.min(face.v0, v);
        face.v1 = Math.max(face.v1, v);
        claimed.set(index, true);
      }
      if (face.vertices.length < 3) throw 'Part "${part.id}" has no face under its printed pattern';
      if (face.u0 > -pattern.widthMm / 2 + 1e-6 || face.u1 < pattern.widthMm / 2 - 1e-6
        || face.v0 > -pattern.heightMm / 2 + 1e-6 || face.v1 < pattern.heightMm / 2 - 1e-6) {
        throw 'Part "${part.id}" has a printed pattern larger than its face';
      }
      face.width = Math.ceil((face.u1 - face.u0) * PIXELS_PER_MM);
      face.height = Math.ceil((face.v1 - face.v0) * PIXELS_PER_MM);
      faces.push(face);
    }
    var width = BLANK;
    var height = BLANK;
    for (face in faces) {
      face.x = width;
      width += face.width;
      height = Math.max(height, face.height).toInt();
    }
    if (width > MAX_SIDE || height > MAX_SIDE) throw 'Part "${part.id}" prints more than one texture holds';
    final pixels = Bytes.alloc(width * height);
    for (index in 0...pixels.length) pixels.set(index, 255);
    final texcoords = Bytes.alloc(count * 8);
    // Unprinted faces sample the middle of the white strip at the left.
    for (index in 0...count) {
      texcoords.setFloat(index * 8, (BLANK / 2) / width);
      texcoords.setFloat(index * 8 + 4, 0.5 / height);
    }
    for (face in faces) {
      final pattern = face.pattern;
      final patternWidth = Math.round(pattern.widthMm * PIXELS_PER_MM);
      var patternHeight = Math.round(pattern.heightMm * PIXELS_PER_MM);
      final marker = pattern.marker;
      final board = pattern.board;
      var image:Bytes;
      if (marker != null) {
        image = MarkerDetector.image(marker.dictionary, marker.id, patternWidth);
        patternHeight = patternWidth;
      } else if (board != null) {
        image = BoardSpec(BoardSpec.CHARUCO,
          board.columns,
          board.rows,
          board.squareMm / 1000,
          board.markerMm / 1000,
          board.dictionary).image(patternWidth, patternHeight);
      } else {
        throw 'Part "${part.id}" has a printed pattern that is neither a marker nor a board';
      }
      final left = face.x + Math.round((-pattern.widthMm / 2 - face.u0) * PIXELS_PER_MM);
      final top = Math.round((-pattern.heightMm / 2 - face.v0) * PIXELS_PER_MM);
      for (row in 0...patternHeight) {
        for (column in 0...patternWidth) {
          final x = left + column;
          final y = top + row;
          if (x >= face.x && x < face.x + face.width && y >= 0 && y < height)
            pixels.set(y * width + x, image.get(row * patternWidth + column));
        }
      }
      for (index in 0...face.vertices.length) {
        final vertex = face.vertices[index];
        texcoords.setFloat(vertex * 8, (face.x + (face.u[index] - face.u0) * PIXELS_PER_MM) / width);
        texcoords.setFloat(vertex * 8 + 4, ((face.v[index] - face.v0) * PIXELS_PER_MM) / height);
      }
    }
    return {texcoords: texcoords, texture: {width: width, height: height, pixels: pixels}};
  }
}
