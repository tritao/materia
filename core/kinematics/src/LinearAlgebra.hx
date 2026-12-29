package materia.kinematics;

/**
 * Dense helpers on row-major flat matrices, sized for kinematics (tens of
 * rows and columns). Summation order is fixed and documented because
 * migrated solvers must reproduce their previous answers.
 */
class LinearAlgebra {
  /**
   * `A = Jᵀ J` over the selected `columns` of the `rows` x `stride` matrix
   * `jacobian`, and `b = Jᵀ e`. Each entry sums over rows in order, starting
   * from zero. `A` is written row-major, `columns.length` square.
   */
  public static function normalEquations(jacobian:Array<Float>,
      rows:Int,
      stride:Int,
      columns:Array<Int>,
      residual:Array<Float>,
      normal:Array<Float>,
      rhs:Array<Float>):Void {
    final n = columns.length;
    for (i in 0...n) {
      final ci = columns[i];
      for (j in 0...n) {
        final cj = columns[j];
        var sum = 0.0;
        for (k in 0...rows) sum += jacobian[k * stride + ci] * jacobian[k * stride + cj];
        normal[i * n + j] = sum;
      }
      var sum = 0.0;
      for (k in 0...rows) sum += jacobian[k * stride + ci] * residual[k];
      rhs[i] = sum;
    }
  }

  /** `A = Jᵀ J` and `b = Jᵀ e` for a dense `rows` x `width` matrix; same summation order as `normalEquations`. */
  public static function normalEquationsDense(jacobian:Array<Float>,
      rows:Int,
      width:Int,
      residual:Array<Float>,
      normal:Array<Float>,
      rhs:Array<Float>):Void {
    for (i in 0...width) {
      for (j in 0...width) {
        var sum = 0.0;
        for (k in 0...rows) sum += jacobian[k * width + i] * jacobian[k * width + j];
        normal[i * width + j] = sum;
      }
      var sum = 0.0;
      for (k in 0...rows) sum += jacobian[k * width + i] * residual[k];
      rhs[i] = sum;
    }
  }

  /**
   * As `solve`, but destroys `a` and `b` and writes the answer into `x`
   * instead of allocating. Returns false where `solve` returns null.
   */
  public static function solveInPlace(a:Array<Float>,
      b:Array<Float>, n:Int, x:Array<Float>, pivotTolerance:Float):Bool {
    for (col in 0...n) {
      var pivotRow = col;
      var pivotValue = Math.abs(a[col * n + col]);
      for (row in (col + 1)...n) {
        if (Math.abs(a[row * n + col]) > pivotValue) {
          pivotRow = row;
          pivotValue = Math.abs(a[row * n + col]);
        }
      }
      if (!Math.isFinite(pivotValue) || pivotValue < pivotTolerance) return false;
      if (pivotRow != col) {
        for (k in 0...n) {
          final swap = a[col * n + k];
          a[col * n + k] = a[pivotRow * n + k];
          a[pivotRow * n + k] = swap;
        }
        final swapValue = b[col];
        b[col] = b[pivotRow];
        b[pivotRow] = swapValue;
      }
      final pivot = a[col * n + col];
      for (row in (col + 1)...n) {
        final factor = a[row * n + col] / pivot;
        if (factor == 0.0) continue;
        for (k in col...n) a[row * n + k] -= factor * a[col * n + k];
        b[row] -= factor * b[col];
      }
    }
    var row = n - 1;
    while (row >= 0) {
      var sum = b[row];
      for (k in (row + 1)...n) sum -= a[row * n + k] * x[k];
      x[row] = sum / a[row * n + row];
      if (!Math.isFinite(x[row])) return false;
      row--;
    }
    return true;
  }

  /**
   * Solves `A x = b` (`n` square, row-major) by Gaussian elimination with
   * partial pivoting. `A` and `b` are left unchanged. Returns null when a
   * pivot is below `pivotTolerance` or not finite, or the result is not finite.
   */
  public static function solve(a:Array<Float>,
      b:Array<Float>, n:Int, pivotTolerance:Float = 1e-15):Null<Array<Float>> {
    final x = [for (_ in 0...n) 0.0];
    return solveInPlace(a.copy(), b.copy(), n, x, pivotTolerance) ? x : null;
  }

  /**
   * One damped least-squares step: `(JᵀJ + λ²I) Δ = Jᵀ e` over the selected
   * columns. Returns null when the system cannot be solved.
   */
  public static function dampedStep(jacobian:Array<Float>,
      rows:Int,
      stride:Int,
      columns:Array<Int>,
      residual:Array<Float>,
      damping:Float):Null<Array<Float>> {
    final n = columns.length;
    final normal = [for (_ in 0...n * n) 0.0];
    final rhs = [for (_ in 0...n) 0.0];
    normalEquations(jacobian, rows, stride, columns, residual, normal, rhs);
    for (i in 0...n) normal[i * n + i] += damping * damping;
    return solve(normal, rhs, n);
  }

  /**
   * The same damped step solved in row space: `Δ = Jᵀ (J Jᵀ + λ²I)⁻¹ e`. Equal to `dampedStep` for
   * any λ > 0, but for a redundant chain (fewer rows than columns) the rows x rows system stays
   * well-posed as λ → 0, where `JᵀJ` is rank-deficient; it then gives the minimum-norm step.
   */
  public static function dampedRowStep(jacobian:Array<Float>,
      rows:Int,
      stride:Int,
      columns:Array<Int>,
      residual:Array<Float>,
      damping:Float):Null<Array<Float>> {
    final gram = [for (_ in 0...rows * rows) 0.0];
    for (a in 0...rows) {
      for (b in 0...rows) {
        var sum = 0.0;
        for (column in columns) sum += jacobian[a * stride + column] * jacobian[b * stride + column];
        gram[a * rows + b] = a == b ? sum + damping * damping : sum;
      }
    }
    final y = solve(gram, residual, rows);
    if (y == null) return null;
    return [for (column in columns) {
      var sum = 0.0;
      for (row in 0...rows) sum += jacobian[row * stride + column] * y[row];
      sum;
    }];
  }

  /** Numerical rank by Gauss-Jordan elimination, with pivots at or below `tolerance` x max |entry| treated as zero. */
  public static function rank(matrix:Array<Float>, rows:Int, cols:Int, tolerance:Float):Int {
    if (rows == 0 || cols == 0) return 0;
    final m = matrix.copy();
    var maxValue = 0.0;
    for (value in m) maxValue = Math.max(maxValue, Math.abs(value));
    if (maxValue == 0.0) return 0;
    final threshold = maxValue * tolerance;
    var row = 0;
    var col = 0;
    while (row < rows && col < cols) {
      var pivot = row;
      for (candidate in row...rows) {
        if (Math.abs(m[candidate * cols + col])
          > Math.abs(m[pivot * cols + col])) {
          pivot = candidate;
        }
      }
      if (Math.abs(m[pivot * cols + col]) <= threshold) {
        col++;
        continue;
      }
      if (pivot != row) {
        for (k in 0...cols) {
          final swap = m[row * cols + k];
          m[row * cols + k] = m[pivot * cols + k];
          m[pivot * cols + k] = swap;
        }
      }
      final divisor = m[row * cols + col];
      for (k in col...cols) m[row * cols + k] /= divisor;
      for (candidate in 0...rows) {
        if (candidate != row) {
          final factor = m[candidate * cols + col];
          for (k in col...cols) m[candidate * cols + k] -= factor * m[row * cols + k];
        }
      }
      row++;
      col++;
    }
    return row;
  }

  /** Euclidean norm of the first `count` values (required, not optional: an optional Int is boxed per call). */
  public static function norm(values:Array<Float>, count:Int):Float {
    var sum = 0.0;
    for (i in 0...count) sum += values[i] * values[i];
    return Math.sqrt(sum);
  }
}
