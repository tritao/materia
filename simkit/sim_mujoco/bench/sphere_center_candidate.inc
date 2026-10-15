  // Experimental specialization for exact plugin SDFs only. One closest
  // surface contact cannot represent every concave contact manifold. This is
  // an isolated research candidate, not an adopted production collision path.
  if (m->geom_type[g1] == mjGEOM_SPHERE && m->geom_type[g2] == mjGEOM_SDF &&
      m->geom_plugin[g2] >= 0) {
    const int instance = m->geom_plugin[g2];
    const mjpPlugin* plugin = mjc_getSDF(m, g2);
    mjtNum local[3], offset[3], gradient[3], normal[3];
    mju_sub3(offset, d->geom_xpos+3*g1, d->geom_xpos+3*g2);
    mju_mulMatTVec3(local, d->geom_xmat+9*g2, offset);
    const mjtNum distance = geomDistance(m, d, plugin, instance, local, mjGEOM_SDF);
    const mjtNum radius = m->geom_size[3*g1];
    const mjtNum gap = distance-radius;
    if (gap > margin) return 0;
    geomGradient(gradient, m, d, plugin, instance, local, mjGEOM_SDF);
    if (isfinite(gap) && isfinite(gradient[0]) && isfinite(gradient[1]) &&
        isfinite(gradient[2]) && mju_normalize3(gradient) > mjMINVAL) {
      mju_mulMatVec3(normal, d->geom_xmat+9*g2, gradient);
      con->dist = gap;
      mju_scl3(con->normal, normal, -1);
      mju_addScl3(con->pos, d->geom_xpos+3*g1, normal, -(radius+0.5*gap));
      mju_zero3(con->tangent);
      return 1;
    }
    // Retain the generic routine for an undefined gradient.
  }
