/* Stops the build if LIME meets another lime-core than the one it was written for. scripts/build_lime_core.py makes the library
 * with the name of its headers, and lime_core_check() needs the name below. With a new lime-core, the script tells the new name.
 * First compare the headers with lime_core_jni.c, LimeLd.swift and LimeCore.swift, for example the length of LimeLdOptions. */
#ifndef LIME_CORE_CHECK_H
#define LIME_CORE_CHECK_H

#define LIME_CORE_HEADERS lime_core_0_8_7_1273768ba116

extern const char LIME_CORE_HEADERS[];

/* Call it before the first use. The compiler must not remove this read, because then the linker would not look for the name. */
static inline int lime_core_check(void) {
    return *(const volatile char *) LIME_CORE_HEADERS != 0;
}

#endif
