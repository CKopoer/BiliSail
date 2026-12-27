#include "install_actions.h"

#include <shlobj.h>
#include <shlwapi.h>
#include <wrl/client.h>

#include <memory>
#include <string>

namespace install_actions {
namespace {
using Microsoft::WRL::ComPtr;
using std::filesystem::path;
constexpr wchar_t kDescription[] = L"BiliSail 哔帆";

path DesktopLink() {
  PWSTR raw = nullptr;
  const auto result = SHGetKnownFolderPath(FOLDERID_Desktop, KF_FLAG_DEFAULT,
                                           nullptr, &raw);
  const std::unique_ptr<wchar_t, decltype(&CoTaskMemFree)> desktop(
      raw, CoTaskMemFree);
  if (FAILED(result)) return {};
  return path(desktop.get()) / L"BiliSail.lnk";
}

bool MatchesLink(IShellLinkW* link, const path& shortcut,
                 const path& executable) {
  ComPtr<IPersistFile> file;
  wchar_t target[32768]{}, description[MAX_PATH]{}, arguments[MAX_PATH]{};
  return SUCCEEDED(link->QueryInterface(IID_PPV_ARGS(&file))) &&
         SUCCEEDED(file->Load(shortcut.c_str(), STGM_READ)) &&
         link->GetPath(target, ARRAYSIZE(target), nullptr, SLGP_RAWPATH) == S_OK &&
         _wcsicmp(target, executable.c_str()) == 0 &&
         SUCCEEDED(link->GetDescription(description, ARRAYSIZE(description))) &&
         wcscmp(description, kDescription) == 0 &&
         SUCCEEDED(link->GetArguments(arguments, ARRAYSIZE(arguments))) &&
         !*arguments;
}

bool CreateShortcut(const path& executable) {
  const auto shortcut = DesktopLink();
  ComPtr<IShellLinkW> link;
  if (shortcut.empty() ||
      FAILED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&link)))) return false;
  if (GetFileAttributesW(shortcut.c_str()) != INVALID_FILE_ATTRIBUTES) {
    return MatchesLink(link.Get(), shortcut, executable);
  }

  ComPtr<IPersistStream> persist;
  if (FAILED(link->SetPath(executable.c_str())) ||
      FAILED(link->SetWorkingDirectory(executable.parent_path().c_str())) ||
      FAILED(link->SetDescription(kDescription)) ||
      FAILED(link.As(&persist))) return false;

  // An existing desktop item must never be truncated, even on a racing save.
  ComPtr<IStream> stream;
  if (FAILED(SHCreateStreamOnFileEx(
          shortcut.c_str(), STGM_WRITE | STGM_SHARE_EXCLUSIVE | STGM_FAILIFTHERE,
          FILE_ATTRIBUTE_NORMAL, TRUE, nullptr, &stream))) return false;
  const bool saved = SUCCEEDED(persist->Save(stream.Get(), TRUE)) &&
                     SUCCEEDED(stream->Commit(STGC_DEFAULT));
  stream.Reset();
  if (!saved) DeleteFileW(shortcut.c_str());
  return saved;
}

bool Launch(const path& executable) {
  auto command = L"\"" + executable.wstring() + L"\"";
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process{};
  if (!CreateProcessW(executable.c_str(), command.data(), nullptr, nullptr,
                      FALSE, 0, nullptr, executable.parent_path().c_str(),
                      &startup, &process)) return false;
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return true;
}
}  // namespace

void Finish(HWND owner, const path& folder, Options options) {
  if (!options.desktop_shortcut && !options.launch) return;
  const auto executable = folder / L"bilisail.exe";
  std::error_code error;
  if (!folder.is_absolute() ||
      !std::filesystem::is_regular_file(executable, error)) {
    MessageBoxW(owner, L"未找到已安装的哔帆程序，请检查安装目录。",
                kDescription, MB_OK | MB_ICONWARNING);
    return;
  }
  if (options.desktop_shortcut && !CreateShortcut(executable)) {
    MessageBoxW(owner, L"无法创建桌面快捷方式，请检查是否有同名文件或桌面写入权限。",
                kDescription, MB_OK | MB_ICONWARNING);
  }
  if (options.launch && !Launch(executable)) {
    MessageBoxW(owner, L"未能打开哔帆，请从开始菜单手动打开。",
                kDescription, MB_OK | MB_ICONWARNING);
  }
}

void RemoveShortcut(const path& folder) {
  if (!folder.is_absolute()) return;
  const auto shortcut = DesktopLink();
  ComPtr<IShellLinkW> link;
  if (!shortcut.empty() &&
      SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                 IID_PPV_ARGS(&link))) &&
      MatchesLink(link.Get(), shortcut, folder / L"bilisail.exe")) {
    DeleteFileW(shortcut.c_str());
  }
}
}  // namespace install_actions
