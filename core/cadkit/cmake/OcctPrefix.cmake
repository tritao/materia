# Where the prebuilt install of the pinned OCCT source lives: <checkout>/../materia-cache/occt-<source id>-release, shared
# by every checkout and worktree next to that cache. MATERIA_CACHE_DIR names another cache directory.
#
# The source id is a hash of the vendored source's content, so a changed pin finds nothing, while moving the folder or
# rewriting history keeps the install.
#
# Including this sets CADKIT_OCCT_PREFIX, empty when git cannot tell the content. Run as a script, it prints the prefix:
#   cmake -P core/cadkit/cmake/OcctPrefix.cmake
get_filename_component(_cadkit_dir "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)
set(CADKIT_OCCT_PREFIX "")
find_program(CADKIT_GIT git)
if(CADKIT_GIT)
    execute_process(
        COMMAND "${CADKIT_GIT}" ls-tree HEAD --
            third_party/occt/src
            third_party/occt/CMakeLists.txt
            third_party/occt/adm/cmake
            third_party/occt/adm/MODULES
        WORKING_DIRECTORY "${_cadkit_dir}"
        OUTPUT_VARIABLE _cadkit_occt_tree
        ERROR_QUIET)
    execute_process(
        COMMAND "${CADKIT_GIT}" rev-parse --path-format=absolute --git-common-dir
        WORKING_DIRECTORY "${_cadkit_dir}"
        OUTPUT_VARIABLE _cadkit_git_common
        OUTPUT_STRIP_TRAILING_WHITESPACE
        ERROR_QUIET)
    if(_cadkit_occt_tree)
        string(SHA1 _cadkit_occt_id "${_cadkit_occt_tree}")
        string(SUBSTRING "${_cadkit_occt_id}" 0 12 _cadkit_occt_id)
        if(DEFINED ENV{MATERIA_CACHE_DIR} AND NOT "$ENV{MATERIA_CACHE_DIR}" STREQUAL "")
            get_filename_component(_cadkit_occt_cache "$ENV{MATERIA_CACHE_DIR}" ABSOLUTE)
        else()
            get_filename_component(_cadkit_occt_cache "${_cadkit_git_common}/../../materia-cache" ABSOLUTE)
        endif()
        set(CADKIT_OCCT_PREFIX "${_cadkit_occt_cache}/occt-${_cadkit_occt_id}-release")
    endif()
endif()

if(CMAKE_SCRIPT_MODE_FILE STREQUAL CMAKE_CURRENT_LIST_FILE)
    if(NOT CADKIT_OCCT_PREFIX)
        message(FATAL_ERROR "cannot determine the pinned OCCT source from git")
    endif()
    execute_process(COMMAND "${CMAKE_COMMAND}" -E echo "${CADKIT_OCCT_PREFIX}")
endif()
