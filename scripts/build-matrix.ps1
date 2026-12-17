param([string]$Only = "")
$ErrorActionPreference = "Stop"
$env:PATH = "C:\tools\node-24;C:\tools\go\bin;" + $env:PATH
$env:CGO_ENABLED = "0"
$tmpDir = "C:\tools\abyz-matrix\tmp"
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
$env:GOTMPDIR = $tmpDir

function Invoke-GoBuild([string]$outFile, [string[]]$buildArgs) {
  for ($attempt = 1; $attempt -le 3; $attempt++) {
    & go build -trimpath -ldflags="-s -w" -o $outFile @buildArgs
    if ($LASTEXITCODE -eq 0) { return }
    Write-Output "Retrying go build ($attempt/3) after transient Windows file lock..."
    Start-Sleep -Seconds 2
  }
  throw "go build failed for $outFile after 3 attempts"
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$out1 = Join-Path $repoRoot "bin\matrix"
$out2 = "C:\tools\abyz-matrix\bin"
$src = "C:\tools\abyz-matrix\src"

New-Item -ItemType Directory -Force -Path $out1 | Out-Null
New-Item -ItemType Directory -Force -Path $out2 | Out-Null

# Commits fixos (P0-9): o build sai sempre do mesmo fonte, o mesmo que e oferecido em README.md.
$pins = (Get-Content (Join-Path $PSScriptRoot "matrix-pins.json") -Raw -Encoding UTF8 | ConvertFrom-Json).components

function Use-PinnedSource([string]$dirName) {
  $pin = $pins | Where-Object { $_.srcDir -eq $dirName } | Select-Object -First 1
  if (-not $pin) { throw "sem commit fixo para $dirName em matrix-pins.json" }
  $dir = "$src\$dirName"
  if (-not (Test-Path "$dir\.git")) {
    git clone $pin.repo $dir
    if ($LASTEXITCODE -ne 0) { throw "git clone $($pin.repo) falhou" }
  }
  $head = (git -C $dir rev-parse HEAD).Trim()
  if ($head -ne $pin.commit) {
    git -C $dir fetch --depth 1 origin $pin.commit
    if ($LASTEXITCODE -ne 0) { throw "git fetch $($pin.commit) falhou em $dirName" }
  }
  # --force: go.mod/go.sum e o shim sao refeitos abaixo a cada build
  git -C $dir checkout --force --detach $pin.commit
  if ($LASTEXITCODE -ne 0) { throw "git checkout $($pin.commit) falhou em $dirName" }
}

# Mudanca do ABYZ no mautrix-telegram (AGPL): limita e repete as transferencias de midia (ver o proprio arquivo).
function Apply-AbyzTelegramPatch {
  $transfer = "$src\telegram\pkg\connector\media\transfer.go"
  $text = [IO.File]::ReadAllText($transfer)
  $sig = "func (t *ReadyTransferer) Transfer("
  if (-not $text.Contains($sig)) { throw "transfer.go: assinatura de Transfer nao encontrada" }
  [IO.File]::WriteAllText($transfer, $text.Replace($sig, "func (t *ReadyTransferer) transferOnce("), (New-Object Text.UTF8Encoding($false)))
  Copy-Item -Force (Join-Path $PSScriptRoot "patches\telegram-media-throttle.go.txt") "$src\telegram\pkg\connector\media\abyz_throttle.go"
}
function Build-MautrixBridge([string]$dirName, [string]$cmdPkg, [string]$exeName) {
  Write-Output "=== Building $exeName from $dirName/$cmdPkg ==="
  Use-PinnedSource $dirName
  Set-Location "$src\$dirName"
  if ($dirName -eq "telegram") {
    Apply-AbyzTelegramPatch
    # o checkout --force acima desfaz o replace feito em Ensure-TelegramSource: refaz
    go mod edit -replace "go.mau.fi/webp=$src\webp-nocgo"
  }

  $shimPath = Join-Path $cmdPkg "sqlite_purego.go"
  $shimContent = @'
//go:build !cgo

package main

import (
	"database/sql"

	"modernc.org/sqlite"
)

func init() { sql.Register("sqlite3-fk-wal", &sqlite.Driver{}) }
'@
  Set-Content -Path $shimPath -Value $shimContent -Encoding UTF8

  $modText = Get-Content "go.mod" -Raw
  if ($modText -notmatch "modernc\.org/sqlite") {
    go get modernc.org/sqlite@v1.34.5
    if ($LASTEXITCODE -ne 0) { throw "go get modernc.org/sqlite failed for $exeName" }
  }

  # Remove any previous replace first so go list returns the original module dir
  go mod edit -dropreplace "maunium.net/go/mautrix" 2>$null | Out-Null
  $mxDir = (go list -m -f '{{.Dir}}' maunium.net/go/mautrix).Trim()
  if (-not $mxDir -or -not (Test-Path $mxDir)) {
    go mod download maunium.net/go/mautrix
    $mxDir = (go list -m -f '{{.Dir}}' maunium.net/go/mautrix).Trim()
  }

  $patchDir = "$src\mautrix-patch-$dirName"
  if (Test-Path $patchDir) { Remove-Item -Recurse -Force $patchDir }
  Copy-Item -Recurse -Force $mxDir $patchDir
  Get-ChildItem -Path $patchDir -Recurse -File | ForEach-Object { $_.IsReadOnly = $false }

  foreach ($rel in @("bridgev2\matrix\mxmain\dberror.go", "bridgev2\matrix\mxmain\main.go")) {
    $f = Join-Path $patchDir $rel
    if (Test-Path $f) {
      $text = Get-Content -Path $f -Raw -Encoding UTF8
      $text = $text.Replace('if sqlError := (&sqlite3.Error{}); errors.As(err, sqlError) && sqlError.Code == sqlite3.ErrCorrupt {', 'if isSQLiteCorrupt(err) {')
      $text = $text.Replace("`t`"github.com/mattn/go-sqlite3`"`r`n", "")
      $text = $text.Replace("`t`"github.com/mattn/go-sqlite3`"`n", "")
      Set-Content -Path $f -Value $text -Encoding UTF8
    }
  }

  $corruptGo = @'
package mxmain

import "strings"

func isSQLiteCorrupt(err error) bool {
	return err != nil && strings.Contains(strings.ToLower(err.Error()), "malformed")
}
'@
  Set-Content -Path (Join-Path $patchDir "bridgev2\matrix\mxmain\sqlitecorrupt.go") -Value $corruptGo -Encoding UTF8

  go mod edit -replace "maunium.net/go/mautrix=$patchDir"
  Invoke-GoBuild "$out1\$exeName" @("./$cmdPkg")
  Copy-Item -Force "$out1\$exeName" "$out2\$exeName"
  & "$out1\$exeName" --version
}

# mautrix-telegram imports go.mau.fi/webp (cgo/libwebp) only to encode PNG stickers as WebP.
# CGO is off here, so point it at a small pure-Go stand-in (decode via x/image, no encode).
function Ensure-TelegramSource {
  Use-PinnedSource "telegram"
  $shim = "$src\webp-nocgo"
  New-Item -ItemType Directory -Force -Path $shim | Out-Null
  Set-Content -Path "$shim\go.mod" -Encoding ascii -Value "module go.mau.fi/webp`n`ngo 1.25.0`n`nrequire golang.org/x/image v0.41.0`n"
  $shimGo = @'
// Package webp is a pure-Go stand-in for go.mau.fi/webp used by ABYZ's CGO-free Windows
// builds of mautrix bridges. Decoding uses golang.org/x/image/webp; encoding is unavailable.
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
'@
  Set-Content -Path "$shim\webp.go" -Value $shimGo -Encoding ascii
  Push-Location "$src\telegram"
  go mod edit -replace "go.mau.fi/webp=$shim"
  go mod download
  Pop-Location
}

if (-not $Only -or $Only -eq "instagram") { Build-MautrixBridge "meta" "cmd/mautrix-instagram" "mautrix-instagram.exe" }
if (-not $Only -or $Only -eq "twitter") { Build-MautrixBridge "twitter" "cmd/mautrix-twitter" "mautrix-twitter.exe" }
if (-not $Only -or $Only -eq "telegram") {
  Ensure-TelegramSource
  Build-MautrixBridge "telegram" "cmd/mautrix-telegram" "mautrix-telegram.exe"
}
# mautrix-slack e postmoogle sairam do produto (P0-5); Dendrite e mautrix-linkedin: build-matrix.sh.

Write-Output "=== ALL MATRIX BRIDGES BUILT SUCCESSFULLY ==="
Get-ChildItem $out1 | Select-Object Name, Length | Format-Table -AutoSize
