#!/usr/bin/env bash
# Builds the private Matrix stack used by ABYZ (Dendrite homeserver + mautrix bridges) without CGO,
# from the fixed commits in matrix-pins.json and with the same patches as build-matrix.ps1
# (sqlite-purego, mautrix-go-sqlite-corrupt, webp-nocgo, telegram-media-throttle).
#
# Target = GOOS/GOARCH from the environment (default: this machine):
#   Windows (Git Bash/MSYS): apps/bridge-daemon/bin/matrix/<name>.exe
#   macOS:                   apps/bridge-daemon/bin/darwin-<arm64|x64>/matrix/<name>   (no extension)
# Example (GitHub Actions, macos-14): GOARCH=arm64 bash apps/bridge-daemon/scripts/build-matrix.sh
# Usage: build-matrix.sh [dendrite|linkedin|instagram|twitter|telegram]   (default: all)
set -euo pipefail
ONLY="${1:-}"
SCRIPTS="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPTS/.." && pwd)"
PINS="$SCRIPTS/matrix-pins.json"
command -v go >/dev/null || { echo "go não encontrado no PATH" >&2; exit 1; }
command -v node >/dev/null || { echo "node não encontrado no PATH" >&2; exit 1; }

HOST_OS="$(go env GOHOSTOS)"
HOST_ARCH="$(go env GOHOSTARCH)"
TARGET_OS="${GOOS:-$HOST_OS}"
TARGET_ARCH="${GOARCH:-$HOST_ARCH}"
export GOOS="$TARGET_OS" GOARCH="$TARGET_ARCH" CGO_ENABLED=0
if [ "$TARGET_OS" = "windows" ]; then
  EXE=".exe"
  OUT="$ROOT/bin/matrix"
  DEFAULT_WORK="/c/tools/abyz-matrix/src"
else
  EXE=""
  case "$TARGET_ARCH" in amd64) EARCH="x64" ;; *) EARCH="$TARGET_ARCH" ;; esac
  OUT="$ROOT/bin/$TARGET_OS-$EARCH/matrix"
  DEFAULT_WORK="${HOME}/.cache/abyz-matrix/src"
fi
WORK="${ABYZ_MATRIX_SRC:-$DEFAULT_WORK}"
mkdir -p "$OUT" "$WORK"
cd "$WORK"
echo "=== Matrix local para $TARGET_OS/$TARGET_ARCH -> $OUT (fontes em $WORK) ==="

# Commits fixos (P0-9): o mesmo fonte oferecido em docs/licencas/fontes-agpl.md.
pin() {
  node - "$PINS" "$1" "$2" <<'JS'
const [file, dir, key] = process.argv.slice(2);
const c = JSON.parse(require("fs").readFileSync(file, "utf8")).components.find((x) => x.srcDir === dir);
if (!c) { console.error("sem commit fixo para " + dir + " em matrix-pins.json"); process.exit(1); }
console.log(c[key]);
JS
}
use_pinned() {
  local dir="$1" repo commit
  repo="$(pin "$dir" repo)"; commit="$(pin "$dir" commit)"
  [ -d "$dir/.git" ] || git clone "$repo" "$dir"
  [ "$(git -C "$dir" rev-parse HEAD)" = "$commit" ] || git -C "$dir" fetch --depth 1 origin "$commit"
  # --force: go.mod/go.sum e o shim são refeitos abaixo a cada build
  git -C "$dir" checkout --force --detach "$commit"
}
go_build() { go build -trimpath -ldflags="-s -w" "$@"; }
same_host() { [ "$TARGET_OS" = "$HOST_OS" ] && [ "$TARGET_ARCH" = "$HOST_ARCH" ]; }
want() { [ -z "$ONLY" ] || [ "$ONLY" = "$1" ]; }

build_dendrite() {
  echo "=== Building dendrite + generate-keys ==="
  use_pinned dendrite
  (cd dendrite && go_build -o "$OUT/" ./cmd/dendrite ./cmd/generate-keys)
  chmod +x "$OUT/dendrite$EXE" "$OUT/generate-keys$EXE" 2>/dev/null || true
}

# Mudança do ABYZ no mautrix-telegram (AGPL): limita e repete as transferências de mídia (ver o próprio arquivo).
apply_telegram_patch() {
  node - "$WORK/telegram/pkg/connector/media/transfer.go" <<'JS'
const fs = require("fs");
const file = process.argv[2];
const sig = "func (t *ReadyTransferer) Transfer(";
const text = fs.readFileSync(file, "utf8");
if (!text.includes(sig)) { console.error("transfer.go: assinatura de Transfer nao encontrada"); process.exit(1); }
fs.writeFileSync(file, text.replace(sig, "func (t *ReadyTransferer) transferOnce("));
JS
  cp -f "$SCRIPTS/patches/telegram-media-throttle.go.txt" "$WORK/telegram/pkg/connector/media/abyz_throttle.go"
}

# mautrix-telegram imports go.mau.fi/webp (cgo/libwebp) only to encode PNG stickers as WebP.
# CGO is off here, so point it at a small pure-Go stand-in (decode via x/image, no encode).
ensure_telegram_source() {
  use_pinned telegram
  mkdir -p webp-nocgo
  printf 'module go.mau.fi/webp\n\ngo 1.25.0\n\nrequire golang.org/x/image v0.41.0\n' > webp-nocgo/go.mod
  cat > webp-nocgo/webp.go <<'GO'
// Package webp is a pure-Go stand-in for go.mau.fi/webp used by ABYZ's CGO-free builds of
// mautrix bridges. Decoding uses golang.org/x/image/webp; encoding is unavailable.
package webp

import (
	"errors"
	"image"
	"io"

	xwebp "golang.org/x/image/webp"
)

type Options struct {
	Lossless bool
	Quality  float32
	Exact    bool
}

var ErrEncodeUnavailable = errors.New("webp encoding is not available in this build (no cgo)")

func Encode(w io.Writer, m image.Image, opt *Options) error { return ErrEncodeUnavailable }

func Decode(r io.Reader) (image.Image, error) { return xwebp.Decode(r) }

func DecodeConfig(r io.Reader) (image.Config, error) { return xwebp.DecodeConfig(r) }
GO
  (cd telegram && go mod edit -replace "go.mau.fi/webp=../webp-nocgo" && go mod download)
}

build_mautrix_bridge() {
  local dir="$1" cmd_pkg="$2" name="$3"
  echo "=== Building $name$EXE from $dir/$cmd_pkg ==="
  use_pinned "$dir"
  cd "$WORK/$dir"
  if [ "$dir" = "telegram" ]; then
    apply_telegram_patch
    # o checkout --force acima desfaz o replace feito em ensure_telegram_source: refaz
    go mod edit -replace "go.mau.fi/webp=../webp-nocgo"
  fi

  # mautrix registers its SQLite driver through mattn/go-sqlite3 (cgo). Register a
  # pure-Go driver under the same name and drop the cgo-only error type checks.
  cat > "$cmd_pkg/sqlite_purego.go" <<'GO'
//go:build !cgo

package main

import (
	"database/sql"

	"modernc.org/sqlite"
)

func init() { sql.Register("sqlite3-fk-wal", &sqlite.Driver{}) }
GO
  grep -q "modernc.org/sqlite" go.mod || go get modernc.org/sqlite@v1.34.5

  # Remove any previous replace first so go list returns the original module dir
  go mod edit -dropreplace "maunium.net/go/mautrix" 2>/dev/null || true
  local mx
  mx="$(go list -m -f '{{.Dir}}' maunium.net/go/mautrix || true)"
  if [ -z "$mx" ] || [ ! -d "$mx" ]; then
    go mod download maunium.net/go/mautrix
    mx="$(go list -m -f '{{.Dir}}' maunium.net/go/mautrix)"
  fi
  local patch_dir="mautrix-patch-$dir"
  rm -rf "$WORK/$patch_dir"
  cp -R "$mx" "$WORK/$patch_dir"
  chmod -R u+w "$WORK/$patch_dir"
  node - "$WORK/$patch_dir/bridgev2/matrix/mxmain" <<'JS'
const fs = require("fs");
const path = require("path");
const dir = process.argv[2];
for (const name of ["dberror.go", "main.go"]) {
  const f = path.join(dir, name);
  if (!fs.existsSync(f)) continue;
  let s = fs.readFileSync(f, "utf8");
  s = s.replace("if sqlError := (&sqlite3.Error{}); errors.As(err, sqlError) && sqlError.Code == sqlite3.ErrCorrupt {", "if isSQLiteCorrupt(err) {");
  s = s.replace('\t"github.com/mattn/go-sqlite3"\r\n', "").replace('\t"github.com/mattn/go-sqlite3"\n', "");
  fs.writeFileSync(f, s);
}
fs.writeFileSync(path.join(dir, "sqlitecorrupt.go"),
  'package mxmain\n\nimport "strings"\n\nfunc isSQLiteCorrupt(err error) bool {\n' +
  '\treturn err != nil && strings.Contains(strings.ToLower(err.Error()), "malformed")\n}\n');
JS
  go mod edit -replace "maunium.net/go/mautrix=../$patch_dir"
  go_build -o "$OUT/$name$EXE" "./$cmd_pkg"
  chmod +x "$OUT/$name$EXE" 2>/dev/null || true
  if same_host; then "$OUT/$name$EXE" --version; fi
  cd "$WORK"
}

# Mesmos componentes de matrix-pins.json (e do build-matrix.ps1 + Dendrite/LinkedIn).
# mautrix-slack e postmoogle saíram do produto (P0-5) e não são compilados.
if want dendrite; then build_dendrite; fi
if want linkedin; then build_mautrix_bridge linkedin cmd/mautrix-linkedin mautrix-linkedin; fi
if want instagram; then build_mautrix_bridge meta cmd/mautrix-instagram mautrix-instagram; fi
if want twitter; then build_mautrix_bridge twitter cmd/mautrix-twitter mautrix-twitter; fi
if want telegram; then
  ensure_telegram_source
  build_mautrix_bridge telegram cmd/mautrix-telegram mautrix-telegram
fi

echo "=== ALL MATRIX BRIDGES BUILT SUCCESSFULLY ($TARGET_OS/$TARGET_ARCH) ==="
ls -l "$OUT"
