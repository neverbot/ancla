/*
 * Build configuration of the bundled libgit2, written by hand in place of the header its CMake build generates
 * from src/util/git2_features.h.in. Threads, nanosecond timestamps, the system iconv, zlib and regcomp_l, the
 * built-in SHA-1 (with collision detection) and SHA-256, and the bundled llhttp parser.
 *
 * Left undefined on purpose: GIT_HTTPS, GIT_SSH, GIT_NTLM and GIT_GSSAPI (libgit2 opens no TLS or SSH connection
 * of its own; HTTPS goes through a transport registered by AnclaGit), and GIT_RAND_GETENTROPY (rand.c includes
 * only unistd.h, while macOS declares getentropy in sys/random.h).
 */
#ifndef INCLUDE_features_h__
#define INCLUDE_features_h__

#define GIT_THREADS 1
#define GIT_ARCH_64 1

#define GIT_USE_ICONV 1
#define GIT_USE_NSEC 1
#define GIT_USE_STAT_MTIMESPEC 1
#define GIT_USE_FUTIMENS 1

#define GIT_REGEX_REGCOMP_L 1

#define GIT_QSORT_BSD 1

#define GIT_HTTPPARSER_BUILTIN 1

#define GIT_SHA1_COLLISIONDETECT 1
#define GIT_SHA256_BUILTIN 1

#define GIT_COMPRESSION_ZLIB 1

#define GIT_RAND_GETLOADAVG 1

#define GIT_IO_POLL 1
#define GIT_IO_SELECT 1

#endif
