// MokoBridge: thin C interface to Mozc's upstream IosEngine (src/ios/ios_engine.h).
//
// This file is copied into <mozc>/src/ios/ by tools/prepare_mozc_ios.py and
// built inside the Mozc Bazel workspace as the "moko_mozc_bridge" target.
// It performs no network communication and collects no personal data.

#include "MozcBridge.h"

#include <sys/stat.h>

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <string>
#include <vector>

#include "ios/ios_engine.h"
#include "protocol/commands.pb.h"
#include "protocol/config.pb.h"

namespace {

constexpr double kBytesPerMegabyte = 1048576.0;
// Gate 3: upper bound of candidates returned for the remaining composition
// after a partial (multi-segment) commit.
constexpr int kRemainingMaxCandidates = 30;

char *DupString(const std::string &value) {
  char *copy = static_cast<char *>(std::malloc(value.size() + 1));
  if (copy == nullptr) {
    return nullptr;
  }
  std::memcpy(copy, value.data(), value.size());
  copy[value.size()] = '\0';
  return copy;
}

void SetError(char **out_error, const std::string &message) {
  if (out_error != nullptr) {
    *out_error = DupString(message);
  }
}

std::string PreeditText(const mozc::commands::Output &output) {
  if (!output.has_preedit()) {
    return std::string();
  }
  std::string text;
  const auto &preedit = output.preedit();
  for (int i = 0; i < preedit.segment_size(); ++i) {
    text.append(preedit.segment(i).value());
  }
  return text;
}

void ExtractCandidates(const mozc::commands::Output &output, int max_candidates,
                       std::vector<std::string> *values,
                       std::vector<int32_t> *ids) {
  values->clear();
  ids->clear();
  if (max_candidates <= 0) {
    return;
  }
  if (output.has_candidates() && output.candidates().candidate_size() > 0) {
    const auto &candidates = output.candidates();
    for (int i = 0; i < candidates.candidate_size(); ++i) {
      if (static_cast<int>(values->size()) >= max_candidates) {
        break;
      }
      const auto &candidate = candidates.candidate(i);
      values->push_back(candidate.value());
      ids->push_back(candidate.has_id() ? candidate.id()
                                        : static_cast<int32_t>(candidate.index()));
    }
    return;
  }
  // Live conversion may only fill all_candidate_words() for some inputs.
  if (output.has_all_candidate_words() &&
      output.all_candidate_words().candidates_size() > 0) {
    const auto &list = output.all_candidate_words();
    for (int i = 0; i < list.candidates_size(); ++i) {
      if (static_cast<int>(values->size()) >= max_candidates) {
        break;
      }
      const auto &candidate = list.candidates(i);
      values->push_back(candidate.value());
      ids->push_back(candidate.id());
    }
  }
}

// Returns the byte length of the UTF-8 sequence starting with |lead|.
size_t Utf8SequenceLength(unsigned char lead) {
  if ((lead & 0x80) == 0) return 1;
  if ((lead & 0xE0) == 0xC0) return 2;
  if ((lead & 0xF0) == 0xE0) return 3;
  if ((lead & 0xF8) == 0xF0) return 4;
  return 0;
}

std::string FormatMegabytes(long long bytes) {
  char buffer[64];
  std::snprintf(buffer, sizeof(buffer), "%.1f",
                static_cast<double>(bytes) / kBytesPerMegabyte);
  return std::string(buffer);
}

std::string JoinCandidateValues(const std::vector<std::string> &values) {
  std::string joined;
  for (size_t i = 0; i < values.size(); ++i) {
    if (i > 0) {
      joined.push_back('\n');
    }
    joined.append(values[i]);
  }
  return joined;
}

}  // namespace

struct MokoMozcEngine {
  mozc::ios::IosEngine *engine = nullptr;
  std::vector<std::string> last_candidate_values;
  std::vector<int32_t> last_candidate_ids;
  bool dictionary_ok = false;
};

namespace {

bool ConvertInternal(MokoMozcEngine *handle, const char *reading_utf8,
                     int max_candidates, std::string *out_preedit,
                     std::vector<std::string> *out_values,
                     std::vector<int32_t> *out_ids, std::string *out_error) {
  mozc::ios::IosEngine *engine = handle->engine;
  mozc::commands::Command command;

  // Clear any leftover composition. IosEngine::ResetContext returns false
  // when the context is already reset; that is not an error here.
  engine->ResetContext(&command);

  const size_t length = std::strlen(reading_utf8);
  size_t offset = 0;
  while (offset < length) {
    const unsigned char lead = static_cast<unsigned char>(reading_utf8[offset]);
    const size_t char_len = Utf8SequenceLength(lead);
    if (char_len == 0 || offset + char_len > length) {
      out_error->assign("invalid UTF-8 input");
      return false;
    }
    const std::string character(reading_utf8 + offset, char_len);
    offset += char_len;
    if (!engine->SendKey(character, &command)) {
      out_error->assign("SendKey failed");
      return false;
    }
    if (command.has_output() &&
        command.output().error_code() ==
            mozc::commands::Output::SESSION_FAILURE) {
      out_error->assign("Mozc session failure");
      return false;
    }
  }

  const mozc::commands::Output &output = command.output();
  *out_preedit = PreeditText(output);
  ExtractCandidates(output, max_candidates, out_values, out_ids);
  return true;
}

// Gate 3b: stores the output of one live-session command as the "last
// conversion" for commit / commit_ex and fills the caller's buffers.
void FillFromCommand(MokoMozcEngine *handle,
                     const mozc::commands::Command &command,
                     int max_candidates, std::string *out_preedit,
                     std::vector<std::string> *out_values,
                     std::vector<int32_t> *out_ids) {
  const mozc::commands::Output &output = command.output();
  *out_preedit = PreeditText(output);
  ExtractCandidates(output, max_candidates, out_values, out_ids);
  handle->last_candidate_values = *out_values;
  handle->last_candidate_ids = *out_ids;
}

}  // namespace

extern "C" MokoMozcEngine *moko_mozc_create(const char *data_path,
                                            char **out_status) {
  if (out_status != nullptr) {
    *out_status = nullptr;
  }
  if (data_path == nullptr || data_path[0] == '\0') {
    SetError(out_status, "mozc.data path is empty");
    return nullptr;
  }

  struct stat info;
  if (::stat(data_path, &info) != 0 || !S_ISREG(info.st_mode) ||
      info.st_size <= 0) {
    SetError(out_status,
             std::string("mozc.data not readable: ") + std::strerror(errno));
    return nullptr;
  }

  mozc::ios::IosEngine::InitMozc();

  auto *handle = new (std::nothrow) MokoMozcEngine();
  if (handle == nullptr) {
    SetError(out_status, "out of memory");
    return nullptr;
  }
  handle->engine = new (std::nothrow) mozc::ios::IosEngine(data_path);
  if (handle->engine == nullptr) {
    delete handle;
    SetError(out_status, "out of memory");
    return nullptr;
  }

  mozc::commands::Command command;
  mozc::config::Config config;
  mozc::ios::IosEngine::FillMobileConfig(&config);
  // Gate 2 keeps the engine read-only for user data: no learning persistence
  // and no history suggestions.
  config.set_incognito_mode(true);
  config.set_history_learning_level(mozc::config::Config::NO_HISTORY);
  config.set_use_history_suggest(false);

  const bool configured = handle->engine->SetConfig(config, &command) &&
                          handle->engine->SetMobileRequest("QWERTY_JA", &command) &&
                          handle->engine->CreateSession(&command);
  if (!configured) {
    delete handle->engine;
    delete handle;
    SetError(out_status, "IosEngine initialization failed");
    return nullptr;
  }

  // Probe conversion confirms the real dictionary engine answered instead of
  // IosEngine's silent MinimalEngine fallback.
  std::string preedit;
  std::string error;
  std::vector<std::string> probe_values;
  std::vector<int32_t> probe_ids;
  bool found = false;
  if (ConvertInternal(handle, "\xE3\x81\x9B\xE3\x81\xA3\xE3\x81\xA6\xE3\x81\x84",
                      /*max_candidates=*/20, &preedit, &probe_values,
                      &probe_ids, &error)) {
    for (const auto &value : probe_values) {
      if (value == "\xE8\xA8\xAD\xE5\xAE\x9A") {  // "設定"
        found = true;
        break;
      }
    }
  }
  handle->dictionary_ok = found;

  std::string status;
  if (found) {
    status = "OK (" + FormatMegabytes(static_cast<long long>(info.st_size)) +
             " MB)";
  } else {
    status = "FALLBACK (dictionary check failed)";
  }
  if (out_status != nullptr) {
    *out_status = DupString(status);
  }

  handle->engine->ResetContext(&command);
  handle->last_candidate_values.clear();
  handle->last_candidate_ids.clear();
  return handle;
}

extern "C" void moko_mozc_destroy(MokoMozcEngine *handle) {
  if (handle == nullptr) {
    return;
  }
  delete handle->engine;
  delete handle;
}

extern "C" void moko_mozc_free(void *pointer) { std::free(pointer); }

extern "C" void moko_mozc_reset(MokoMozcEngine *handle) {
  if (handle == nullptr || handle->engine == nullptr) {
    return;
  }
  mozc::commands::Command command;
  handle->engine->ResetContext(&command);
  handle->last_candidate_values.clear();
  handle->last_candidate_ids.clear();
}

extern "C" int moko_mozc_convert(MokoMozcEngine *handle,
                                 const char *reading_utf8, int max_candidates,
                                 char **out_preedit, char **out_candidates,
                                 int *out_candidate_count, char **out_error) {
  if (out_error != nullptr) {
    *out_error = nullptr;
  }
  if (out_preedit != nullptr) {
    *out_preedit = nullptr;
  }
  if (out_candidates != nullptr) {
    *out_candidates = nullptr;
  }
  if (out_candidate_count != nullptr) {
    *out_candidate_count = 0;
  }
  if (handle == nullptr || handle->engine == nullptr) {
    SetError(out_error, "engine is not initialized");
    return 0;
  }
  if (reading_utf8 == nullptr) {
    SetError(out_error, "reading is null");
    return 0;
  }

  std::string preedit;
  std::string error;
  std::vector<std::string> values;
  std::vector<int32_t> ids;
  if (!ConvertInternal(handle, reading_utf8, max_candidates, &preedit, &values,
                       &ids, &error)) {
    SetError(out_error, error);
    return 0;
  }
  handle->last_candidate_values = values;
  handle->last_candidate_ids = ids;

  std::string joined;
  for (size_t i = 0; i < values.size(); ++i) {
    if (i > 0) {
      joined.push_back('\n');
    }
    joined.append(values[i]);
  }
  if (out_preedit != nullptr) {
    *out_preedit = DupString(preedit);
  }
  if (out_candidates != nullptr) {
    *out_candidates = DupString(joined);
  }
  if (out_candidate_count != nullptr) {
    *out_candidate_count = static_cast<int>(values.size());
  }
  return 1;
}

extern "C" char *moko_mozc_commit(MokoMozcEngine *handle, int index,
                                  char **out_error) {
  if (out_error != nullptr) {
    *out_error = nullptr;
  }
  if (handle == nullptr || handle->engine == nullptr) {
    SetError(out_error, "engine is not initialized");
    return nullptr;
  }
  if (index < 0 ||
      index >= static_cast<int>(handle->last_candidate_ids.size())) {
    SetError(out_error, "candidate index out of range");
    return nullptr;
  }

  const int32_t candidate_id = handle->last_candidate_ids[index];
  mozc::commands::Command command;
  if (!handle->engine->SubmitCandidate(candidate_id, &command)) {
    SetError(out_error, "SubmitCandidate failed");
    return nullptr;
  }
  if (command.has_output() &&
      command.output().error_code() == mozc::commands::Output::SESSION_FAILURE) {
    SetError(out_error, "Mozc session failure");
    return nullptr;
  }

  std::string committed;
  if (command.has_output() && command.output().has_result()) {
    committed = command.output().result().value();
  } else {
    committed = handle->last_candidate_values[index];
  }
  handle->engine->ResetContext(&command);
  handle->last_candidate_values.clear();
  handle->last_candidate_ids.clear();
  return DupString(committed);
}

extern "C" char *moko_mozc_commit_ex(MokoMozcEngine *handle, int index,
                                     char **out_remaining_preedit,
                                     char **out_remaining_candidates,
                                     int *out_remaining_candidate_count,
                                     char **out_error) {
  if (out_error != nullptr) {
    *out_error = nullptr;
  }
  if (out_remaining_preedit != nullptr) {
    *out_remaining_preedit = nullptr;
  }
  if (out_remaining_candidates != nullptr) {
    *out_remaining_candidates = nullptr;
  }
  if (out_remaining_candidate_count != nullptr) {
    *out_remaining_candidate_count = 0;
  }
  if (handle == nullptr || handle->engine == nullptr) {
    SetError(out_error, "engine is not initialized");
    return nullptr;
  }
  if (index < 0 ||
      index >= static_cast<int>(handle->last_candidate_ids.size())) {
    SetError(out_error, "candidate index out of range");
    return nullptr;
  }

  const int32_t candidate_id = handle->last_candidate_ids[index];
  const std::string fallback_value = handle->last_candidate_values[index];
  mozc::commands::Command command;
  if (!handle->engine->SubmitCandidate(candidate_id, &command)) {
    SetError(out_error, "SubmitCandidate failed");
    return nullptr;
  }
  if (command.has_output() &&
      command.output().error_code() ==
          mozc::commands::Output::SESSION_FAILURE) {
    SetError(out_error, "Mozc session failure");
    return nullptr;
  }

  std::string committed;
  if (command.has_output() && command.output().has_result()) {
    committed = command.output().result().value();
  } else {
    committed = fallback_value;
  }

  // Multi-segment readings: SubmitCandidate commits only the focused/first
  // segment and leaves the rest of the reading composing in Mozc's context
  // (output.preedit and output.candidates describe what remains). Keep that
  // context alive instead of resetting it, and hand the remainder back so
  // the keyboard can keep converting the rest of the sentence.
  std::string remaining_preedit;
  std::vector<std::string> remaining_values;
  std::vector<int32_t> remaining_ids;
  if (command.has_output()) {
    remaining_preedit = PreeditText(command.output());
    ExtractCandidates(command.output(), kRemainingMaxCandidates,
                      &remaining_values, &remaining_ids);
  }

  if (remaining_preedit.empty()) {
    // Nothing left composing: reset the context like moko_mozc_commit does.
    handle->last_candidate_values.clear();
    handle->last_candidate_ids.clear();
    mozc::commands::Command reset_command;
    handle->engine->ResetContext(&reset_command);
  } else {
    // The remaining candidate list becomes the last conversion for a
    // following moko_mozc_commit_ex() call.
    handle->last_candidate_values = remaining_values;
    handle->last_candidate_ids = remaining_ids;
  }

  const std::string joined = JoinCandidateValues(remaining_values);
  if (out_remaining_preedit != nullptr) {
    *out_remaining_preedit = DupString(remaining_preedit);
  }
  if (out_remaining_candidates != nullptr) {
    *out_remaining_candidates = DupString(joined);
  }
  if (out_remaining_candidate_count != nullptr) {
    *out_remaining_candidate_count = static_cast<int>(remaining_values.size());
  }
  return DupString(committed);
}

extern "C" int moko_mozc_input(MokoMozcEngine *handle,
                               const char *text_utf8, int max_candidates,
                               char **out_preedit, char **out_candidates,
                               int *out_candidate_count, char **out_error) {
  if (out_error != nullptr) {
    *out_error = nullptr;
  }
  if (out_preedit != nullptr) {
    *out_preedit = nullptr;
  }
  if (out_candidates != nullptr) {
    *out_candidates = nullptr;
  }
  if (out_candidate_count != nullptr) {
    *out_candidate_count = 0;
  }
  if (handle == nullptr || handle->engine == nullptr) {
    SetError(out_error, "engine is not initialized");
    return 0;
  }
  if (text_utf8 == nullptr) {
    SetError(out_error, "text is null");
    return 0;
  }

  mozc::commands::Command command;
  const size_t length = std::strlen(text_utf8);
  size_t offset = 0;
  while (offset < length) {
    const unsigned char lead = static_cast<unsigned char>(text_utf8[offset]);
    const size_t char_len = Utf8SequenceLength(lead);
    if (char_len == 0 || offset + char_len > length) {
      SetError(out_error, "invalid UTF-8 input");
      return 0;
    }
    const std::string character(text_utf8 + offset, char_len);
    offset += char_len;
    // Sends the Unicode code point as a key event with the session's current
    // input mode (HIRAGANA for the QWERTY_JA mobile request), like Android.
    if (!handle->engine->SendKey(character, &command)) {
      SetError(out_error, "SendKey failed");
      return 0;
    }
    if (command.has_output() &&
        command.output().error_code() ==
            mozc::commands::Output::SESSION_FAILURE) {
      SetError(out_error, "Mozc session failure");
      return 0;
    }
  }

  std::string preedit;
  std::vector<std::string> values;
  std::vector<int32_t> ids;
  FillFromCommand(handle, command, max_candidates, &preedit, &values, &ids);
  const std::string joined = JoinCandidateValues(values);
  if (out_preedit != nullptr) {
    *out_preedit = DupString(preedit);
  }
  if (out_candidates != nullptr) {
    *out_candidates = DupString(joined);
  }
  if (out_candidate_count != nullptr) {
    *out_candidate_count = static_cast<int>(values.size());
  }
  return 1;
}

extern "C" int moko_mozc_backspace(MokoMozcEngine *handle,
                                   int max_candidates, char **out_preedit,
                                   char **out_candidates,
                                   int *out_candidate_count,
                                   char **out_error) {
  if (out_error != nullptr) {
    *out_error = nullptr;
  }
  if (out_preedit != nullptr) {
    *out_preedit = nullptr;
  }
  if (out_candidates != nullptr) {
    *out_candidates = nullptr;
  }
  if (out_candidate_count != nullptr) {
    *out_candidate_count = 0;
  }
  if (handle == nullptr || handle->engine == nullptr) {
    SetError(out_error, "engine is not initialized");
    return 0;
  }

  mozc::commands::Command command;
  if (!handle->engine->SendSpecialKey(mozc::commands::KeyEvent::BACKSPACE,
                                      &command)) {
    SetError(out_error, "SendSpecialKey failed");
    return 0;
  }
  if (command.has_output() &&
      command.output().error_code() == mozc::commands::Output::SESSION_FAILURE) {
    SetError(out_error, "Mozc session failure");
    return 0;
  }

  std::string preedit;
  std::vector<std::string> values;
  std::vector<int32_t> ids;
  FillFromCommand(handle, command, max_candidates, &preedit, &values, &ids);
  const std::string joined = JoinCandidateValues(values);
  if (out_preedit != nullptr) {
    *out_preedit = DupString(preedit);
  }
  if (out_candidates != nullptr) {
    *out_candidates = DupString(joined);
  }
  if (out_candidate_count != nullptr) {
    *out_candidate_count = static_cast<int>(values.size());
  }
  return 1;
}
