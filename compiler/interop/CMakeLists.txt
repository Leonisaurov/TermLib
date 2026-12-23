# LuaNC Native SDK as a CMake static library.
#
# Used by the LÖVE Native build (compiler/interop/love/) and by any host that
# embeds the SDK.  The runtime sources are the compiler's own C runtime; the
# SDK adapter provides the Lua C API on top of it.
cmake_minimum_required(VERSION 3.16)
project(luanc_sdk C)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

set(LUANC_RUNTIME_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../src/luanc/backend/c/runtime")
# An installed SDK prefix carries the runtime at <prefix>/runtime; a source
# tree keeps it next to the SDK (compiler/src/luanc/backend/c/runtime).
if(NOT EXISTS "${LUANC_RUNTIME_DIR}/luanc_rt.c")
  set(LUANC_RUNTIME_DIR "${CMAKE_CURRENT_SOURCE_DIR}/runtime")
endif()

add_library(luanc STATIC
  "${LUANC_RUNTIME_DIR}/luanc_rt.c"
  "${LUANC_RUNTIME_DIR}/luanc_lib.c"
  "${LUANC_RUNTIME_DIR}/luanc_co.c"
  "${LUANC_RUNTIME_DIR}/luanc_pattern.c"
  src/lnc_api.c
  src/lnc_aux.c
)

target_include_directories(luanc
  PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/include"
  PRIVATE "${LUANC_RUNTIME_DIR}"
)

# Native modules and AOT registries see the interop extension of the runtime.
target_compile_definitions(luanc PUBLIC LNC_INTEROP=1)

# libm is part of the C runtime on Windows (MSVC and MinGW): linking it by
# name fails there, and the dynamic loader is only a library on ELF.
target_link_libraries(luanc PUBLIC ${CMAKE_DL_LIBS})
if(NOT WIN32)
  target_link_libraries(luanc PUBLIC m)
endif()
