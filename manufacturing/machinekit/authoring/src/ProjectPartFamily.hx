package machinekit.authoring;

import cadkit.modeling.Part;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.DocumentHxonSchema;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentNumberKey;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Connector;
import machinekit.component.MachineComponent;
import machinekit.component.PartNumbers;
import materia.assembly.AssemblyCodec;
import materia.project.Patterns;
import materialkit.MaterialLibrary;
import projectkit.authoring.ProjectReader;
import std.document.Field;
import std.expression.Units;
import std.schema.HxonDocument;

private typedef LengthInput = {name:String, field:Field};

/** A host-approved mechanical family backed by a snapshot of a project CAD part. */
class ProjectPartFamily {
  static final identifier = Patterns.compile("[a-zA-Z_][a-zA-Z0-9_]*");

  /** Map public length names to persistent param IDs. A canonical manifest path authorizes refresh within that project. Omit it for a frozen snapshot. */
  public static function bind(documentId:String, source:String, inputs:Map<String, String>,
      connectors:Array<Connector>, ?manifest:String):Result<ComponentType, String> {
    if (!Patterns.compile("[a-fA-F0-9]+").matchesWhole(documentId)) return Err("Invalid project document ID");
    final part = try DocumentHxonSchema.open(source, Units.metricMm());
    if (part.value.length_unit != "mm") return Err('Part #$documentId must use millimetres');
    final material = part.value.material;
    if (material == null) return Err('Part #$documentId needs a material');
    final names = [for (name in inputs.keys()) name];
    std.Comparison.sort(names);
    final parameters:Array<ComponentParameter> = [];
    final exposed:Array<LengthInput> = [];
    for (name in names) {
      if (!identifier.matchesWhole(name) || name == "type" || name == "material") return Err('Invalid input "$name"');
      final id = inputs.get(name) ?? throw new Exception("Missing input ID");
      final block = part.blockById(id);
      if (block == null || block.kind != "param") return Err('Unknown part parameter #$id');
      final field = block.field("value");
      if (field == null || !field.expression.match(Decimal(_, _))) return Err('Expose a literal length at #$id');
      if (exposed.exists(input -> input.field == field)) return Err('Duplicate binding for #$id');
      final value = try part.model.resolve(part.blockPath(block) + ".value");
      switch value {
        case Number(n, dimension) if (dimension == Units.LENGTH && Math.isFinite(n)):
          parameters.push(ComponentRecipeSupport.length(name, n));
        default: return Err('Expected length at #$id');
      }
      exposed.push({name: name, field: field});
    }
    try {
      final spec = MaterialLibrary.require(material).physical.spec;
      final frames:Array<Connector> = [];
      for (connector in connectors) {
        final name = connector.name;
        if (name.trim() == ""
          || frames.exists(c -> c.name == name)) {
          return Err('Invalid or duplicate connector "$name"');
        }
        AssemblyCodec.validateFrame(connector.frame);
        frames.push({name: name, frame: connector.frame, role: connector.role});
      }
      final mapping = inputs.copy();
      var bound:Null<ComponentType> = null;
      final recipe = new BoundPart(ProjectReader.PROJECT_PART + documentId, parameters,
        values -> new ProjectPart(bound ?? throw new Exception("Unbound project family"), part, spec, exposed, frames,
        values),
        manifest, source, next -> bind(documentId, next, mapping, frames, manifest));
      bound = recipe;
      return Ok(recipe);
    } catch (error:Exception) {
      return Err('Part #$documentId: ${error.message}');
    }
  }

  /** Rebind only an approved template. Keep the registry and earlier revisions unchanged. */
  internal static function refresh(type:ComponentType, manifest:String, source:String):Result<ComponentType, String> {
    if (!(type is BoundPart)) return Err('Expected an approved project family for ${type.id}');
    if (type.manifest != null && type.manifest != manifest) return Err('Family ${type.id} belongs to another project');
    if (source == type.source) return Ok(type);
    if (type.manifest == null)
      return Err('Family ${type.id} changed. Approve the new snapshot or enable project refresh.');
    return type.rebind(source);
  }
}

private class BoundPart extends ComponentType {
  public final manifest:Null<String>;
  public final source:String;
  public final rebind:(String) -> Result<ComponentType, String>;

  public function new(id:String, parameters:Array<ComponentParameter>, build:(ComponentValues) -> MachineComponent,
      manifest:Null<String>, source:String, rebind:(String) -> Result<ComponentType, String>) {
    super(id, parameters, build, keepDesignation: true, materialEditable: false);
    this.manifest = manifest;
    this.source = source;
    this.rebind = rebind;
  }
}

private class ProjectPart extends MachineComponent {
  final recipe:ComponentType;
  final part:HxonDocument<HxonPart>;
  final inputs:Array<LengthInput>;

  public function new(recipe:ComponentType, part:HxonDocument<HxonPart>, material:String, inputs:Array<LengthInput>,
      connectors:Array<Connector>, values:ComponentValues) {
    super(PartNumbers.geometry("PROJECT", recipe.id, part.source + "|"
      + inputs.map(input -> input.name + "=" + ComponentNumberKey.encode(values.number(input.name))).join("|")),
      part.document.roots[0].labels[0], material, recipeValues: values);
    this.recipe = recipe;
    this.part = part;
    this.inputs = inputs;
    for (connector in connectors) addConnector(connector.name, connector.role, connector.frame);
  }

  override public function componentType():Null<ComponentType> return recipe;

  override public function geometry(detail:ComponentDetail = Preview):Part {
    final edited = switch part.edit([for (input in inputs) {
      field: input.field, value: Units.lengthMm(parameterNumber(input.name))
    }]) {
      case Ok(document): document;
      case Err(reason): throw new Exception('Could not apply parameters for project part "${recipe.id}": $reason');
    };
    final compiled = switch DocumentHxon.fromHxonDocument(edited) {
      case Ok(result): result;
      case Err(reason): throw new Exception('Could not build project part "${recipe.id}": $reason');
    };
    defer compiled.close();
    return new Part(compiled.result().cloneShape());
  }
}
