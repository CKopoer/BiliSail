cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "wayland_hdr.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

enable_language(C)
pkg_check_modules(LINUX_MEDIA REQUIRED IMPORTED_TARGET wayland-client)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::LINUX_MEDIA)
target_link_options(${BINARY_NAME} PRIVATE "-Wl,--export-dynamic-symbol=bilisail_acquire_wayland_target_v2")
set(media "${CMAKE_CURRENT_SOURCE_DIR}/../native/mpv")
set(output "${CMAKE_CURRENT_BINARY_DIR}/linux-media")
set(generated "")
foreach(protocol color-management-v1 color-representation-v1 linux-dmabuf-v1 viewporter presentation-time)
  list(APPEND generated "${output}/${protocol}.c" "${output}/${protocol}.h")
endforeach()
add_custom_command(OUTPUT "${output}/libmpv.so.2" ${generated}
  COMMAND bash "${media}/build.sh" "${output}"
  DEPENDS "${media}/build.sh" "${media}/ffmpeg-options" "${media}/ffmpeg-hls-9.1.patch" "${media}/linux-output.patch"
          "${media}/context_bilisail_wayland.c" "${media}/wayland_target.h" "${media}/joc_dependent.h" VERBATIM)
add_custom_target(bilisail_linux_media DEPENDS "${output}/libmpv.so.2" ${generated})
add_dependencies(${BINARY_NAME} bilisail_linux_media)
target_sources(${BINARY_NAME} PRIVATE ${generated})
target_include_directories(${BINARY_NAME} PRIVATE "${output}" "${media}")
set(BILISAIL_LINUX_MEDIA_DIR "${output}" PARENT_SCOPE)
