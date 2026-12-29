include_guard(GLOBAL)

# Provide Eigen3::Eigen from a system install when available, falling back to
# Materia's vendored header-only copy so Windows and offline builds work without
# a separate system Eigen installation.
function(materia_find_eigen)
    if(TARGET Eigen3::Eigen)
        return()
    endif()
    find_package(Eigen3 3.3 QUIET NO_MODULE)
    if(TARGET Eigen3::Eigen)
        return()
    endif()
    get_filename_component(_me_root "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/.." ABSOLUTE)
    set(_me_vendored "${_me_root}/robotics/motion/native/vendor/eigen")
    if(EXISTS "${_me_vendored}/Eigen/Core")
        add_library(Eigen3::Eigen INTERFACE IMPORTED GLOBAL)
        # SYSTEM, so the third-party headers raise no warnings in Materia's targets.
        set_target_properties(Eigen3::Eigen PROPERTIES
            INTERFACE_INCLUDE_DIRECTORIES "${_me_vendored}"
            INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_me_vendored}")
    else()
        find_package(Eigen3 3.3 REQUIRED NO_MODULE)
    endif()
endfunction()
