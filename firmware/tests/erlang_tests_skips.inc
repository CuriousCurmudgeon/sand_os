/* AtomVM erlang_tests that cannot run on the pebbleos platform (yet).
 * One "module_name", per line, each with the reason. */
"test_heap_growth", /* grows a process heap to 10M words (40 MB) */
"test_zlib_compress", /* no zlib in the firmware */
"test_code_load_abs", /* loads beams from files: no POSIX file layer */
"test_add_avm_pack_file", /* loads a pack from a file: no POSIX file layer */
"test_crypto", /* no mbedtls in the firmware (yet) */
"test_crypto_pk",
"test_crypto_mac",
"test_crypto_hash_update",
"test_crypto_crypto",
"test_crypto_aead",
"test_crypto_pbkdf2_hmac",
"test_crypto_misc",
"datetime", /* localtime("Europe/Paris"): picolibc has POSIX TZ strings only, no zone database */
"test_binary_to_term", /* opens a socket: no socket NIFs */
"float_to_short", /* picolibc's %.16e prints 1.0e23 as 1.0000000000000000e23 (glibc:
                     9.9999999999999992e22); both read back as the same double */
"test_code_all_available_loaded", /* fails on host AtomVM too once the pack holds
                                     estdlib/eavmlib: upstream issue */
"bs_get_float_gc", /* holds ~88 KB live in one process; its next GC needs a
                      larger contiguous heap than a 320-400 KiB VM heap has */
