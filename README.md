# invocateur

The CLI command is `invo`.

A Rust daemon that polls GitHub through your local authenticated `gh` CLI and
starts a coding agent in **Herdr** when you post a
configured bot mention. It can also monitor registered repositories for CI failures
and run scheduled coding-agent prompts and commands.
A Home Manager module provides systemd user services on Linux and launchd agents on macOS.

## CI failure monitoring

Register repositories explicitly to opt in. A repository name without an owner
uses the authenticated account returned by `gh api user`; explicit `owner/repo`
entries work for other owners. Checkout path mappings also accept ownerless names. Add these top-level TOML settings
before any tables:

```toml
ci_repositories = ["repo", "another-repo", "other-owner/shared-repo"]
ci_branches = ["main", "master", "dev"] # default; missing branches are skipped
ci_poll_interval_seconds = 60

[repositories]
"owner/repo" = "~/repos/repo" # optional checkout path override
```

The Home Manager equivalents are:

```nix
services.invocateur = {
  ciRepositories = ["repo"];
  ciBranches = ["main" "master" "dev"];
  ciPollInterval = 60;
  repositories."owner/repo" = "~/repos/repo";
};
```

CI polling is independent of `github_enabled` / `githubEnabled` and comment
polling. The default empty repository list disables it. Discovered repositories
are only a checkout catalog; CI monitoring requires explicit registration.
Checkouts use the configured path mapping or an existing discovered checkout;
otherwise they are shallow-cloned under `repos_directory/owner/repo` when needed,
subject to `clone_missing`.

Invocateur checks GitHub Actions runs for the **current branch-tip SHA**. It
selects the newest run for each workflow and event across all response pages,
ignores PR and merge-queue runs, and handles completed `failure`, `timed_out`,
and `action_required` conclusions. Successful, pending, skipped, and cancelled
runs do not trigger work. An older failure superseded by a newer successful or
pending run is ignored. See the [GitHub workflow runs API](https://docs.github.com/en/rest/actions/workflow-runs#list-workflow-runs-for-a-repository)
for the branch and commit filters. External CI providers are not monitored.

A failure creates one issue per repository, branch, and commit, with links to the
failed runs, and starts the configured agent in Herdr. Its prompt instructs it to
read the logs, verify the latest branch state, and comment that it is working on
the issue. For a simple fix, it should validate the change, commit with the issue
number, push directly to the affected branch **without a new PR**, verify CI,
comment with the result, and close the resolved issue. Complex fixes or protected
branches use a PR referencing the issue. Existing local changes must be preserved.

Use a `gh` account with Actions and Contents read access and Issues write access;
the agent also needs permission to push its fix. Start the configured Herdr
session before enabling monitoring. CI does not require a mention or an issue
author check: the explicit repository list authorizes these automatic tasks.

Deduplication lives in `ci-state.json` in the service state directory, scoped by
GitHub host, authenticated account, repository, branch, and SHA. Reservations are
saved before issue creation and agent dispatch. A crash or ambiguous mutation
failure is left for inspection rather than automatically replayed; inspect
GitHub, Herdr, and that state file before manually retrying. Keep one CI-monitoring
instance per registered repository to avoid duplicate issues across independent
state directories. No live agents or GitHub mutations are used by the tests.

New comment-triggered agents use names such as `i-123` and `r-456`, without a
`gh-` prefix; CI agents use `ci-owner-repo-81`. Herdr displays these shorter agent
names in its tabs. Workspace and tab templates remain configurable.

## Install without Nix

Install a current stable Rust toolchain (Cargo), a C compiler/linker, Git,
[GitHub CLI](https://cli.github.com/), Herdr, and the coding agent you want to use.

Install Invocateur and authenticate with GitHub:

```bash
cargo install --locked --git https://github.com/kosumic/invocateur
gh auth login
mkdir -p ~/.config/invocateur
```

Create `~/.config/invocateur/config.toml`:

```toml
multiplexer = "herdr"
workspace_name = "{repository}#{issue_number} {agent_name}"
tab_name = "issue-{comment_id}"
bot_name = "invo"
use_hostname_as_bot_name = false
agent = "codex"
prefix_github_comments = true
repos_directory = "~/repos"
poll_interval_seconds = 60
acknowledgement_message = "🪄 [Invocateur](https://github.com/kosumic/invocateur) started {agent} for this task.\n\nTriggered by {comment_url}."
```

These are the defaults; all settings are optional in the TOML file. Standalone
settings use snake_case names, such as `agent_args`, `herdr_session`,
`initial_lookback_seconds`, and `discover_github_repositories`. Additional
checkout paths can be configured with a TOML table (put this after your other settings):

```toml
[repositories]
"owner/repo" = "~/path"
```

TOML supports comments (`#`) and multiline strings, which are useful for custom
acknowledgements. Configuration is TOML only; Home Manager generates TOML
from its Nix options automatically. If upgrading from a JSON config, convert its
contents to TOML and update your service's `--config` path to `config.toml`.

Validate the configuration without contacting GitHub or starting agents:

```bash
~/.cargo/bin/invo --config ~/.config/invocateur/config.toml --check-config
```

Run Invocateur; it starts the configured Herdr session automatically when needed:

```bash
~/.cargo/bin/invo --config ~/.config/invocateur/config.toml
```

Keep this process running to poll for new bot mentions. Set `herdr_session`
to target a named Herdr session. Existing sessions are reused without restarting.

### Run as a systemd user service on Linux

Create the unit directory:

```bash
mkdir -p ~/.config/systemd/user
```

Save this as `~/.config/systemd/user/invocateur.service`:

```ini
[Unit]
Description=Summon coding agents from GitHub comments

[Service]
ExecStart=%h/.cargo/bin/invo --config %h/.config/invocateur/config.toml
Environment="PATH=%h/.cargo/bin:%h/.local/bin:/usr/local/bin:/usr/bin:/bin"
Restart=on-failure
RestartSec=15
KillMode=process
UMask=0077

[Install]
WantedBy=default.target
```

The executable path assumes the default Cargo installation directory. Adjust
`ExecStart` and `PATH` if Invocateur, `gh`, Git, or Herdr are installed elsewhere.
Stop any foreground Invocateur instance before enabling the service:

```bash
systemctl --user daemon-reload
systemctl --user enable --now invocateur
journalctl --user -u invocateur -f
```

After editing `config.toml`, restart the service:

```bash
systemctl --user restart invocateur
```

Invocateur starts the configured Herdr session on demand. On Unix systems without systemd, use the
foreground command above or configure your operating system's process manager.

## Herdr and names

Herdr is the only supported multiplexer. Start Herdr normally and leave the
configured session running. The default session is `default`; use `herdr_session`
in TOML or `services.invocateur.herdrSession` in Home Manager to select another.
Standalone users can set `herdr_path` to override the CLI binary path. The Home
Manager module installs `herdrPackage`. `multiplexer = "herdr"` remains optional;
no other backend value is accepted. Remove old alternative-backend settings when
upgrading.

Herdr validates agent readiness and submits text with `herdr agent prompt`.
`agent` selects a Herdr-supported kind and `agent_args` supplies native agent
arguments. Approval and trust dialogs remain interactive.

Configure names using `workspace_name` / `tab_name` in TOML, or `workspaceName` /
`tabName` in Home Manager. Defaults are `{repository}#{issue_number} {agent_name}`
and `issue-{comment_id}`. They name new Herdr workspaces and tabs. The default
tab name uses the triggering comment ID, for example `issue-123`.

Name templates support `{repository}`, `{issue_number}`, `{agent}`,
`{agent_name}`, `{comment_id}`, `{multiplexer}` (always `herdr`), and `{session}`.
For example:

```toml
herdr_session = "default"
workspace_name = "{repository} issue {issue_number}"
tab_name = "issue-{issue_number}-{comment_id}"
```

Rendered names must be nonempty, single-line, and at most 256 UTF-8 bytes. The
internal agent identity and GitHub claim key remain independent of display names.
Changing names does not cause an already claimed comment to run again.

## Install with Nix and Home Manager

Import `invocateur.homeManagerModules.default` in your Home Manager configuration
and enable `services.invocateur`. Linux uses a systemd user service; macOS uses a launchd agent in the user domain, including on headless Macs. On macOS, logs are written to `~/Library/Logs/invocateur.log`.

Add the flake input, following your configuration's Nixpkgs if desired:

```nix
inputs.invocateur = {
  url = "github:kosumic/invocateur";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

In your Home Manager module:

```nix
imports = [ inputs.invocateur.homeManagerModules.default ];
```

```nix
services.invocateur = {
  enable = true;
  multiplexer = "herdr";
  workspaceName = "{repository}#{issue_number} {agent_name}";
  tabName = "issue-{comment_id}";
  botName = "invo";
  useHostnameAsBotName = false;
  agent = "codex";
  agentArgs = [];
  prefixGithubComments = true;
  acknowledgementMessage = "🪄 [Invocateur](https://github.com/kosumic/invocateur) started {agent} for this task.\n\nTriggered by {comment_url}.";
  reposDirectory = "${config.home.homeDirectory}/repos";
  pollInterval = 60; # seconds between completed polls
  discoverGithubRepositories = true;

  # Optional paths outside reposDirectory, or repositories to watch before cloning.
  repositories = {
    "kosumi/nixpkgs" = "~/nixpkgs";
    "owner/project" = "~/repos/project";
  };
};
```

The bot name, agent, repository directory, and polling interval default to
`invo`, `codex`, `~/repos`, and 60 seconds.
`agent` is a Herdr-supported agent kind, such as `codex` or `claude`. `extraPackages` makes agent
packages available to the polling service and defaults to `[ pkgs.codex ]`.
Herdr also needs its agent executable in the server's environment.

Log in with `gh auth login`. Invocateur starts a headless Herdr server when the
configured session is unavailable, then waits for readiness before claiming work.
The default session is `default`; set `herdrSession` to target a named session.
Running sessions are reused and never restarted. Automatic startup failures leave
comments unclaimed for the next poll. Herdr logs startup details in its normal
`herdr-server.log`. Auto-started sessions survive Invocateur service restarts.

## Acknowledgements and multiple machines

After successfully starting an agent and submitting its task, Invocateur posts a
new comment on the issue or PR. The default message is:

```text
🪄 [Invocateur](https://github.com/kosumic/invocateur) started codex for this task.

Triggered by https://github.com/owner/repo/issues/42#issuecomment-123.
```

Customize it with `acknowledgement_message` in TOML or
`services.invocateur.acknowledgementMessage` in Home Manager. The nonempty message
supports `{agent}`, `{agent_name}`, `{comment_url}`, `{repository}`, `{issue_number}`,
`{multiplexer}`, and `{session}`. You can
include a machine name directly in each machine's message. A hidden marker keeps
acknowledgement comments from triggering agents, even if a custom message includes
a bot mention. Inline review triggers are acknowledged in the PR's
conversation, with a link back to the triggering review comment.

Before starting an agent, Invocateur claims the triggering comment by adding a 👀
reaction as the authenticated GitHub account. GitHub's
[reaction API](https://docs.github.com/en/rest/reactions/reactions#create-reaction-for-an-issue-comment)
returns `201` for a new reaction and `200` when that account already added it.
Only the service receiving `201` starts an agent. This coordinates simultaneous
services without relying on a shared filesystem or a race-prone comment lookup.

Run the updated version on every machine, using the same `gh` account. The claim
is per triggering comment, including follow-ups. Reserve
your own 👀 reaction on mention comments for Invocateur: an existing one counts as
an existing claim, including one added manually. Other users' reactions do not
prevent your account from claiming a task.

Claims do not expire and remain after startup failures or lost responses. This
prevents another machine from starting duplicate work while the first machine's
status is uncertain. Check Herdr and service logs before requesting a new agent.
Deleting an acknowledgement does not release its claim. All instances must be
upgraded; older versions do not participate in this protocol.

The `gh` account/token must be allowed to create reactions and issue/PR comments.
Fine-grained tokens need the relevant Issues/Pull requests write permissions for
the repositories being watched, including private repositories. A claim failure
prevents agent startup. If acknowledgement posting fails after an agent starts,
the agent stays running and the error is recorded locally. Ambiguous comment
POSTs are not retried automatically, to avoid posting duplicate acknowledgements.

## Usage and behavior

Post a comment on an issue, PR conversation, or inline PR review:

```text
@invo Fix the crash described here and check the relevant build.
```

Set `bot_name = "invo"` in TOML or `botName = "invo"` in Home
Manager to configure the name (without `@`). Mentions are case-insensitive and
can appear on their own line or alongside instructions. The name need not be a
GitHub account; authentication and acknowledgement comments use your local `gh`
account. Plain `summon` no longer triggers an agent.

To address each machine by hostname, enable the optional toggle (off by default):

```toml
use_hostname_as_bot_name = true
```

Or with Home Manager:

```nix
services.invocateur.useHostnameAsBotName = true;
```

This overrides `bot_name` / `botName` with the short system hostname at startup.
For example, `thinker` or `thinker.example.com` uses `@thinker`. It reads the
operating system hostname directly, independently of the `HOSTNAME` environment
variable. The effective name must use letters, digits, underscores, or hyphens;
invalid names fail configuration validation. Disable the toggle to use the
configured name again. `--check-config` and startup logs show the effective
trigger. Machines retain the same GitHub claim mechanism to prevent duplicates.

Markdown blockquotes (including nested quotes and lazy continuation lines without
another `>`), fenced/indented code blocks, inline code, links, images, and quoted
strings such as `"@invo"` do not trigger agents. Email addresses and longer
handles such as `@invo-other` do not match. A fresh unquoted mention after a
Markdown quote still works. Comments containing
raw HTML `<blockquote>` or `<q>` containers are ignored entirely. Only comments from
the account returned by `gh api user` are accepted. Issue/PR descriptions and
review summary bodies are not triggers. The agent receives `Work on it:`
followed by the triggering comment's link, plus an instruction to start any new
GitHub comment with its agent instance name and a colon (for example,
`i-123: Working on it.`). This identity instruction also applies to scheduled
agents, using each launch's own agent name. It is
independent of the bot mention, agent program, and configurable workspace/tab names.
The agent reads the issue or PR and your instructions from GitHub; Invo does not
fetch or paste the title, description, or comment text into the launch prompt.

The comment-prefix instruction is enabled by default. To disable it in TOML:

```toml
prefix_github_comments = false
```

Or with Home Manager:

```nix
services.invocateur.prefixGithubComments = false;
```

Restart or upgrade the service after changing this setting; it applies to agents
launched afterward.

The service searches for your recently updated conversations and reviews across
GitHub and inspects their repositories. Set `discoverGithubRepositories = false`
to restrict polling to local and explicitly configured repositories. Search
indexing can add delay beyond the polling interval. Incomplete search responses
or results above GitHub's 1,000-result limit are reported without advancing the
discovery cursor, so results are not silently discarded. Pending failed polls and
explicit repository mappings continue to be polled if discovery fails.

The service also discovers GitHub `origin` remotes under `reposDirectory`, in both
`~/repos/project` and `~/repos/owner/project` layouts. In global mode these paths
are a checkout catalog: only repositories with recent matching GitHub search
results, pending retries, or explicit mappings get comment API queries. An idle
poll does not scan the checkout catalog. With global discovery disabled, all
locally discovered repositories are polled directly.
Explicit `repositories` entries override discovered paths. A missing checkout is
shallow cloned on the first matching comment unless `cloneMissing = false`.
Repositories found through GitHub use `reposDirectory/owner/repo` if there is no
matching local checkout, which avoids collisions between owners. Existing checkouts are reused without pulling, resetting,
or creating worktrees; origin must match the watched repository.

The [GitHub comment API](https://docs.github.com/en/rest/issues/comments)
includes issue and PR conversation comments. Inline review comments use the
separate review-comment endpoint; set `reviewComments = false` to disable those.
Each global poll makes one identity request, two paginated GitHub searches, and
two paginated comment queries per pending or explicitly watched repository
(one when review comments are disabled). Discovery uses GitHub's
[commenter and review search qualifiers](https://docs.github.com/en/search-github/searching-on-github/searching-issues-and-pull-requests),
including private repositories accessible through your `gh` login.
`githubHost` defaults to `github.com` and supports authenticated enterprise hosts.

On first seeing a repository the daemon processes future comment updates only.
Set `initialLookback = 3600` to include the previous hour for newly watched
repositories. Subsequent restarts resume the saved cursor, including downtime.
Polling uses a one-hour overlap for delayed API visibility. Editing a comment
to add a bot mention can trigger it, but each comment is dispatched at most once,
even if edited again.

### Follow-up comments

The first mention on an issue or PR starts an agent. Later mention comments on
that same conversation are forwarded to the existing named agent using
`herdr agent prompt`, without creating another workspace or agent. For example,
with hostname naming enabled on `thinker`, post `@thinker` again in a new comment.
Issue/PR conversation comments and inline PR review comments share the same agent.
Each input contains `Work on it:` and the new comment's link, plus the optional
comment-prefix instruction; issue bodies and comment text are not pasted.

The conversation association survives service restarts. Invo checks Herdr's live
agent list before each follow-up and follows the agent's name if its pane moves.
Idle, working, and done agents can receive input. A blocked or unknown state, an
ambiguous match, or an unreadable response defers dispatch until a later poll.
If the named agent has exited, the new mention starts a replacement. Conversation
routing is local to the service state and configured Herdr session; use hostname
mentions to address the machine that owns the agent.

After forwarding, the default acknowledgement is:

```text
↪️ [Invocateur](https://github.com/kosumic/invocateur) forwarded this comment to i-123.

Triggered by https://github.com/owner/repo/issues/42#issuecomment-456.
```

Customize it with `followup_acknowledgement_message` in TOML or
`services.invocateur.followupAcknowledgementMessage` in Home Manager. It accepts
the same placeholders as `acknowledgement_message`. Follow-ups use the same
author verification, unquoted-mention checks, and per-comment 👀 claim. A failed or
ambiguous input is saved as `needs-attention` and is never automatically resent.
Old launch records are preserved on upgrade, and previous successful Herdr agents
can be associated from their saved comment links. If multiple old agents are still
live for one conversation, resolve that ambiguity in Herdr before retrying.

State lives in `$XDG_STATE_HOME/invocateur/state.json` (normally
`~/.local/state/invocateur/state.json`), with a lock preventing concurrent
instances. State is written before launching or forwarding. Interrupted or ambiguous Herdr
operations are recorded as `reserved`, `claimed`, or `needs-attention` and are never retried
automatically. Inspect the saved multiplexer, session, pane/tab, and logs; continue the existing agent
manually, or post a new mention comment after resolving the problem. An unavailable
Herdr server or failed GitHub read is retried on the next poll. Do not delete state
to retry a launch: that loses deduplication history. State retains launch records
so old comment edits cannot accidentally launch duplicate agents.

```bash
systemctl --user status invocateur
journalctl --user -u invocateur -f
```

## Standalone CLI options

The package and reusable module are exported as `packages.<system>.invocateur`
and `homeManagerModules.default`. The standalone binary accepts TOML settings
with snake_case names, with the same defaults as the module:

```bash
nix run github:kosumic/invocateur -- --config /path/to/config.toml --check-config
nix run github:kosumic/invocateur -- --config /path/to/config.toml --once
```

`--once` performs one poll without sleeping. `--check-config` validates settings
without using GitHub or Herdr. `--state-dir /absolute/path` overrides the state
directory. Use a separate state directory for manual checks while the service runs.
Launch records also retain the acknowledgement URL or acknowledgement error;
`forwarded` means input was sent to the existing agent; `claimed-elsewhere` means the shared GitHub reaction was already present.

```toml
bot_name = "invo"
agent = "codex"
repos_directory = "~/repos"
poll_interval_seconds = 60
```

## Scheduled tasks managed by agents

Agents manage schedules dynamically through the local HTTP API or the
`invo schedule` CLI. Definitions and run state are persisted outside Nix;
create, update, enable, disable, and delete operations take effect in the running
service without a restart. New installations start with no schedules.

The service configuration remains TOML. API resources, task input files, and CLI
output use JSON. Nix and TOML configure only the service, such as the API address,
agent, multiplexer, and polling intervals. Jobs are not declared in either file.

With the service running, create an agent task:

```bash
invo schedule create weekday-review \
  --cron '0 9 * * MON-FRI' --timezone America/New_York \
  --directory ~/repos/my-project \
  --prompt 'Review recent changes and follow AGENTS.md.'
```

Create a command task; everything after `--` is literal command argv:

```bash
invo schedule create fetch-updates \
  --every-seconds 3600 --directory ~/repos/my-project \
  -- git fetch --all
```

Read and modify schedules:

```bash
invo schedule list
invo schedule get weekday-review
invo schedule update weekday-review --cron '0 10 * * MON-FRI'
invo schedule disable weekday-review
invo schedule enable weekday-review
invo schedule delete weekday-review
```

`create --file task.json` accepts a task object; `update NAME --file patch.json`
accepts a partial task object. Use `--file -` to read JSON from stdin.
`replace NAME --file task.json` replaces a definition. Output is always JSON,
and CLI edits use the resource revision to prevent concurrent lost updates.
See `invo schedule --help` and the [HTTP API reference](docs/api.md).

The API defaults to `http://127.0.0.1:7639`. Its address and private token are
discovered automatically from `$XDG_STATE_HOME/invocateur/api.json` and
`api-token` (normally under `~/.local/state/invocateur`). Pass
`invo --state-dir /path schedule ...` for another service state directory,
or use `--url` and `--token-file`. The environment variables
`INVOCATEUR_API_URL` and `INVOCATEUR_API_TOKEN` are also supported.
The CLI talks to the API, so the service must be running.

Service settings, if needed:

```toml
api_enabled = true
api_listen = "127.0.0.1:7639"
schedule_check_interval_seconds = 1
# Disable the GitHub trigger for an API/schedule-only service:
github_enabled = false
```

`services.invocateur.apiEnabled`, `apiListen`, and `scheduleCheckInterval` expose
the same controls in Home Manager. A new profile does not replace the schedule
store. Keep executables needed by tasks in the service's PATH; Nix users can add
them with `services.invocateur.extraPackages`.

Each task needs a unique `name`. Enabled tasks require exactly one of
`cron` / `every_seconds` and exactly one of `prompt` / `command`. Cron uses an IANA timezone (default `UTC`);
intervals wait until the previous dispatch finishes before counting down again.
The directory defaults to `repos_directory` and must already exist; scheduled
tasks do not clone repositories. Agent tasks use the service's configured agent,
arguments, multiplexer, and existing session.

New tasks first run at the next cron time or after one interval. Pass
`--run-immediately` on create or update to make the next occurrence due now.
Missed occurrences coalesce into one run, and restarts do not replay the same
occurrence. The scheduler checks for dynamic changes every second by default,
independently of GitHub polling. Schedules are machine-local.

The API remains responsive while tasks execute. Edits and deletion of a task
currently dispatching return HTTP 409; retry after dispatch finishes. Other tasks
can be created and edited meanwhile. Command tasks run serially, with a timeout
that kills their process group. Long commands can delay polling and dispatch;
agent sessions continue in the background and may overlap future occurrences.

Interrupted or ambiguous dispatches pause with `needs-attention`. Inspect the
resource's `last_run` and the process or pane, then use
`invo schedule resume NAME` after resolving the previous work. Resume
schedules a future occurrence; it does not replay the interrupted one. Failed
completed commands wait for their next occurrence. Deleting a schedule removes
future work and its stored history; it does not cancel an agent already running.

## Triggers

The service schedules triggers through the `Trigger` interface in
[`src/triggers/mod.rs`](src/triggers/mod.rs). Each trigger owns its prerequisite
checks, state, and task dispatch; task types are not restricted by the scheduler.
Built-in triggers are [GitHub comments](src/triggers/github.rs),
[CI failures](src/triggers/ci.rs), and [scheduled tasks](src/triggers/schedule.rs). Future triggers can implement
this interface for other sources and tasks without depending on GitHub or `gh`.

If `gh` is missing or its authenticated account cannot be verified, the GitHub
trigger logs an error and skips its poll before reading repositories or claiming
work. The daemon stays running and retries at the next polling interval; other
registered triggers still run. Install `gh` (or set `gh_path`) and use
`gh auth login --hostname github.com` as needed. Token authentication through
`GH_TOKEN` also works; the trigger verifies identity with `gh api user` rather
than requiring credentials in a particular local login store.

`--once` polls every registered trigger and returns a nonzero status if any
trigger fails. `--check-config` does not require `gh` or a GitHub login.

## Design references

- [Claude Code Action tracking comments](https://github.com/anthropics/claude-code-action/blob/d535f5172dec02b204866b393d6b20b9b2aaf98d/src/github/operations/comments/create-initial.ts)
  provide a useful reference for acknowledgement and progress reporting. Its
  [trigger matcher](https://github.com/anthropics/claude-code-action/blob/d535f5172dec02b204866b393d6b20b9b2aaf98d/src/github/validation/trigger.ts)
  uses regular expressions; Invocateur independently parses Markdown to keep
  quoted examples from triggering agents.
- OpenHands Automation separates
  [event deduplication](https://github.com/OpenHands/automation/blob/407bf8a021cce90656ee8d92292bd742b550080f/openhands/automation/ingest.py)
  from [atomic worker claims and durable run state](https://github.com/OpenHands/automation/blob/407bf8a021cce90656ee8d92292bd742b550080f/openhands/automation/dispatcher.py).
  Invocateur follows that separation with a GitHub reaction claim, durable local
  launch records, and a separate acknowledgement comment. The comment text is
  a status message, not the mutual-exclusion mechanism.

## Development

The development shell, CI checks, and standalone Nix package build use the Rust
toolchain pinned in [`rust-toolchain.toml`](rust-toolchain.toml). Update that file
and the rust-overlay flake input when upgrading Rust.

```bash
nix develop
cargo fmt --check
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
nix build .#invocateur
```

The [multiplexer adapter contracts](docs/multiplexers.md) describe the typed
request/response boundary, native identifier validation, error handling, and
durable launch checkpoints.

## Continuous integration and dependency updates

The [CI workflow](.github/workflows/ci.yml) uses the flake development environment
on x86-64 Linux, ARM64 Linux, and Apple Silicon macOS. Every push to main, master,
or dev and every pull request runs formatting, strict Clippy, behavioral tests,
and the Nix package build. Workflow changes are checked with Actionlint. The
simulated CLIs in the tests do not contact GitHub or launch real agents.

Actions are pinned to commit SHAs. CI has read-only repository access, job
timeouts, and cancellation of superseded runs. Rust build caches are saved only
from pushes to main. Public pull requests also receive dependency review, which
rejects newly introduced vulnerabilities of moderate severity or higher.

[Dependabot](.github/dependabot.yml) checks Cargo and GitHub Actions dependencies
weekly on Monday, with a one-day cooldown for version updates. Compatible Cargo
updates and Actions updates are grouped; Cargo security updates have their own
group. Major Cargo upgrades remain separate PRs. Dependabot's default automatic
rebasing is retained. Nix inputs are pinned by flake.lock and updated separately.

The [merge workflow](.github/workflows/dependabot-auto-merge.yml) squash-merges
Dependabot PRs only after the complete CI workflow succeeds, including dependency
review. It checks the current author, repository, branch, state, and tested head
SHA, then uses GitHub's head-SHA precondition to reject concurrent changes. The
privileged merge job never checks out or executes pull request code. Other PRs
are left for manual review.

These practices are adapted to this Rust daemon from the workflow conventions in
[Whip](https://github.com/kosumic/whip/tree/main/.github). Run the same checks locally:

```bash
nix develop -c cargo fmt --check
nix develop -c alejandra --check .
nix develop -c actionlint
nix develop -c cargo clippy --locked --all-targets -- -D warnings
nix develop -c cargo test --locked
nix build
```
