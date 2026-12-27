package cadkit;

import CadKit;
import cadkit.threads.ThreadedFace;
import cadkit.threads.Threads;

/** Owning result and topology history for one modeling operation. */
class Operation implements std.Disposable {
  private var threadSources:Array<{attribute:ThreadedFace, face:Shape}>;
  private var native:CadKit.OwnedOperationHandle;
  private var resultKey:Null<String>;
  private var resultGap:String;

  /**
   * `key` is the construction key of the result (see `ShapeKey`), null when an input has none; `name` says what the operation
   * is, for coverage reports of unkeyed results.
   */
  public function new(native:CadKit.OwnedOperationHandle,
      inputs:Array<Shape> = null,
      key:Null<String> = null,
      name:Null<String> = null) {
    this.native = native;
    resultKey = key;
    resultGap = key != null ? "" : inputs == null ? (name ?? "operation") : ShapeKey.gapOf(name ?? "operation", inputs);
    threadSources = [];
    try {
      if (inputs != null) {
        for (input in inputs) {
          for (attribute in input.faceAttributes()) {
            threadSources.push({
              attribute: attribute,
              face: input.subshape(CadKit.ShapeKind.Face, Threads.namedIndex(input, attribute.faceName))
            });
          }
        }
      }
    } catch (error:Exception) {
      close();
      throw error;
    }
  }

  public function resultShape():Shape {
    var result = Shape.fromOwnedHandle(CadKit.operationResultShapeChecked(native.borrow()));
    try {
      var attributes:Array<ThreadedFace> = [];
      for (source in threadSources) {
        var named = Threads.namedIndices(result, source.attribute.faceName);
        if (named.length == 1) {
          attributes.push(source.attribute.renamed(result.elementName(CadKit.ShapeKind.Face, named[0])));
          continue;
        }
        var targets:Array<Int> = [];
        for (index in 0...historyCount(CadKit.HistoryRelation.Modified)) {
          var original = historySourceAt(CadKit.HistoryRelation.Modified, index);
          defer original.close();
          if (!original.sameAs(source.face)) continue;
          var target = historyTargetAt(CadKit.HistoryRelation.Modified, index);
          defer target.close();
          for (faceIndex in 0...result.subshapeCount(CadKit.ShapeKind.Face)) {
            var face = result.subshape(CadKit.ShapeKind.Face, faceIndex);
            defer face.close();
            if (face.sameAs(target) && !targets.contains(faceIndex)) targets.push(faceIndex);
          }
        }
        if (targets.length > 0) {
          for (index in targets) {
            attributes.push(source.attribute.renamed(result.elementName(CadKit.ShapeKind.Face,
              index)));
          }
          continue;
        }
        var deleted = false;
        for (index in 0...historyCount(CadKit.HistoryRelation.Deleted)) {
          var original = historySourceAt(CadKit.HistoryRelation.Deleted, index);
          defer original.close();
          if (original.sameAs(source.face)) deleted = true;
        }
        if (!deleted) throw 'Thread face ${source.attribute.faceName} lost without proven deletion';
      }
      result.setThreadedFaces(attributes);
      // The attributes the history carried into the result are a function of the inputs (their attributes are part of their keys),
      // so the operation's key names the result with them.
      if (resultKey != null) {
        result.key = resultKey;
        result.gap = null;
      } else {
        result.key = null;
        result.gap = resultGap == "" ? "operation" : resultGap;
      }
      return result;
    } catch (error:Exception) {
      result.close();
      throw error;
    }
  }

  public function history():OperationHistory {
    return new OperationHistory(this);
  }

  public function historyCount(relation:CadKit.HistoryRelation):Int {
    return CadKit.operationHistoryCountChecked(native.borrow(), relation);
  }

  public function historySourceAt(relation:CadKit.HistoryRelation, index:Int):Shape {
    return Shape.fromOwnedHandle(CadKit.operationHistorySourceAtChecked(native.borrow(), relation, index));
  }

  public function historyTargetAt(relation:CadKit.HistoryRelation, index:Int):Shape {
    return Shape.fromOwnedHandle(CadKit.operationHistoryTargetAtChecked(native.borrow(), relation, index));
  }

  public function close():Bool {
    for (source in threadSources) source.face.close();
    threadSources.truncate(0);
    return native.close();
  }

  public function dispose():Void {
    close();
  }

  public function isClosed():Bool {
    return native.isClosed();
  }
}
