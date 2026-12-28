/*
 * MokoBridge: thin C interface to Mozc's upstream IosEngine (src/ios/ios_engine.h).
 *
 * This header is compiled into the keyboard extension through the Swift bridging header.
 * It performs no network communication and collects no personal data.
 */
#ifndef MOKO_MOZC_BRIDGE_H_
#define MOKO_MOZC_BRIDGE_H_

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Opaque engine handle. */
typedef struct MokoMozcEngine MokoMozcEngine;

/*
 * Creates an engine that loads the Mozc dataset at |data_path| (read-only mmap)
 * and opens a session configured for QWERTY romaji conversion.
 *
 * Returns NULL on failure. On failure |out_status| (if non-NULL) receives a
 * malloc'ed UTF-8 error message. On success |out_status| receives a malloc'ed
 * UTF-8 status such as "OK (20.4 MB)" or "FALLBACK (dictionary check failed)".
 * Free returned strings with moko_mozc_free().
 */
MokoMozcEngine *moko_mozc_create(const char *data_path, char **out_status);

/* Destroys the engine and releases the mmap and session. */
void moko_mozc_destroy(MokoMozcEngine *engine);

/* Frees a string allocated by this bridge. */
void moko_mozc_free(void *pointer);

/* Resets the current conversion context (the dictionary stays loaded). */
void moko_mozc_reset(MokoMozcEngine *engine);

/*
 * Converts a UTF-8 reading (kana) by sending each character to the engine.
 *
 * Returns 1 on success. On success:
 *   |out_preedit|          malloc'ed UTF-8 preedit string (maybe empty)
 *   |out_candidates|       malloc'ed UTF-8 candidate values joined by '\n'
 *   |out_candidate_count|  number of candidates
 * On failure returns 0 and |out_error| receives a malloc'ed UTF-8 message.
 * Any out pointer may be NULL when not needed.
 */
int moko_mozc_convert(
    MokoMozcEngine *engine,
    const char *reading_utf8,
    int max_candidates,
    char **out_preedit,
    char **out_candidates,
    int *out_candidate_count,
    char **out_error);

/*
 * Commits the candidate at |index| of the last successful conversion.
 * Returns a malloc'ed UTF-8 committed string on success, or NULL on failure
 * with |out_error| set. Free the result with moko_mozc_free().
 *
 * This resets the remaining conversion context after committing.
 */
char *moko_mozc_commit(MokoMozcEngine *engine, int index, char **out_error);

/*
 * Gate 3: commits the candidate at |index| of the last conversion (or of the
 * last moko_mozc_commit_ex() call) and reports what is still composing.
 *
 * When the reading has multiple segments (for example "kyouhaiitenki" with
 * the candidate "kyou" for the first segment), Mozc commits only the first
 * segment and keeps the rest of the reading composing. Unlike
 * moko_mozc_commit(), this function does NOT reset that remaining
 * composition: it returns the committed text, the remaining preedit and the
 * remaining candidates. The remaining candidate list becomes the "last
 * conversion" for a following moko_mozc_commit_ex() call, so the keyboard
 * can keep committing the rest of the sentence.
 *
 * Returns a malloc'ed UTF-8 committed string on success, or NULL on failure
 * with |out_error| set. Free the result with moko_mozc_free().
 * Any out pointer may be NULL when not needed.
 *
 * On success:
 *   |out_remaining_preedit|          malloc'ed UTF-8 remaining preedit (may be
 *                                    empty when nothing remains composing)
 *   |out_remaining_candidates|       malloc'ed UTF-8 candidates joined by '\n'
 *   |out_remaining_candidate_count|  number of remaining candidates
 */
char *moko_mozc_commit_ex(
    MokoMozcEngine *engine,
    int index,
    char **out_remaining_preedit,
    char **out_remaining_candidates,
    int *out_remaining_candidate_count,
    char **out_error);

/*
 * Gate 3b: Android 版 MokoKeyboard と同じ、状態を持ったキー入力。
 *
 * Sends a UTF-8 key sequence (for example "k", "a", "ー", "、", "1") to the
 * engine's live session WITHOUT resetting the conversion context, one Unicode
 * character at a time (the QWERTY_JA mobile request maps ASCII romaji into
 * hiragana preedit inside Mozc, exactly like Android's SendKey key codes).
 *
 * On success the preedit and candidates of the resulting output are stored as
 * the "last conversion" for moko_mozc_commit / moko_mozc_commit_ex.
 * Returns 1 on success, 0 on failure with |out_error| set.
 * Any out pointer may be NULL when not needed.
 */
int moko_mozc_input(
    MokoMozcEngine *engine,
    const char *text_utf8,
    int max_candidates,
    char **out_preedit,
    char **out_candidates,
    int *out_candidate_count,
    char **out_error);

/*
 * Gate 3b: Sends the BACKSPACE special key to the live session.
 *
 * Mozc deletes one pending romaji character or one composed kana itself
 * (the same behaviour as Android's MozcEngine.special(BACKSPACE)).
 * Returns 1 on success, 0 on failure with |out_error| set.
 * Any out pointer may be NULL when not needed.
 */
int moko_mozc_backspace(
    MokoMozcEngine *engine,
    int max_candidates,
    char **out_preedit,
    char **out_candidates,
    int *out_candidate_count,
    char **out_error);

#ifdef __cplusplus
}
#endif

#endif /* MOKO_MOZC_BRIDGE_H_ */
