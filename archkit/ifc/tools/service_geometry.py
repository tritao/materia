"""Geometry shared by service screening and route alternatives, in mm."""
import numpy as np


def hits(a, b, radius, lo, hi):
    # Clip each axis independently against the expanded solid bounds.
    d = b-a
    parallel = d == 0
    outside = np.any(parallel & ((a < lo-radius) | (a > hi+radius)), axis=1)
    t = (np.array([lo-radius, hi+radius])-a) / np.where(parallel, 1, d)
    start = np.maximum(0, np.where(parallel, -np.inf, t.min(axis=0)).max(axis=1))
    end = np.minimum(1, np.where(parallel, np.inf, t.max(axis=0)).min(axis=1))
    for i in np.flatnonzero(~outside & (start <= end)):
        yield i, start[i], end[i]


def separation(a, b, c, d):
    def distance(p, q, v):
        return np.linalg.norm(p-q-v*np.clip((p-q)@v/(v@v), 0, 1))
    u, v = b-a, d-c
    s, t = np.linalg.lstsq(np.column_stack((u, -v)), c-a, rcond=None)[0]
    if 0 <= s <= 1 and 0 <= t <= 1:
        return np.linalg.norm(a+s*u-c-t*v)
    return min(distance(a,c,v), distance(b,c,v), distance(c,a,u), distance(d,a,u))
