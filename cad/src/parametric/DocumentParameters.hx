package materia.cad.parametric;

/** Named parameter definitions, expression evaluation, synchronization, and binding helpers for `Document`. */
class DocumentParameters {
  public static function defineTypedParameter(doc:Document,
      name:String,
      value:Float,
      kind:String,
      unit:String):NamedParameter {
    doc.ensureOpen();
    if (name == null || name.trim() == ""
      || !Math.isFinite(value)) {
      throw ParametricError("named parameter needs a nonempty name and finite value");
    }
    for (existing in doc.dimensions) {
      if (existing.name
        == name) {
        throw ParametricError("duplicate named parameter: " + name);
      }
    }
    final validatedKind = ParameterKind.validate(kind);
    final validatedUnit = UnitConversion.validateUnit(validatedKind, unit);
    final result = NamedParameter(doc,
      name,
      UnitConversion.toCanonical(value, validatedKind, validatedUnit),
      validatedKind,
      validatedUnit);
    doc.dimensions.push(result);
    return result;
  }

  public static function defineExpression(doc:Document,
      name:String,
      kind:String,
      unit:String,
      source:String):NamedParameter {
    doc.ensureOpen();
    if (name == null
      || name.trim() == "") {
      throw ParametricError("named parameter needs a nonempty name");
    }
    for (existing in doc.dimensions) {
      if (existing.name
        == name) {
        throw ParametricError("duplicate named parameter: " + name);
      }
    }
    final parsed = ParameterExpression(source);
    for (dependency in parsed.dependencies) {
      if (dependency == name) throw ParametricError("parameter expression cycle detected: " + name);
      doc.parameter(dependency);
    }
    final validatedKind = ParameterKind.validate(kind);
    final validatedUnit = UnitConversion.validateUnit(validatedKind, unit);
    final result = NamedParameter(doc, name, 0, validatedKind, validatedUnit, parsed);
    doc.dimensions.push(result);
    try {
      final evaluated = expressionValue(doc, result);
      result.synchronize(evaluated);
    } catch (error:Exception) {
      doc.dimensions.pop();
      throw error;
    }
    return result;
  }

  public static function installParameterExpression(doc:Document,
      name:String,
      source:String,
      record:Bool):Void {
    doc.ensureOpen();
    final named = doc.parameter(name);
    final parsed = ParameterExpression(source);
    for (dependency in parsed.dependencies) doc.parameter(dependency);
    final previous = named.expression;
    final previousValue = named.value;
    named.replaceExpression(parsed);
    var nextValue:Float;
    try {
      nextValue = expressionValue(doc, named);
      named.synchronize(nextValue);
    } catch (error:Exception) {
      named.replaceExpression(previous);
      named.synchronize(previousValue);
      throw error;
    }
    if (record) {
      doc.recordDocumentChange(ParameterExpressionChange(named, previous, parsed, previousValue,
        nextValue));
    }
  }

  public static function setNamedParameter(doc:Document, parameter:Parameter, next:Float):Bool {
    doc.ensureOpen();
    if (doc.updatingNamedParameter) return false;
    for (named in doc.dimensions) {
      if (!named.contains(parameter)) continue;
      if (named.expression != null) throw ParametricError("expression parameters are read-only: " + named.name);
      named.validateCanonical(next);
      final bindings = named.bindings();
      for (binding in bindings) binding.validateValue(next);
      if (named.value == next) return true;
      final ownTransaction = doc.activeTransaction == null ? doc.beginTransaction() : null;
      doc.updatingNamedParameter = true;
      try {
        for (binding in bindings) binding.set(next);
        doc.updatingNamedParameter = false;
      } catch (error:Exception) {
        doc.updatingNamedParameter = false;
        ownTransaction?.cancel();
        throw error;
      }
      ownTransaction?.commit();
      return true;
    }
    return false;
  }

  public static function setStandaloneNamedParameter(doc:Document, parameter:NamedParameter, next:Float):Void {
    doc.ensureOpen();
    if (parameter.document != doc || doc.parameter(parameter.name)
      != parameter) {
      throw ParametricError("named parameter belongs to another document");
    }
    parameter.validateCanonical(next);
    final previous = parameter.value;
    if (previous == next) return;
    parameter.restoreStored(next);
    DocumentRecompute.invalidateFrom(doc, DependencyNode.ParameterNode(parameter.name));
    doc.recordDocumentChange(NamedParameterChange(parameter, previous, next));
  }

  public static function expressionValue(doc:Document, parameter:NamedParameter):Float {
    final visiting = Map<String, Bool>();
    final cached = Map<String, ExpressionValue>();
    return evaluateNamed(doc, parameter, visiting, cached).value;
  }

  public static function synchronizeExpressions(doc:Document):Void {
    final visiting = Map<String, Bool>();
    final cached = Map<String, ExpressionValue>();
    final staged:Array<{parameter:NamedParameter, value:Float}> = [];
    for (named in doc.dimensions) {
      if (named.expression == null) continue;
      final value = evaluateNamed(doc, named, visiting, cached).value;
      named.validateSynchronized(value);
      staged.push({parameter: named, value: value});
    }
    for (entry in staged) entry.parameter.synchronize(entry.value);
  }

  static function evaluateNamed(doc:Document,
      named:NamedParameter,
      visiting:Map<String, Bool>,
      cached:Map<String, ExpressionValue>):ExpressionValue {
    final known = cached.get(named.name);
    if (known != null) return known;
    if (visiting.exists(named.name)) throw ParametricError("parameter expression cycle detected: " + named.name);
    visiting.set(named.name, true);
    var result:ExpressionValue;
    if (named.expression == null) {
      result = ExpressionValue(named.value, named.kind);
    } else {
      result = named.expression.evaluate((dependency:String) -> {
        return evaluateNamed(doc, doc.parameter(dependency), visiting, cached);
      });
      if (result.kind != named.kind) {
        throw ParametricError("expression for "
          + named.name + " produces " + result.kind + ", expected " + named.kind);
      }
      if (named.kind == ParameterKind.Count && result.value
        != result.value.toInt()) {
        throw ParametricError("count expression must produce an integer: " + named.name);
      }
    }
    visiting.remove(named.name);
    cached.set(named.name, result);
    return result;
  }
}
