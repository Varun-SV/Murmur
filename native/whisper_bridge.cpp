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
#include <vector>
#include <algorithm>

struct WhisperContext {
    whisper_context* wctx;
    std::string language = "auto";
    bool language_pack = false;
    std::string hindi_path, malayalam_path, hinglish_path, manglish_path;
    WhisperContext* specialist = nullptr;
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
        whisper_bridge_free(ctx->specialist);
        whisper_free(ctx->wctx);
        delete ctx;
    }
}

int whisper_bridge_set_language(WhisperContext* ctx, const char* language, int language_pack) {
    if (!ctx || !language)
        return -1;
    const bool automatic = std::strcmp(language, "auto") == 0;
    const bool pair = std::strcmp(language, "hi-en") == 0 || std::strcmp(language, "ml-en") == 0;
    if (!pair && !automatic && std::strcmp(language, "mixed") != 0 && whisper_lang_id(language) < 0)
        return -1;
    if (language_pack && !pair && std::strcmp(language, "hi") != 0 && std::strcmp(language, "ml") != 0)
        return -1;
    if (!whisper_is_multilingual(ctx->wctx)) {
        if (!automatic && std::strcmp(language, "en") != 0)
            return -2;
        ctx->language = "en";
    } else {
        ctx->language = language;
    }
    ctx->language_pack = language_pack != 0;
    return 0;
}

int whisper_bridge_set_pack(WhisperContext* ctx, const char* language, const char* path) {
    if (!ctx || !language || !path || (ctx->language != "auto" && ctx->language != "mixed"))
        return -1;
    if (std::strcmp(language, "hi") == 0)
        ctx->hindi_path = path;
    else if (std::strcmp(language, "ml") == 0)
        ctx->malayalam_path = path;
    else if (std::strcmp(language, "hi-en") == 0)
        ctx->hinglish_path = path;
    else if (std::strcmp(language, "ml-en") == 0)
        ctx->manglish_path = path;
    else
        return -1;
    return 0;
}

// Keep Base plus one specialist resident, even if a session changes pairs.
static bool specialist(WhisperContext* ctx, const std::string& code, const float* pcm, int count,
                       char* text, char* lang, float* confidence) {
    const std::string& path = code == "hi-en"   ? ctx->hinglish_path
                              : code == "ml-en" ? ctx->manglish_path
                              : code == "hi"    ? ctx->hindi_path
                                                : ctx->malayalam_path;
    if (path.empty())
        return false;
    if (ctx->specialist && ctx->specialist->language != code) {
        whisper_bridge_free(ctx->specialist);
        ctx->specialist = nullptr;
    }
    if (!ctx->specialist) {
        ctx->specialist = whisper_bridge_init(path.c_str());
        if (!ctx->specialist || whisper_bridge_set_language(ctx->specialist, code.c_str(), 1) != 0) {
            whisper_bridge_free(ctx->specialist);
            ctx->specialist = nullptr;
            return false;
        }
    }
    return whisper_bridge_transcribe(ctx->specialist,pcm,count,text,lang,confidence)==0 && text[0];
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
    const bool hinglish = ctx->language == "hi-en", manglish = ctx->language == "ml-en";
    // These are bilingual *decoders*. Hindi2Hinglish-Swift was trained
    // with the English token for Roman Hindi. Manglish uses token 50296.
    params.language = hinglish   ? (ctx->language_pack ? "en" : "hi")
                      : manglish ? "ml"
                                 : ctx->language.c_str();
    params.translate = false;
    params.no_context       = true;
    params.n_threads        = 4; // Sweet spot on arm64 for speed vs battery
    // The multilingual model detects each clip. Don't also decode with it
    // when an installed language model can do that work directly.
    std::string detected;
    std::string retry;
    bool uncertain = false;
    if (ctx->language == "mixed" ||
        (ctx->language == "auto" && (!ctx->hindi_path.empty() || !ctx->malayalam_path.empty()))) {
        std::vector<float> scores(whisper_lang_max_id()+1, 0.0f);
        if (whisper_pcm_to_mel(ctx->wctx, pcm_f32, n_samples, params.n_threads) != 0) return -1;
        const int top = whisper_lang_auto_detect(ctx->wctx, 0, params.n_threads, scores.data());
        if (top < 0) return -1;
        const char* language = whisper_lang_str(top);
        if (!language) return -1;
        // Restrict the short-list only when explicitly requested. If the
        // unconstrained choice disagrees, keep the text for review.
        if (ctx->language == "mixed") {
            float best = -1;
            for (const char* code : {"en", "hi", "ml"}) {
                const float score = scores[whisper_lang_id(code)];
                if (score > best) {
                    best = score;
                    language = code;
                }
            }
            uncertain = top != whisper_lang_id(language);
        }
        detected = language;
        params.language = detected.c_str();
        std::string pack = detected;
        if (ctx->language == "mixed") {
            if (detected == "hi" && !ctx->hinglish_path.empty())
                pack = "hi-en";
            if (detected == "ml" && !ctx->manglish_path.empty())
                pack = "ml-en";
            if (detected == "en") {
                if (!ctx->hinglish_path.empty())
                    retry = "hi-en";
                if (!ctx->manglish_path.empty() &&
                    (retry.empty() || scores[whisper_lang_id("ml")] > scores[whisper_lang_id("hi")]))
                    retry = "ml-en";
            }
        }
        if ((detected == "hi" || detected == "ml") &&
            specialist(ctx, pack, pcm_f32, n_samples, out_text, out_lang, out_confidence)) {
            if (uncertain)
                *out_confidence = std::min(0.4f, *out_confidence);
            return 0;
        }
    }
    // The Hindi and Malayalam fine-tunes expect short untimed utterances.
    // Keep timestamps for the general model. Bound expensive retries.
    if (ctx->language_pack && !hinglish) {
        params.no_timestamps = true;
        params.single_segment = true;
        params.temperature_inc = 0.0f;
        params.greedy.best_of = 1;
    } else if (hinglish && ctx->language_pack) {
        params.temperature_inc = 0.0f;
        params.greedy.best_of = 1;
    } else if (ctx->language != "en") {
        params.temperature_inc = 0.6f; // at most one fallback
        params.greedy.best_of = 1;
        if (ctx->language == "hi" || detected == "hi") {
            params.initial_prompt = "यह हिन्दी में बातचीत है।";
        }
    }
    // whisper.cpp probes the language before resetting the previous clip's
    // audio_ctx. A cropped encoder can turn the next Malayalam phrase into
    // Marathi. Only shorten fixed-language contexts, never the detector.
    const bool shorten = ctx->language_pack || ctx->language == "en";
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
    strncpy(out_lang, (hinglish||manglish) ? ctx->language.c_str() : (lang ? lang : "en"), 15);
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
    if (uncertain) *out_confidence = std::min(0.4f, *out_confidence);

    // English-heavy code switching can hide the Indian language. Retry an
    // uncertain short clip once, keeping the competing result review-only.
    if (!retry.empty() && n_samples <= 12 * WHISPER_SAMPLE_RATE &&
        (text.empty() || *out_confidence < 0.45f)) {
        char alternative[4096] = {}, pair[16] = {};
        float score = 0;
        if (specialist(ctx, retry, pcm_f32, n_samples, alternative, pair, &score) &&
            (text.empty() || score > *out_confidence + 0.08f)) {
            std::memcpy(out_text, alternative, std::strlen(alternative) + 1);
            std::memcpy(out_lang, pair, std::strlen(pair) + 1);
            *out_confidence = std::min(0.4f, score);
        }
    }

    LOGI("Transcribed %d segments, lang=%s, conf=%.2f", n_segs, out_lang, *out_confidence);
    return 0;
}
