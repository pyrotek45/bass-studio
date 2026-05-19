# Sets PROJECT_LINUX_ARCH (x86_64 or aarch64) from CMAKE_SYSTEM_PROCESSOR or LINUX_ARCH env.
if(DEFINED ENV{LINUX_ARCH} AND NOT "$ENV{LINUX_ARCH}" STREQUAL "")
  set(_bass_linux_arch_raw "$ENV{LINUX_ARCH}")
else()
  set(_bass_linux_arch_raw "${CMAKE_SYSTEM_PROCESSOR}")
endif()

if(_bass_linux_arch_raw MATCHES "^(aarch64|ARM64|arm64)$")
  set(PROJECT_LINUX_ARCH "aarch64")
elseif(_bass_linux_arch_raw MATCHES "^(x86_64|AMD64|amd64)$")
  set(PROJECT_LINUX_ARCH "x86_64")
else()
  set(PROJECT_LINUX_ARCH "${_bass_linux_arch_raw}")
endif()
unset(_bass_linux_arch_raw)

message(STATUS "Linux packaging arch: ${PROJECT_LINUX_ARCH}")
