# oc-wsl-tools

Opencode helper tools for WSL — installed, updated and removed as a set.

Five tools, one `install.sh`, one `uninstall.sh`, and nothing else touched.

---

## What is in here

| Tool | What it does | Needs |
|---|---|---|
| [`paste-image`](#paste-image) | puts an image from the **Windows** clipboard into opencode | WSL interop |
| [`opencode-model-caps`](#opencode-model-caps) | manages per-model context limits | `python3`, `opencode` |
| [`opencode-provider-del`](#opencode-provider-del) | removes a provider completely | `python3`, `opencode` |
| [`opencode-compaction-help`](#opencode-compaction-help) | a reference for opencode's context behaviour | — |
| [`browser-plugin-install` / `-token` / `-uninstall`](#the-browser-plugin-family) | manages the browser plugin and its MCP server | `jq` |

The clipboard **mirror** (text copied in opencode reaching the Windows
clipboard) is *not* here — it has a repository of its own, because the
problem deserves a write-up of its own:
**[oc-wsl-clipboard-fix](https://github.com/tkoziara/oc-wsl-clipboard-fix)**.
`install.sh` tells you if it is missing.

---

## Install

```sh
git clone git@github.com:tkoziara/oc-wsl-tools.git
cd oc-wsl-tools
./install.sh
```

The tools land in `~/.local/bin` (which is ahead of `~/.opencode/bin` in
`PATH`). `paste-image` also gets a canonical copy in
`~/.config/opencode/scripts/paste-image.sh`, with `~/.local/bin/paste-image`
as a symlink to it.

**Your opencode configuration is not modified.** The tools that edit it are
tools *you* run — `install.sh` never runs them for you.

### Options

| Option | Effect |
|---|---|
| `--no-browser` | do not install the browser plugin scripts |
| `--no-paste-image` | do not install `paste-image` |
| `--dry-run` | show what would happen, change nothing |
| `--uninstall` | run `uninstall.sh` instead |

## Uninstall

```sh
./uninstall.sh
```

`uninstall.sh` undoes exactly what `install.sh` recorded, and nothing else:

- a tool that was **replaced** is restored from its pristine copy
- a tool that did **not exist** before is removed
- a tool you have **edited** since the install is left alone and reported —
  your work is not the script's to delete

| Option | Effect |
|---|---|
| `--purge` | also delete the manifest, the backups and the state directory |

---

## The tools

### paste-image

**The problem.** Press <kbd>Ctrl</kbd>+<kbd>V</kbd> in opencode with an image
on the Windows clipboard and nothing happens — no attachment, no error, no
log. opencode reads the clipboard through OpenTUI's native library, which on
Linux talks to Wayland or X11. Under WSL there is usually neither, so the
read yields nothing and the paste is a silent no-op.

Tracked upstream as [anomalyco/opencode#49895](https://github.com/anomalyco/opencode/issues/49895),
still open; a fix is proposed in PR #57470. **opencode 2.4.3 still has no
Windows-clipboard image read at all** — the binary contains no
`System.Windows.Forms` and no `Get-Clipboard`.

**The workaround.** This script does the job itself through PowerShell
interop — no Linux packages needed, no `xclip`, no `wl-clipboard`:

```sh
paste-image                 # save it, print the path, copy the path to the clipboard
paste-image --no-copy       # save it and print the path only
```

Win+Shift+S to grab a screenshot, run `paste-image`, and paste the path into
the prompt (or reference it with `@<path>`).

The image is validated by its 8-byte PNG signature before it is kept, and the
directory is trimmed so it cannot grow without bound.

| Variable | Default | Meaning |
|---|---|---|
| `PASTE_IMAGE_DIR` | `$XDG_DATA_HOME/opencode/images` | where to save |
| `PASTE_IMAGE_KEEP` | `50` | how many captures to retain |

### opencode-model-caps

opencode has no global context cap. The way to get one is to write a
`limit.context` per model into the config's `provider` block — which is
tedious, and easy to get wrong.

```sh
opencode-model-caps list        # every model: real vs effective limit, trigger, provenance
opencode-model-caps show        # what the config manages right now
opencode-model-caps add -i      # interactive picker, ranges ok ("2,18,19-22")
opencode-model-caps sync        # THE maintenance pass - idempotent
opencode-model-caps clean       # drop artifacts + stale .bak files
opencode-model-caps diff        # what "add" would change; writes nothing
```

`list` shows where every limit comes from: the `models.dev` catalog, the same
model under another provider, the service's own report, or a placeholder.

**What it will not do** — these are enforced, not just documented:

1. **Never raise a limit.** A model already below the cap is reported and
   skipped. Writing a cap above the real context turns clean auto-compaction
   into hard provider-side overflow errors.
2. **Never cap a placeholder.** opencode reports 200k/32k for models that
   `models.dev` has not published; capping one would write a limit *above*
   what the provider is assumed to accept.
3. **Never guess.** Unknown ids are preserved, not invented.
4. **Refuse `--cap <= 32000`** outright: no headroom, every turn compacts.
5. **Warn** when the resulting trigger drops below 150,000 — compaction-loop
   territory.
6. **Back up before every write**, with retention (newest 3 by default).
7. **Verify** through `opencode debug config` that the limits actually
   resolved.

The `provider` block may be spelled `provider` or `providers` — opencode
accepts both and merges them. The tool follows whichever the file already
uses, and manages both if both are present.

33 regression checks: `opencode-model-caps --selftest`.

### opencode-provider-del

Deleting a provider from `auth.json` is not enough. opencode keeps provider
configuration in several places, and a half-removed provider comes back:

1. credentials — `$XDG_DATA_HOME/opencode/auth.json`
2. global config — `~/.config/opencode/opencode.json` (or `.jsonc`)
3. project configs — `opencode.json(c)` and `.opencode/opencode.json(c)` in
   every project directory

```sh
opencode-provider-del google              # remove it everywhere
opencode-provider-del google -n           # preview the plan
opencode-provider-del google -l           # report where it lives; change nothing
opencode-provider-del google --keep-auth  # partial, for debugging
```

It writes timestamped backups, prunes them, and verifies afterwards.

One thing it cannot do for you: if the provider still lists models after the
removal, it is materialised from the `models.dev` catalog and has to be added
to `disabled_providers` in the config.

11 regression checks: `opencode-provider-del --selftest`.

### opencode-compaction-help

A reference document, not a program. It answers the questions that actually
come up:

- the exact trigger arithmetic, read out of the binary
- the `reserved` trap — why `buffer: 15000` does nothing
- **floor values**: the baseline cost of a session is the system prompt plus
  the tool definitions plus your project instructions, and it varies from 8K
  to 44K depending on the project and the agent. It is measured, not
  assumed.
- recipes, a verification toolkit, and the gotchas ranked by how much time
  they will waste

```sh
opencode-compaction-help            # print everything
opencode-compaction-help --undo     # how to revert the managed limits
```

The numbers in it were measured on one machine. They show the shape of the
spread; section 7 has the commands to measure your own.

### The browser plugin family

Manages [`@vymalo/opencode-browser`](https://www.npmjs.com/package/@vymalo/opencode-browser)
— an opencode plugin that gives the model hands in a real browser, over 34
`browser_*` tools, driven by a companion Chrome/Firefox extension.

```sh
browser-plugin-install     # add the plugin, drop the old MCP server
browser-plugin-token       # print the bridge URL and token for the extension
browser-plugin-uninstall   # remove the plugin and the MCP server
```

`install` and `uninstall` are idempotent, back the config up before editing
it, and leave every unrelated plugin and MCP server alone. The bridge token
is printed to your terminal only — never logged, never committed.

**Compatibility with opencode 2.4.3.** Verified, not assumed:

- opencode still reads the `plugin` key, although it is marked deprecated in
  the schema, and normalises it into `plugins` as
  `{"package": ..., "options": ...}`.
- opencode accepts the MCP server map in the flat `mcp.<name>` form and
  normalises it into `mcp.servers.<name>`.
- The npm package is alive (0.20.2) but pins `@opencode/plugin` 2.2.6, while
  you are likely on a newer opencode. The plugin API has been stable across
  that range, but this is the one thing here that is not verified.

Both scripts remove the browser MCP server in **both** spellings, so a
server left behind by a newer opencode is not orphaned.

---

## What gets installed

| Path | What |
|---|---|
| `~/.local/bin/opencode-model-caps` | the model-limit manager |
| `~/.local/bin/opencode-provider-del` | the provider remover |
| `~/.local/bin/opencode-compaction-help` | the reference document |
| `~/.local/bin/browser-plugin-install` | the plugin installer |
| `~/.local/bin/browser-plugin-token` | the token reader |
| `~/.local/bin/browser-plugin-uninstall` | the plugin remover |
| `~/.config/opencode/scripts/paste-image.sh` | the canonical `paste-image` |
| `~/.local/bin/paste-image` | a symlink to it |
| `~/.local/state/opencode/oc-wsl-tools/manifest.json` | what was installed |
| `~/.local/state/opencode/oc-wsl-tools/backups/` | the pristine copies |

Nothing is written outside your home directory.

## Updating

```sh
git pull
./install.sh
```

The install is idempotent: re-running it replaces the tools and keeps the
original backups from the first run, so `./uninstall.sh` still restores what
was there before you ever touched this repository.

## Requirements

- WSL (for `paste-image`; the other tools work anywhere)
- `python3` — required by `install.sh` and by two of the tools
- `jq` — required by the browser plugin scripts
- the `opencode` binary — required by the two config tools

Missing optional dependencies are reported at install time, and the tools
say so themselves when you run them.

## Development

```sh
./test/install-test.sh               # the install/uninstall suite (23 checks)

python3 -m py_compile tools/opencode-model-caps tools/opencode-provider-del
bash -n install.sh uninstall.sh lib/common.sh
opencode-model-caps --selftest        # 33 checks
opencode-provider-del --selftest      # 11 checks
```

The install/uninstall suite runs against a throwaway `HOME`, so it never
touches your real `~/.local/bin` or your configuration.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
