import materia.cad.MeshFeatureEdges;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.threads.ThreadSurface;
import materia.cad.threads.ThreadTexture;
import materia.cad.threads.Threads;
import haxeon.editor.ViewportLook;
import materia.machine.catalog.CatalogMetadata;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentParameterType;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue;
import materia.machine.component.ComponentView;
import materia.machine.component.MachineComponent;
import materia.machine.component.MachineKitComponents;
import materia.image.Png;
import materia.project.FileAccess;
import materia.material.MaterialLibrary;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonValue;

/**
 * Exports MachineKit's component library for the docs site's component catalogue: every registered recipe with its
 * parameters, catalogue rows and their provenance, connectors, mass and bill-of-materials line, and a GLB of the
 * default part at preview detail. Runs as a workspace test from this project's directory: by default it re-exports
 * and fails if anything differs from the committed `data/components.json` and `../site/public/components/*.glb`;
 * with `DOCS_COMPONENTS_WRITE=1` it rewrites them.
 */
class DocsComponents {
  static inline final DATA = "data/components.json";
  static inline final MODELS = "../site/public/components";
  static inline final ENVIRONMENTS = "../site/public/components/environment";
  static inline final THREADS = "../site/public/components/threads";

  /** The catalogue's views: one turn about the vertical, and the angles down from it a part can get (see `view`). */
  static inline final THETA = 35.0;

  static final PHIS:ReadonlyArray<Float> = [50.0, 62.0, 72.0];

  /** The editor's default lighting, which the catalogue reproduces. A function, not a static initialiser, so it
   * does not depend on another class's static initialisation order. */
  static function look():ViewportLook return ViewportLook.preset(ViewportLook.Studio);

  public static function main():Void {
    final write = std.process.Environment.variable("DOCS_COMPONENTS_WRITE") == "1";
    final entries:Array<JsonValue> = [];
    final models = Map<String, Bytes>();
    final threadTextures = Map<String, Bytes>();
    var modelCount = 0;
    final failures:Array<String> = [];
    final registry = MachineKitComponents.standard();
    materia.machine.control.ControlComponents.register(registry);
    materia.machine.enclosure.cover.CoverComponents.register(registry);
    materia.machine.enclosure.EnclosureComponents.register(registry);
    materia.machine.extrusion.ExtrusionComponents.register(registry);
    materia.machine.foam.FoamComponents.register(registry);
    materia.machine.hmi.HmiComponents.register(registry);
    materia.machine.hobbing.HobbingComponents.register(registry);
    materia.machine.fluid.hydraulic.HydraulicComponents.register(registry);
    materia.machine.milling.MillingComponents.register(registry);
    materia.machine.hmi.pendant.PendantComponents.register(registry);
    materia.machine.fluid.pneumatic.PneumaticComponents.register(registry);
    materia.machine.pressbrake.PressBrakeComponents.register(registry);
    materia.machine.printing.PrintingComponents.register(registry);
    materia.machine.robotics.RoboticsComponents.register(registry);
    materia.machine.milling.routing.RoutingComponents.register(registry);
    materia.machine.structural.StructuralComponents.register(registry);
    materia.machine.tooling.ToolingComponents.register(registry);
    materia.machine.control.vision.VisionComponents.register(registry);
    final types = registry.all().copy();
    types.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (type in types) {
      try {
        final exported = export(type, registry, threadTextures);
        entries.push(exported.entry);
        final model = exported.model;
        if (model != null) {
          models.set(modelName(type.id), model);
          modelCount++;
        }
      } catch (error:Exception) {
        // A recipe whose defaults cannot be built is listed without a part; the catalogue says so.
        failures.push('${type.id}: $error');
        entries.push(identity(type, registry).text("error", '$error').build());
      }
    }
    for (file => bytes in threadTextures) models.set(file, bytes);
    for (phi in PHIS) models.set('environment/${environmentName(phi)}', StudioEnvironment.hdr(look(), THETA, phi));
    // The viewers' display mapping, from the same look (docs/site/src/model-view.json has the rest).
    final exposure = look().exposure;
    final display = JsonBuilder().number("exposure", exposure > 0 ? exposure : 1.0)
      .text("toneMapping", exposure > 0 ? "neutral" : "none");
    final text = Json.print(JsonBuilder().put("display", display.build())
      .put("categories", JsonBuilder.texts(registry.categoryNames()))
      .put("components", JsonValue.List(entries))
      .build(),
      " ") + "\n";
    var stale = 0;
    if (write) {
      if (!std.fs.Files.metadata("data").isOk()) FileAccess.createDirectory("data");
      FileAccess.writeText(DATA, text);
      if (std.fs.Files.metadata(MODELS).isOk()) {
        for (name in [for (_e in FileAccess.list(MODELS)) _e.name]) {
          if (name.endsWith(".glb")
            && !models.exists(name)) {
            FileAccess.delete('$MODELS/$name');
          }
        }
      } else {
        FileAccess.createDirectory(MODELS);
      }
      for (directory in [ENVIRONMENTS,
        THREADS]) {
        if (!std.fs.Files.metadata(directory).isOk()) FileAccess.createDirectory(directory);
      }
      for (name => bytes in models) FileAccess.write('$MODELS/$name', bytes);
    } else {
      if (!std.fs.Files.metadata(DATA).isOk() || FileAccess.readText(DATA) != text) {
        println('$DATA is stale');
        stale++;
      }
      for (name => bytes in models) {
        if (!std.fs.Files.metadata('$MODELS/$name').isOk()
          || FileAccess.read('$MODELS/$name').compare(bytes) != 0) {
          println('$MODELS/$name is stale');
          stale++;
        }
      }
    }
    for (failure in failures) println('no part from defaults: $failure');
    println('${entries.length} components, $modelCount models' + (write ? " written" : ""));
    if (stale > 0) {
      println("rerun with DOCS_COMPONENTS_WRITE=1 and review the change");
      std.process.Environment.exit(1);
    }
  }

  /** What every entry starts with, whether or not the recipe's defaults build. */
  static function identity(type:ComponentType, registry:ComponentRegistry):JsonBuilder
    return JsonBuilder().text("id", type.id)
      .text("label", type.label())
      .text("family", family(type.id))
      .text("category", registry.category(type.id))
      .text("kind", registry.kind(type.id));

  static function export(type:ComponentType, registry:ComponentRegistry,
      threadTextures:Map<String, Bytes>):{
        entry:JsonValue,
        model:Null<Bytes>
      } {
    final component = type.create();
    final parameters = [for (parameter in type.parameters()) describeParameter(parameter)];
    final connectors = [for (connector in component.connectors()) JsonBuilder().text("name", connector.name)
      .text("role", '${connector.role}')
      .build()];
    final bom = JsonBuilder().text("partNumber", component.bom.partNumber)
      .text("description", component.bom.description)
      .text("material", component.bom.material);
    final entry = identity(type, registry).text("designation", component.designation)
      .text("description", component.description)
      .put("parameters", JsonValue.List(parameters))
      .put("connectors", JsonValue.List(connectors))
      .put("bom", bom.build())
      .text("material", component.materialId);
    final catalogs = catalogRows(type);
    if (catalogs.length > 0) entry.put("catalogs", JsonValue.List(catalogs));
    try {
      final mass = component.massProperties();
      entry.put("mass", JsonBuilder().number("kg", round(mass.mass)).text("source", '${mass.source}').build());
    } catch (_:Exception) {
      // Omit mass properties for components without computable mass or geometry.
    }
    var model:Null<Bytes> = null;
    if (component.hasGeometry()) {
      final exported = glb(component, threadTextures);
      model = exported.bytes();
      entry.text("model", modelName(type.id))
        .put("view", view(exported))
        .text("fidelity", component.geometryFidelity());
    }
    return {entry: entry.build(), model: model};
  }

  static function describeParameter(parameter:ComponentParameter):JsonValue {
    final described = JsonBuilder().text("name", parameter.name)
      .text("type", typeName(parameter.type))
      .put("value", valueJson(parameter.defaultValue));
    if (parameter.unit != null) described.text("unit", parameter.unit);
    if (parameter.minimum != null) described.number("minimum", parameter.minimum);
    if (parameter.maximum != null) described.number("maximum", parameter.maximum);
    switch unwrap(parameter.type) {
      case Choice(options):
        described.put("options", JsonBuilder.texts(options));
      case CatalogDesignation(index):
        described.put("options", JsonBuilder.texts(index.designations()));
      default:
    }
    return described.build();
  }

  static function unwrap(type:ComponentParameterType):ComponentParameterType return switch type {
    case Optional(inner):
      unwrap(inner);
    default:
      type;
  };

  static function typeName(type:ComponentParameterType):String return switch type {
    case Scalar:
      "number";
    case Length:
      "length";
    case Angle:
      "angle";
    case Count:
      "count";
    case Bool:
      "yes/no";
    case Text:
      "text";
    case Choice(_):
      "choice";
    case CatalogDesignation(_):
      "catalogue";
    case Optional(inner):
      typeName(inner) + " (optional)";
  };

  static function valueJson(value:ComponentValue):JsonValue return switch value {
    case Number(number):
      JsonBuilder.numberValue(round(number));
    case Integer(integer):
      JsonBuilder.numberValue(integer);
    case Boolean(flag):
      JsonValue.Bool(flag);
    case Token(token):
      JsonValue.Text(token);
    case Unset:
      JsonValue.Null;
  };

  /** Every catalogue row a recipe offers, with where its data comes from and how far it was checked. */
  static function catalogRows(type:ComponentType):Array<JsonValue> {
    final catalogs:Array<JsonValue> = [];
    for (parameter in type.parameters()) {
      if (unwrap(parameter.type) is CatalogDesignation(index)) {
        final rows = [for (designation in index.designations()) {
          final metadata:CatalogMetadata = index.metadata(designation);
          final row = JsonBuilder().text("designation", designation)
            .text("source", metadata.source)
            .text("dimensions", '${metadata.dimensionKind}')
            .text("conformance", '${metadata.conformance}');
          if (metadata.standard != null) row.text("standard", metadata.standard);
          if (metadata.verifiedFields != null) row.put("verified", JsonBuilder.texts(metadata.verifiedFields));
          row.build();
        }];
        catalogs.push(JsonBuilder().text("parameter", parameter.name).put("rows", JsonValue.List(rows)).build());
      }
    }
    return catalogs;
  }

  static function family(id:String):String {
    final parts = id.split(".");
    return parts.length > 2 ? parts[1] : "other";
  }

  static function modelName(id:String):String return id.split(".").slice(1).join("-") + ".glb";

  /**
   * The default part at preview detail as a binary glTF, in metres, coloured by its material, with its feature
   * edges, turned to its presentation view. Threaded faces carry the editor's cosmetic thread texture: each is
   * replaced by CadKit's ThreadSurface over its own triangles (textured inside the thread's span, plain outside),
   * and the textures are written once per thread form into `threadTextures`.
   */
  static function glb(component:MachineComponent, threadTextures:Map<String, Bytes>):Glb {
    final part = component.geometry(ComponentDetail.Preview);
    final mesh = part.shape.tessellateRelative();
    final threads = Threads.renderData(part.shape);
    part.close();
    final features = MeshFeatureEdges.ofMesh(mesh);
    final edges:Array<Float> = [];
    for (segment in 0...features.length) {
      if (features[segment]) {
        for (value in 0
          ...6) {
          edges.push(mesh.edgeSegments.getDouble(segment * 48 + value * 8));
        }
      }
    }
    final points:Array<Float> = [];
    final normals:Array<Float> = [];
    for (index in 0...mesh.vertexCount * 3) {
      points.push(mesh.vertices.getDouble(index * 8));
      normals.push(mesh.normals.getDouble(index * 8));
    }
    // The part turned to its presentation view: declared by the component, or chosen from its bounds.
    final minimum = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final maximum = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (index in 0...points.length) {
      final axis = index % 3;
      if (points[index] < minimum[axis]) minimum[axis] = points[index];
      if (points[index] > maximum[axis]) maximum[axis] = points[index];
    }
    var view = component.presentationView();
    if (view == null) view = ComponentView.derive(minimum, maximum);
    final u = view.up;
    final f = view.front;
    // Rows: the local directions that become glTF's +X, +Y (up) and +Z (towards the viewer); millimetres to metres.
    final axes = [[u[1] * f[2] - u[2] * f[1], u[2] * f[0] - u[0] * f[2], u[0] * f[1] - u[1] * f[0]], u, f];
    function turn(values:Array<Float>, scale:Float):Array<Float> return [for (index in 0...values.length) {
      final base = index - index % 3;
      final row = axes[index % 3];
      (row[0] * values[base] + row[1] * values[base + 1] + row[2] * values[base + 2]) * scale;
    }];
    final visual = MaterialLibrary.require(component.materialId).visual;
    // Material colours are sRGB, as the editor's shader reads them; glTF factors are linear. The editor's
    // display roughness floor applies too, so highlights spread the same way.
    final color = [for (channel in visual.baseColor) srgbToLinear(channel)];
    final roughness = Math.max(visual.roughness, look().roughnessFloor);
    final model = Glb();
    final surface = model.material(color, visual.metallic, roughness);
    final threaded:Map<Int, Bool> = [];
    for (thread in threads) threaded.set(thread.faceIndex, true);
    final baseIndices:Array<Int> = [];
    var outsidePoints:Array<Float> = [];
    var outsideNormals:Array<Float> = [];
    for (range in mesh.faceRanges) {
      if (!threaded.exists(range.faceIndex)) {
        for (index in range.firstIndex...range
          .firstIndex + range.indexCount) {
          baseIndices.push(mesh.indices.getInt32(index * 4));
        }
      }
    }
    for (thread in threads) {
      final faceTriangles:Array<Int> = [];
      for (range in mesh.faceRanges) {
        if (range.faceIndex == thread.faceIndex) {
          for (index in range.firstIndex...range
            .firstIndex + range.indexCount) {
            faceTriangles.push(mesh.indices.getInt32(index * 4));
          }
        }
      }
      final frame = Plane(Vector(thread.origin[0], thread.origin[1], thread.origin[2]),
        Vector(thread.xDirection[0], thread.xDirection[1], thread.xDirection[2]),
        Vector(thread.direction[0], thread.direction[1], thread.direction[2]));
      final unwrapped = ThreadSurface.unwrap(thread.faceName,
        thread.spec,
        frame,
        {
          length: thread.length,
          pitch: thread.spec.pitch,
          ringAtStart: thread.ringAtStart,
          ringAtEnd: thread.ringAtEnd
        },
        {
          points: points,
          normals: normals,
          triangles: faceTriangles
        });
      outsidePoints = outsidePoints.concat(unwrapped.outsidePositions);
      outsideNormals = outsideNormals.concat(unwrapped.outsideNormals);
      for (value in unwrapped.rings) edges.push(value);
      final name = threadTextureName(thread.spec);
      for (normal in [false, true]) {
        final file = 'threads/$name-${normal ? "normal" : "shade"}.png';
        if (!threadTextures.exists(file)) {
          threadTextures.set(file,
            Png.rgba(ThreadTexture.SIZE,
            ThreadTexture.SIZE,
            ThreadTexture.pixels(thread.spec, normal).sub(0, ThreadTexture.SIZE * ThreadTexture.SIZE * 4)));
        }
      }
      final material = model.material(color,
        visual.metallic,
        roughness,
        'threads/$name-shade.png',
        'threads/$name-normal.png');
      model.triangles(turn(unwrapped.positions, 0.001),
        turn(unwrapped.normals, 1),
        unwrapped.uvs,
        unwrapped.triangles,
        material);
    }
    model.triangles(turn(points, 0.001), turn(normals, 1), null, baseIndices, surface);
    model.triangles(turn(outsidePoints, 0.001),
      turn(outsideNormals, 1),
      null,
      [for (index in 0...(outsidePoints.length / 3).toInt()) index],
      surface);
    // Edges contrast with the part, as in the editor: dark on light surfaces, light on dark ones.
    final edge = [for (channel in ViewportLook.edgeColor(visual.baseColor)) srgbToLinear(channel)];
    model.lines(turn(edges, 0.001), model.unlitMaterial([edge[0], edge[1], edge[2], 1.0]));
    return model;
  }

  /** One texture pair per thread form: profile, size, pitch, starts and hand. */
  static function threadTextureName(spec:materia.project.ThreadSpecData):String return ('${spec.profile}-${spec.majorDiameter}-${spec.pitch}-${spec.starts}-${spec.hand}')
    .toLowerCase().split(".").join("_");

  static function srgbToLinear(value:Float):Float {
    return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
  }

  /**
   * The angle the catalogue shows a part from, used by both its thumbnail and its 3D viewer: the camera's turn about
   * the vertical and its angle down from the vertical, in degrees. Flat parts are seen from higher up, so a plate
   * shows its face rather than its edge; tall ones from closer to level.
   */
  static function view(model:Glb):JsonValue {
    final width = model.max[0] - model.min[0];
    final height = model.max[1] - model.min[1];
    final depth = model.max[2] - model.min[2];
    final footprint = Math.max(width, depth);
    final phi = if (height < 0.35 * footprint) PHIS[0] else if (height > 2.5 * footprint) PHIS[2] else PHIS[1];
    return JsonBuilder().text("environment", '/components/environment/${environmentName(phi)}')
      .number("phi", phi)
      .number("theta", THETA)
      .build();
  }

  static function environmentName(phi:Float):String return 'studio-${phi.toInt()}.hdr';

  /** Six decimals; through `fround` (a Float), since `Math.round` returns an Int that large values overflow. */
  static function round(value:Float):Float return value.roundTo(6);
}
