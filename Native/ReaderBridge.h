#ifndef READER_BRIDGE_H
#define READER_BRIDGE_H

char *reader_clone(const char *remote, const char *repository);
char *reader_fetch(const char *repository);
char *reader_branches(const char *repository, char **branches);
char *reader_revision(const char *repository, const char *branch, char **revision);
typedef int (*reader_include_file)(const char *prefix, const char *name);
char *reader_export(const char *repository, const char *revision, const char *destination, reader_include_file include);
char *reader_default_branch(const char *repository, char **branch);
char *reader_markdown(const char *source);
void reader_dispose(char *buffer);

int reader_java_sources(const char *archive, const char *directory);
char *reader_highlight(const char *source);
char *reader_resolve(const char *root, const char *file, const char *framework, const char *cache, int offset, int decompile);

typedef void (*reader_progress)(void *context, int finished, int total);
char *reader_restore(const char *root, const char *framework, const char *cache, reader_progress progress, void *context);
void reader_free(char *buffer);

#endif
