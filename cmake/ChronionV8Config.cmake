# ChronionV8Config.cmake - consume the standalone V8 layer without GN.
#
#   find_package(ChronionV8 REQUIRED)
#   target_link_libraries(app PRIVATE chronion::v8 chronion::v8_libplatform)
#
# Set CHRONION_V8_ROOT to the directory that contains lib/, include/ and
# snapshot_blob.bin (the unpacked CI artifact), or CHRONION_V8_LIBDIR /
# CHRONION_V8_INCLUDEDIR to override the individual paths.

include(FindPackageHandleStandardArgs)

if(NOT DEFINED CHRONION_V8_ROOT)
  get_filename_component(_chronion_prefix "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)
  if(EXISTS "${_chronion_prefix}/lib/libv8_objects.a")
    set(CHRONION_V8_ROOT "${_chronion_prefix}")
  endif()
endif()

set(CHRONION_V8_LIBDIR "${CHRONION_V8_ROOT}/lib" CACHE PATH "Chronion V8 library directory")
set(CHRONION_V8_INCLUDEDIR "${CHRONION_V8_ROOT}/include" CACHE PATH "Chronion V8 include directory")

find_package_handle_standard_args(ChronionV8
  REQUIRED_VARS CHRONION_V8_ROOT CHRONION_V8_LIBDIR CHRONION_V8_INCLUDEDIR)

if(NOT ChronionV8_FOUND)
  return()
endif()

set(ChronionV8_SNAPSHOT_BLOB "${CHRONION_V8_ROOT}/snapshot_blob.bin")
set(ChronionV8_INCLUDE_DIRS "${CHRONION_V8_INCLUDEDIR}")
set(ChronionV8_LIBRARIES chronion::v8 chronion::v8_libplatform)

foreach(_chronion_lib v8_libbase v8_libplatform v8_objects)
  if(NOT TARGET chronion::${_chronion_lib})
    add_library(chronion::${_chronion_lib} STATIC IMPORTED)
    if(_chronion_lib STREQUAL "v8_objects")
      set_target_properties(chronion::${_chronion_lib} PROPERTIES
        IMPORTED_LOCATION "${CHRONION_V8_LIBDIR}/libv8_objects.a")
    else()
      set_target_properties(chronion::${_chronion_lib} PROPERTIES
        IMPORTED_LOCATION "${CHRONION_V8_LIBDIR}/lib${_chronion_lib}.a")
    endif()
    set_target_properties(chronion::${_chronion_lib} PROPERTIES
      INTERFACE_INCLUDE_DIRECTORIES "${CHRONION_V8_INCLUDEDIR}"
      INTERFACE_LINK_LIBRARIES "dl;pthread;m")
  endif()
endforeach()

# Convenience alias: the audited layer calls the object archive v8_objects.
if(NOT TARGET chronion::v8)
  add_library(chronion::v8 INTERFACE IMPORTED)
  set_target_properties(chronion::v8 PROPERTIES
    INTERFACE_LINK_LIBRARIES "chronion::v8_objects;chronion::v8_libbase;chronion::v8_libplatform")
endif()

mark_as_advanced(CHRONION_V8_ROOT CHRONION_V8_LIBDIR CHRONION_V8_INCLUDEDIR)
