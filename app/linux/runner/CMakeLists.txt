cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# `flutter run` reads BINARY_NAME from the CMakeLists.txt above.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "window_frame.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

apply_standard_settings(${BINARY_NAME})

add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
