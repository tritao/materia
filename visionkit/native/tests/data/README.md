`small-outfeed-markers.pgm` and `tending-hand-eye-corners.txt` contain generated tending-cell observations used by the fiducial and hand-eye regressions.

`tending-calibration-patches.bin` preserves RGB pixels around the four tray markers in five generated calibration views. The rest of each 640 × 480 image is unnecessary for detecting those markers. Optical camera poses are supplied as flange poses, so the correct recovered mount is identity; the solver still estimates the stationary target pose.

The patch stream starts with the ASCII view count. Each view has an ASCII line containing its seven pose values (metres, quaternion x/y/z/w), then an ASCII patch count. Each patch has an ASCII `x y width height` line, followed by `width * height * 3` RGB bytes and one newline. Pixel positions, original sampling and colour values are retained. Tray dimensions and marker corner ordering are specified in the regression.

This fixture exercises detection and calibration together: the previous twofold VGA working image exceeds 0.0007 rad angular error, while fourfold sampling passes. The test also bounds mount translation to 0.25 mm. Full tending acceptance separately checks the resulting blank measurements.
