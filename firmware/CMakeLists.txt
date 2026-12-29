cmake_minimum_required(VERSION 3.16)
include($ENV{IDF_PATH}/tools/cmake/project.cmake)

set(PROJECT_VER "0.3.23")

idf_build_set_property(COMPILE_DEFINITIONS "MYNEWT_VAL_BLE_ATT_SVR_QUEUED_WRITE=0" APPEND)

project(rdbg_dongle)
