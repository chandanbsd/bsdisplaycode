#ifndef READER_BRIDGE_H
#define READER_BRIDGE_H

char *reader_clone(const char *remote, const char *repository);
char *reader_fetch(const char *repository);
char *reader_branches(const char *repository, char **branches);
char *reader_revision(const char *repository, const char *branch, char **revision);
char *reader_export(const char *repository, const char *revision, const char *destination);
char *reader_default_branch(const char *repository, char **branch);
char *reader_markdown(const char *source);
void reader_dispose(char *buffer);

char *reader_highlight(const char *source);
char *reader_resolve(const char *root, const char *file, const char *framework, int offset);
void reader_free(char *buffer);

#endif
