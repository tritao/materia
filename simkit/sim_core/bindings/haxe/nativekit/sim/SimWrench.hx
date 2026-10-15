package nativekit.sim;

/** Force (N) and torque (N m) expressed in world axes about the stated origin. */
class SimWrench {
    public final forceX:Float;
    public final forceY:Float;
    public final forceZ:Float;
    public final torqueX:Float;
    public final torqueY:Float;
    public final torqueZ:Float;

    public function new(forceX:Float, forceY:Float, forceZ:Float, torqueX:Float, torqueY:Float, torqueZ:Float) {
        for (value in [forceX, forceY, forceZ, torqueX, torqueY, torqueZ])
            if (!Math.isFinite(value)) throw "A simulation wrench must be finite";
        this.forceX = forceX; this.forceY = forceY; this.forceZ = forceZ;
        this.torqueX = torqueX; this.torqueY = torqueY; this.torqueZ = torqueZ;
    }

    public function opposite():SimWrench
        return new SimWrench(-forceX, -forceY, -forceZ, -torqueX, -torqueY, -torqueZ);

    /** Move the reference origin: delta is the old origin minus the new, in metres. */
    public function shifted(dx:Float, dy:Float, dz:Float):SimWrench
        return new SimWrench(forceX, forceY, forceZ, torqueX + dy * forceZ - dz * forceY,
            torqueY + dz * forceX - dx * forceZ, torqueZ + dx * forceY - dy * forceX);

    public function plus(other:SimWrench):SimWrench
        return new SimWrench(forceX + other.forceX, forceY + other.forceY, forceZ + other.forceZ,
            torqueX + other.torqueX, torqueY + other.torqueY, torqueZ + other.torqueZ);
}
