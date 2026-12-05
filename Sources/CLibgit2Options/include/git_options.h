#ifndef ANCLA_GIT_OPTIONS_H
#define ANCLA_GIT_OPTIONS_H

#include <git2.h>

/*
 * Fixed-argument wrappers around git_libgit2_opts, which is variadic and so cannot be called from Swift.
 * Each returns what git_libgit2_opts returns: 0 on success, a negative error code otherwise.
 */

/* opts(option, int value): the GIT_OPT_ENABLE_* and GIT_OPT_SET_OWNER_VALIDATION options. */
int ancla_git_opts_set_int(int option, int value);

/* opts(option, int *out): GIT_OPT_GET_OWNER_VALIDATION and other options that read one int. */
int ancla_git_opts_get_int(int option, int *out);

/* opts(GIT_OPT_SET_SEARCH_PATH, level, path). */
int ancla_git_opts_set_search_path(int level, const char *path);

/* opts(GIT_OPT_GET_SEARCH_PATH, level, out). Free `out` with git_buf_dispose. */
int ancla_git_opts_get_search_path(int level, git_buf *out);

#endif
