#include "git_options.h"

int ancla_git_opts_set_int(int option, int value)
{
	return git_libgit2_opts(option, value);
}

int ancla_git_opts_get_int(int option, int *out)
{
	return git_libgit2_opts(option, out);
}

int ancla_git_opts_set_search_path(int level, const char *path)
{
	return git_libgit2_opts(GIT_OPT_SET_SEARCH_PATH, level, path);
}

int ancla_git_opts_get_search_path(int level, git_buf *out)
{
	return git_libgit2_opts(GIT_OPT_GET_SEARCH_PATH, level, out);
}
