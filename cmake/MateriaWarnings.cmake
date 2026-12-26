include_guard(GLOBAL)

# Opt-in strict mode (enabled in CI). Keeps local developer builds resilient to
# newer compiler warnings while still promoting narrow UB/bug warnings to errors.
option(MATERIA_WARNINGS_AS_ERRORS "Treat Materia C++ warnings as errors" OFF)

# Apply Materia's standard warning policy privately to a single C/C++ target.
# Never uses add_compile_options(), so vendored/third-party targets stay untouched.
#
# Usage:
#   materia_target_warnings(<target> [FRAME_LIMIT <bytes>])
#
# FRAME_LIMIT defaults to 32768 (pass 0 to omit -Wframe-larger-than, or 65536
# for targets whose stack frames expand under AddressSanitizer).
function(materia_target_warnings target)
    cmake_parse_arguments(_mw "" "FRAME_LIMIT" "" ${ARGN})
    if(DEFINED _mw_UNPARSED_ARGUMENTS)
        message(FATAL_ERROR
            "materia_target_warnings(${target}): unexpected arguments: ${_mw_UNPARSED_ARGUMENTS}")
    endif()
    if(NOT DEFINED _mw_FRAME_LIMIT)
        set(_mw_FRAME_LIMIT 32768)
    endif()

    if(MSVC)
        target_compile_options(${target} PRIVATE /W4)
        if(MATERIA_WARNINGS_AS_ERRORS)
            target_compile_options(${target} PRIVATE /WX)
        endif()
    elseif(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang" OR CMAKE_C_COMPILER_ID MATCHES "GNU|Clang")
        target_compile_options(${target} PRIVATE
            -Wall
            -Wextra
            -Werror=return-type
            -Werror=misleading-indentation
            -Werror=uninitialized
            $<$<OR:$<COMPILE_LANG_AND_ID:C,GNU>,$<COMPILE_LANG_AND_ID:CXX,GNU>>:-Werror=aggressive-loop-optimizations>
        )
        if(_mw_FRAME_LIMIT GREATER 0)
            target_compile_options(${target} PRIVATE -Wframe-larger-than=${_mw_FRAME_LIMIT})
        endif()
        if(MATERIA_WARNINGS_AS_ERRORS)
            target_compile_options(${target} PRIVATE -Werror)
        endif()
    endif()
endfunction()

# Mark a vendored (non-imported) target's interface include directories as SYSTEM
# so downstream Materia targets see its headers via -isystem and -Werror never
# trips on third-party headers. Works on CMake 3.20+ without editing vendor trees.
function(materia_mark_vendor_target_system target)
    if(NOT TARGET ${target})
        return()
    endif()
    get_target_property(_mw_aliased ${target} ALIASED_TARGET)
    if(_mw_aliased)
        set(target "${_mw_aliased}")
    endif()
    get_target_property(_mw_inc ${target} INTERFACE_INCLUDE_DIRECTORIES)
    if(_mw_inc)
        set_property(TARGET ${target} APPEND PROPERTY INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_mw_inc}")
    endif()
endfunction()
