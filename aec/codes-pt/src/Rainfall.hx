package materia.codes.pt;

import materia.arch.RainwaterReview.RainwaterBasis;

class Rainfall {
  /**
    Decreto Regulamentar 23/95: region A, which covers most of the mainland, for a five year return and five minutes.
    Art. 227 lets a gutter fill to seven tenths of its depth.
   **/
  public static function regionA():RainwaterBasis return RainwaterBasis(intensity: 104.93, fill: 0.7);
}
