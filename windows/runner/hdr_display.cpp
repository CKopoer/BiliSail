#include "hdr_display.h"

#include <algorithm>
#include <utility>

namespace hdr {
using namespace std::chrono_literals;
namespace {
bool ReadColor(Display& display) {
#if defined(NTDDI_WIN11_GA) && NTDDI_VERSION >= NTDDI_WIN11_GA
  // Prefer the HDR-specific Windows 11 API. Advanced Color can also mean
  // wide gamut SDR. Respect a user preference even when temporarily inactive.
  DISPLAYCONFIG_GET_ADVANCED_COLOR_INFO_2 color{};
  color.header = {DISPLAYCONFIG_DEVICE_INFO_GET_ADVANCED_COLOR_INFO_2,
                  sizeof(color), display.adapter, display.target};
  const auto status = DisplayConfigGetDeviceInfo(&color.header);
  if (status == ERROR_SUCCESS) {
    display.modern = true;
    display.enabled =
        color.highDynamicRangeUserEnabled ||
        color.activeColorMode == DISPLAYCONFIG_ADVANCED_COLOR_MODE_HDR;
    display.can_enable =
        color.highDynamicRangeSupported && !color.advancedColorLimitedByPolicy;
    return true;
  }
  if (status != ERROR_INVALID_PARAMETER && status != ERROR_NOT_SUPPORTED)
    return false;
#endif
  DISPLAYCONFIG_GET_ADVANCED_COLOR_INFO legacy{};
  legacy.header = {DISPLAYCONFIG_DEVICE_INFO_GET_ADVANCED_COLOR_INFO,
                   sizeof(legacy), display.adapter, display.target};
  if (DisplayConfigGetDeviceInfo(&legacy.header) != ERROR_SUCCESS ||
      legacy.wideColorEnforced)
    return false;
  display.enabled = legacy.advancedColorEnabled;
  display.can_enable =
      legacy.advancedColorSupported && !legacy.advancedColorForceDisabled;
  return true;
}

bool SetHdr(const Display& display, bool enable) {
#if defined(NTDDI_WIN11_GA) && NTDDI_VERSION >= NTDDI_WIN11_GA
  if (display.modern) {
    DISPLAYCONFIG_SET_HDR_STATE state{};
    state.header = {DISPLAYCONFIG_DEVICE_INFO_SET_HDR_STATE, sizeof(state),
                    display.adapter, display.target};
    state.enableHdr = enable;
    return DisplayConfigSetDeviceInfo(&state.header) == ERROR_SUCCESS;
  }
#endif
  DISPLAYCONFIG_SET_ADVANCED_COLOR_STATE legacy{};
  legacy.header = {DISPLAYCONFIG_DEVICE_INFO_SET_ADVANCED_COLOR_STATE,
                   sizeof(legacy), display.adapter, display.target};
  legacy.enableAdvancedColor = enable;
  return DisplayConfigSetDeviceInfo(&legacy.header) == ERROR_SUCCESS;
}

std::vector<Display> ActiveDisplays() {
  UINT32 count{}, modes{};
  std::vector<DISPLAYCONFIG_PATH_INFO> paths;
  for (int attempt = 0; attempt < 3; ++attempt) {
    if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &count, &modes) !=
        ERROR_SUCCESS)
      return {};
    paths.resize(count);
    std::vector<DISPLAYCONFIG_MODE_INFO> buffer(modes);
    const auto status =
        QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &count, paths.data(), &modes,
                           buffer.data(), nullptr);
    if (status == ERROR_INSUFFICIENT_BUFFER && attempt < 2) continue;
    if (status != ERROR_SUCCESS) return {};
    paths.resize(count);
    break;
  }
  std::vector<Display> displays;
  for (const auto& path : paths) {
    const auto& src = path.sourceInfo;
    const auto& dst = path.targetInfo;
    // A cloned desktop has no single target for this window.
    if (std::count_if(paths.begin(), paths.end(), [&](const auto& other) {
          const auto& source = other.sourceInfo;
          return source.id == src.id &&
                 source.adapterId.LowPart == src.adapterId.LowPart &&
                 source.adapterId.HighPart == src.adapterId.HighPart;
        }) != 1)
      continue;
    DISPLAYCONFIG_SOURCE_DEVICE_NAME name{};
    name.header = {DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME, sizeof(name),
                   src.adapterId, src.id};
    DISPLAYCONFIG_TARGET_DEVICE_NAME monitor{};
    monitor.header = {DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME,
                      sizeof(monitor), dst.adapterId, dst.id};
    if (DisplayConfigGetDeviceInfo(&name.header) != ERROR_SUCCESS ||
        DisplayConfigGetDeviceInfo(&monitor.header) != ERROR_SUCCESS ||
        !monitor.monitorDevicePath[0])
      continue;
    Display display{name.viewGdiDeviceName, monitor.monitorDevicePath,
                    dst.adapterId, dst.id};
    if (ReadColor(display)) displays.push_back(std::move(display));
  }
  return displays;
}
}  // namespace

Sessions::Time Sessions::Update(const std::vector<Display>& displays,
                                const std::set<std::wstring>& wanted, Time now,
                                SetHdr set_hdr, bool closing) {
  std::set<std::wstring> active;
  for (const auto& display : displays) {
    if (closing || !wanted.count(display.source)) continue;
    active.insert(display.path);
    auto [it, first] = sessions_.try_emplace(display.path);
    auto& session = it->second;
    session.source = display.source;
    session.release_at = Time::max();
    session.retries = 0;
    if (first && !display.enabled && display.can_enable &&
        set_hdr(display, true)) {
      session.owned = true;
    } else if (session.owned && display.enabled) {
      session.confirmed = true;
    } else if (session.confirmed && !display.enabled) {
      // A user turning HDR off wins for the rest of this presentation.
      session.owned = false;
    }
  }
  auto next = Time::max();
  for (auto it = sessions_.begin(); it != sessions_.end();) {
    auto& session = it->second;
    if (active.count(it->first)) {
      ++it;
      continue;
    }
    const auto display = std::find_if(
        displays.begin(), displays.end(),
        [&](const Display& item) { return item.path == it->first; });
    if (!closing && display == displays.end() && wanted.count(session.source)) {
      // Display enumeration can transiently fail during a mode change. Keep
      // the original ownership until the view actually leaves this output.
      ++it;
      continue;
    }
    if (display != displays.end() && !display->enabled && session.confirmed)
      session.owned = false;
    // Bridge a fullscreen handoff or adjacent HDR sources on the same monitor.
    if (session.release_at == Time::max()) session.release_at = now + 800ms;
    if (closing || now >= session.release_at) {
      const bool restored =
          !session.owned || (display != displays.end() &&
                             (!display->enabled || set_hdr(*display, false)));
      if (restored || closing || ++session.retries > 2) {
        it = sessions_.erase(it);
        continue;
      }
      session.release_at = now + 500ms;
    }
    next = std::min(next, session.release_at);
    ++it;
  }
  return next;
}

bool Sessions::ExpectsHdr(const std::wstring& source) const {
  return std::any_of(
      sessions_.begin(), sessions_.end(), [&](const auto& entry) {
        return entry.second.source == source && entry.second.owned;
      });
}

DisplayController::DisplayController() : worker_([this] { Run(); }) {}

DisplayController::~DisplayController() {
  {
    std::lock_guard lock(mutex_);
    closing_ = true;
    wake_.notify_one();
  }
  // A display change can send synchronous messages to the platform thread.
  const HANDLE thread = worker_.native_handle();
  while (MsgWaitForMultipleObjects(1, &thread, FALSE, INFINITE,
                                   QS_SENDMESSAGE) == WAIT_OBJECT_0 + 1) {
    MSG message{};
    PeekMessageW(&message, nullptr, 0, 0, PM_NOREMOVE);
  }
  worker_.join();
}

bool DisplayController::Request(int64_t owner, HWND view) {
  MONITORINFOEXW monitor{};
  monitor.cbSize = sizeof(monitor);
  if (!view || !GetMonitorInfoW(MonitorFromWindow(view, MONITOR_DEFAULTTONULL),
                                &monitor)) {
    Release(owner);
    return false;
  }
  std::lock_guard lock(mutex_);
  requests_[owner] = monitor.szDevice;
  dirty_ = true;
  wake_.notify_one();
  const auto it = pending_.find(monitor.szDevice);
  return it == pending_.end() || it->second;
}

void DisplayController::Release(int64_t owner) {
  std::lock_guard lock(mutex_);
  if (requests_.erase(owner)) {
    dirty_ = true;
    wake_.notify_one();
  }
}

void DisplayController::Refresh() {
  std::lock_guard lock(mutex_);
  if (!requests_.empty()) {
    dirty_ = true;
    wake_.notify_one();
  }
}

void DisplayController::Run() {
  Sessions sessions;
  auto next = Sessions::Time::max();
  std::unique_lock lock(mutex_);
  for (;;) {
    wake_.wait_until(lock, next, [this] { return dirty_ || closing_; });
    if (closing_ && sessions.empty()) return;
    lock.unlock();
    const auto displays = ActiveDisplays();
    lock.lock();
    // A view can disappear or move while the driver enumerates displays.
    const bool closing = closing_;
    dirty_ = false;
    std::set<std::wstring> wanted;
    if (!closing) {
      for (const auto& request : requests_) wanted.insert(request.second);
    }
    lock.unlock();
    next = sessions.Update(displays, wanted, Sessions::Clock::now(), SetHdr,
                           closing);
    if (closing) return;
    lock.lock();
    pending_.clear();
    for (const auto& source : wanted)
      pending_[source] = sessions.ExpectsHdr(source);
  }
}
}  // namespace hdr
