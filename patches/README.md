# Build-time patches

`scripts/fetch-upstream.sh` applies every `*.patch` file in this directory, in
filename order, with `git apply` after checking out the commit in
`port/upstream.lock`.

The initial v0.2.12 port has no entries here. The pinned upstream commit still
contains the complete Slint Android shell, its Java document bridge and the
FFmpeg/ONNX build helpers, so it builds unchanged. The patch queue is kept so
later Android compatibility fixes or upstream engine backports have a stable
place to live without forking the whole engine.

To add a patch:

1. Build once, or fetch the source with `scripts/fetch-upstream.sh`.
2. Edit files under `.cache/upstream`, then run
   `git -C .cache/upstream diff > patches/0001-short-name.patch`.
3. Reset `.cache/upstream` and run `scripts/fetch-upstream.sh` again to prove
   that the patch applies to a clean checkout.
4. Rebuild both targets and run the Android checks in `docs/verification.md`.
