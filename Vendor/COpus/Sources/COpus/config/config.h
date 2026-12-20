/* Hand-written config.h for the vendored COpus build (libopus 1.6.1 +
 * libogg 1.3.6 + opusfile 0.12, floating-point build, HTTP excluded).
 * Mirrors the macros the upstream CMake/autotools builds would generate
 * for Apple platforms; architecture-specific optimisation macros are
 * gated on __aarch64__ so x86_64 (simulator / Linux verification) takes
 * the portable C path. */
#ifndef COPUS_CONFIG_H
#define COPUS_CONFIG_H

#define PACKAGE_VERSION "1.6.1"
#define PACKAGE_NAME "opus"
#define PACKAGE_STRING "opus 1.6.1"

/* Platform capability macros used by libopus and opusfile sources. */
#define HAVE_STDINT_H 1
#define HAVE_INTTYPES_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STRING_H 1
#define HAVE_STDIO_H 1
#define HAVE_LRINT 1
#define HAVE_LRINTF 1
/* opusfile spells the same capability OP_HAVE_LRINTF. */
#define OP_HAVE_LRINTF 1
#define STDC_HEADERS 1

#if defined(__aarch64__)
/* iOS 18 devices are all arm64 with NEON; presume NEON intrinsics and
 * keep runtime CPU detection so the dispatch tables stay consistent. */
#define OPUS_HAVE_RTCD 1
#define OPUS_ARM_MAY_HAVE_NEON_INTR 1
#define OPUS_ARM_PRESUME_NEON_INTR 1
#define OPUS_ARM_PRESUME_AARCH64_NEON_INTR 1
#endif

#endif /* COPUS_CONFIG_H */
