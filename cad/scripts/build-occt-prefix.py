#!/usr/bin/env python3
"""Build and install the pinned OCCT once into the shared cache that cad/CMakeLists.txt searches.

So no checkout has to compile it (about an hour). Does nothing when the prefix already exists.

  python3 cad/scripts/build-occt-prefix.py [--jobs N] [--print-prefix]

cad/cmake/OcctPrefix.cmake names the prefix. Set MATERIA_CACHE_DIR to use another cache directory.
On Windows, run it from a Visual Studio developer prompt so that Ninja finds MSVC.
"""

import argparse
import hashlib
import os
import subprocess
import sys
from pathlib import Path

# The same toolkit selection as cad/CMakeLists.txt uses when it compiles OCCT itself.
TOOLKITS = "TKBO;TKDE;TKDESTEP;TKFillet;TKOffset;TKMesh;TKPrim;TKTopAlgo;TKXSBase"
DISABLED = (
    "BUILD_MODULE_ApplicationFramework",
    "BUILD_MODULE_DataExchange",
    "BUILD_MODULE_Draw",
    "BUILD_MODULE_Visualization",
    "BUILD_MODULE_FoundationClasses",
    "BUILD_MODULE_ModelingData",
    "BUILD_MODULE_ModelingAlgorithms",
    "BUILD_DOC_Overview",
    "BUILD_DOC_RefMan",
    "BUILD_RESOURCES",
    "INSTALL_TEST_CASES",
    "USE_FREETYPE",
    "USE_OPENGL",
    "USE_XLIB",
)


def default_jobs():
    # Like nproc, count the CPUs this process may use where the platform can say.
    if hasattr(os, "sched_getaffinity"):
        return len(os.sched_getaffinity(0))
    return os.cpu_count() or 1


def installed_libraries(prefix):
    """The directory of the installed TK* shared libraries and their sorted names, symlinks excluded."""
    if sys.platform == "win32":
        directories = [prefix / "win64" / "vc14" / "bin", prefix / "bin"]
        patterns = ["TK*.dll"]
    else:
        directories = [prefix / "lib"]
        patterns = ["libTK*.dylib"] if sys.platform == "darwin" else ["libTK*.so*"]
    for directory in directories:
        names = sorted(
            {path.name for pattern in patterns for path in directory.glob(pattern) if not path.is_symlink()}
        )
        if names:
            return directory, names
    searched = ", ".join(str(directory) for directory in directories)
    sys.exit(f"no OCCT libraries found in {searched}")


def stamp_prefix(prefix):
    """Write the install's identity: the content of its libraries, which is what a cached CadKit result depends on.

    NativeIdentity reads it. The digest is that of `sha256sum` output over the sorted `./name` paths.
    """
    directory, names = installed_libraries(prefix)
    listing = hashlib.sha256()
    for name in names:
        content = hashlib.sha256()
        with open(directory / name, "rb") as library:
            for block in iter(lambda: library.read(1 << 20), b""):
                content.update(block)
        listing.update(f"{content.hexdigest()}  ./{name}\n".encode())
    identity = listing.hexdigest()
    (prefix / "occt.identity").write_bytes(f"{identity}\n".encode())
    print(f"OCCT identity {identity}")


def run(*command):
    sys.stdout.flush()
    result = subprocess.run([str(argument) for argument in command])
    if result.returncode != 0:
        sys.exit(result.returncode)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0], allow_abbrev=False)
    parser.add_argument("--jobs", type=int, default=default_jobs(), metavar="N", help="parallel build jobs")
    parser.add_argument("--print-prefix", action="store_true", help="print the install prefix and exit")
    arguments = parser.parse_args()
    if arguments.jobs < 1:
        parser.error("--jobs needs a positive count")

    cad = Path(__file__).resolve().parent.parent
    query = subprocess.run(
        ["cmake", "-P", str(cad / "cmake" / "OcctPrefix.cmake")], stdout=subprocess.PIPE, encoding="utf-8"
    )
    if query.returncode != 0:
        sys.exit(query.returncode)
    text = query.stdout.strip()
    if arguments.print_prefix:
        print(text)
        return

    prefix = Path(text)
    # OCCT installs its CMake package under lib/cmake on Linux and macOS, and under cmake on Windows.
    if (prefix / "lib" / "cmake" / "opencascade").is_dir() or (prefix / "cmake").is_dir():
        if not (prefix / "occt.identity").is_file():
            stamp_prefix(prefix)
        print(f"OCCT is already installed at {prefix}")
        return

    build = prefix.parent / f"build-{prefix.name}"
    prefix.parent.mkdir(parents=True, exist_ok=True)
    print(f"Building OCCT into {prefix} (build tree: {build})")

    configure = [
        "cmake", "-S", cad / "third_party" / "occt", "-B", build, "-G", "Ninja",
        "-DCMAKE_BUILD_TYPE=Release",
        f"-DCMAKE_INSTALL_PREFIX={prefix.as_posix()}",
        "-DBUILD_LIBRARY_TYPE=Shared",
        f"-DBUILD_ADDITIONAL_TOOLKITS={TOOLKITS}",
        *(f"-D{option}=OFF" for option in DISABLED),
    ]
    if sys.platform.startswith("linux"):
        configure.append("-DCMAKE_INSTALL_RPATH=$ORIGIN")
    run(*configure)
    run("cmake", "--build", build, "--parallel", arguments.jobs)
    run("cmake", "--install", build)
    stamp_prefix(prefix)
    print(f"Installed OCCT at {prefix}")


if __name__ == "__main__":
    main()
