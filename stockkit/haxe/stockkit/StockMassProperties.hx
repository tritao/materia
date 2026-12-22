package stockkit;

import spatialkit.Vec3;

/**
  Mass/inertia of represented remaining material, using exact Z intervals
  and square spacing-wide columns. This includes finite column inertia, not
  merely point masses on rays. With a metre-based StockLattice and density in
  kg/m3, mass is kg and the centroidal row-major tensor is kg m2. Zero Z volume
  means no represented mass, even when unmatched X/Y fragments remain.
**/
typedef StockMassProperties = {
  final volume:Float;
  final mass:Float;
  final center:Vec3;
  final inertia:Array<Float>;
}
