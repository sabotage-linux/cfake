cmake_minimum_required(VERSION 3.20)
project(ifeqnn C)
# Oracle if() EQUAL is numeric only. A non-numeric operand makes
# the comparison FALSE, even for two equal strings such as
# "." EQUAL ".". Scripts guard joins with if(NOT ${d} EQUAL "."):
# with d expanded first, a missing/empty LHS evaluates the whole
# binary test false, so NOT takes the prepend branch for real
# subdirs and the skip branch for "." and "" alike via the
# missing-operand rule. Bare-name form dereferences the variable.
set(d "api")
if(NOT ${d} EQUAL ".")
  message(STATUS "GUARD_OK api prepends")
else()
  message(FATAL_ERROR "api guard wrongly skipped")
endif()
set(e ".")
if(NOT ${e} EQUAL ".")
  message(STATUS "GUARD_OK dot prepends-dot-slash")
else()
  message(FATAL_ERROR "dot guard oracle behavior changed")
endif()
set(n1 "5")
set(n2 "5")
if(n1 EQUAL n2)
  message(STATUS "GUARD_OK num")
else()
  message(FATAL_ERROR "5 EQUAL 5 wrongly false")
endif()
if(5 EQUAL ".")
  message(FATAL_ERROR "5 EQUAL dot wrongly true")
endif()
file(WRITE "${CMAKE_CURRENT_SOURCE_DIR}/main.c" "int main(void){return 0;}\n")
add_executable(ifeqnn main.c)
