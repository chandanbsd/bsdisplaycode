#include "../ReaderBridge.h"
#include <git2.h>
#include <cmark-gfm.h>
#include <cmark-gfm-core-extensions.h>
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

static pthread_once_t init_once = PTHREAD_ONCE_INIT;

static void initialize(void) {
    git_libgit2_init();
    git_libgit2_opts(GIT_OPT_SET_SERVER_CONNECT_TIMEOUT, 15000);
    git_libgit2_opts(GIT_OPT_SET_SERVER_TIMEOUT, 45000);
    cmark_gfm_core_extensions_ensure_registered();
}

static char *git_failure(int code) {
    if (code >= 0) return NULL;
    const git_error *error = git_error_last();
    return strdup(error != NULL ? error->message : "Git could not complete the operation.");
}

char *reader_clone(const char *url, const char *path) {
    pthread_once(&init_once, initialize);
    git_repository *repository = NULL;
    git_clone_options options = GIT_CLONE_OPTIONS_INIT;
    options.bare = 1;
    options.local = GIT_CLONE_NO_LOCAL;
    options.fetch_opts.follow_redirects = GIT_REMOTE_REDIRECT_NONE;
    int result = git_clone(&repository, url, path, &options);
    char *error = git_failure(result);
    git_repository_free(repository);
    return error;
}

char *reader_fetch(const char *path) {
    git_repository *repository = NULL;
    git_remote *remote = NULL;
    git_fetch_options options = GIT_FETCH_OPTIONS_INIT;
    options.prune = GIT_FETCH_PRUNE;
    options.follow_redirects = GIT_REMOTE_REDIRECT_NONE;
    char *refspecs[] = {"+refs/heads/*:refs/remotes/origin/*"};
    git_strarray refspec = {refspecs, 1};

    pthread_once(&init_once, initialize);
    int result = git_repository_open(&repository, path);
    if (result == 0) result = git_remote_lookup(&remote, repository, "origin");
    if (result == 0) result = git_remote_fetch(remote, &refspec, &options, NULL);
    char *error = git_failure(result);
    git_remote_free(remote);
    git_repository_free(repository);
    return error;
}

char *reader_default_branch(const char *path, char **branch) {
    git_repository *repository = NULL;
    git_reference *head = NULL;
    pthread_once(&init_once, initialize);
    int result = git_repository_open(&repository, path);
    if (result == 0) result = git_repository_head(&head, repository);
    if (result == 0 && git_reference_is_branch(head)) *branch = strdup(git_reference_shorthand(head));
    char *error = git_failure(result);
    git_reference_free(head);
    git_repository_free(repository);
    return error;
}

char *reader_branches(const char *path, char **output) {
    static const char prefix[] = "refs/remotes/origin/";
    git_repository *repository = NULL;
    git_reference_iterator *iterator = NULL;
    git_reference *reference = NULL;
    char *list = calloc(1, 1);
    size_t length = 0;

    pthread_once(&init_once, initialize);
    int result = git_repository_open(&repository, path);
    if (result == 0) result = git_reference_iterator_glob_new(&iterator, repository, "refs/remotes/origin/*");
    while (list != NULL && result == 0 && (result = git_reference_next(&reference, iterator)) == 0) {
        if (git_reference_type(reference) == GIT_REFERENCE_DIRECT) {
            const char *name = git_reference_name(reference) + sizeof(prefix) - 1;
            size_t size = strlen(name);
            char *grown = realloc(list, length + size + 2);
            if (grown == NULL) {
                free(list);
                list = NULL;
            } else {
                list = grown;
                memcpy(list + length, name, size);
                length += size;
                list[length++] = '\n';
                list[length] = '\0';
            }
        }
        git_reference_free(reference);
        reference = NULL;
    }

    char *error = list == NULL ? strdup("There was not enough memory to list branches.") :
        git_failure(result == GIT_ITEROVER ? 0 : result);
    if (error == NULL) *output = list;
    else free(list);
    git_reference_iterator_free(iterator);
    git_repository_free(repository);
    return error;
}

char *reader_revision(const char *path, const char *branch, char **revision) {
    git_repository *repository = NULL;
    git_oid oid;
    char *reference = NULL;
    if (asprintf(&reference, "refs/remotes/origin/%s", branch) < 0)
        return strdup("There was not enough memory to open the branch.");

    pthread_once(&init_once, initialize);
    int result = git_repository_open(&repository, path);
    if (result == 0) result = git_reference_name_to_id(&oid, repository, reference);
    char *error = result == GIT_ENOTFOUND ? strdup("This branch is unavailable in the fetched repository.") : git_failure(result);
    if (error == NULL) *revision = strdup(git_oid_tostr_s(&oid));
    free(reference);
    git_repository_free(repository);
    return error;
}

struct export_state {
    git_repository *repository;
    const char *destination;
    char *error;
};

static bool has_extension_ci(const char *extension, const char *const *allowed, size_t count) {
    if (extension == NULL) return false;
    for (size_t index = 0; index < count; ++index) {
        if (strcasecmp(extension, allowed[index]) == 0) return true;
    }
    return false;
}

static bool is_exportable_file(const char *prefix, const char *name) {
    static const char *const extensions[] = {
        ".cs", ".md", ".markdown", ".csproj", ".props", ".targets", ".dll",
        ".swift", ".swiftinterface", ".m", ".mm", ".h", ".c", ".cc", ".cpp",
        ".cxx", ".hpp", ".hxx", ".hh", ".metal",
        ".pbxproj", ".xcworkspacedata", ".xcscheme", ".xcconfig",
        ".podspec", ".xcprivacy", ".entitlements", ".plist",
        ".xcstrings", ".strings", ".stringsdict", ".storyboard", ".xib",
        ".json", ".xml"
    };
    static const char *const exact_names[] = {
        "Package.resolved", "Podfile", "Podfile.lock"
    };
    if (has_extension_ci(name, exact_names, sizeof(exact_names) / sizeof(*exact_names))) return true;
    if (strcasecmp(name, "contents") == 0 && prefix != NULL && strcasestr(prefix, ".xcdatamodel/") != NULL) {
        return true;
    }
    const char *extension = strrchr(name, '.');
    if (prefix != NULL && strcasestr(prefix, ".xcassets/") != NULL) {
        static const char *const asset_extensions[] = {".png", ".jpg", ".jpeg", ".pdf", ".svg"};
        if (has_extension_ci(extension, asset_extensions, sizeof(asset_extensions) / sizeof(*asset_extensions))) {
            return true;
        }
    }
    return has_extension_ci(extension, extensions, sizeof(extensions) / sizeof(*extensions));
}

static int export_entry(const char *prefix, const git_tree_entry *entry, void *context) {
    struct export_state *state = context;
    const char *name = git_tree_entry_name(entry);
    if (strchr(name, '/') || strcmp(name, ".") == 0 || strcmp(name, "..") == 0 || strcasecmp(name, ".git") == 0)
        return 1;

    git_filemode_t mode = git_tree_entry_filemode(entry);
    if (mode != GIT_FILEMODE_TREE && mode != GIT_FILEMODE_BLOB && mode != GIT_FILEMODE_BLOB_EXECUTABLE)
        return 0;

    if (mode != GIT_FILEMODE_TREE && !is_exportable_file(prefix, name)) {
        return 0;
    }

    char *path = NULL;
    if (asprintf(&path, "%s/%s%s", state->destination, prefix, name) < 0) {
        state->error = strdup("There was not enough memory to open the files.");
        return -1;
    }

    if (mode == GIT_FILEMODE_TREE) {
        if (mkdir(path, 0700) != 0 && errno != EEXIST)
            state->error = strdup(strerror(errno));
    } else {
        git_blob *blob = NULL;
        int result = git_blob_lookup(&blob, state->repository, git_tree_entry_id(entry));
        if (result != 0) {
            state->error = git_failure(result);
        } else {
            FILE *file = fopen(path, "wbx");
            if (file == NULL) {
                state->error = strdup(strerror(errno));
            } else {
                size_t size = (size_t)git_blob_rawsize(blob);
                bool written = size == 0 || fwrite(git_blob_rawcontent(blob), 1, size, file) == size;
                if (fclose(file) != 0 || !written) state->error = strdup("Could not finish writing the repository copy.");
            }
        }
        git_blob_free(blob);
    }
    free(path);
    return state->error == NULL ? 0 : -1;
}

char *reader_export(const char *path, const char *revision, const char *destination) {
    git_repository *repository = NULL;
    git_commit *commit = NULL;
    git_tree *tree = NULL;
    git_oid oid;

    pthread_once(&init_once, initialize);
    int result = git_repository_open(&repository, path);
    if (result == 0) result = git_oid_fromstr(&oid, revision);
    if (result == 0) result = git_commit_lookup(&commit, repository, &oid);
    if (result == 0) result = git_commit_tree(&tree, commit);
    struct export_state state = {repository, destination, NULL};
    if (result == 0) result = git_tree_walk(tree, GIT_TREEWALK_PRE, export_entry, &state);

    char *error = state.error != NULL ? state.error : git_failure(result);
    git_tree_free(tree);
    git_commit_free(commit);
    git_repository_free(repository);
    return error;
}

char *reader_markdown(const char *source) {
    static const char *extensions[] = {"table", "autolink", "strikethrough", "tagfilter", "tasklist"};
    pthread_once(&init_once, initialize);
    cmark_parser *parser = cmark_parser_new(CMARK_OPT_DEFAULT);
    if (parser == NULL) return NULL;
    for (size_t index = 0; index < sizeof(extensions) / sizeof(*extensions); ++index) {
        cmark_syntax_extension *extension = cmark_find_syntax_extension(extensions[index]);
        if (extension != NULL) cmark_parser_attach_syntax_extension(parser, extension);
    }
    cmark_parser_feed(parser, source, strlen(source));
    cmark_node *document = cmark_parser_finish(parser);
    char *html = cmark_render_html(document, CMARK_OPT_DEFAULT, cmark_parser_get_syntax_extensions(parser));
    cmark_node_free(document);
    cmark_parser_free(parser);
    return html;
}

void reader_dispose(char *buffer) { free(buffer); }
