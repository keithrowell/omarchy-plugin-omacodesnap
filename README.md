# OmaCodeSnap

Share code snaps in Omarchy style with ease.

![commonIndent from lib/indent.mjs, snapped from Zed under Gruvbox](docs/hero.png)

Select something, press a key, and a PNG like the one above lands on your
clipboard and in `~/Pictures`. The frame is your Omarchy theme and your
wallpaper. No traffic lights, no logo.

You can snap text from anywhere: a terminal, a browser, a chat. If it's
code, it gets syntax highlighting in the theme's colours. If you snap it
from a supported editor, it's coloured exactly the way that editor is
showing it right now, down to the pixel.

## Supported editors

- **Zed**
- **VS Code** (and VSCodium, Cursor)
- **Neovim**

Anything else still snaps, highlighted generically, with the language
picked up from the filename or a `#!` line. Highlighted languages:
JavaScript, TypeScript, TSX, Python, Rust, Go, C, Bash, JSON, YAML,
Markdown, Ruby, Lua. Everything else renders as plain text.

## Beta

OmaCodeSnap is in beta. It works end to end on real hardware, but it has had
one desk's worth of testing. If you use Omarchy and post code, please try
it and [report what breaks](https://github.com/keithrowell/omarchy-plugin-omacodesnap/issues).

Want your editor supported? Adding one is a single file under
`lib/editors/` — see [CONTRIBUTING.md](CONTRIBUTING.md). Pull requests
welcome; so are issues that just say which editor.

## Install

```bash
omarchy plugin add https://github.com/keithrowell/omarchy-plugin-omacodesnap.git --enable
```

Then run its setup once, from a terminal:

```bash
~/.config/omarchy/plugins/com.keithrowell.omacodesnap/bin/install
```

Setup compiles the Zed grammars into the plugin's own directory, adds an
app launcher entry (`~/.local/share/applications/OmaCodeSnap.desktop`) and,
if `~/.local/bin` exists, an `omacodesnap` command there, and checks the
packages it needs. If anything other than its own entry or link is
already at either of those paths, setup says so and leaves it alone. Enabling the plugin never
does any of that by itself; if setup hasn't run, it shows one notification
saying so. Run it again after an update.

Then add the binding to `~/.config/hypr/bindings.lua`:

```lua
-- OmaCodeSnap: snap the selected code into an Omarchy-styled image.
o.bind("SUPER + ALT + SHIFT + S", "OmaCodeSnap", "~/.config/omarchy/plugins/com.keithrowell.omacodesnap/bin/omacodesnap")
o.window({ title = "^(OmaCodeSnap)$" }, { float = true, center = true })
```

Update with `omarchy plugin update com.keithrowell.omacodesnap`, then run
`bin/install` again.

## Removing

```bash
~/.config/omarchy/plugins/com.keithrowell.omacodesnap/bin/install --uninstall
omarchy plugin remove com.keithrowell.omacodesnap
```

`--uninstall` removes the launcher entry and the `~/.local/bin/omacodesnap`
link, and only if they point at this plugin. `omarchy plugin remove` then
deletes the plugin directory, compiled grammars included. Delete the
binding from `~/.config/hypr/bindings.lua` yourself. Snaps you saved in
`~/Pictures` (`omacodesnap-*.png`) are yours and stay. Per-snap scratch
files live under `$XDG_RUNTIME_DIR/omacodesnap/` and are gone at logout.
Your saved wrap setting, `~/.local/state/omacodesnap/settings.json` (or
under `$XDG_STATE_HOME`), stays too; delete that directory to forget it.

It needs these Arch packages, most of which Omarchy already ships.
`bin/install` checks this exact list and names any that are missing:

<!-- required-packages -->
```
quickshell wl-clipboard qt6-5compat tree-sitter-cli gcc nodejs
```

## Using it

Select some code and press **SUPER + ALT + SHIFT + S**. A preview window
appears in about a second.

- **Enter** or **Copy** puts the PNG on the clipboard.
- **M** or **Markdown** copies the code itself instead, as a fenced code
  block tagged with the language shown bottom-left. It is the same text the
  image shows, without the line wrapping.
- **S** or **Save** writes it to `~/Pictures` as `omacodesnap-<date>_<time>.png`.
- The language button bottom-left shows what was detected. Click it, or
  press **Left**/**Right**, to pick another language or plain text. The
  image redraws.
- **Wrap** turns line wrapping on or off, and **−**/**+** change the width
  (20 to 240 characters, in steps of 10; 80 to start with). Lines break
  between words; a hyphenated word can break after its hyphen. Whatever
  you pick here is remembered for the next snap.
- **Esc** or **Close** closes it. Pressing the binding again replaces the
  preview with a fresh snap.

If the code looks like it contains a password, a token or a private key,
the preview replaces it with dots, in the image and in the Markdown, and says
what kind it was and on which line. **Copy**, **Markdown** and **Save** then
each ask for a second press. **H** or **Show** brings the values back if the
guess was wrong. The check runs on your machine. It recognises private key
blocks, common API token formats, JWTs, passwords in connection strings, and
values assigned to names like `password` or `API_KEY`. Long values that look
randomly generated are treated as keys whatever they are called.

It is a reminder, not a guarantee: no warning doesn't mean there is nothing
secret in the snap, so look before you share. It skips passwords containing
spaces, for example, and very short ones. It doesn't look at the filename in the
header, and `bin/omacodesnap --fixture` doesn't run it.

Selections are capped at 200 lines. Each snap reads the theme fresh, so
switching Omarchy themes changes the next image with no restart.

## How it works with editors

OmaCodeSnap never installs anything into your editor. It reads the Wayland
primary selection (what you've highlighted) and asks Hyprland which window
is focused. From there it depends on the editor.

**Zed.** OmaCodeSnap ships the same tree-sitter grammars and highlight queries
Zed uses, pinned to the versions Zed pins, and colours the result from the
Omarchy theme's Zed colours. Most Omarchy themes don't ship a Zed theme
file, so OmaCodeSnap builds one from the theme's `colors.toml`.

**VS Code.** OmaCodeSnap runs the same TextMate tokenizer VS Code does, using
the grammar from your installed VS Code (built in or from an extension),
and colours it from whatever theme VS Code is actually showing. If you run
Nord in VS Code, your snap is Nord. Languages with no static grammar, such
as Rust and Go, fall back to the generic highlighting.

**Neovim.** Neovim lives in a terminal, so OmaCodeSnap finds it in the
terminal's process tree and asks the running Neovim, over its RPC socket,
for the current visual selection and the colours it's drawing. Nothing is
re-highlighted, so plugins, colorschemes and LSP tokens all come through.
This is the one editor where OmaCodeSnap takes the selection from the editor
rather than from Wayland.

Neovim running inside tmux or [herdr](https://herdr.dev) works too:
OmaCodeSnap follows the multiplexer client to the pane it is showing and
looks for Neovim there. A tmux server on a non-default socket (`tmux -L` or
`tmux -S`) isn't found, so those snaps fall back to the Wayland selection.

**Everything else.** The text is highlighted with OmaCodeSnap's own Zed
grammars in the theme's colours, or left plain if the language isn't
recognised.

Every colour comes from `~/.local/state/omarchy/current/theme/`. Nothing is
hard-coded. The window frame copies your Hyprland border width, colour and
corner radius, read live from `hyprctl`.

## Gallery

Eight snippets, eight themes, every image made by OmaCodeSnap. See
[`docs/gallery/SOURCES.md`](docs/gallery/SOURCES.md) for where each piece
of code came from and how to reproduce a render.

| | |
|---|---|
| ![DaisyStack's realtime push, Kanagawa](docs/gallery/01-ruby-push-kanagawa.png) A realtime push demo (Ruby, from DaisyStack) — **Kanagawa** | ![A bounded worker pool, Ristretto](docs/gallery/02-go-ristretto.png) A bounded worker pool (Go) — **Ristretto** |
| ![sigmoid and softmax, Catppuccin](docs/gallery/03-rust-catppuccin.png) `sigmoid`/`softmax` (Rust) — **Catppuccin** | ![Quotes on why Ruby is beautiful, Rosé Pine](docs/gallery/04-ruby-quotes-rose-pine.png) Quotes on why Ruby is beautiful — plain text, no editor — **Rosé Pine** |
| ![Trapezoidal integration, Nord](docs/gallery/05-fortran77-nord.png) Trapezoidal integration (**Fortran 77**) — Nord | ![A stack class, Everforest](docs/gallery/06-delphi-everforest.png) A stack class (**Delphi**) — Everforest |
| ![A VAX MACRO-32 routine, Osaka Jade](docs/gallery/07-vax-macro32-osaka-jade.png) A greeting routine (**VAX MACRO-32**, 1980s DEC minicomputer assembly) — Osaka Jade | ![6809 assembly, Retro 82](docs/gallery/08-6809-asm-retro82.png) Clear-screen routine (**6809 assembly**, in the style of the Hitachi Basic Master) — Retro 82 |

The last four have no Zed grammar behind them; `SOURCES.md` explains how
they were coloured.

## Contributing

Bug reports, feature requests and pull requests are welcome. See
[CONTRIBUTING.md](CONTRIBUTING.md) for the development loop and
[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) for how we treat each other.
The current version is the `version` field in
[`manifest.json`](manifest.json), tagged `v<version>` in git.

## Licence

MIT (see `LICENSE`).
