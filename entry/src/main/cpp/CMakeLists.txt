cmake_minimum_required(VERSION 3.5)
project(audnext_audio LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
add_library(audnext SHARED Effects.cpp Pcm.cpp Decoder.cpp Bridge.cpp)
target_compile_options(audnext PRIVATE -fexceptions -Wall -Wextra -Werror -Wno-unused-command-line-argument -fvisibility=hidden)
target_link_libraries(audnext PUBLIC libace_napi.z.so libohaudio.so libnative_media_core.so
    libnative_media_codecbase.so libnative_media_avsource.so libnative_media_avdemuxer.so libnative_media_acodec.so)
