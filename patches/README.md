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
- `0003-phone-project-folders.patch` — exposes Open and Save on Android
  phones. Phones and tablets reuse the working copy of a saved folder,
  reject first saves over existing projects, and mirror pending edits on
  close without opening a picker.
- `0004-tablet-storage.patch` — uses Android destinations for New Project
  and Export instead of desktop paths. Open checks for a project before
  copying a tree and leaves older working directories intact. Relink still
  accepts media folders.
- `0005-tablet-captions.patch` — opens Auto Captions in the existing tool
  sheet instead of clipping the controls in the tablet library column.
- `0006-android-back-preview.patch` — handles Android Back in focused text
  fields before closing a project and resets cancelled preview and title
  work when switching projects.
- `0007-android-trackpad-scroll.patch` — converts Android's generated
  two-finger mouse drags to scroll events at the original cursor position.
  The Hand tool pans time on either axis.
- `0008-android-recent-paths.patch` — compares resolved Android project
  folders when updating Recents so two names for one folder don't add cards.
- `0009-tablet-touch-pan.patch` — on the tablet desktop workspace a
  touchscreen drag immediately pans time (horizontal) or scrolls tracks
  (vertical) on the ruler and lanes, including over clips, with no seek on
  press or release. Once past the 8 px touch slop the axis is locked until
  release, even on a long drag. Taps still seek or select; phone touch
  behavior, mouse, pinch/cancel, trackpad scroll and clip editing are
  preserved. Its hold gesture is superseded by 0010–0011.
- `0010-tablet-playhead-drag.patch` — on tablets, a touch starting on the
  green playhead line drags it directly to scrub, with no waiting period.
- `0011-tablet-highlight.patch` — on tablets, holding still for 1 s on the
  ruler, an empty lane or an unselected clip, then dragging highlights
  clips overlapping the span across unlocked tracks (a clip selection, not
  a time-export range); either end is adjusted with the ruler grips.

## Regression steps for 0009–0011

Run on a tablet in the desktop workspace (touchscreen), then repeat the
phone/mouse checks on their own targets. Patch 0009's hold gesture is
superseded by 0010–0011; the steps below describe the current behavior:

1. Touch-drag horizontally on the ruler, an empty lane or a clip: the
   timeline pans, the playhead stays put, and lifting does not seek.
   Touch-drag vertically over lanes/ruler: tracks scroll, again with no
   seek on release. A clip under an immediate drag is neither moved nor
   trimmed; dragging an edge of an already selected clip still trims it.
   Keep a fast drag going past 1 s: it keeps panning throughout.
2. Tap the ruler or an empty lane: the playhead goes there. Tap a clip:
   it selects without seeking (phone behavior unchanged for phone touch).
3. Drag the green playhead line: it follows the finger and scrubs
   immediately. Starting the drag off the line does not scrub.
4. Hold the ruler, an empty lane or an unselected clip still for 1 s,
   then drag horizontally: clips overlapping the span highlight across
   unlocked tracks (locked tracks are skipped; this is a clip selection,
   not a time-export range). Lifting without dragging after the hold
   should not seek.
5. Drag each ruler grip at either end of the highlight in turn: the span
   and its highlighted clips update at both ends.
6. Select a clip, hold its body still for 400 ms then drag: it lifts and
   moves. Phone users can still hold to move without selecting first.
7. Pinch to zoom. Cancel a touch mid-drag (second finger or system
   cancel) during a pan, a playhead drag and a highlight/grip drag:
   zoom still works and no stray seek, clip move or stuck hold remains.
8. Mouse drag on the ruler/lane still scrubs/bands, clip editing with
   mouse is unchanged, and trackpad two-finger scroll still pans/scrolls.

To add a patch:

1. Build once, or fetch the source with `scripts/fetch-upstream.sh`.
2. Edit files under `.cache/upstream`, then run
   `git -C .cache/upstream diff > patches/0001-short-name.patch`.
3. Reset `.cache/upstream` and run `scripts/fetch-upstream.sh` again to prove
   that the patch applies to a clean checkout.
4. Rebuild both targets and run the Android checks in `docs/VERIFICATION.md`.
