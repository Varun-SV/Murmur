cmake_minimum_required(VERSION 3.22.1)
project(murmur_whisper C CXX)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)

# ── whisper.cpp submodule ──────────────────────────────────────────────────
# Disable everything we don't need to keep the build fast.
set(WHISPER_BUILD_TESTS    OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER   OFF CACHE BOOL "" FORCE)
set(BUILD_SHARED_LIBS      OFF CACHE BOOL "" FORCE) # Build whisper as static

# The unoptimized CPU kernels are too slow for interactive speech testing.
# Keep debug symbols for the app and optimize the inference libraries.
if(ANDROID)
    add_compile_options(-O3)
endif()
add_subdirectory(whisper_cpp)

# ── Our bridge shared library ──────────────────────────────────────────────
# Named "murmur_bridge" → produces libmurmur_bridge.so (Android) or
# libmurmur_bridge.dylib (iOS/macOS).
add_library(murmur_bridge SHARED
    ${CMAKE_CURRENT_SOURCE_DIR}/whisper_bridge.cpp
)

target_include_directories(murmur_bridge PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}          # whisper_bridge.h
    ${CMAKE_CURRENT_SOURCE_DIR}/whisper_cpp
    ${CMAKE_CURRENT_SOURCE_DIR}/whisper_cpp/include
)

target_compile_options(murmur_bridge PRIVATE
    -O3
    -fvisibility=hidden
)

# CMake can shorten clang++.exe to CLANG_~1.EXE if the Windows SDK path
# contains spaces. In that case clang otherwise links as a C driver.
if(ANDROID AND CMAKE_HOST_WIN32)
    target_link_options(murmur_bridge PRIVATE --driver-mode=g++)
endif()

target_link_libraries(murmur_bridge PRIVATE
    whisper   # whisper.cpp static lib from add_subdirectory above
    $<$<BOOL:${ANDROID}>:android>
    $<$<BOOL:${ANDROID}>:log>
)

# ── Developer build instructions ──────────────────────────────────────────
#
# Android arm64-v8a (requires Android NDK):
#
#   cmake -B build/android-arm64 \
#     -DCMAKE_TOOLCHAIN_FILE=$ANDROID_NDK/build/cmake/android.toolchain.cmake \
#     -DANDROID_ABI=arm64-v8a \
#     -DANDROID_PLATFORM=android-21 \
#     -DCMAKE_BUILD_TYPE=Release \
#     native/
#   cmake --build build/android-arm64 --target murmur_bridge -j$(nproc)
#   cp build/android-arm64/libmurmur_bridge.so android/app/src/main/jniLibs/arm64-v8a/
#
# iOS arm64 (requires Xcode on macOS):
#
#   cmake -G Xcode -B build/ios \
#     -DCMAKE_SYSTEM_NAME=iOS \
#     -DCMAKE_OSX_ARCHITECTURES=arm64 \
#     -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
#     native/
#   cmake --build build/ios --target murmur_bridge --config Release
#   cp build/ios/Release-iphoneos/libmurmur_bridge.dylib ios/Frameworks/
