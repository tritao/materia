package materia.machine.design;

import materia.cad.modeling.Part;
import materia.machine.component.PartRecordings;
import materia.machine.design.DesignRequirement.DesignEnvelope;

class DesignGeometry {
  public static function envelope(e:DesignEnvelope):Part {
    validateFrame(e.frame);
    switch (e.volume) {
      case BoxVolume(w, d, h):
        finite([w, d, h]);
        if (w <= 0 || d <= 0 || h <= 0) throw "Invalid design box";
      case CylinderVolume(r, a, b):
        finite([r, a, b]);
      case RingVolume(r, bore, a, b):
        finite([r, bore, a, b]);
        if (bore <= 0 || bore >= r) throw "Invalid material ring";
      case SocketVolume(r, a, b, mouth, end):
        finite([r, a, b, mouth, end]);
        if (mouth <= 0 || mouth >= r || end <= a || end >= b) throw "Invalid coupler mouth";
    }
    return PartRecordings.evaluate(doc -> {
      final local:materia.cad.parametric.Feature = switch (e.volume) {
        case BoxVolume(w, d, h):
          doc.block(w, d, h);
        case CylinderVolume(r, a, b):
          doc.cylinderZ(r, a, b);
        case RingVolume(r, bore, a, b):
          doc.cutAll(doc.cylinderZ(r, a, b), [doc.cylinderZ(bore, a - 1, b + 1)]);
        case SocketVolume(r, a, b, mouth, end):
          doc.cutAll(doc.cylinderZ(r, a, b), [doc.cylinderZ(mouth, a - 1, end)]);
      };
      return doc.placeFrame(local, e.frame);
    });
  }
  static function finite(values:Array<Float>):Void {
    for (v in values) {
      if (!Math.isFinite(v)) throw "Non-finite design envelope";
    }
  }
  public static function validateFrame(f:materia.assembly.AssemblyRecord.AssemblyFrame):Void {
    finite([f.x, f.y, f.z, f.qx, f.qy, f.qz, f.qw]);
    if (Math.abs(f.qx * f.qx + f.qy * f.qy + f.qz * f.qz + f.qw * f.qw - 1) > 1e-6) throw "Non-unit design frame";
  }
}
