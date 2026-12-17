<p align="center">
  <img src="assets/abyz-wordmark.png" alt="ABYZ" width="286">
</p>

<p align="center">
  <img src="assets/abyz-avatar.png" alt="Mascote do ABYZ" width="120">
</p>

<p align="center">
  <b>Todas as suas conversas em um só aplicativo, no seu computador.</b><br>
  <a href="https://abyz-deploy.vercel.app">Site do ABYZ</a>
</p>

## Pontes

Uma **ponte** é o que liga o ABYZ a uma rede de mensagens.

| Rede | Ponte |
| --- | --- |
| WhatsApp | [tulir/whatsmeow](https://github.com/tulir/whatsmeow) |
| Instagram | [mautrix/meta](https://github.com/mautrix/meta) |
| LinkedIn | [mautrix/linkedin](https://github.com/mautrix/linkedin) |
| Telegram | [mautrix/telegram](https://github.com/mautrix/telegram) |
| X (Twitter) | [mautrix/twitter](https://github.com/mautrix/twitter) |

## Código-fonte e mudanças (AGPL)

Código-fonte das peças de código aberto que vão junto com o instalador do ABYZ, e o que mudamos nelas. O aplicativo ABYZ não faz parte deste repositório.

Cada ponte é um programa separado: o ABYZ o inicia e conversa com ele por HTTP em `127.0.0.1`.

### Versões exatas

| Componente | Executável | Fonte no commit usado | Licença | Mudamos? |
| --- | --- | --- | --- | --- |
| Dendrite | `dendrite.exe`, `generate-keys.exe` | [element-hq/dendrite @ 08cac1c](https://github.com/element-hq/dendrite/tree/08cac1ccf0a45471132ad24a29e3ec15643675fa) | AGPL-3.0-only | não |
| mautrix-linkedin | `mautrix-linkedin.exe` | [mautrix/linkedin @ b822f5e](https://github.com/mautrix/linkedin/tree/b822f5e8dea021a6a9727f07437b0802680e1bcb) | AGPL-3.0-or-later | sim |
| mautrix-meta | `mautrix-instagram.exe` | [mautrix/meta @ 8c7b1a0](https://github.com/mautrix/meta/tree/8c7b1a0159081cee80b16e2dabdf6372c5ea6609) | AGPL-3.0-or-later | sim |
| mautrix-twitter | `mautrix-twitter.exe` | [mautrix/twitter @ 4f23637](https://github.com/mautrix/twitter/tree/4f23637810c4633ffe78c19774c2cacc260b5644) | AGPL-3.0-or-later | sim |
| mautrix-telegram | `mautrix-telegram.exe` | [mautrix/telegram @ 50f5c1f](https://github.com/mautrix/telegram/tree/50f5c1f89bfa9b21cc72b0c069ec0d686eecd1c0) | AGPL-3.0-or-later | sim |

O WhatsApp usa a biblioteca [whatsmeow](https://github.com/tulir/whatsmeow) (MPL-2.0), sem modificações.

A lista que o build usa é [`scripts/matrix-pins.json`](scripts/matrix-pins.json). Texto da licença AGPL: <https://www.gnu.org/licenses/agpl-3.0.html>.

### O que mudamos

Só o necessário para compilar no Windows e no macOS sem cgo, mais um ajuste de estabilidade no Telegram.

1. **sqlite-purego** (todas as pontes): o arquivo novo `cmd/<ponte>/sqlite_purego.go` registra o driver SQLite em Go puro `modernc.org/sqlite v1.34.5` com o nome `sqlite3-fk-wal`.
2. **mautrix-go-sqlite-corrupt** (todas as pontes): numa cópia do `maunium.net/go/mautrix` (MPL-2.0), `bridgev2/matrix/mxmain/dberror.go` e `main.go` deixam de importar `github.com/mattn/go-sqlite3` e usam `isSQLiteCorrupt`, no arquivo novo `sqlitecorrupt.go`.
3. **webp-nocgo** (Telegram): `go.mau.fi/webp` é trocado por um módulo em Go puro que só decodifica.
4. **telegram-media-throttle** (Telegram): no máximo duas transferências de mídia ao mesmo tempo, com nova tentativa em falhas passageiras. Fonte em [`scripts/patches`](scripts/patches/telegram-media-throttle.go.txt).

O Dendrite é compilado sem mudanças.

### Compilar

Os scripts baixam cada projeto no commit fixo, aplicam as mudanças e compilam.

- [`scripts/build-matrix.ps1`](scripts/build-matrix.ps1) (Windows, PowerShell): Instagram, X e Telegram.
- [`scripts/build-matrix.sh`](scripts/build-matrix.sh) (Windows com Git Bash ou macOS Apple Silicon/Intel): Dendrite, LinkedIn, Instagram, X e Telegram, com as mesmas mudanças. O alvo vem de `GOOS`/`GOARCH` (padrão: a própria máquina); exemplo no Mac: `GOARCH=arm64 bash scripts/build-matrix.sh`.

É preciso ter Git e Go. Os scripts usam caminhos do ambiente de build do Windows (`C:\tools`) e, no Mac, `~/.cache/abyz-matrix/src` (mude com `ABYZ_MATRIX_SRC`); ajuste-os ao seu.

### Pedir o código-fonte

Quem recebeu o ABYZ pode pedir o código-fonte correspondente de qualquer versão distribuída, por 3 anos após a última distribuição dela. [Abra uma issue](https://github.com/Kauedz/abyz-pontes/issues/new) informando a versão.

Também dá para pedir por e-mail: [contato@abyz.ia.br](mailto:contato@abyz.ia.br). Issues em geral: <https://github.com/Kauedz/abyz-pontes/issues>.

---

<sub>WhatsApp, Instagram, LinkedIn, Telegram e X são marcas de seus donos. O ABYZ não é afiliado a essas empresas.</sub>
