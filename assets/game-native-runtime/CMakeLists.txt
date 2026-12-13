cmake_minimum_required(VERSION 3.24)
project(NetVistaGame LANGUAGES C CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
include(FetchContent)
# raylib 5.5: immutable upstream commit and verified archive checksum.
FetchContent_Declare(raylib
  URL https://github.com/raysan5/raylib/archive/c1ab645ca298a2801097931d1079b10ff7eb9df8.tar.gz
  URL_HASH SHA256=be3443c3fb97f7cbd18ae3f0ea2a73e6c1486128df33b639dce7e44070fc285d
  DOWNLOAD_EXTRACT_TIMESTAMP TRUE)
FetchContent_MakeAvailable(raylib)
file(GLOB SCRIPT_SOURCES CONFIGURE_DEPENDS "scripts/wrapper_*.cpp")
add_executable(netvista_game main.cpp project_data.cpp ${SCRIPT_SOURCES})
target_include_directories(netvista_game PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(netvista_game PRIVATE raylib)
add_custom_command(TARGET netvista_game POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E copy_directory "${CMAKE_CURRENT_SOURCE_DIR}/assets" "$<TARGET_FILE_DIR:netvista_game>/assets")
# Pure engine/graph tests can be built without opening a graphics window.
add_executable(netvista_state state_check.cpp project_data.cpp ${SCRIPT_SOURCES})
target_include_directories(netvista_state PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
