#pragma once

#include <windows.h>

#include <filesystem>

namespace install_actions {
struct Options {
  bool desktop_shortcut;
  bool launch;
};

void Finish(HWND owner, const std::filesystem::path& folder, Options options);
void RemoveShortcut(const std::filesystem::path& folder);
}  // namespace install_actions
