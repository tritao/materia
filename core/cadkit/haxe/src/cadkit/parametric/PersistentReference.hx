package cadkit.parametric;

/** A typed persistent reference. The document ID keeps cross-document references explicit. */
class PersistentReference {
  public static inline final ElementTarget:String = "element";
  public static inline final DefinitionTarget:String = "definition";
  public static inline final FeatureTarget:String = "feature";

  public final documentId:String;
  public final targetType:String;
  public final targetId:String;

  public function new(documentId:String, targetType:String, targetId:String) {
    if (documentId == null
      || documentId.trim() == "") {
      throw new ParametricError("persistent reference needs a document ID");
    }
    if (targetType != ElementTarget && targetType != DefinitionTarget && targetType
      != FeatureTarget) {
      throw new ParametricError("unsupported persistent reference target: " + targetType);
    }
    if (targetId == null
      || targetId.trim() == "") {
      throw new ParametricError("persistent reference needs a target ID");
    }
    if (targetType == FeatureTarget) {
      var featureId = (switch Int.parse(targetId.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (featureId == null || featureId < 1 || '$featureId'
        != targetId) {
        throw new ParametricError("feature reference needs a positive canonical feature ID");
      }
    }
    this.documentId = documentId;
    this.targetType = targetType;
    this.targetId = targetId;
  }

  public static function element(reference:ElementReference):PersistentReference return new PersistentReference(reference.documentId
    .value,
    ElementTarget,
    reference.elementId.value);

  public static function definition(document:Document,
      id:DefinitionId):PersistentReference return new PersistentReference(document.id.value,
    DefinitionTarget,
    id.value);

  public static function feature(document:Document,
      id:FeatureId):PersistentReference return new PersistentReference(document.id.value,
    FeatureTarget,
    '${id.toInt()}');

  public function equals(other:PersistentReference):Bool return other != null
    && documentId == other.documentId && targetType == other.targetType && targetId == other.targetId;
}
