# SPDX-License-Identifier: Apache-2.0
#
# AtomVM's erlang_tests table, extracted from third_party/atomvm/tests/test.c, for
# src/test_runner.c. The pack of test beams comes from
# tools/build-erlang-tests.sh (SANDOS_AVM).

set(test_c ${ATOMVM_BASE}/tests/test.c)
file(READ ${test_c} test_c_text)
string(FIND "${test_c_text}" "struct Test tests[] = {" begin)
string(FIND "${test_c_text}" "{ NULL, 0, false, false }" end)
if(begin EQUAL -1 OR end EQUAL -1)
  message(FATAL_ERROR "Cannot find the test table in ${test_c}")
endif()
string(LENGTH "struct Test tests[] = {" skip)
math(EXPR begin "${begin} + ${skip}")
math(EXPR len "${end} - ${begin}")
string(SUBSTRING "${test_c_text}" ${begin} ${len} table)
set(gen ${CMAKE_CURRENT_BINARY_DIR}/erlang_tests)
file(WRITE ${gen}/erlang_tests_table.inc "${table}\n{ NULL, 0, false, false }\n")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS ${test_c})

# Platform skips: one "name", per line, with a comment saying why.
configure_file(${CMAKE_CURRENT_LIST_DIR}/../tests/erlang_tests_skips.inc
  ${gen}/erlang_tests_skips.inc COPYONLY)
target_include_directories(app PRIVATE ${gen})
