# Changes made for IPTV App

A copy of media_kit_video 2.0.1 (MIT, see LICENSE) without its example.
Only the Windows part differs:

- `windows/frame_pacer.*` (new): finds out when Flutter picks up video frames
  and holds the report of a shown frame until a fixed point between two of them.
- `windows/video_output.*`: reports shown frames to mpv, so that the "display-"
  modes of its `video-sync` option work, tells it the refresh rate, and no
  longer forces `video-sync=audio`.
- `VideoOutputManager.TakeCadence`: which frame was shown at which refresh.
