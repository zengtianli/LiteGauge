# Sourced by the acceptance scripts: compile/test unchanged inputs once under a lock,
# verify the complete output bytes before reuse, then give each check its own copy.
# When the acceptance engine has already built and verified this very source (SOP_BUILD_CURRENT=1 for the registered
# candidate build/LiteGauge.app, whose build runs the core tests), that signed app is checked: compiling again here took
# minutes and left an ad-hoc app in place of the candidate.
LOCK=build/.accept-build.lock
mkdir -p build
ACQUIRED=0
for _ in $(seq 1 600); do
  if mkdir "$LOCK" 2>/dev/null; then ACQUIRED=1; break; fi
  sleep 0.5
done
if [ "$ACQUIRED" != 1 ]; then
  echo 'Acceptance build lock busy; preserved the existing owner and outputs.' >&2
  exit 75
fi
trap 'rmdir "$LOCK" 2>/dev/null || true' EXIT
if [ "${SOP_BUILD_CURRENT:-0}" = 1 ] && [ "${SOP_INSTALLED_APP:-}" -ef build/LiteGauge.app ]; then
  echo "Using the verified current-source candidate: $SOP_INSTALLED_APP"
else
BUILD_KEY="$(python3 scripts/accept/build_cache.py key)"
if python3 scripts/accept/build_cache.py check "$BUILD_KEY"; then
  echo "Reusing verified current-source build: $BUILD_KEY"
else
  bash build.sh >build/accept-build.log 2>&1 || { cat build/accept-build.log; exit 1; }
  python3 scripts/accept/build_cache.py save "$BUILD_KEY"
  cat build/accept-build.log
fi
fi
WORK="$(mktemp -d "${TMPDIR:-/tmp}/litegauge-accept.XXXXXX")"
ditto build/LiteGauge.app "$WORK/LiteGauge.app"
rmdir "$LOCK"; trap 'rm -rf "$WORK"' EXIT
APP="$WORK/LiteGauge.app"; EXE="$APP/Contents/MacOS/LiteGauge"
