#!/usr/bin/env bash
# The browser pages, in a real browser with no window (#116, #142).
#
# scripts/smoke-wasm.mjs runs the bundle in Node: the engine, the bindings
# and the renderer's model. This runs the *pages*: they fetch the world, the
# pump gives the browser back between slices, and what a form prints lands
# in the document. The form goes in after `#` in the address. The dev
# console (console.html) evaluates it once the world is up; the environment
# (index.html, phase 4's gate) types it into the listener's editor and
# presses Enter, as a person would, and the renderer draws the answer. The
# browser is asked for each document afterwards and the answer is looked
# for in it.
#
#   wasm-pack build crates/quokka-wasm --target web --out-dir www/pkg
#   cargo run --release -p quokka -- build crates/quokka-wasm/www/world.qi
#   cargo run --release -p quokka -- build --application crates/quokka-wasm/www/application.qi
#   node scripts/export-page-test.mjs
#   scripts/smoke-browser.sh
#
# Without a Chrome or Chromium it skips and says so, unless
# SMOKE_BROWSER_REQUIRED is set, as it is in CI.
#
# Every page above has a form in its address, which runs it in a world kept
# nowhere: virtual time does not wait for the browser's file system, and a
# page with storage never started under it. The last run, smoke-reload.mjs,
# opens the environment with storage in real time, over the DevTools
# protocol, crashes its tab and opens the world again in another (#226).
set -euo pipefail

cd "$(dirname "$0")/.."

browser=""
for candidate in google-chrome google-chrome-stable chromium chromium-browser \
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  "/Applications/Chromium.app/Contents/MacOS/Chromium"; do
  if command -v "$candidate" >/dev/null 2>&1 || [ -x "$candidate" ]; then
    browser="$candidate"
    break
  fi
done
if [ -z "$browser" ]; then
  echo "smoke-browser: no Chrome or Chromium found; skipped"
  [ -z "${SMOKE_BROWSER_REQUIRED:-}" ] || exit 1
  exit 0
fi
for needed in crates/quokka-wasm/www/pkg/quokka_wasm.js crates/quokka-wasm/www/world.qi \
  crates/quokka-wasm/www/application.qi target/pages/hanoi-open.html; do
  if [ ! -f "$needed" ]; then
    echo "smoke-browser: $needed is missing; the header of this script says how to make it" >&2
    exit 1
  fi
done

port=8791
python3 -m http.server --bind 127.0.0.1 -d crates/quokka-wasm/www "$port" >/dev/null 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
sleep 1
# A port already taken means the server above did not start, and the test
# would be talking to whatever holds the port.
if ! kill -0 "$server" 2>/dev/null; then
  echo "smoke-browser: could not serve on port $port; is something else using it?" >&2
  exit 1
fi

# (list (+ 1 2) (expt 2 100) (mapcar #'1+ '(1 2 3))): arithmetic, a bignum,
# and a library function taking a function.
form="(list%20(%2B%201%202)%20(expt%202%20100)%20(mapcar%20%23'1%2B%20'(1%202%203)))"
wanted="(3 1267650600228229401496703205376 (2 3 4))"

# Virtual time: the browser runs the page's timers as fast as it can and
# stops when that much page time has passed, so the pump's slices all run.
for page_name in console.html index.html; do
  page=$("$browser" --headless=new --no-sandbox --disable-gpu \
    --virtual-time-budget=30000 --dump-dom \
    "http://localhost:$port/$page_name#$form" 2>/dev/null)
  # A here-string, not a pipe: `grep -q` stops reading at the first match,
  # and under `pipefail` the printf writing into the closed pipe would fail
  # the test of a page that passed (#307).
  if grep -qF "$wanted" <<< "$page"; then
    echo "smoke-browser: $page_name evaluated a form and printed $wanted"
  else
    echo "smoke-browser: $page_name did not print $wanted. Its body:" >&2
    printf '%s' "$page" | sed -n '/<body>/,$p' | head -n 30 >&2
    exit 1
  fi
done

# The environment's view, which the Node test cannot reach: a drawing must
# arrive as SVG, and an error must be shown where the person can read it.
# Each is a form in the address and a piece of the page that only the view
# makes (#197).
check_view() {
  page=$("$browser" --headless=new --no-sandbox --disable-gpu \
    --virtual-time-budget=30000 --dump-dom \
    "http://localhost:$port/index.html#$1" 2>/dev/null)
  if grep -qF "$2" <<< "$page"; then
    echo "smoke-browser: index.html showed $3"
  else
    echo "smoke-browser: index.html did not show $3 ($2). Its body:" >&2
    printf '%s' "$page" | sed -n '/<body>/,$p' | head -n 30 >&2
    exit 1
  fi
}
# (quokka-ui:with-drawing (t :width 40 :height 20) (quokka-ui:draw-rectangle* 0 0 10 10))
check_view "(quokka-ui:with-drawing%20(t%20:width%2040%20:height%2020)%20(quokka-ui:draw-rectangle*%200%200%2010%2010))" \
  "<rect" "a drawing as SVG"
# (car 5)
check_view "(car%205)" "is not of type LIST" "an error and its message"

node scripts/smoke-reload.mjs "$browser" "http://localhost:$port/"
# A system exported as a web page, and the file opened from the disk (#329).
node scripts/smoke-export.mjs "$browser" "http://localhost:$port/"
