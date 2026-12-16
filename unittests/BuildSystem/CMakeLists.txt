add_llbuild_unittest(BuildSystemTests
  BuildDescriptionBuilderTest.cpp
  BuildFileJSONTest.cpp
  BuildDescriptionLoadPerfTest.cpp
  BuildSystemFrontendTest.cpp
  BuildSystemTaskTests.cpp
  BuildValueTest.cpp
  ShellCommandTest.cpp
  MockBuildSystemDelegate.cpp
  ../UnitTestSupport/TempDir.cpp
  )

target_include_directories(BuildSystemTests PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/../UnitTestSupport/include)

target_link_libraries(BuildSystemTests PRIVATE
  llbuildBuildSystem
  llvmSupport
  llbuildCore
  llbuildBasic
  llvmSupport
  SQLite3::SQLite3)

if(NOT ${CMAKE_SYSTEM_NAME} STREQUAL "Windows")
  target_link_libraries(BuildSystemTests PRIVATE
    curses)
endif()
