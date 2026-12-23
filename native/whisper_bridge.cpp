#include "whisper_bridge.h"
#include "whisper.h" // found via target_include_directories → whisper_cpp/include/

#ifdef __ANDROID__
#include <android/log.h>
#define _LOG_TAG "WhisperBridge"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO,  _LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, _LOG_TAG, __VA_ARGS__)
#else
#include <cstdio>
#define LOGI(fmt, ...) fprintf(stdout, "[WhisperBridge] " fmt "\n", ##__VA_ARGS__)
#define LOGE(fmt, ...) fprintf(stderr, "[WhisperBridge] " fmt "\n", ##__VA_ARGS__)
#endif

#include <cmath>
#include <cstring>
#include <string>

struct WhisperContext {
    whisper_context* wctx;
    std::string language = "auto";
    bool language_pack = false;
};

WhisperContext* whisper_bridge_init(const char* model_path) {
    whisper_context_params cparams = whisper_context_default_params();
    cparams.use_gpu = false;

    whisper_context* wctx = whisper_init_from_file_with_params(model_path, cparams);
    if (!wctx) {
        LOGE("whisper_init_from_file_with_params failed for path: %s", model_path);
        return nullptr;
    }

    LOGI("Model loaded from %s", model_path);
    WhisperContext* ctx = new WhisperContext();
    ctx->wctx = wctx;
    return ctx;
}

void whisper_bridge_free(WhisperContext* ctx) {
    if (ctx) {
        whisper_free(ctx->wctx);
        delete ctx;
    }
}

int whisper_bridge_set_language(WhisperContext* ctx, const char* language, int language_pack) {
    if (!ctx || !language) return -1;
    const bool automatic = std::strcmp(language, "auto") == 0;
    if (!automatic && whisper_lang_id(language) < 0) return -1;
    if (language_pack && std::strcmp(language, "hi") != 0 && std::strcmp(language, "ml") != 0) return -1;
    if (!whisper_is_multilingual(ctx->wctx)) {
        if (!automatic && std::strcmp(language, "en") != 0) return -2;
        ctx->language = "en";
    } else {
        ctx->language = language;
    }
    ctx->language_pack = language_pack != 0;
    return 0;
}

int whisper_bridge_transcribe(
    WhisperContext* ctx,
    const float*    pcm_f32,
    int             n_samples,
    char*           out_text,
    char*           out_lang,
    float*          out_confidence
) {
    if (!ctx) return -2;

    whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.print_progress   = false;
    params.print_special    = false;
    params.print_realtime   = false;
    params.print_timestamps = false;
    params.language         = ctx->language.c_str();
    params.translate        = false;
    params.no_context       = true;
    params.n_threads        = 4; // Sweet spot on arm64 for speed vs battery
    // The Hindi and Malayalam fine-tunes expect short untimed utterances.
    // Keep timestamps for the general model and leave Auto and English
    // decoding unchanged. Limit expensive retries on low-confidence speech.
    if (ctx->language_pack) {
        params.no_timestamps = true;
        params.single_segment = true;
        params.temperature_inc = 0.0f;
        params.greedy.best_of = 1;
    } else if (ctx->language != "en" && ctx->language != "auto") {
        params.temperature_inc = 0.6f; // at most one fallback
        params.greedy.best_of = 1;
        if (ctx->language == "hi") {
            params.initial_prompt = "यह हिन्दी में बातचीत है।";
        }
    }
    const bool shorten = ctx->language_pack || ctx->language == "en" || ctx->language == "auto";
    if (shorten && n_samples <= 8 * WHISPER_SAMPLE_RATE) {
        params.audio_ctx = 512;
    } else if (shorten && n_samples <= 12 * WHISPER_SAMPLE_RATE) {
        params.audio_ctx = 768;
    }

    int rc = whisper_full(ctx->wctx, params, pcm_f32, n_samples);
    if (rc != 0) {
        LOGE("whisper_full returned %d", rc);
        return -1;
    }

    // Collect all segment text
    std::string text;
    int n_segs = whisper_full_n_segments(ctx->wctx);
    for (int i = 0; i < n_segs; ++i) {
        const char* seg = whisper_full_get_segment_text(ctx->wctx, i);
        if (seg) text += seg;
    }
    // Never cut through a multibyte character at the FFI buffer boundary.
    size_t bytes = text.size();
    if (bytes > 4095) {
        bytes = 4095;
        while (bytes && (text[bytes] & 0xc0) == 0x80) --bytes;
    }
    std::memcpy(out_text, text.data(), bytes);
    out_text[bytes] = '\0';

    // Language
    int lang_id = whisper_full_lang_id(ctx->wctx);
    const char* lang = whisper_lang_str(lang_id);
    strncpy(out_lang, lang ? lang : "en", 15);
    out_lang[15] = '\0';

    // Confidence: geometric mean of token probabilities across all segments
    float log_sum = 0.0f;
    int   token_count = 0;
    for (int i = 0; i < n_segs; ++i) {
        int n_tok = whisper_full_n_tokens(ctx->wctx, i);
        for (int j = 0; j < n_tok; ++j) {
            float p = whisper_full_get_token_p(ctx->wctx, i, j);
            if (p > 0.0f) {
                log_sum += std::log(p);
                ++token_count;
            }
        }
    }
    *out_confidence = (token_count > 0) ? std::exp(log_sum / token_count) : 0.0f;

    LOGI("Transcribed %d segments, lang=%s, conf=%.2f", n_segs, out_lang, *out_confidence);
    return 0;
}
