# SPDX-License-Identifier: AGPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 Chendoom
# Builds chiaki-ng's core and Vision Captain's C bridge over it as static
# libraries. RemotePlay/build.zsh drives this for each platform.
cmake_minimum_required(VERSION 3.28)
project(VCRemotePlay LANGUAGES C CXX)

set(LIBCHIAKING_CURL ON CACHE BOOL "libchiaking curl provider" FORCE)
set(LIBCHIAKING_CRYPTO_OPENSSL ON CACHE BOOL "libchiaking OpenSSL provider" FORCE)
set(LIBCHIAKING_BUILD_TESTS OFF CACHE BOOL "libchiaking tests" FORCE)
# Vision Captain plays a console at home: no session sharing, cloud or UPnP.
set(LIBCHIAKING_KAKUSAN OFF CACHE BOOL "Kakusan session sharing" FORCE)
set(LIBCHIAKING_CLOUD OFF CACHE BOOL "Cloud streaming" FORCE)
set(LIBCHIAKING_MINIUPNPC OFF CACHE BOOL "UPnP gateway mapping" FORCE)
# build.zsh points this at its patched copy of the core. The submodule itself
# is never changed.
set(VC_CORE_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/chiaki-ng-core" CACHE PATH "chiaki-ng's core, as built")
add_subdirectory("${VC_CORE_SOURCE_DIR}" libchiaking)

add_library(VCRemotePlayBridge STATIC
    bridge/opened.cpp
    bridge/players.cpp
    bridge/search.cpp
    bridge/session.cpp
    bridge/sign_in.cpp
    bridge/stores.cpp)
target_include_directories(VCRemotePlayBridge PUBLIC bridge/include PRIVATE bridge)
target_compile_features(VCRemotePlayBridge PUBLIC cxx_std_23)
set_target_properties(VCRemotePlayBridge PROPERTIES CXX_EXTENSIONS OFF POSITION_INDEPENDENT_CODE ON)
target_compile_options(VCRemotePlayBridge PRIVATE -Wall -Wextra -Werror=switch)
# How many patches build.zsh applies to the core, so the version the app
# reports says the core is modified.
file(GLOB VCRP_PATCHES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/patches/*.patch")
list(LENGTH VCRP_PATCHES VCRP_PATCH_COUNT)
target_compile_definitions(VCRemotePlayBridge PRIVATE VCRP_PATCH_COUNT=${VCRP_PATCH_COUNT})
target_link_libraries(VCRemotePlayBridge PUBLIC
    libchiaking::chiaki_ng libchiaking::default_platform libchiaking::libchiaking libchiaking::media_opus)
