#ifndef RUNNER_HDR_DISPLAY_H_
#define RUNNER_HDR_DISPLAY_H_

#include <windows.h>

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

namespace hdr {

struct Display {
  std::wstring source;
  std::wstring path;
  LUID adapter{};
  UINT32 target{};
  bool modern = false;
  bool enabled = false;
  bool can_enable = false;
};

// A device path identifies the monitor across GDI display renumbering.
// Adapter/target IDs are resolved afresh before restoring a monitor.
class Sessions {
 public:
  using Clock = std::chrono::steady_clock;
  using Time = Clock::time_point;
  using SetHdr = bool (*)(const Display&, bool);

  Time Update(const std::vector<Display>& displays,
              const std::set<std::wstring>& wanted, Time now, SetHdr set_hdr,
              bool closing = false);
  bool ExpectsHdr(const std::wstring& source) const;
  bool empty() const { return sessions_.empty(); }

 private:
  struct Session {
    std::wstring source;
    bool owned = false;
    bool confirmed = false;
    Time release_at = Time::max();
    int retries = 0;
  };
  std::map<std::wstring, Session> sessions_;
};

// Driver calls can stall during a mode change. Only pass display names and
// demand to the worker, never Flutter objects, window pointers or mpv handles.
class DisplayController {
 public:
  DisplayController();
  ~DisplayController();
  bool Request(int64_t owner, HWND view);
  void Release(int64_t owner);
  void Refresh();

 private:
  void Run();
  std::mutex mutex_;
  std::condition_variable wake_;
  std::map<int64_t, std::wstring> requests_;
  std::map<std::wstring, bool> pending_;
  bool dirty_ = false;
  bool closing_ = false;
  std::thread worker_;
};
}  // namespace hdr

#endif  // RUNNER_HDR_DISPLAY_H_
