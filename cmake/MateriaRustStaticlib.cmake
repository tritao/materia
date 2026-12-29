include_guard(GLOBAL)

# A Rust staticlib archive carries no record of the system libraries its
# standard library needs, so the C/C++ link has to name them. Call this on the
# IMPORTED target that wraps the archive; every consumer then inherits them,
# whether it links the archive into a shared library or re-exports it through a
# static one.
#
# Windows: std's futexes (WaitOnAddress, WakeByAddress*) are in
# synchronization.lib; the rest serve its threads, sockets, environment,
# random numbers and NT I/O.
function(materia_link_rust_staticlib_deps target)
    if(WIN32)
        target_link_libraries(${target} INTERFACE
            synchronization ws2_32 userenv ntdll bcrypt advapi32 kernel32)
    elseif(UNIX AND NOT APPLE)
        target_link_libraries(${target} INTERFACE ${CMAKE_DL_LIBS} pthread m)
    endif()
endfunction()
