#include "app_update.h"

#include <windows.h>
#include <appmodel.h>
#include <msi.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <softpub.h>
#include <wintrust.h>
#include <winrt/Windows.ApplicationModel.h>
#include <winrt/Windows.Foundation.h>
#include <flutter/standard_method_codec.h>

#include <string>

namespace {
using flutter::EncodableValue;

std::string Installation() {
  using namespace winrt::Windows::ApplicationModel;
  UINT32 length = 0;
  if (GetCurrentPackageFullName(&length, nullptr) != APPMODEL_ERROR_NO_PACKAGE) {
    try {
      const auto package = Package::Current();
      if (package.SignatureKind() == PackageSignatureKind::Developer &&
          package.Id().FamilyName() == L"JerryHsu.BiliSail_e5wcspfxwa6kj") {
        return "msix";
      }
    } catch (const winrt::hresult_error&) {
      // An unidentified packaged process must never switch to a WiX install.
    }
    return "managed";
  }

  wchar_t folder[32768] = {};
  DWORD bytes = sizeof(folder);
  wchar_t exe[32768] = {};
  if (RegGetValueW(HKEY_LOCAL_MACHINE, L"Software\\BiliSail\\Installer",
                   L"InstallFolder", RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY,
                   nullptr, folder, &bytes) != ERROR_SUCCESS ||
      !GetModuleFileNameW(nullptr, exe, ARRAYSIZE(exe))) return "unpackaged";
  std::wstring installed(folder);
  if (installed.empty()) return "unpackaged";
  if (installed.back() != L'\\') installed += L'\\';
  if (_wcsicmp((installed + L"bilisail.exe").c_str(), exe) != 0) return "unpackaged";

  // Burn hides the same MSI that is visible for standalone installs.
  constexpr auto upgrade = L"{BA1B4BF9-F727-42A7-A69C-0FCFD1FDA365}";
  wchar_t product[39] = {}, other[39] = {};
  if (MsiEnumRelatedProductsW(upgrade, 0, 0, product) != ERROR_SUCCESS ||
      MsiEnumRelatedProductsW(upgrade, 0, 1, other) != ERROR_NO_MORE_ITEMS) {
    return "unpackaged";
  }
  const auto key = std::wstring(
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\") + product;
  DWORD installer = 0, hidden = 0;
  bytes = sizeof(DWORD);
  constexpr DWORD flags = RRF_RT_REG_DWORD | RRF_SUBKEY_WOW6464KEY;
  if (RegGetValueW(HKEY_LOCAL_MACHINE, key.c_str(), L"WindowsInstaller",
                   flags, nullptr, &installer, &bytes) != ERROR_SUCCESS ||
      installer != 1) return "unpackaged";
  const auto status = RegGetValueW(HKEY_LOCAL_MACHINE, key.c_str(),
                                 L"SystemComponent", flags, nullptr, &hidden, &bytes);
  if (status == ERROR_FILE_NOT_FOUND) return "msi";
  if (status != ERROR_SUCCESS) return "unpackaged";
  return hidden == 1 ? "exe" : "msi";
}

bool TrustedInstaller(const std::wstring& path) {
  WINTRUST_FILE_INFO file{};
  file.cbStruct = sizeof(file);
  file.pcwszFilePath = path.c_str();
  WINTRUST_DATA data{};
  data.cbStruct = sizeof(data);
  data.dwUIChoice = WTD_UI_NONE;
  data.dwUnionChoice = WTD_CHOICE_FILE;
  data.pFile = &file;
  data.dwStateAction = WTD_STATEACTION_VERIFY;
  data.dwProvFlags = WTD_CACHE_ONLY_URL_RETRIEVAL;
  GUID policy = WINTRUST_ACTION_GENERIC_VERIFY_V2;
  bool trusted = false;
  if (WinVerifyTrust(nullptr, &policy, &data) == ERROR_SUCCESS) {
    auto* provider = WTHelperProvDataFromStateData(data.hWVTStateData);
    auto* signer = provider ? WTHelperGetProvSignerFromChain(provider, 0, FALSE, 0) : nullptr;
    auto* leaf = signer ? WTHelperGetProvCertFromChain(signer, 0) : nullptr;
    wchar_t subject[256] = {};
    if (leaf && leaf->pCert && CertGetNameStringW(
            leaf->pCert, CERT_NAME_ATTR_TYPE, 0, const_cast<char*>(szOID_COMMON_NAME),
            subject, ARRAYSIZE(subject)) > 1) {
      trusted = wcscmp(subject, L"D34F8E82-088B-4DC8-9296-620B8683A539") == 0;
    }
  }
  data.dwStateAction = WTD_STATEACTION_CLOSE;
  WinVerifyTrust(nullptr, &policy, &data);
  return trusted;
}
}  // namespace

std::unique_ptr<flutter::MethodChannel<EncodableValue>>
RegisterAppUpdate(flutter::BinaryMessenger* messenger) {
  auto channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "bilisail/app_update", &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "installation") {
      result->Success(EncodableValue(Installation()));
    } else if (call.method_name() == "openMsix" && call.arguments()) {
      const auto* path = std::get_if<std::string>(call.arguments());
      if (!path || path->find('\0') != std::string::npos ||
          Installation() != "msix") {
        result->Success(EncodableValue(false));
        return;
      }
      const std::wstring file(winrt::to_hstring(*path).c_str());
      if (PathIsRelativeW(file.c_str()) ||
          _wcsicmp(PathFindExtensionW(file.c_str()), L".msix") != 0) {
        result->Success(EncodableValue(false));
        return;
      }
      if (!TrustedInstaller(file)) {
        result->Error("untrusted", "MSIX signature or publisher check failed.");
        return;
      }
      SHELLEXECUTEINFOW info{};
      info.cbSize = sizeof(info);
      info.fMask = SEE_MASK_FLAG_NO_UI;
      info.lpVerb = L"open";
      info.lpFile = file.c_str();
      info.nShow = SW_SHOWNORMAL;
      result->Success(EncodableValue(ShellExecuteExW(&info) != FALSE));
    } else if (call.method_name() == "verify" && call.arguments()) {
      const auto* path = std::get_if<std::string>(call.arguments());
      result->Success(EncodableValue(path && TrustedInstaller(winrt::to_hstring(*path).c_str())));
    } else {
      result->NotImplemented();
    }
  });
  return channel;
}
