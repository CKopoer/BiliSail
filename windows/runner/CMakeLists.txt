cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "hdr_display.cpp"
  "hdr_video.cpp"
  "video_processor.cpp"
  "audio_passthrough.cpp"
  "app_icon.cpp"
  "app_update.cpp"
  "shell_app_icon.cpp"
  "system_fonts.cpp"
  "image_export.cpp"
  "image_picker.cpp"
  "image_picker_channel.cpp"
  "text_input.cpp"
  "desktop_window.cpp"
  "system_media_controls.cpp"
  "window_ime_context.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# The C++17 SMTC implementation uses the Windows SDK's coroutine TS headers.
# Acknowledge their deprecation on VS 2026 without changing the coroutine ABI.
if(MSVC)
  target_compile_definitions(${BINARY_NAME} PRIVATE
    _SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)
endif()

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "dxgi.lib" "dcomp.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "advapi32.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "msi.lib" "wintrust.lib" "crypt32.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "gdi32.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "dwrite.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "windowscodecs.lib" "shlwapi.lib" "shell32.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "imm32.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "propsys.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "windowsapp.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "comctl32.lib" "ole32.lib" "oleaut32.lib" "uuid.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
target_include_directories(${BINARY_NAME} PRIVATE
  "${CMAKE_BINARY_DIR}/bilisail-media-kit/windows/common/mpv/include")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
