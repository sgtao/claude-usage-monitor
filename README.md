# claude-usage-monitor

**English** | [日本語](README.ja.md)

## Overview
A mod (plugin name: `usage-monitor`) that shows a **USAGE MONITOR** above the prompt input in Claude Code.

### Screenshot
```
╭──────────────────────────────────────────────────────────────╮
│ USAGE MONITOR           ■ account ■ this session ░ free [ x ] │
│ 5h [██████░░░░░░░░░░░░░░░░░░] 12.0% +3.1% ⟳ 4h51m             │
│ 7d [█░░░░░░░░░░░░░░░░░░░░░░░]  4.0% +0.4% ⟳ 4d19h             │
│ ses 445.1k tok │ in 16.3k out 3.7k cache 425.0k │ cost $1.85  │
╰──────────────────────────────────────────────────────────────╯
```

![image](./assets/images/screenshot.png)

### Features
- **5h / 7d**: Usage of your account's rate limits. In each bar, magenta is what this session used, cyan is everything else, and the dimmed blocks are free. The time on the right is how long until the limit resets.
- **+x.x%**: The increase since the first usage reading this session captured (it goes back to 0 when you restart; `/reload-plugins` keeps it, and only the first reload after updating from 0.2.0 starts again from 0). It is an estimate: it is the rise in your account-wide usage, so use by other sessions or devices on the same account during that time is included too. When the limit window resets, the increase is counted again from the new window's first reading.
- **ses**: This session's total tokens (input, output, cache), the in / out / cache breakdown, and the cost. Tokens count only the main conversation; subagent usage is not included. `cache` is the cache reads plus cache writes. `cost` is the session total from Claude Code, which includes subagent usage.
- **ul** (when a limit is set): a bar and a percentage of this session's tokens against the limit, on one row below the 5h / 7d rows. The count is input + output + cache writes. The percentage is cut off to one decimal and followed by the limit in grey (for example `16.1% / 1.0M`), but the colour is decided by the unrounded ratio, so 80.0% can show in orange. With no use the bar has no cells; once anything is used it has at least one, and below 100% it keeps at least one empty cell. The bar and the percentage are magenta up to 80%, orange above 80%, and red above 100%. Subagent usage is not included; the value grows only at the end of a turn, and a turn that was interrupted or failed may not be counted. If the connection returns no usage, it stays at 0.0% (not yet confirmed in a closed network). The count covers only this conversation; several conversations are not added together. A restart is expected to reset it to 0, and the behaviour after `/clear` and `/resume` is not yet confirmed. It is not a daily or monthly limit.
- **limit** (optional): shows this session's tokens against a limit, at the end of the ses line such as `ses … │ limit 161.7k / 1.0M`. Set the limit either during a session with `/usage-monitor limit 10M` (`/usage-monitor limit off` removes it, `/usage-monitor limit on` brings back the value set before `off` (or, if none was set, the environment variable's value), and `/usage-monitor limit` shows the current limit), or before starting Claude Code with the environment variable `CLAUDE_USAGE_SESSION_TOKEN_LIMIT` (for example `10M` or `1.5`). The unit is M only (1M = 1,000,000), and both ways read the value the same way; the value must be at least 1,000 tokens (`0.001`) and below 1,000M. When both are set, the command's limit takes priority. The count is input + output + cache writes (cache reads are not counted). The line turns orange above 80% and red above 100%. A value it cannot read shows a one-line note. Whether a command limit survives a restart or `/clear` is not yet confirmed.
- When rate-limit values can't be read, such as in environments without a subscription, "waiting for the first rate-limit reading…" is shown, unless a limit is set: then the `ul` row takes its place.

## Installation

In a Claude Code session in the terminal, enter the following. Replace `<owner>` with the GitHub user or organization name that hosts this repository (`claude-usage-monitor`).

```
/plugin install usage-monitor --marketplace sgtao/claude-usage-monitor
```

Answer `y` to `Add marketplace?`, and press Enter at the scope prompt that follows (user scope). To install from a local folder, give the path of the cloned folder instead of `<owner>/claude-usage-monitor`.

You can toggle the band on and off with `/usage-monitor` (or hide it with `[x]`).

### Install from a clone or tarball (`scripts/install.sh`)

From the folder where you cloned the repository (or extracted a tarball), you can choose where to install. After copying, the script also runs `claude plugin marketplace add` and `claude plugin install`.

```sh
bash scripts/install.sh                  # user: copy to ~/.claude/plugins/claude-usage-monitor (user scope)
bash scripts/install.sh --project [DIR]  # repository: copy to DIR (default: current directory)/.claude/plugins/claude-usage-monitor (project scope)
bash scripts/install.sh --target DIR     # any: copy to DIR/claude-usage-monitor (user scope)
bash scripts/install.sh --uninstall      # remove only this plugin (user scope; --project DIR / --target DIR also work)
bash scripts/install.sh --status         # show the state (read only)
bash scripts/install.sh --zip [FILE]     # make a ZIP for Claude Desktop (default: dist/usage-monitor-<version>.zip)
```

| Option | Meaning |
|---|---|
| `-y`, `--yes` | Run without asking for confirmation |
| `--no-register` | Only copy; do not register with `claude` |
| `--dry-run` | Change nothing; only show what would be done |

- The plugin is loaded from the install location. Do not move or delete it after installing.
- `--uninstall` removes this plugin's record and registration through `claude`, then the copied files (only when no registration still points at them, and never a folder with `.git`). It does not touch the account copy `usage-monitor@synced`; the script shows how to disable or remove it.
- On Windows, use `scripts\install.ps1` with the same options (for example `powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 -Uninstall`). Windows PowerShell 5.1 is required; it has not been run on Windows yet.

### Claude Desktop: upload a ZIP

`bash scripts/install.sh --zip` makes `dist/usage-monitor-<version>.zip`, with the `claude-usage-monitor/` folder as the only top-level entry. In Claude Desktop, choose Customize > Plugins > Add > Upload plugin, then select the ZIP. A same-named plugin installed from your computer takes precedence over the account copy, and `/reload-plugins` or a restart is needed to apply changes.
- Only one registration exists for the marketplace name `claude-usage-monitor` (shared by user and project scopes). If it is already registered from another source (such as GitHub), the script warns you before running, and the registration is repointed.
- The `--project` setting is written to `<DIR>/.claude/settings.json` with an absolute path. When sharing with a team, have each person run `install.sh`.
- To update, fetch the new content, run the same command again, and enter `/reload-plugins`.

## Detailed distribution and installation guide (for non-engineers)

[docs/share-and-install-guide.md](docs/share-and-install-guide.md) (in Japanese) covers, for both the person distributing the plugin and the person using it, the steps, how to read the screen, how to turn it off or remove it, and what to do when something goes wrong.

## Development
Commands for checking your work during development.
- Validate the configuration and the shape of the code, verify the logic with tests, and run the plugin for real to see how it behaves on screen
- Check in this order: shape (validate) → logic (test) → actual behavior (--plugin-dir)

```sh
claude plugin validate .
claude plugin test .
claude --plugin-dir .
```

### Automatic check before push (pre-push hook)

Before `git push`, `claude plugin validate .` and `claude plugin test .` run automatically. If either fails, the push is aborted. What is checked is the content of the commits being pushed, not the working tree.

```bash
bash scripts/setup-hooks.sh            # enable in this clone (core.hooksPath = .githooks)
bash scripts/setup-hooks.sh --remove   # disable
git push --no-verify                   # bypass once
```

- The hook setting is needed in each clone (it is written to `.git/config` and is not part of the repository).
- In environments where the `claude` command is not on PATH (such as GUI Git clients), the push is aborted.

## License

[MIT](LICENSE)

---

🤖 Built with [Claude Code](https://claude.com/claude-code)
