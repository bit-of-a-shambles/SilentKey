#ifndef SILENTKEY_CONTEXT_H
#define SILENTKEY_CONTEXT_H
#include <stddef.h>

// The application loads only a verified Qwen GGUF. A handle belongs to one
// serial executor. No URL or system clipboard is passed into this interface.
typedef struct SKContext SKContext;
SKContext *sk_context_open(const char *path);
void sk_context_close(SKContext *context);
int sk_context_score(SKContext *context, const char *prefix, const char *candidate,
                     double *logp, int *pieces);
int sk_context_generate(SKContext *context, const char *prompt, char *out, size_t capacity);
#endif
