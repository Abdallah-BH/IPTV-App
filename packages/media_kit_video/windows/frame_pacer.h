// Added for IPTV App; not part of the original media_kit.
//
// Lines finished video frames up with the moments at which Flutter picks one
// up. On Windows Flutter draws on a clock of its own. Without this a frame that
// is finished right around such a moment is sometimes shown one refresh early
// and sometimes one late, which is visible as a short stutter every time the
// two clocks slide past each other.
#ifndef FRAME_PACER_H_
#define FRAME_PACER_H_

#include <Windows.h>

#include <cstdint>
#include <mutex>
#include <vector>

class FramePacer {
 public:
  FramePacer();
  ~FramePacer();

  FramePacer(const FramePacer&) = delete;
  FramePacer& operator=(const FramePacer&) = delete;

  // Reads the refresh rate from the system. Returns true if it changed.
  bool UpdateRefreshRate();

  double refresh_rate();

  // A new video frame, not a repeated one, has been drawn.
  void FrameDrawn();

  // Flutter picked up the frame that was drawn last.
  void FramePickedUp();

  // Blocks until a quarter of the way between two pick-ups, at most once for
  // each. Drawing starts then, and so ends well before the next one.
  void WaitForSlot();

  // Since the last call, five numbers for every pick-up: the refresh by
  // Flutter's clock, the frame, and the refresh of the actual screen in
  // thousandths, or -1 if unknown; then the refresh for which mpv meant the
  // frame, and when it was drawn, in thousandths of a refresh after a pick-up.
  std::vector<int64_t> TakeHistory();

 private:
  static int64_t Now();
  int64_t ScreenPosition();

  std::mutex mutex_;
  HANDLE timer_ = nullptr;
  int64_t interval_ = 16666667;  // In nanoseconds, like all times here.
  int64_t grid_ = 0;             // Time of a pick-up, smoothed.
  int64_t last_slot_ = 0;
  int64_t refresh_ = 0;
  int64_t frame_ = 0;
  int64_t slots_ = 0;
  int64_t meant_ = 0;
  int64_t drawn_ = 0;
  int64_t last_blank_ = 0;
  int64_t blanks_ = 0;
  std::vector<int64_t> history_;
};

#endif  // FRAME_PACER_H_
