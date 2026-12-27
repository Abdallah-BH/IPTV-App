// Added for IPTV App; not part of the original media_kit.
#include "frame_pacer.h"

#include <dwmapi.h>

#include <cmath>

#pragma comment(lib, "dwmapi.lib")

#ifndef CREATE_WAITABLE_TIMER_HIGH_RESOLUTION
#define CREATE_WAITABLE_TIMER_HIGH_RESOLUTION 0x00000002
#endif

namespace {
constexpr size_t kMaxHistory = 5 * 20000;
}

FramePacer::FramePacer() {
  timer_ = ::CreateWaitableTimerExW(nullptr, nullptr,
                                    CREATE_WAITABLE_TIMER_HIGH_RESOLUTION,
                                    TIMER_ALL_ACCESS);
  if (timer_ == nullptr) {
    timer_ = ::CreateWaitableTimerW(nullptr, FALSE, nullptr);
  }
  UpdateRefreshRate();
}

FramePacer::~FramePacer() {
  if (timer_ != nullptr) {
    ::CloseHandle(timer_);
  }
}

int64_t FramePacer::Now() {
  static const int64_t frequency = [] {
    LARGE_INTEGER value;
    ::QueryPerformanceFrequency(&value);
    return static_cast<int64_t>(value.QuadPart);
  }();
  LARGE_INTEGER count;
  ::QueryPerformanceCounter(&count);
  const int64_t ticks = static_cast<int64_t>(count.QuadPart);
  return ticks / frequency * 1000000000 +
         ticks % frequency * 1000000000 / frequency;
}

int64_t FramePacer::ScreenPosition() {
  DWM_TIMING_INFO info = {};
  info.cbSize = sizeof(info);
  if (::DwmGetCompositionTimingInfo(nullptr, &info) != S_OK ||
      info.qpcRefreshPeriod == 0) {
    return -1;
  }
  LARGE_INTEGER count;
  ::QueryPerformanceCounter(&count);
  const auto period = static_cast<double>(info.qpcRefreshPeriod);
  const auto blank = static_cast<int64_t>(info.qpcVBlank);
  if (last_blank_ != 0) {
    blanks_ += std::llround(static_cast<double>(blank - last_blank_) / period);
  }
  last_blank_ = blank;
  // The vertical blank it knows of may also lie ahead.
  return 1000000 + blanks_ * 1000 +
         std::llround((static_cast<int64_t>(count.QuadPart) - blank) * 1000.0 /
                      period);
}

bool FramePacer::UpdateRefreshRate() {
  // The same source and rounding as Flutter's own clock.
  DWM_TIMING_INFO info = {};
  info.cbSize = sizeof(info);
  if (::DwmGetCompositionTimingInfo(nullptr, &info) != S_OK ||
      info.rateRefresh.uiNumerator == 0 ||
      info.rateRefresh.uiDenominator == 0) {
    return false;
  }
  const auto interval =
      static_cast<int64_t>(info.rateRefresh.uiDenominator * 1000000000.0 /
                           info.rateRefresh.uiNumerator);
  if (interval < 1000000) {
    return false;
  }
  std::lock_guard<std::mutex> lock(mutex_);
  if (interval == interval_) {
    return false;
  }
  interval_ = interval;
  grid_ = 0;
  last_slot_ = 0;
  history_.clear();
  return true;
}

double FramePacer::refresh_rate() {
  std::lock_guard<std::mutex> lock(mutex_);
  return 1e9 / static_cast<double>(interval_);
}

void FramePacer::FrameDrawn() {
  const int64_t now = Now();
  std::lock_guard<std::mutex> lock(mutex_);
  frame_ += 1;
  meant_ = slots_;
  const int64_t since = now - grid_;
  drawn_ = (since % interval_ + interval_) % interval_ * 1000 / interval_;
}

void FramePacer::FramePickedUp() {
  const int64_t now = Now();
  std::lock_guard<std::mutex> lock(mutex_);
  const int64_t screen = ScreenPosition();
  if (grid_ == 0) {
    grid_ = now;
  } else {
    const int64_t steps = std::llround(static_cast<double>(now - grid_) /
                                       static_cast<double>(interval_));
    const int64_t expected = grid_ + steps * interval_;
    // Single pick-ups come a little late at times; follow their average.
    grid_ = expected + (now - expected) / 20;
    refresh_ += steps;
  }
  if (history_.size() < kMaxHistory) {
    history_.push_back(refresh_);
    history_.push_back(frame_);
    history_.push_back(screen);
    history_.push_back(meant_);
    history_.push_back(drawn_);
  }
}

void FramePacer::WaitForSlot() {
  int64_t slot;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    const int64_t now = Now();
    if (grid_ == 0) {
      // Nothing was picked up yet: any steady grid will do.
      slot = last_slot_ == 0 ? now : last_slot_ + interval_;
      if (slot < now) {
        slot = now;
      }
    } else {
      const int64_t base = grid_ + interval_ / 4;
      const auto steps = static_cast<int64_t>(
          std::ceil(static_cast<double>(now - base) /
                    static_cast<double>(interval_)));
      slot = base + steps * interval_;
      if (slot < last_slot_ + interval_ / 2) {
        slot += interval_;
      }
    }
    // Whatever happened to the clocks, never hold playback up for long.
    if (slot > now + 2 * interval_) {
      slot = now + interval_;
    }
    last_slot_ = slot;
    slots_ += 1;
  }
  const int64_t wait = slot - Now();
  if (wait <= 0 || timer_ == nullptr) {
    return;
  }
  LARGE_INTEGER due;
  due.QuadPart = -(wait / 100);
  if (::SetWaitableTimer(timer_, &due, 0, nullptr, nullptr, FALSE)) {
    ::WaitForSingleObject(timer_, 100);
  }
}

std::vector<int64_t> FramePacer::TakeHistory() {
  std::lock_guard<std::mutex> lock(mutex_);
  std::vector<int64_t> result;
  result.swap(history_);
  return result;
}
