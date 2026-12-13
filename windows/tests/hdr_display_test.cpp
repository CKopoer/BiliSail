#include "../runner/hdr_display.h"

#include <cassert>
#include <iostream>
#include <utility>

namespace {
using namespace std::chrono_literals;
using hdr::Display;
using hdr::Sessions;

std::vector<std::pair<UINT32, bool>> writes;
bool succeed = true;

bool Record(const Display& display, bool enabled) {
  writes.emplace_back(display.target, enabled);
  return succeed;
}

void HandoffAndMove() {
  Sessions sessions;
  const Sessions::Time now{};
  Display a{L"A", L"monitor1", {}, 1, true, false, true};
  Display b{L"B", L"monitor2", {}, 2, false, false, true};
  writes.clear();
  sessions.Update({a, b}, {L"A"}, now, Record);
  assert(sessions.ExpectsHdr(L"A") && !sessions.ExpectsHdr(L"B"));
  a.enabled = true;
  assert(sessions.Update({}, {L"A"}, now + 500ms, Record) ==
         Sessions::Time::max());
  sessions.Update({a, b}, {}, now + 1s, Record);
  sessions.Update({a, b}, {L"A"}, now + 1200ms, Record);
  sessions.Update({a, b}, {L"A", L"B"}, now + 2s, Record);
  b.enabled = true;
  assert(writes.size() == 2);
  assert(writes[0] == std::make_pair(1u, true));
  assert(writes[1] == std::make_pair(2u, true));
  const auto due = sessions.Update({a, b}, {L"B"}, now + 3s, Record);
  assert(writes.size() == 2 && due > now + 3s);
  a.target = 7;  // Re-enumerated while switching outputs.
  sessions.Update({a, b}, {L"B"}, due, Record);
  assert(writes.size() == 3 && writes.back() == std::make_pair(7u, false));
  sessions.Update({a, b}, {}, due, Record, true);
  assert(writes.size() == 4 && writes.back() == std::make_pair(2u, false));
  assert(sessions.empty());
}

void UserChoiceAndPolicy() {
  Sessions sessions;
  const Sessions::Time now{};
  Display a{L"A", L"original", {}, 1, true, true, true};
  Display b{L"B", L"manual", {}, 2, true, false, true};
  Display c{L"C", L"restricted", {}, 3, true, false, false};
  const std::set<std::wstring> wanted{L"A", L"B", L"C"};
  writes.clear();
  sessions.Update({a, b, c}, wanted, now, Record);
  b.enabled = true;
  sessions.Update({a, b, c}, wanted, now + 1s, Record);
  a.enabled = b.enabled = false;
  sessions.Update({a, b, c}, wanted, now + 2s, Record);
  assert(!sessions.ExpectsHdr(L"B"));
  a.enabled = b.enabled = true;
  sessions.Update({a, b, c}, wanted, now + 3s, Record);
  sessions.Update({a, b, c}, {}, now + 4s, Record, true);
  assert(writes.size() == 1 && writes.front() == std::make_pair(2u, true));
}

void DriverAndRemoval() {
  Sessions sessions;
  const Sessions::Time now{};
  Display display{L"A", L"original", {}, 1, false, false, true};
  writes.clear();
  succeed = false;
  sessions.Update({display}, {L"A"}, now, Record);
  sessions.Update({display}, {L"A"}, now + 1s, Record);
  sessions.Update({display}, {}, now + 2s, Record, true);
  assert(writes.size() == 1);
  succeed = true;
  sessions.Update({display}, {L"A"}, now + 3s, Record);
  const auto due = sessions.Update({}, {}, now + 4s, Record);
  Display replacement{L"A", L"replacement", {}, 1, false, true, true};
  const auto retry = sessions.Update({replacement}, {}, due, Record);
  assert(writes.size() == 2 && retry > due);
  display.enabled = true;
  sessions.Update({display}, {}, retry, Record);
  assert(writes.size() == 3 && writes.back() == std::make_pair(1u, false));
}
}  // namespace

int main() {
  HandoffAndMove();
  UserChoiceAndPolicy();
  DriverAndRemoval();
  std::cout << "HDR display session tests passed.\n";
}
