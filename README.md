# workspace

IDEs are for people who like clicking things. The kool kids use vim in tmux with [Claude Code](https://docs.anthropic.com/en/docs/claude-code) running in a split pane — no GUI, no Electron, no waiting for VS Code to "index your project."

This tool manages the boring parts: spin up isolated git worktrees with their own ports, Redis DBs, and overmind processes so you can juggle multiple features without anything stepping on anything else. One command to create a workspace, one to tear it down, and Claude Code sessions get consolidated back to the main project when you're done.

Opinionated? Absolutely. It assumes you're running Rails, tmux, overmind, and vim. If that's not your stack, this isn't your tool.

## Features

- Create isolated workspaces using git worktrees
- Initialize the main checkout as a workspace with port/Redis allocation
- Pull remote branches into workspaces (with PR description fetching)
- Resume existing workspaces with a single command
- Auto-configured tmux sessions with vim + shell + server windows
- Random port assignment to avoid conflicts between workspaces
- A readable hostname per workspace (`my-feature.myapp.test`) routed by Caddy, on top of the port
- Automatic Redis DB allocation (1-15) across all projects
- Per-project Procfile customization (direct or via templates)
- Automatic `.env` copying with workspace-specific overrides
- Claude Code session consolidation on workspace deletion
- Shell completions for bash and zsh
- PR status display in workspace list (via GitHub CLI)
- Agent status column in `list` — see at a glance which workspace's Claude session needs you

## Assumptions

This tool is designed for Rails projects with the following setup:

### Environment files

Your project uses a `.env` file for configuration. The tool copies this file to each workspace and adds workspace-specific variables.

If the main checkout has a gitignored `config/master.key`, it's copied into the new worktree too (only when the worktree doesn't already have one), so apps that keep secrets in `credentials.yml.enc` — Active Record encryption keys, for example — boot and pass tests without any manual copying. Projects without a `master.key` are unaffected.

### Vite

Your project uses Vite for asset compilation. Each workspace gets a unique `VITE_RUBY_PORT` to avoid conflicts.

### Session store

To allow multiple workspaces to run simultaneously without sharing sessions, your app should read the session cookie name from an environment variable.

In `config/initializers/session_store.rb`:

```ruby
session_key = ENV.fetch("SESSION_COOKIE_NAME", "_myapp_session")
Rails.application.config.session_store :cookie_store, key: session_key
```

Each workspace automatically gets a unique `SESSION_COOKIE_NAME` (e.g., `myapp_cookie_3102`).

### Redis

Each workspace gets its own Redis DB number (1-15) to avoid data conflicts. The tool scans all projects' worktrees to find the next available DB.

## Requirements

- git
- tmux
- overmind
- gum (for styled output)
- gh (optional, for PR status in `list` and PR descriptions in `pull`)
- jq (optional, for `install-hooks` — the agent status column)
- caddy + dnsmasq (optional, for `<feature>.<project>.test` hostnames — see [Hostnames](#hostnames))

### macOS

```bash
brew install tmux overmind gum gh jq
```

## Installation

```bash
git clone <this-repo> ~/workspace-tool
cd ~/workspace-tool
./install.sh
```

The installer will:
- Copy the `workspace` script to `~/.local/bin/`
- Install shell completions for your shell (bash or zsh)
- Create an example `~/.workspaces.yml` if it doesn't exist

Make sure `~/.local/bin` is in your PATH:

```bash
export PATH="$HOME/.local/bin:$PATH"
```

## Configuration

Edit `~/.workspaces.yml` to add your projects:

```yaml
projects:
  myapp:
    path: ~/projects/myapp/main          # Main checkout (source of .env)
    worktree_dir: ~/projects/myapp/workspaces      # Where worktrees are created
```

### Hostname routing (optional)

Two top-level keys control where the Caddy snippets live and which Caddyfile imports them. The defaults match a Homebrew install:

```yaml
caddy_dir: ~/.workspaces/caddy           # one snippet per workspace
caddyfile: /opt/homebrew/etc/Caddyfile   # must `import <caddy_dir>/*.caddy`
```

### Test databases (optional)

By default every worktree of a project shares one test database, so two test runs at once truncate each other's tables. Set `test_database` to the project's test database name to give each workspace its own:

```yaml
projects:
  myapp:
    path: ~/projects/myapp/main
    worktree_dir: ~/projects/myapp/workspaces
    test_database: myapp_test
```

The project's `config/database.yml` has to read the variable. Without it set (the main checkout, CI) the name stays what it was:

```yaml
test:
  database: <%= ENV.fetch("TEST_DB_NAME", "myapp_test") %><%= ENV["TEST_ENV_NUMBER"] %>
```

What it does:

- `new`, `pull` and `resume` write `TEST_DB_NAME=myapp_test_<workspace>` to the workspace's `.env` and create that database, empty, if it's missing. Rails loads the schema on the first test run (`maintain_test_schema!`). `resume` also does this for a workspace whose session is already running, which is how to backfill older ones; run `bin/spring stop` there afterwards if it uses Spring.
- `delete` drops the database and its parallel-test siblings: the exact name, or the name plus digits (`myapp_test_foo2`, `myapp_test_foo_2`). It never drops `myapp_test`, the main checkout's own workers, or a database that belongs to another workspace.
- The main checkout keeps the bare name.
- If Postgres isn't running, both just print a warning.

The name is the worktree directory in lowercase, with other characters turned into `_`. Three cases differ: an all-digit directory gets a `w` (`404` becomes `myapp_test_w404`), a name over 58 characters is cut and ends in a short hash, and so is one that another workspace's parallel workers could use (`foo-2` next to `foo`).

Commands always go to the local Postgres server, ignoring `PGHOST` and `PGSERVICE`. `parallel_tests` still needs `bin/rails parallel:create` once per workspace; Rails' built-in `parallelize` makes its own.

### Custom Procfile (optional)

By default, each workspace gets a `Procfile.workspace` with:

```
web: RUBY_DEBUG_OPEN=true bin/rails server -p $RAILS_PORT
vite: bin/vite dev
worker: RUBY_DEBUG_OPEN=true bundle exec sidekiq -C config/sidekiq.yml
```

To customize this, create a `Procfile.workspace` in your project's main path and it will be copied directly into each new workspace. Alternatively, create a `Procfile.workspace.template` which works the same way but signals that the file is a template. If both exist, `Procfile.workspace` takes precedence.

Since Overmind automatically loads `.env` before starting processes, your Procfile can reference environment variables:

```
web: RUBY_DEBUG_OPEN=true bin/rails server -p $RAILS_PORT
vite: VITE_RUBY_PORT=$VITE_RUBY_PORT bin/vite dev
worker: bundle exec sidekiq -q default -q mailers
```


## Usage

### Initialize the main checkout

```bash
workspace new myapp main
```

Sets up the main project directory as a workspace with port/Redis allocation, a `Procfile.workspace`, and a tmux session — without creating a worktree. Use `main` or `master` as the feature name.

### Create a feature workspace

```bash
workspace new myapp my-feature
```

This will:
1. Fetch latest from the default branch (`main` or `master`, auto-detected)
2. Create a git worktree at `~/projects/myapp/my-feature` with a new branch
3. Copy `.env` (and `config/master.key`, if present) from the main project and add workspace-specific settings (ports, session cookie, Redis DB, and a [test database](#test-databases-optional) if the project opts in)
4. Register `http://my-feature.myapp.test` with Caddy (see [Hostnames](#hostnames))
5. Create a tmux session `myapp-my-feature` with:
   - `code` window: vim (with `tmp/my-feature.md` open) + shell
   - `server` window: runs nvm use, bundle install, yarn install, then overmind
6. Generate `tmp/my-feature.md` with workspace details

### Create a workspace from an existing branch

```bash
workspace new myapp my-feature --existing
```

Like `new`, but instead of creating a new branch from the default branch, it creates the worktree from an existing local branch. Useful when you started work directly on a branch in the main checkout and want to move it into its own workspace.

### Pull a remote branch

```bash
workspace pull myapp remote-branch
```

Like `new`, but checks out an existing remote branch instead of creating one. If a PR exists for the branch, its title and description are included in the scratchpad.

### Resume a workspace

```bash
workspace resume myapp my-feature   # Resume one workspace
workspace resume myapp              # Resume all workspaces for project
workspace resume --all              # Resume all workspaces across all projects
workspace resume myapp my-feature --no-procs   # tmux only, don't start the processes
```

Re-creates the tmux session and server for an existing worktree (e.g., after a reboot). Reads port configuration from the existing `.env` file and makes sure the workspace's hostname is registered with Caddy and, if the project opts in, that its [test database](#test-databases-optional) exists.

A crash or hard shutdown can leave `.overmind.sock` behind, and `overmind start` then refuses with "it looks like Overmind is already running". So resume, `procs`, `stop` and `snapshot` treat a socket that nothing answers on (`overmind status` fails) as stale and delete it.

`--no-procs` (or `--no-proc`; anywhere on the line, and it works with the project-level and `--all` forms too) builds the same tmux session but skips the bundle/yarn setup and `overmind start`, leaving the `server` window as a plain shell. Start the processes later with `workspace procs myapp my-feature start`. The banner and the resume output both show that command.

### Snapshot and restore (restarting the computer)

```bash
workspace snapshot                  # save what's open, before you restart
workspace resume --snapshot         # after the restart: reopen exactly that
workspace resume --snapshot --no-procs   # same, without starting any processes
workspace resume --snapshot path/to/other.json
```

`workspace snapshot` writes `~/.workspaces/snapshot.json`, and the previous one goes to `snapshot.prev.json`. The snapshot records every tmux session that's open:

- **Workspace sessions**: project, feature, and whether the processes were running. They come back through `resume`, with `--no-procs` for any whose processes were stopped.
- **Other sessions** (a control-room session, ad-hoc ones): their windows and panes, recreated as shells in the same directories.
- **Claude Code**: the session id of every pane running `claude`. Restore types `claude --resume <id>` there, in the directory it started in, keeping `--permission-mode` if it was set. A pane running Claude without a session id (e.g. `claude agents`) gets its command line replayed. In a workspace, the first Claude in the `code` window goes into the right-hand shell pane, and any others get a new split.

This is different from `resume --all`, which brings back every worktree on disk (parked ones too) and starts every server. The snapshot brings back only what was actually open.

Sessions that are already running are skipped, and so are worktrees deleted since the snapshot.

**Crash cover.** You don't have to remember to take a snapshot. `new`, `pull`, `resume`, `stop`, `procs` and `delete` refresh it in the background when they finish. So does every Claude start, via the SessionStart hook from `install-hooks`. Automatic snapshots never overwrite one taken under an earlier tmux server. After a restart or a crash, the old snapshot stays put until you run `resume --snapshot`, or a manual `workspace snapshot` to start over. Without that rule, opening the first new session would wipe the record of everything else.

Claude session ids come from `~/.claude/sessions/<pid>.json`, which Claude Code keeps for each running process. That file is internal to Claude Code, so the SessionStart hook also stores the id on the tmux pane (`@claude_session`), and the snapshot falls back to that. Requires `jq`.

### Stop a workspace

```bash
workspace stop myapp my-feature     # Stop one workspace
workspace stop myapp                # Stop all workspaces for project
```

Gracefully stops overmind and kills the tmux session.

### Restart a workspace's processes

```bash
workspace procs myapp my-feature restart   # one workspace (or `main`)
workspace procs myapp restart              # every workspace with running processes
workspace procs myapp my-feature stop
workspace procs myapp feat-a feat-b restart # several at once
workspace procs myapp start                # every workspace with tmux up but processes stopped
```

Controls only the `Procfile.workspace` processes (web, vite, workers); the tmux session and your editor stay put. `start` sends `overmind start` to the session's `server` window. `restart` is a full quit + start rather than `overmind restart`, because overmind loads `.env` once at startup and dotenv won't override a variable that's already set — so a process-level restart would keep stale values like an old `DB_NAME`. Named `procs` (for the Procfile) rather than `overmind` so it outlives a change of process manager. The action can go anywhere in the arguments (`procs restart myapp` works too). Without a feature, stop/restart only touch workspaces whose processes are running, and start only touches ones with a tmux session but no processes — fully stopped workspaces are skipped; bring those up with `resume`.

### Delete a workspace

```bash
workspace delete myapp my-feature
workspace delete myapp my-feature --force  # Skip confirmations
```

This will:
1. If `docs/local` holds untracked files, offer to copy them to `docs/local/rescued-<feature>/` in the main worktree, skip, or abort before anything is torn down
2. Stop overmind
3. Kill the tmux session
4. Confirm, then remove the git worktree
5. Move any Claude Code sessions to the main project (so they appear in `claude resume`)
6. Drop the workspace's test database and its parallel-test siblings, if the project sets `test_database`
7. Remove the workspace's hostname from Caddy
8. Confirm, then optionally delete the branch

Because `docs/local` is gitignored, real files there would be lost with the worktree. The rescue prompt copies only real files (symlinks inside `docs/local` point to shared locations that survive deletion, so they're left alone) and defaults to **abort**, so a stray keypress never deletes anything. The feature scratchpad is excluded — it's throwaway by design and deleted with the worktree without prompting (this also covers older workspaces that kept it in `docs/local`).

Use `--force` to skip the confirmations (auto-deletes the branch too, and auto-rescues any `docs/local` files since copying is non-destructive). The main workspace cannot be deleted.

### Archive and resume a workspace

To free up a workspace without losing your work:

1. `workspace delete myapp my-feature` — answer **yes** to remove the worktree, **no** to keep the branch
2. The worktree is removed but your branch and commits remain in git
3. Later, `workspace resume myapp my-feature` — detects the existing branch, creates a fresh worktree from it, allocates new ports, and starts a new tmux session

This is useful when you want to park a feature and reclaim the disk space / Redis DB / ports, then pick it back up later.

### List workspaces

```bash
workspace list              # All projects
workspace list myapp        # Specific project
workspace list --pr         # Include PR status (slower, queries GitHub)
workspace list myapp --pr   # Specific project with PR status
workspace list --recent     # Sort by last active across projects
```

Shows all active worktrees (including main if initialized) with their hostname and tmux status. Use `--pr` to include PR status (open/merged/closed) via GitHub CLI. The **Status** column reports the state of each workspace's Claude Code session (see below).

The **Last active** column shows when each workspace was last worked on — the newer of its latest Claude Code session activity and its latest git operation (commit/checkout/pull). Within each project, rows sort most-recent-first; `--recent` drops the project grouping and sorts the whole list most-recent-first instead, which is handy after a reboot to see what you had open. Recent activity shows as relative time (`14m ago`, `2d ago`), older activity as a date (`Jun 12`), and a blank means no signal (never used with Claude, no local git activity).

### Agent status

Each workspace's Claude Code session reports what it's doing, so you can glance across your workspaces and see which one is waiting on you. The status shows up in two places.

**In the tmux session chooser** (`prefix + s`) — usually where you decide what to jump into next:

```
(0) + tract-main: ◐
(1) + epub-appraisal: ● (attached)
(2) + epub-billing: ◇
(3) + epub-support-plan: ○
(4) + scratch:
```

**In `workspace list`**, as a Status column:

```
Project  Workspace   Branch     Host                  Tmux     Last active  Status
-----------------------------------------------------------------------------------
myapp    main        main       main.myapp.test       running  2m ago       ◐ working
myapp    checkout    checkout   checkout.myapp.test   running  8m ago       ● unread
myapp    billing     billing    billing.myapp.test    running  4m ago       ◇ waiting
myapp    search      search-ui  search.myapp.test     running  1h ago       ○ read
myapp    invoices    invoices   invoices.myapp.test            Jun 12
```

- **◐ working** (green) — a prompt is being worked on
- **● unread** (blue) — the turn finished while you were looking elsewhere
- **○ read** (grey) — finished and you've seen it, or a session just started
- **● blocked** (red; stored as ▲) — waiting on a permission prompt. Only `permission_prompt` / `elicitation_dialog` notifications count; the idle-reminder notification is ignored, or it would turn every finished session red a minute later
- **◇ waiting** (yellow) — paused on background work (CI, a deploy, a long shell job, a subagent) — it'll wake itself up
- *(blank)* — no live session, or no Claude session reporting

#### How it works

Install the hooks once (requires `jq`):

```bash
workspace install-hooks
```

This merges a small set of hooks into `~/.claude/settings.json` — non-destructively (existing hooks are preserved) and idempotently (re-running won't duplicate). Each Claude session then records its state in its tmux **window's** `@agent_status` user option. Nothing is written to disk, and nothing happens when `claude` runs outside tmux.

#### More than one Claude in a session

A tmux session can hold several Claude sessions — a control room typically runs one per window. They all share a session, so if each wrote its glyph at session scope, whichever moved last would win: a session going ○ idle would silently erase another window's ▲. The glyph that means *go look at this* is the one most likely to be clobbered, because ○ and ● fire constantly.

So each Claude records on its own window, and the session shows the **most attention-worthy glyph among its windows** — ▲ blocked > ● unread > ◐ working > ◇ waiting > ○ read. A session line therefore answers the question it's actually asked: *does anything in here need me?*

#### Unread vs read, and colour

Unread/read isn't something Claude knows — it's whether *you* have looked. The Stop hook decides at the moment a turn ends: if that pane is the active pane of the active window and a client has terminal focus (`focus-events on`), it goes straight to ○ read; otherwise ● unread. A tmux hook then flips ● to ○ when you land on the window (`select-window`, `client-focus-in`, …) via a small helper, `~/bin/tmux-agent-read`. `workspace install-hooks` prints the `~/.tmux.conf` lines for those hooks, plus the `@agent_icon` format that maps stored glyphs to colours.

Colours are the basic named ANSI colours so they follow your terminal palette. The "read" grey is `colour245`, not `brightblack` — on Solarized, brightblack is the background colour and the icon vanishes.

To see them individually as well, put the glyph in your window list:

```tmux
set -g window-status-format '#I #{?#{@agent_status},#{@agent_status} ,}#W'
```

```
 me    0 ● tract-bot │ 1 ▲ organic-call │ 2 ◇ ec2-instance │ 3 ○ auburn-canvas
```

(Two Claude sessions in two *panes* of the same window still collide — the last one to move wins. One per window is the assumption.)

The `Stop` hook is the only one that looks at what Claude hands it: Claude Code passes a `background_tasks[]` array on stdin, and a non-empty one means the turn ended only because the session is parked waiting for background work to wake it. That's ◇ rather than ▲. It's read with `jq`; if `jq` isn't on the session's `PATH`, the hook just falls back to ▲.

`workspace list` reads that option automatically. To also show it in the tmux session chooser, add the binding `install-hooks` prints to your `~/.tmux.conf`:

```tmux
bind s choose-tree -Zs -F "#{?#{@agent_status},#{@agent_status}#{?session_attached, ,},}#{?session_attached,(attached),}"
```

The format is deliberately lean. `choose-tree` builds each line as `(key) + <session_name>: ` itself and only *then* appends `-F`, so the format can only ever add to the right of the name — printing `#{session_name}` there just showed it twice, and a window count only pushed the glyph further out. What's left says only what the line doesn't already: the glyph, and whether the session is attached.

Getting the glyphs into a flush-left column would mean `-K`, which overrides the `(0)`-`(9)` shortcut column — and since `-K` sets the *actual* hotkey, not just its label, that trades instant-jump for alignment. Not worth it.

Only sessions **started after** installing the hooks report status — restart `claude` in any already-running workspace to pick it up.

### Show port allocations

```bash
workspace ports              # All workspaces
workspace ports --running    # Only workspaces with an active tmux session
```

Shows Rails port, Vite port, Redis DB, and hostname for all workspaces. Use `--running` to limit the table to workspaces that currently have a running tmux session.

## Hostnames

A port number doesn't tell you which project or workspace you're looking at. So on top of `http://localhost:<port>`, every workspace also answers at a readable hostname:

| Workspace                      | Hostname                       |
|--------------------------------|--------------------------------|
| `workspace new myapp my-feature` | `http://my-feature.myapp.test` |
| `workspace new myapp main`       | `http://main.myapp.test`       |

The hostname is a layer on top of the port — ports are assigned exactly as before and remain the source of truth. The hostname key is the worktree directory name (the same key the tmux session uses), lowercased and reduced to `[a-z0-9-]`, so a branch called `Feature/Foo_bar` becomes `feature-foo-bar.myapp.test`.

Two pieces make this work:

1. **DNS** — dnsmasq answers `127.0.0.1` for every `*.test` name (a wildcard; `/etc/hosts` can't do that).
2. **Routing** — Caddy listens on `:80` and picks the workspace's Rails port from the `Host` header. The tool writes one small snippet per workspace into `~/.workspaces/caddy/` and reloads Caddy whenever a workspace is created, resumed, or deleted.

Caddy being absent or stopped is only ever a warning: the port URL keeps working, and the snippets get written regardless so they're ready when Caddy is.

### Setup

Once per machine:

```bash
# 1. Wildcard DNS for .test (skip if `dscacheutil -q host -a name foo.test` already says 127.0.0.1)
brew install dnsmasq
echo 'address=/.test/127.0.0.1' >> /opt/homebrew/etc/dnsmasq.conf
sudo brew services start dnsmasq
sudo mkdir -p /etc/resolver
echo 'nameserver 127.0.0.1' | sudo tee /etc/resolver/test

# 2. Caddy, importing the tool's snippet directory
brew install caddy            # or `brew upgrade caddy` if it's old
cat > /opt/homebrew/etc/Caddyfile << 'EOF'
import /Users/<you>/.workspaces/caddy/*.caddy
EOF
brew services start caddy     # user-level service; macOS lets it bind :80 without root

# 3. Generate snippets for the workspaces you already have
workspace caddy-sync
```

Then, once per Rails app, allow `.test` hostnames in `config/environments/development.rb`:

```ruby
config.hosts << /\A[a-z0-9.-]+\.test\z/i   # <feature>.<project>.test
```

It has to be a regex: a leading-dot string like `".test"` only allows one subdomain level (`foo.test`), and workspace hostnames have two. Without the line Rails answers with its "Blocked host" page — which at least proves the request reached the right app.

If the app uses Vite (via `vite_ruby`), also point the HMR client at localhost in `vite.config.*`:

```js
server: {
  hmr: { host: 'localhost' },
}
```

Assets already go through Rails' Vite proxy, which rewrites the host, but the HMR websocket connects straight to the Vite port using the page's hostname. Vite 5.4.12+/6.0.9+ rejects that connection unless the host is localhost or listed in `server.allowedHosts`, so without this line the page renders but hot reload silently stops working on `.test` URLs.

Things that need real domains (Wistia's domain allowlist, for one) won't be satisfied by `.test`; for those, keep using an `/etc/hosts` entry plus the app's trusted-host env var by hand.

### Keeping snippets in sync

```bash
workspace caddy-sync
```

Regenerates every snippet from the worktrees on disk (reading each one's `RAILS_PORT`), removes snippets for workspaces that no longer exist, and reloads Caddy. It never touches the worktrees themselves. Run it after setting Caddy up for the first time, or any time hostnames and ports seem out of step. Snippets carry a `# Managed by workspace` header; any other `.caddy` file you put in the directory is left alone.

### Rollback

```bash
brew services stop caddy
```

Everything is exactly as it was: workspaces keep running on their ports, and the tool just prints a one-line warning when it can't reach Caddy. Delete `~/.workspaces/caddy/` and the `import` line if you want the config gone too.

## Workspace Layout

Each workspace gets:

```
~/projects/myapp/my-feature/
├── .env                      # Copied from main + workspace settings
├── .env.test                 # VITE_RUBY_PORT added, so Vite compiles in the test env
├── config/master.key         # Copied from main if it exists there (gitignored)
├── Procfile.workspace        # Copied from project or generated from default
└── tmp/
    └── my-feature.md         # Feature scratchpad (throwaway)
```

### Feature scratchpad (`tmp/<feature>.md`)

Each feature workspace gets a notes file under `tmp/` that opens in vim when the workspace starts. Living in `tmp/` keeps it out of git, away from committed docs in `docs/`, and out of the delete-time `docs/local` rescue prompt — it's torn down with the worktree, no questions asked. Older workspaces that still have a scratchpad in `docs/local/` (or `docs/`) keep working; the existing file is found and opened there.

Use it as a scratchpad for AI-assisted development: add context about what you're building, questions, tasks, reminders, and decisions made along the way. Point Claude at it so it has context for your feature.

When the feature is complete, ask Claude to convert the scratchpad into real documentation under `docs/` that can serve as memory/context for future changes or as a reference if you need a reminder of how something works.

## Environment Variables

Each workspace automatically gets:
- `RAILS_PORT` - unique Rails server port
- `VITE_RUBY_PORT` - unique Vite port (RAILS_PORT + 2)
- `SESSION_COOKIE_NAME` - unique cookie name (`<project>_cookie_<port>`)
- `REDIS_URL` - unique Redis DB (`redis://localhost:6379/<N>`)
- `TEST_DB_NAME` - its own test database, only if the project sets `test_database`

This allows running multiple workspaces simultaneously without conflicts.

The hostname is not written to `.env` — it's derived from the project and workspace names, and Caddy maps it to `RAILS_PORT`.
