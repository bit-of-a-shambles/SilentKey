#include "Reader.h"
#include <onnxruntime_c_api.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>

struct SKReader {
    const OrtApi *ort;
    OrtEnv *env;
    OrtSession *session;
    OrtMemoryInfo *memory;
};

static void report(char *error, size_t capacity, const char *text) {
    if (error && capacity) snprintf(error, capacity, "%s", text);
}

#define CHECK(call) do { \
    OrtStatus *status_ = (call); \
    if (status_) { \
        report(error, capacity, api->GetErrorMessage(status_)); \
        api->ReleaseStatus(status_); \
        goto done; \
    } \
} while (0)

void sk_close(SKReader *r) {
    if (!r) return;
    if (r->session) r->ort->ReleaseSession(r->session);
    if (r->memory) r->ort->ReleaseMemoryInfo(r->memory);
    if (r->env) r->ort->ReleaseEnv(r->env);
    free(r);
}

SKReader *sk_open(const char *path, char *error, size_t capacity) {
    const OrtApi *api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (!api || !path) {
        report(error, capacity, "Incompatible runtime or missing model path.");
        return NULL;
    }
    SKReader *r = calloc(1, sizeof *r);
    if (!r) { report(error, capacity, "Not enough memory."); return NULL; }
    r->ort = api;
    OrtSessionOptions *options = NULL;
    int success = 0;
    CHECK(api->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "SilentKey", &r->env));
    CHECK(api->CreateSessionOptions(&options));
    CHECK(api->SetIntraOpNumThreads(options, 3));
    CHECK(api->SetInterOpNumThreads(options, 1));
    CHECK(api->DisableMemPattern(options));
    CHECK(api->DisableCpuMemArena(options));
    CHECK(api->SetSessionGraphOptimizationLevel(options, ORT_ENABLE_EXTENDED));
    CHECK(api->CreateSession(r->env, path, options, &r->session));
    CHECK(api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &r->memory));
    success = 1;
done:
    if (options) api->ReleaseSessionOptions(options);
    if (!success) { sk_close(r); return NULL; }
    return r;
}

int sk_read(SKReader *r, const uint8_t *pixels, size_t length, float *scores,
            size_t frames, char *error, size_t capacity) {
    if (!r || !pixels || !scores || frames < 1 || frames > 500 ||
        frames * 88 * 88 != length) {
        report(error, capacity, "Expected up to 500 square 88 pixel frames.");
        return 0;
    }
    const OrtApi *api = r->ort;
    OrtValue *input = NULL, *output = NULL;
    OrtTensorTypeAndShapeInfo *info = NULL;
    float *samples = malloc(length * sizeof(float));
    if (!samples) { report(error, capacity, "Not enough memory."); return 0; }
    for (size_t i = 0; i < length; i++)
        samples[i] = ((float)pixels[i] / 255.0f - 0.421f) / 0.165f;
    int ok = 0;
    int64_t shape[] = {1, 1, (int64_t)frames, 88, 88};
    CHECK(api->CreateTensorWithDataAsOrtValue(r->memory, samples, length * sizeof(float),
        shape, 5, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &input));
    const char *input_name = "video", *output_name = "log_probs";
    const OrtValue *inputs[] = {input};
    CHECK(api->Run(r->session, NULL, &input_name, inputs, 1, &output_name, 1, &output));
    size_t rank = 0;
    ONNXTensorElementDataType type;
    int64_t dims[2];
    CHECK(api->GetTensorTypeAndShape(output, &info));
    CHECK(api->GetTensorElementType(info, &type));
    CHECK(api->GetDimensionsCount(info, &rank));
    if (rank != 2 || type != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) {
        report(error, capacity, "Expected a matrix of floating point predictions.");
        goto done;
    }
    CHECK(api->GetDimensions(info, dims, 2));
    if (dims[0] != (int64_t)frames || dims[1] != 5049) {
        report(error, capacity, "The model output does not match the English vocabulary.");
        goto done;
    }
    void *raw = NULL;
    CHECK(api->GetTensorMutableData(output, &raw));
    memcpy(scores, raw, frames * 5049 * sizeof(float));
    ok = 1;
done:
    if (info) api->ReleaseTensorTypeAndShapeInfo(info);
    if (output) api->ReleaseValue(output);
    if (input) api->ReleaseValue(input);
    free(samples);
    return ok;
}
