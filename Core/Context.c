#include "Context.h"
#if defined(__APPLE__)
#include <llama/llama.h>
#else
#include <llama.h>
#endif
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>

enum { WINDOW = 512, MAX_GENERATION = 64, CHUNK = 32 };

struct SKContext {
    struct llama_model *model;
    struct llama_context *ctx;
    const struct llama_vocab *vocab;
};

static void start_backend(void) {
#if defined(__linux__)
    const char *lib = getenv("SK_LLAMA_BACKENDS");
    if (lib && lib[0] == '/') ggml_backend_load_all_from_path(lib);
#endif
    llama_backend_init();
}

SKContext *sk_context_open(const char *path) {
    if (!path || !*path) return NULL;
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, start_backend);
    SKContext *handle = calloc(1, sizeof(*handle));
    if (!handle) return NULL;
    struct llama_model_params mp = llama_model_default_params();
#if defined(__APPLE__)
    mp.n_gpu_layers = 99;
#else
    mp.n_gpu_layers = 0;
#endif
    handle->model = llama_model_load_from_file(path, mp);
    if (!handle->model) { sk_context_close(handle); return NULL; }
    handle->vocab = llama_model_get_vocab(handle->model);
    struct llama_context_params params = llama_context_default_params();
    params.n_ctx = WINDOW;
    params.n_batch = WINDOW;
    params.n_ubatch = 128;
    params.n_threads = 4;
    params.n_threads_batch = 4;
    handle->ctx = llama_init_from_model(handle->model, params);
    if (!handle->ctx || !handle->vocab) { sk_context_close(handle); return NULL; }
    return handle;
}

void sk_context_close(SKContext *h) {
    if (!h) return;
    if (h->ctx) llama_free(h->ctx);
    if (h->model) llama_model_free(h->model);
    free(h);
}

static int encode(SKContext *h, const char *str, llama_token *dest, int max_tokens, bool chat) {
    if (!str || !*str || strlen(str) > 8192) return -1;
    return llama_tokenize(h->vocab, str, (int)strlen(str), dest, max_tokens, false, chat);
}

// Teacher-forced log likelihood. Reinitialising memory between candidates is
// essential: the previous hypothesis must never become the next one's prompt.
int sk_context_score(SKContext *h, const char *prefix, const char *candidate,
                     double *logp, int *pieces) {
    if (!h || !logp || !pieces) return 0;
    llama_token tokens[WINDOW];
    int n = encode(h, prefix, tokens, WINDOW, false);
    if (n < 1 || n >= WINDOW) return 0;
    int count = encode(h, candidate, tokens+n, WINDOW-n, false);
    if (count <= 0 || n+count > WINDOW) return 0;
    int vocab = llama_vocab_n_tokens(h->vocab);
    llama_memory_clear(llama_get_memory(h->ctx), true);
    double sum = 0;
    // Limit the transient logits buffer, particularly on phones.
    for (int seen = 0; seen < count; ) {
        int chunk = count - seen;
        if (chunk > CHUNK) chunk = CHUNK;
        int offset = seen ? n + seen - 1 : 0;
        int skip = seen ? 0 : n - 1;
        struct llama_batch batch = llama_batch_get_one(tokens + offset, skip + chunk);
        int8_t mask[WINDOW] = {0};
        for (int j = 0; j < chunk; ++j) mask[skip+j] = 1;
        batch.logits = mask;
        if (llama_decode(h->ctx, batch) != 0) return 0;
        for (int j = 0; j < chunk; ++j) {
            const float *row = llama_get_logits_ith(h->ctx, skip+j);
            int id = tokens[n+seen+j];
            if (!row || id < 0 || id >= vocab) return 0;
            float peak = row[0];
            for (int i = 1; i < vocab; ++i) if (row[i] > peak) peak = row[i];
            double z = 0;
            for (int i = 0; i < vocab; ++i) z += expf(row[i] - peak);
            sum += (double)row[id] - peak - log(z);
        }
        seen += chunk;
    }
    if (!isfinite(sum)) return 0;
    *logp = sum;
    *pieces = count;
    return 1;
}

// Greedy, bounded generation for optional suggestions and the rewrite comparison.
int sk_context_generate(SKContext *h, const char *prompt, char *out, size_t capacity) {
    if (!h || !out || capacity < 2) return 0;
    out[0] = 0;
    llama_token tokens[WINDOW];
    int n = encode(h, prompt, tokens, WINDOW-MAX_GENERATION, true);
    if (n <= 0 || n > WINDOW-MAX_GENERATION) return 0;
    llama_memory_clear(llama_get_memory(h->ctx), true);
    if (llama_decode(h->ctx, llama_batch_get_one(tokens, n)) != 0) return 0;
    int vocab = llama_vocab_n_tokens(h->vocab);
    size_t written = 0;
    for (int step = 0; step < MAX_GENERATION; ++step) {
        const float *row = llama_get_logits_ith(h->ctx, -1);
        if (!row) return 0;
        llama_token best = 0;
        for (int i = 1; i < vocab; ++i) if (row[i] > row[best]) best = i;
        if (llama_vocab_is_eog(h->vocab, best)) return written > 0;
        char piece[256];
        int bytes = llama_token_to_piece(h->vocab, best, piece, sizeof(piece), 0, false);
        if (bytes <= 0 || written + (size_t)bytes >= capacity) return 0;
        memcpy(out+written, piece, bytes);
        written += (size_t)bytes;
        out[written] = 0;
        if (llama_decode(h->ctx, llama_batch_get_one(&best, 1)) != 0) return 0;
    }
    return 0;
}
