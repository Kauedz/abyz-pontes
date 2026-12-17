#!/usr/bin/env bash
# Builds the private Matrix stack used by the LinkedIn connector, natively for Windows,
# without CGO: Dendrite (homeserver) + mautrix-linkedin (bridge, with a pure-Go SQLite
# driver). Output: apps/bridge-daemon/bin/matrix/{dendrite,generate-keys,mautrix-linkedin}.exe
set -euo pipefail
OUT="$(cd "$(dirname "$0")/.." && pwd)/bin/matrix"
WORK="${ABYZ_MATRIX_SRC:-/c/tools/abyz-matrix/src}"
mkdir -p "$OUT" "$WORK"
cd "$WORK"
PINS="$(cd "$(dirname "$0")" && pwd)/matrix-pins.json"
# Commits fixos (P0-9): o mesmo fonte oferecido em README.md.
pin() { python - "$PINS" "$1" "$2" <<'PY'
import json, sys
c = [x for x in json.load(open(sys.argv[1], encoding="utf-8"))["components"] if x["srcDir"] == sys.argv[2]][0]
print(c[sys.argv[3]])
PY
}
use_pinned() {
  local dir="$1" repo commit
  repo="$(pin "$dir" repo)"; commit="$(pin "$dir" commit)"
  [ -d "$dir/.git" ] || git clone "$repo" "$dir"
  [ "$(git -C "$dir" rev-parse HEAD)" = "$commit" ] || git -C "$dir" fetch --depth 1 origin "$commit"
  git -C "$dir" checkout --force --detach "$commit"
}
use_pinned dendrite
use_pinned linkedin
export CGO_ENABLED=0

(cd dendrite && go build -o "$OUT/" ./cmd/dendrite ./cmd/generate-keys)

# mautrix registers its SQLite driver through mattn/go-sqlite3 (cgo). Register a
# pure-Go driver under the same name and drop the cgo-only error type checks.
cd linkedin
cat > cmd/mautrix-linkedin/sqlite_purego.go <<'GO'
//go:build !cgo

package main

import (
	"database/sql"

	"modernc.org/sqlite"
)

func init() { sql.Register("sqlite3-fk-wal", &sqlite.Driver{}) }
GO
go get modernc.org/sqlite@v1.34.5
MX="$(go list -m -f '{{.Dir}}' maunium.net/go/mautrix)"
rm -rf ../mautrix && cp -r "$MX" ../mautrix && chmod -R u+w ../mautrix
python - <<'PY'
for f in ["../mautrix/bridgev2/matrix/mxmain/dberror.go", "../mautrix/bridgev2/matrix/mxmain/main.go"]:
    s = open(f, encoding="utf-8").read()
    s = s.replace("if sqlError := (&sqlite3.Error{}); errors.As(err, sqlError) && sqlError.Code == sqlite3.ErrCorrupt {", "if isSQLiteCorrupt(err) {")
    s = s.replace('\t"github.com/mattn/go-sqlite3"\n', "")
    open(f, "w", encoding="utf-8").write(s)
open("../mautrix/bridgev2/matrix/mxmain/sqlitecorrupt.go", "w").write(
    'package mxmain\n\nimport "strings"\n\n'
    'func isSQLiteCorrupt(err error) bool {\n'
    '\treturn err != nil && strings.Contains(strings.ToLower(err.Error()), "malformed")\n}\n')
PY
go mod edit -replace maunium.net/go/mautrix=../mautrix
go build -o "$OUT/mautrix-linkedin.exe" ./cmd/mautrix-linkedin
"$OUT/mautrix-linkedin.exe" --version
