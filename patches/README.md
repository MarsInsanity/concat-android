# Build-time patches

`scripts/fetch-upstream.sh` applies every `*.patch` file in this directory, in
filename order, with `git apply` after checking out the commit in
`port/upstream.lock`.

The pinned upstream commit already contains the complete Slint Android shell,
its Java document bridge and the FFmpeg/ONNX build helpers. The queue holds
port-only changes while leaving upstream's engine sources untouched:

- `0001-tablet-desktop-mode.patch` — removes the portrait-only manifest lock;
  detects tablets by smallest width (at least 600 dp) at startup; selects the
  desktop Slint workspace for tablets and the phone workspace for phones;
  requests sensor landscape on tablets and portrait on phones; and hides the
  decorative desktop window buttons on Android.
- `0002-android-interaction-fixes.patch` — adds Android Storage Access Framework
  project Open/Save through the system folder picker; repairs media-bin row
  assignment so a freshly imported asset can be dragged immediately; makes
  native touch and mouse-wheel scrolling work in the media tabs, asset
  properties and other vertical panes; and lets a finger scroll the timeline
  instead of drawing a selection band or moving a clip.

To add a patch:

1. Build once, or fetch the source with `scripts/fetch-upstream.sh`.
2. Edit files under `.cache/upstream`, then run
   `git -C .cache/upstream diff > patches/0001-short-name.patch`.
3. Reset `.cache/upstream` and run `scripts/fetch-upstream.sh` again to prove
   that the patch applies to a clean checkout.
4. Rebuild both targets and run the Android checks in `docs/VERIFICATION.md`.
