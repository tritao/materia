# Third-party native code

## OpenCV 4.14.0

- Source: <https://github.com/opencv/opencv/archive/refs/tags/4.14.0.tar.gz>
- SHA-256: `ee8fb9b30eb60850431b4656447080e3737b56e45719c92b67f245950609f86e`
- License: Apache-2.0 (OpenCV 4.5 and later).
- Enabled modules: `core`, `imgproc`, `calib3d`, `features2d`, `flann`,
  `objdetect`.
- Excluded modules: `dnn`, `highgui`, `videoio`, `imgcodecs`, `gapi`, `ml`,
  `photo`, `stitching`, Python, Java, and contrib modules.

The native build uses static OpenCV archives. It sets `BUILD_LIST` to the six
enabled modules, disables shared libraries, tests, examples, applications and
language bindings, and disables IPP, ADE, ITT, OpenCL, CUDA, TBB, OpenMP,
GUI and video backends, and image codec dependencies. The OpenCV build is an
`ExternalProject` so its CMake settings stay isolated from Materia.

A prebuilt trimmed OpenCV installation can be shared across checkouts and
worktrees by setting `VISIONKIT_OPENCV_DIR` to the install prefix. The OpenCV
build configuration is Release with position-independent code and the flags in
`cmake/OpenCV.cmake`. With `WITH_VTK=OFF` and `WITH_OBSENSOR=OFF`, the
installed `lib/` contains exactly the six static module archives listed above.
VisionKit links system zlib alongside the static OpenCV archives.

## Reproducible build and bundled licenses

A new build installs OpenCV below its own CMake binary directory. A shared
install is used only when `VISIONKIT_OPENCV_DIR` is set. The build sets
`CMAKE_BUILD_TYPE=Release`, `CMAKE_POSITION_INDEPENDENT_CODE=ON`,
`CMAKE_INSTALL_LIBDIR=lib`, `BUILD_SHARED_LIBS=OFF`, and
`BUILD_LIST=core,imgproc,calib3d,features2d,flann,objdetect`.

These options are explicitly `OFF`: `BUILD_TESTS`, `BUILD_PERF_TESTS`,
`BUILD_EXAMPLES`, `BUILD_DOCS`, `BUILD_opencv_apps`, `BUILD_JAVA`,
`BUILD_opencv_python2`, `BUILD_opencv_python3`, `WITH_IPP`, `WITH_ADE`,
`WITH_ITT`, `WITH_OPENCL`, `WITH_CUDA`, `WITH_TBB`, `WITH_OPENMP`,
`WITH_GTK`, `WITH_QT`, `WITH_VTK`, `WITH_V4L`, `WITH_FFMPEG`,
`WITH_GSTREAMER`, `WITH_OBSENSOR`, `WITH_JPEG`, `WITH_PNG`, `WITH_WEBP`,
`WITH_TIFF`, `WITH_OPENEXR`, `WITH_PROTOBUF`, `WITH_FLATBUFFERS`,
`WITH_EIGEN`, `WITH_LAPACK`, `WITH_CAROTENE`, and `WITH_KLEIDICV`.
The excluded-module check runs after installation for fresh builds.

When reusing a shared OpenCV prefix across checkouts, key the prefix by a digest
of the complete configure flags so flag changes never reuse a stale install.

OpenCV also contains Berkeley SoftFloat (BSD 3-Clause; `modules/core/3rdparty/SoftFloat/COPYING.txt`)
and KAZE and AKAZE (BSD-style licenses; `modules/features2d/src/kaze/LICENSE.KAZE`
and `LICENSE.AKAZE`). The CLI uses the vendored stb image decoder from
`haxeon/packages/animation/native/vendor/stb` under its MIT option (`LICENSE`).
