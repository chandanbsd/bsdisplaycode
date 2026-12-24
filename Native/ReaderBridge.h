#ifndef READER_BRIDGE_H
#define READER_BRIDGE_H

#include <stddef.h>

// The C functions the app calls. Paths and text are UTF-8.

// Native/Git: libgit2 and cmark-gfm.
//
// Functions that can fail return an error message, or NULL when they succeed. Release every returned or stored
// string with reader_dispose.

char *reader_clone(const char *remote, const char *repository);
char *reader_fetch(const char *repository);
// Stores the remote's branches, one per line.
char *reader_branches(const char *repository, char **branches);
// Stores the commit a branch of the remote points to.
char *reader_revision(const char *repository, const char *branch, char **revision);
// Stores the branch the remote opens by default, or leaves it NULL when there is none.
char *reader_default_branch(const char *repository, char **branch);

enum { READER_SKIP_FILE = 0, READER_KEEP_FILE = 1, READER_KEEP_IF_TEXT = 2 };
// Says whether to export a file, by its path. `folder` is empty or ends in a slash.
typedef int (*reader_include_file)(const char *folder, const char *name);
// Says whether a file is text, by its contents. It is asked only about files that are kept if they are.
typedef int (*reader_is_text)(const void *contents, size_t size);
// Writes the files of a commit into an existing directory. Links and submodules are left out.
char *reader_export(const char *repository, const char *revision, const char *destination,
    reader_include_file include, reader_is_text is_text);

// Returns HTML without the document's own raw HTML, or NULL when memory runs out.
char *reader_markdown(const char *source);
void reader_dispose(char *buffer);

// Native/Semantics: C# analysis with Roslyn.
//
// Functions return JSON. Release it with reader_free. `framework` is the folder of .NET reference assemblies, and
// `cache` the folder that downloaded packages are kept in.

// Returns [{offset, length, role, isLink?}] in UTF-16 units.
char *reader_highlight(const char *source);

// Returns {path, offset, external?: {kind, assembly, version, reason?}}, {waiver: {assembly, version}} or {message}.
// `decompile` is 0 for never, 1 for allowed and 2 to ask first, which answers with a waiver.
char *reader_resolve(const char *root, const char *file, const char *framework, const char *cache, int offset, int decompile);

typedef void (*reader_progress)(void *context, int finished, int total);
// Downloads what the workspace refers to, and returns the failures as [{name, reason}]. Progress arrives on any thread.
char *reader_restore(const char *root, const char *framework, const char *cache, reader_progress progress, void *context);
void reader_free(char *buffer);

#endif
