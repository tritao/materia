package materia.cad.commands;

import materia.cad.Shape;
import materia.cad.commands.CadCommandService.CadBounds;
import materia.cad.commands.CadCommandService.CadCommandError;
import materia.cad.commands.CadCommandService.CadHxonInput;
import materia.cad.commands.CadCommandService.CadPoint;
import materia.cad.commands.CadCommandTypes.DirectBody;
import materia.cad.commands.CadCommandTypes.DirectBodyList;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonCompiler.BodyOutput;
import materia.cad.parametric.Feature;
import materia.material.MaterialLibrary;

/** The part a command was given instead of the open one; both null for the open part. */
struct PartInput {
  public final path:Null<String>;
  public final source:Null<String>;
}

/** A solid that faces are picked on: a named body, or the part's result. */
struct Solid {
  /** The body's name; null for the result of a part without named bodies. */
  public final body:Null<String>;
  @:borrowed public final shape:Shape;
  @:borrowed public final feature:Feature;
}

/** Finds the part, solids and bodies that `CadPartInspector` and `CadFaceEditor` work on. */
class CadPartTargets {
  public static function open(part:CadCommandHandler):Result<DocumentHxon, CadCommandError> {
    final active = part.hxonDocument;
    return active == null
      ? Err(CadCommandError("no_document", "No .part.hxon document is open; call cad.open_hxon first")) : Ok(active);
  }

  /** Runs `run` on the open part of `cad`, or on the one `input` gives, which is closed afterwards. */
  public static function on<T>(cad:CadCommandHandler, input:PartInput,
      run:(CadCommandHandler) -> Result<T, CadCommandError>):Result<T, CadCommandError> {
    if (input.path == null && input.source == null) return run(cad);
    final text = try CadCommandHandler.resolveHxonInput(CadHxonInput(input.path, input.source));
    final part = try cad.detached(text);
    defer part.dispose();
    return run(part);
  }

  public static function bodySolid(body:BodyOutput):Result<Solid, CadCommandError> {
    final shape = body.output.currentShape();
    return shape == null
      ? Err(CadCommandError("no_shape", 'Body "${body.name}" has no evaluated shape'))
      : Ok(Solid(body.name, shape, body.output));
  }

  static function resultSolid(doc:DocumentHxon):Solid
    return Solid(doc.bodies.length == 1 ? doc.bodies[0].name : null, doc.result(), doc.document.outputFeature());

  /** The body named `name`; without a name every body of a multi-body part, and else the part's result. */
  public static function solids(doc:DocumentHxon, name:Null<String>):Result<Array<Solid>, CadCommandError> {
    if (name != null) {
      final body = doc.bodies.find(item -> item.name == name);
      return body == null ? Err(unknownBody(name, doc)) : Ok([try bodySolid(body)]);
    }
    if (doc.bodies.length <= 1) return Ok([resultSolid(doc)]);
    final all:Array<Solid> = [];
    for (body in doc.bodies) all.push(try bodySolid(body));
    return Ok(all);
  }

  public static function unknownBody(name:String, doc:DocumentHxon):CadCommandError
    return CadCommandError("unknown_body", 'No body is named "$name"',
      "Bodies: " + [for (body in doc.bodies) body.name].join(", "));

  /** Every named body of `doc`, or the one named `only`, with its mass where its material is known. */
  public static function bodiesOf(doc:DocumentHxon, only:Null<String>):Result<DirectBodyList, CadCommandError> {
    final mm = doc.document.metresPerUnit * 1000.0;
    final bodies:Array<DirectBody> = [];
    var total = 0.0;
    var complete = true;
    for (body in doc.bodies) {
      if (only != null && body.name != only) continue;
      final shape = (try bodySolid(body)).shape;
      final authored = body.metadata.material ?? doc.part.material;
      final material = authored == null ? null : MaterialLibrary.resolve(authored);
      final density = material?.physical?.density;
      final properties = shape.massProperties();
      final volume = properties.volume * mm * mm * mm;
      final mass = density == null ? null : density * volume * 1e-9;
      if (body.metadata.export) {
        if (mass == null) complete = false;
        else total += mass;
      }
      final box = shape.bounds();
      final low = box.get_min();
      final high = box.get_max();
      final center = properties.centerOfMass;
      bodies.push(DirectBody(body.name, body.metadata.export, material?.id, density, volume, mass,
        CadPoint(center.x * mm, center.y * mm, center.z * mm),
        CadBounds(CadPoint(low.get_x() * mm, low.get_y() * mm, low.get_z() * mm),
        CadPoint(high.get_x() * mm, high.get_y() * mm, high.get_z() * mm),
        CadPoint((high.get_x() - low.get_x()) * mm, (high.get_y() - low.get_y()) * mm,
        (high.get_z() - low.get_z()) * mm)),
        shape.subshapeCount(CadKit.ShapeKind.Face)));
    }
    return Ok(DirectBodyList(bodies, total, complete));
  }
}
