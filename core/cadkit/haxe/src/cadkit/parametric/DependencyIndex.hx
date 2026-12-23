package cadkit.parametric;

import cadkit.parametric.InstanceElement;
import cadkit.parametric.LevelElement;
import std.collections.ReadonlyArray;

/** Reverse dependency index shared by document invalidation paths. */
class DependencyIndex {
  private final reverse:Map<String, Array<DependencyNode>>;

  public function new(document:Document) {
    reverse = new Map();

    for (index in 0...document.featureCount()) {
      var feature = document.featureAt(index);
      var target = DependencyNode.FeatureNode(feature.id.toInt());
      for (dependency in feature.dependencies()) add(DependencyNode.FeatureNode(dependency.toInt()), target);
      for (dependency in feature.datumDependencies()) add(DependencyNode.ElementNode(dependency), target);
      for (dependency in feature.elementDependencies()) add(DependencyNode.ElementNode(dependency), target);
    }

    for (element in document.allElements()) {
      if (element.output != null) add(DependencyNode.FeatureNode(element.output.id.toInt()),
        DependencyNode.ElementNode(element.id.value));

      if (element.placementParent != null) add(DependencyNode.ElementNode(element.placementParent.elementId.value),
        DependencyNode.ElementNode(element.id.value));

      if ((element is LevelElement)) {
        var level = cast(element, LevelElement);
        if (level.relativeTo != null && level.relativeTo.documentId.value == document.id.value)
          add(DependencyNode.ElementNode(level.relativeTo.elementId.value),
            DependencyNode.ElementNode(level.id.value));
      }

      if ((element is InstanceElement)) {
        var instance = cast(element, InstanceElement);
        add(DependencyNode.DefinitionNode(instance.definitionId.value), DependencyNode.ElementNode(instance.id.value));
      }
    }

    for (named in document.namedParameters()) {
      for (dependency in named.dependencies()) add(DependencyNode.ParameterNode(dependency),
        DependencyNode.ParameterNode(named.name));
      for (binding in named.bindings()) {
        var owner = DependencyNode.FeatureNode(binding.ownerFeature().id.toInt());
        var parameter = DependencyNode.ParameterNode(named.name);
        add(owner, parameter);
        add(parameter, owner);
      }
    }
  }

  public function dependents(source:DependencyNode):ReadonlyArray<DependencyNode> {
    var result = reverse.get(key(source));
    if (result == null) return [];
    if (result.length == 1) return result;
    // A datum can drive thousands of features. Deduplicate only the queried
    // adjacency lists in insertion order, without quadratic scans during build.
    final seen = new Map<String, Bool>();
    final unique:Array<DependencyNode> = [];
    for (node in result) {
      final id = key(node);
      if (seen.exists(id)) continue;
      seen.set(id, true);
      unique.push(node);
    }
    return unique;
  }

  public static function key(node:DependencyNode):String {
    return switch (node) {
      case FeatureNode(id):
        "feature:" + id;
      case ElementNode(id):
        "element:" + id;
      case DefinitionNode(id):
        "definition:" + id;
      case ParameterNode(name):
        "parameter:" + name;
    };
  }

  function add(source:DependencyNode, target:DependencyNode):Void {
    var sourceKey = key(source);
    var targets = reverse.get(sourceKey);
    if (targets == null) {
      targets = [];
      reverse.set(sourceKey, targets);
    }
    targets.push(target);
  }
}
