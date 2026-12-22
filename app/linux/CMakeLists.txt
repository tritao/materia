# The editor's Linux runner (haxeon/docs/design/PROJECT_BUILDS.md). What the app is (its module, its native packages, its name
# and identifier) comes from the fragment `haxeon build` generates; this file holds the platform glue only.
#
#   haxeon build --project app/haxeon.toml [--build-mode release]
#                                     generates the fragment, then builds this project into app/build/linux/app/
#   cmake -S app/linux -B app/build/linux && cmake --build app/build/linux
#                                     builds it without haxeon, once a build has generated the fragment
cmake_minimum_required(VERSION 3.24)
project(materia-editor C CXX)

set(HAXEON_GENERATED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../build/generated/linux" CACHE PATH
  "The fragment haxeon build generates for this runner")
include("${HAXEON_GENERATED_DIR}/haxeon.cmake")

find_package(Haxeon 0.3 REQUIRED CONFIG)

# The HashLink profiler reads a thread's stack by following its frame-pointer chain. A thread stopped in native code can
# only be attributed to the Haxe function that called it if the native code keeps frame pointers, so every native package
# of the graph keeps them (the cost is a register and a few instructions per call).
if(NOT MSVC)
  add_compile_options(-fno-omit-frame-pointer)
endif()

# The executable is named after the package (`app`), where haxeon run looks for it.
haxeon_add_app(app)
