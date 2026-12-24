cmake_minimum_required(VERSION 3.16)
project(rdbg_dongle_host_test C)
enable_testing()

set(CMAKE_C_STANDARD 11)
add_compile_options(-Wall -Wextra -Werror -g -fsanitize=address,undefined -fno-sanitize-recover=all)
add_link_options(-fsanitize=address,undefined)

set(components ${CMAKE_CURRENT_SOURCE_DIR}/../components)
file(GLOB core_sources ${components}/core/*.c)
file(GLOB bootstrap_sources ${components}/bootstrap/*.c)
add_library(core STATIC ${core_sources} ${bootstrap_sources})
target_include_directories(core PUBLIC ${components}/core/include ${components}/bootstrap/include)

foreach(name link uplink control pointing frame screen bootstrap layout medium button board setup)
    add_executable(test_${name} test_${name}.c)
    target_link_libraries(test_${name} core)
    add_test(NAME ${name} COMMAND test_${name})
endforeach()

get_filename_component(card ${CMAKE_CURRENT_SOURCE_DIR}/../../sdcard/card ABSOLUTE)
get_filename_component(catalog ${CMAKE_CURRENT_SOURCE_DIR}/../../rdbg/crates/rdbg-app-core/catalog.json ABSOLUTE)
target_compile_definitions(test_layout PRIVATE CARD="${card}" CATALOG="${catalog}")
get_filename_component(boards ${CMAKE_CURRENT_SOURCE_DIR}/../../docs/boards ABSOLUTE)
target_compile_definitions(test_board PRIVATE BOARDS="${boards}")
# Decodes the key strokes with the keymaps of a real desktop.
find_library(xkbcommon xkbcommon REQUIRED)
target_link_libraries(test_layout ${xkbcommon})
