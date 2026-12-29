package materia.toolpath.path;

/** Origin of a path operation. G-code locations are one-based. */
class Provenance {

  public function new(public final line:Int,
      public final column:Int,
      public final length:Int,
      public final kind:ProvenanceKind = GCode,
      public final operationIndex:Null<Int> = null,
      public final operationId:Null<String> = null,
      public final featureRef:Null<String> = null) {}

  public static function cam(operationIndex:Int, ?featureRef:String):Provenance return Provenance(operationIndex,
    1,
    0,
    Cam,
    operationIndex,
    'cam:$operationIndex',
    featureRef);
}
